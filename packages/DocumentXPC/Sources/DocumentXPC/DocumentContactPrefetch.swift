import Foundation
import CommonCrypto

public final class DocumentContactPreview {
    private let lock = NSLock()
    fileprivate let cancellation = DocumentCancellation()
    private var record: DocumentContact?

    public var value: DocumentContact? {
        lock.lock()
        defer { lock.unlock() }
        return cancellation.isCancelled ? nil : record
    }

    fileprivate func receive(_ value: DocumentContact?) {
        guard let value, value.isValid else { return }
        lock.lock()
        record = value
        lock.unlock()
    }

    public func cancel() { cancellation.cancel() }

    deinit { cancel() }
}

final class DocumentContactPrefetcher {
    typealias Parse = (String, @escaping (DocumentContact?) -> Void) -> DocumentCancellation

    private struct Key: Hashable {
        let message: String
        let digest: Data
    }

    private final class Observer {
        weak var preview: DocumentContactPreview?
        init(_ preview: DocumentContactPreview) { self.preview = preview }
    }

    private final class Job {
        let key: Key
        let vCard: String
        let bytes: Int
        let parse: Parse
        var observers: [UUID: Observer] = [:]
        var request: DocumentCancellation?

        init(key: Key, vCard: String, bytes: Int, parse: @escaping Parse) {
            self.key = key
            self.vCard = vCard
            self.bytes = bytes
            self.parse = parse
        }
    }

    let queue = DispatchQueue(label: "org.telegram.Document.contacts.prefetch", qos: .userInitiated, autoreleaseFrequency: .workItem)
    private let admission = NSLock()
    private var admitted = 0
    private let maximumConcurrent: Int
    private let maximumQueued: Int
    private let maximumBytes: Int
    private var bytes = 0
    private var active = 0
    private var observerCount = 0
    private var jobs: [Key: Job] = [:]
    private var pending: [Job] = []

    init(maximumConcurrent: Int = 2, maximumQueued: Int = 32, maximumBytes: Int = 1024 * 1024) {
        self.maximumConcurrent = max(1, maximumConcurrent)
        self.maximumQueued = max(1, maximumQueued)
        self.maximumBytes = max(0, maximumBytes)
    }

    func prepare(message: String, vCard: String, parse: @escaping Parse, keepWarm: @escaping () -> DocumentCancellation = { DocumentCancellation() }) -> DocumentContactPreview {
        let preview = DocumentContactPreview()
        admission.lock()
        let allowed = admitted < maximumQueued
        if allowed { admitted += 1 }
        admission.unlock()
        guard allowed else { return preview }
        queue.async { [weak preview] in
            defer {
                self.admission.lock()
                self.admitted -= 1
                self.admission.unlock()
            }
            guard let preview, !preview.cancellation.isCancelled else { return }
            let count = vCard.utf8.prefix(DocumentLimits.maximumContactBytes + 1).count
            guard count > 0, count <= DocumentLimits.maximumContactBytes else { return }
            let data = Data(vCard.utf8)
            var digest = Data(count: Int(CC_SHA256_DIGEST_LENGTH))
            digest.withUnsafeMutableBytes { output in
                data.withUnsafeBytes { input in _ = CC_SHA256(input.baseAddress, CC_LONG(data.count), output.bindMemory(to: UInt8.self).baseAddress) }
            }
            let key = Key(message: message, digest: digest)
            guard self.observerCount < self.maximumQueued else { return }
            let job: Job
            if let existing = self.jobs[key] {
                job = existing
            } else {
                guard self.jobs.count < self.maximumQueued, count <= self.maximumBytes - self.bytes else { return }
                job = Job(key: key, vCard: vCard, bytes: count, parse: parse)
                self.jobs[key] = job
                self.pending.append(job)
                self.bytes += count
            }
            let id = UUID()
            job.observers[id] = Observer(preview)
            self.observerCount += 1
            let warmth = keepWarm()
            preview.cancellation.install { [weak self, weak job] in
                warmth.cancel()
                self?.queue.async { [weak self, weak job] in
                    guard let self, let job, self.jobs[job.key] === job else { return }
                    if job.observers.removeValue(forKey: id) != nil { self.observerCount -= 1 }
                    if job.observers.isEmpty {
                        job.request?.cancel()
                        self.remove(job)
                        self.pump()
                    }
                }
            }
            self.pump()
        }
        return preview
    }

    private func remove(_ job: Job) {
        guard jobs[job.key] === job else { return }
        jobs.removeValue(forKey: job.key)
        pending.removeAll { $0 === job }
        bytes -= job.bytes
        observerCount -= job.observers.count
        if job.request != nil { active -= 1 }
    }

    private func pump() {
        while active < maximumConcurrent, !pending.isEmpty {
            let job = pending.removeFirst()
            active += 1
            job.request = job.parse(job.vCard) { [weak self, weak job] value in
                self?.queue.async { [weak self, weak job] in
                    guard let self, let job, self.jobs[job.key] === job else { return }
                    for observer in job.observers.values { observer.preview?.receive(value) }
                    self.remove(job)
                    self.pump()
                }
            }
        }
    }
}

public extension DocumentClient {
    func prefetchContact(message: String, vCard: String) -> DocumentContactPreview {
        contactPrefetcher.prepare(message: message, vCard: vCard, parse: { [weak self] vCard, reply in
            guard let self else { reply(nil); return DocumentCancellation() }
            return self.parseContact(vCard: vCard, completion: reply)
        }, keepWarm: { [weak self] in self?.keepWarm(prewarm: false) ?? DocumentCancellation() })
    }
}
