import Foundation
import CommonCrypto
import SwiftSignalKit
import TelegramCore

final class OpusDredWeightsLoader {
    struct Expected: Equatable {
        let size: Int
        let sha256: String

        static let opus161 = Expected(size: 1998208, sha256: "f4aed08a74ad36089194989e17514f0d9cd17ecde4d5c866470ea764387a84c8")
    }

    static let groupCallStartTimeout: Double = 4.0

    private let directory: URL
    private let expected: Expected

    private let lock = NSLock()
    private var weights: Data?
    private var diskHasNoWeights = false
    private var download: (disposable: MetaDisposable, outcome: Promise<Data?>)?
    private var waitedInVain = false

    private let log: (String) -> Void
    private let readFile: (URL) -> Data?
    private let runInBackground: (@escaping () -> Void) -> Void

    init(directory: URL, expected: Expected, log: @escaping (String) -> Void = { _ in }, readFile: @escaping (URL) -> Data? = { try? Data(contentsOf: $0, options: .alwaysMapped) }, runInBackground: @escaping (@escaping () -> Void) -> Void = { Queue.concurrentDefaultQueue().async($0) }) {
        self.directory = directory
        self.expected = expected
        self.log = log
        self.readFile = readFile
        self.runInBackground = runInBackground
    }

    private var fileURL: URL {
        return self.directory.appendingPathComponent("opus-dnn-weights-\(self.expected.sha256).bin")
    }

    static func sha256Hex(_ data: Data) -> String {
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        data.withUnsafeBytes { bytes in
            _ = CC_SHA256(bytes.baseAddress, CC_LONG(bytes.count), &digest)
        }
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func matches(_ data: Data) -> Bool {
        guard data.count == self.expected.size else {
            return false
        }
        return OpusDredWeightsLoader.sha256Hex(data) == self.expected.sha256
    }

    func inMemoryWeights() -> Data? {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self.weights
    }

    func cachedWeights() -> Data? {
        self.lock.lock()
        let known = self.weights
        let diskHasNoWeights = self.diskHasNoWeights
        self.lock.unlock()
        if let known {
            return known
        }
        if diskHasNoWeights {
            return nil
        }
        let verified = self.readFile(self.fileURL).flatMap { self.matches($0) ? $0 : nil }
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        if let weights = self.weights {
            return weights
        }
        if let verified {
            self.weights = verified
        } else {
            self.diskHasNoWeights = true
        }
        return verified
    }

    func prewarm() {
        self.runInBackground {
            let _ = self.cachedWeights()
        }
    }

    static func deadline(after seconds: Double) -> Signal<Void, NoError> {
        return Signal<Void, NoError>.single(Void()) |> delay(seconds, queue: Queue.concurrentDefaultQueue())
    }

    func weightsForCallStart(timeout seconds: Double, fetch: @escaping () -> Signal<Data?, NoError>) -> Signal<Data?, NoError> {
        return self.weightsForCallStart(deadline: OpusDredWeightsLoader.deadline(after: seconds), fetch: fetch)
    }

    func weightsForCallStart(deadline: Signal<Void, NoError>, fetch: @escaping () -> Signal<Data?, NoError>) -> Signal<Data?, NoError> {
        return deferred { [weak self] () -> Signal<Data?, NoError> in
            guard let self else {
                return .single(nil)
            }
            if let weights = self.cachedWeights() {
                return .single(weights)
            }
            let outcome = self.startDownloadIfNeeded(fetch: fetch)
            self.lock.lock()
            let waitedInVain = self.waitedInVain
            self.lock.unlock()
            if waitedInVain {
                return .single(nil)
            }
            return Signal { [weak self] subscriber in
                let finished = Atomic<Bool>(value: false)
                let deadlineDisposable = MetaDisposable()
                let outcomeDisposable = (outcome.get() |> take(1)).start(next: { weights in
                    if !finished.swap(true) {
                        deadlineDisposable.dispose()
                        subscriber.putNext(weights)
                        subscriber.putCompletion()
                    }
                })
                deadlineDisposable.set((deadline |> take(1)).start(next: { _ in
                    if !finished.swap(true) {
                        if let self {
                            self.lock.lock()
                            self.waitedInVain = true
                            self.lock.unlock()
                        }
                        subscriber.putNext(nil)
                        subscriber.putCompletion()
                    }
                }))
                return ActionDisposable {
                    outcomeDisposable.dispose()
                    deadlineDisposable.dispose()
                }
            }
        }
    }

    func prefetch(fetch: @escaping () -> Signal<Data?, NoError>) {
        self.runInBackground {
            if self.cachedWeights() != nil {
                return
            }
            let _ = self.startDownloadIfNeeded(fetch: fetch)
        }
    }

    private func startDownloadIfNeeded(fetch: @escaping () -> Signal<Data?, NoError>) -> Promise<Data?> {
        let outcome = Promise<Data?>()
        let disposable = MetaDisposable()
        self.lock.lock()
        if let weights = self.weights {
            self.lock.unlock()
            outcome.set(.single(weights))
            return outcome
        }
        if let download = self.download {
            self.lock.unlock()
            return download.outcome
        }
        self.download = (disposable, outcome)
        self.lock.unlock()

        let settled = Atomic<Bool>(value: false)
        disposable.set((fetch() |> take(1)).start(next: { [weak self] data in
            if !settled.swap(true) {
                self?.downloadFinished(data, outcome: outcome, disposable: disposable)
            }
        }, completed: { [weak self] in
            if !settled.swap(true) {
                self?.downloadFinished(nil, outcome: outcome, disposable: disposable)
            }
        }))
        return outcome
    }

    private func downloadFinished(_ data: Data?, outcome: Promise<Data?>, disposable: MetaDisposable) {
        var accepted: Data?
        if let data, self.matches(data) {
            accepted = data
            try? FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
            try? data.write(to: self.fileURL, options: .atomic)
            self.log("Opus DRED weights: downloaded and kept, \(data.count) bytes")
        } else if let data {
            self.log("Opus DRED weights: downloaded \(data.count) bytes that are not the pinned weights, refused")
        } else {
            self.log("Opus DRED weights: the download failed")
        }
        self.lock.lock()
        self.download = nil
        if let accepted {
            self.weights = accepted
            self.diskHasNoWeights = false
        }
        self.lock.unlock()
        disposable.dispose()
        outcome.set(.single(accepted))
    }
}

extension OpusDredWeightsLoader {
    static let voipModelsVersion: Int32 = 1

    static func weightsDocument(in models: [TelegramEngine.Calls.VoipModel], expected: Expected) -> TelegramMediaFile? {
        return models.first(where: { $0.document.size == Int64(expected.size) })?.document
    }

    static let shared: OpusDredWeightsLoader = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        var directory = base.appendingPathComponent("Telegram/OpusDredWeights", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? directory.setResourceValues(values)
        return OpusDredWeightsLoader(directory: directory, expected: .opus161, log: { Logger.shared.log("OpusDred", $0) })
    }()

    static func voipModelsFetch(engine: TelegramEngine, expected: Expected = .opus161) -> () -> Signal<Data?, NoError> {
        return {
            let version = OpusDredWeightsLoader.voipModelsVersion
            let download = engine.calls.getVoipModels(version: version)
            |> map { models -> [TelegramEngine.Calls.VoipModel]? in
                return models
            }
            |> `catch` { error -> Signal<[TelegramEngine.Calls.VoipModel]?, NoError> in
                Logger.shared.log("OpusDred", "Opus DRED weights: messages.getVoipModels(\(version)) failed: \(error.errorCode) \(error.errorDescription ?? "")")
                return .single(nil)
            }
            |> mapToSignal { models -> Signal<Data?, NoError> in
                guard let models else {
                    return .single(nil)
                }
                let listed = models.map { model in
                    return "v\(model.version) \(model.document.fileName ?? "-") \(model.document.mimeType) \(model.document.size.flatMap { "\($0)" } ?? "?") bytes"
                }
                Logger.shared.log("OpusDred", "Opus DRED weights: messages.getVoipModels(\(version)) lists \(models.count): [\(listed.joined(separator: ", "))]")
                guard let file = OpusDredWeightsLoader.weightsDocument(in: models, expected: expected) else {
                    Logger.shared.log("OpusDred", "Opus DRED weights: no record of \(expected.size) bytes")
                    return .single(nil)
                }
                let reference = FileMediaReference.standalone(media: file).resourceReference(file.resource)
                return Signal { subscriber in
                    let fetchDisposable = engine.resources.fetch(reference: reference, userLocation: .other, userContentType: .file).start(error: { _ in
                        subscriber.putNext(nil)
                        subscriber.putCompletion()
                    })
                    let dataDisposable = (engine.resources.data(resource: EngineMediaResource(file.resource))
                    |> filter { $0.isComplete }
                    |> take(1)).start(next: { data in
                        subscriber.putNext(data.read())
                        subscriber.putCompletion()
                    })
                    return ActionDisposable {
                        fetchDisposable.dispose()
                        dataDisposable.dispose()
                    }
                }
            }
            return download
            |> take(1)
            |> timeout(120.0, queue: Queue.concurrentDefaultQueue(), alternate: .single(nil))
        }
    }
}
