import LottiePlayer
import Foundation
import SwiftSignalKit
import TelegramMedia
import TelegramCore

typealias HLSPartTimingReader = (_ path: String, _ completion: @escaping (IsolatedMediaTiming?) -> Void) -> Void

final class HLSNativePartStore {
    private static let readTimeout: Double = 10.0

    private let engine: TelegramEngine
    private let files: [Int: FileMediaReference]
    private let queue = Queue(name: "HLSNativePartStore")
    private let readTiming: HLSPartTimingReader

    private var parts: [HLSPartKey: (file: EngineTempBoxFile, codecName: String?)] = [:]
    private var pendingDisposal: [EngineTempBoxFile] = []
    private var makeDisposables: [HLSPartKey: Disposable] = [:]

    init(engine: TelegramEngine, files: [Int: FileMediaReference], readTiming: @escaping HLSPartTimingReader) {
        self.engine = engine
        self.files = files
        self.readTiming = readTiming
    }

    deinit {
        self.removeAll()
    }

    func make(_ key: HLSPartKey, header: Range<Int64>, segment: Range<Int64>, completion: @escaping (IsolatedMediaTiming?) -> Void) {
        guard let file = self.files[key.quality]?.media, let size = file.size else {
            return completion(nil)
        }
        let resource = EngineMediaResource(file.resource)
        let queue = self.queue
        let readTiming = self.readTiming

        func read(_ range: Range<Int64>) -> Signal<Data?, NoError> {
            self.engine.resources.rangeData(resource: resource, size: size, range: range)
            |> take(1)
            |> map { data, isComplete in isComplete ? data : nil }
        }
        let bytes = combineLatest(read(header), read(segment))
        |> take(1)
        |> map { initData, segmentData -> (Data, Data)? in
            guard let initData, let segmentData else {
                return nil
            }
            return (initData, segmentData)
        }
        |> timeout(HLSNativePartStore.readTimeout, queue: queue, alternate: .single(nil))

        let part: Signal<(EngineTempBoxFile, IsolatedMediaTiming)?, NoError> = Signal { subscriber in
            let isCancelled = Atomic<Bool>(value: false)
            func finish(_ part: (EngineTempBoxFile, IsolatedMediaTiming)?) {
                subscriber.putNext(part)
                subscriber.putCompletion()
            }
            let disposable = (bytes |> deliverOn(queue)).start(next: { value in
                guard let (initData, segmentData) = value else { return finish(nil) }
                let tempFile = EngineTempBox.shared.tempFile(fileName: "data.mp4")
                guard (try? writeHLSNativePart(initialization: initData, segment: segmentData, to: URL(fileURLWithPath: tempFile.path))) != nil else {
                    EngineTempBox.shared.dispose(tempFile)
                    return finish(nil)
                }
                readTiming(tempFile.path) { timing in
                    guard !isCancelled.with({ $0 }) else {
                        EngineTempBox.shared.dispose(tempFile)
                        return
                    }
                    guard let timing else {
                        EngineTempBox.shared.dispose(tempFile)
                        return finish(nil)
                    }
                    finish((tempFile, timing))
                }
            })
            return ActionDisposable {
                let _ = isCancelled.swap(true)
                disposable.dispose()
            }
        }

        self.makeDisposables.removeValue(forKey: key)?.dispose()
        self.makeDisposables[key] = (part |> deliverOnMainQueue).startStrict(next: { [weak self] part in
            guard let self else {
                if let part {
                    EngineTempBox.shared.dispose(part.0)
                }
                return
            }
            self.makeDisposables.removeValue(forKey: key)?.dispose()
            if let (file, timing) = part, let previous = self.parts.updateValue((file, timing.videoCodecName), forKey: key) {
                self.pendingDisposal.append(previous.file)
            }
            completion(part?.1)
        })
    }

    func parts(for buffered: [(key: HLSPartKey, start: Double, end: Double)]) -> [ChunkMediaPlayerPart] {
        let bufferedKeys = Set(buffered.map(\.key))
        self.remove(keys: self.parts.keys.filter { !bufferedKeys.contains($0) && self.makeDisposables[$0] == nil })
        return buffered.compactMap { key, start, end in
            self.parts[key].map { ChunkMediaPlayerPart(startTime: start, endTime: end, content: .init(file: $0.file, ignoreAudioEditList: true), codecName: $0.codecName, offsetTime: 0) }
        }.sorted(by: { $0.startTime < $1.startTime })
    }

    func remove(keys: [HLSPartKey]) {
        for key in keys {
            self.makeDisposables.removeValue(forKey: key)?.dispose()
            if let part = self.parts.removeValue(forKey: key) {
                self.pendingDisposal.append(part.file)
            }
        }
        self.scheduleDisposal()
    }

    func removeAll() {
        self.remove(keys: Array(self.makeDisposables.keys) + self.parts.keys)
    }

    private func scheduleDisposal() {
        if self.pendingDisposal.isEmpty {
            return
        }
        let files = self.pendingDisposal
        self.pendingDisposal.removeAll()
        DispatchQueue.main.async {
            for file in files {
                EngineTempBox.shared.dispose(file)
            }
        }
    }
}
