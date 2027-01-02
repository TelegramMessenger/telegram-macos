import DocumentMessages
import DocumentRecords
import Foundation

public final class DocumentImageImport<Image> {
    private final class Work {
        let data: Data
        let lifetime: DocumentCancellation
        let completion: (Image?) -> Void
        var request: DocumentCancellation?
        var released = false

        init(data: Data, lifetime: DocumentCancellation, completion: @escaping (Image?) -> Void) {
            self.data = data
            self.lifetime = lifetime
            self.completion = completion
        }
    }

    private let queue = DispatchQueue(label: "org.telegram.Document.image-import", qos: .userInitiated, autoreleaseFrequency: .workItem)
    private let lock = NSLock()
    private let budget = DocumentBudget(count: DocumentLimits.maximumQueued, bytes: DocumentLimits.maximumPendingBytes)
    private var lifetime = DocumentCancellation()
    private var pending: [Work] = []
    private var active: Work?
    private let render: (Data, @escaping (Image?) -> Void) -> DocumentCancellation

    public convenience init(faviconSize: CGSize, scale: CGFloat, allowSVG: Bool, client: DocumentClient = .shared, preview: @escaping (DocumentImagePreview) -> Image?) {
        self.init { data, completion in
            let input = DocumentFaviconInput(data: data, size: faviconSize, scale: scale, allowSVG: allowSVG)
            return client.parseNative(data: DocumentImageWire.encode(input) ?? Data(), kind: .favicon, decode: DocumentImageWire.decodePreview) {
                completion($0.flatMap(preview))
            }
        }
    }

    init(render: @escaping (Data, @escaping (Image?) -> Void) -> DocumentCancellation) {
        self.render = render
    }

    deinit {
        lifetime.cancel()
        active?.request?.cancel()
    }

    public func load(_ data: Data, completion: @escaping (Image?) -> Void) {
        lock.lock()
        let lifetime = self.lifetime
        lock.unlock()
        guard data.count <= DocumentLimits.maximumInputBytes, budget.reserve(data.count) else {
            DispatchQueue.main.async { if !lifetime.isCancelled { completion(nil) } }
            return
        }
        let work = Work(data: data, lifetime: lifetime, completion: completion)
        queue.async { [weak self] in
            guard let self else { return }
            guard !lifetime.isCancelled else { self.release(work); return }
            self.pending.append(work)
            self.pump()
        }
    }

    private func release(_ work: Work) {
        lock.lock()
        let shouldRelease = !work.released
        work.released = true
        lock.unlock()
        if shouldRelease { budget.release(work.data.count) }
    }

    public func cancel() {
        lock.lock()
        lifetime.cancel()
        lifetime = DocumentCancellation()
        lock.unlock()
        queue.async { [weak self] in
            guard let self else { return }
            self.pending.removeAll { work in
                if work.lifetime.isCancelled { self.release(work); return true }
                return false
            }
            if let work = self.active, work.lifetime.isCancelled {
                work.request?.cancel()
                self.release(work)
                self.active = nil
            }
            self.pump()
        }
    }

    private func pump() {
        guard active == nil else { return }
        pending.removeAll { work in
            if work.lifetime.isCancelled { release(work); return true }
            return false
        }
        guard !pending.isEmpty else { return }
        let work = pending.removeFirst()
        active = work
        guard !work.data.isEmpty else { finish(work, image: nil); return }
        work.request = render(work.data) { [weak self, weak work] image in
            self?.queue.async { [weak self, weak work] in
                guard let self, let work else { return }
                self.finish(work, image: image)
            }
        }
    }

    private func finish(_ work: Work, image: Image?) {
        guard active === work else { return }
        active = nil
        DispatchQueue.main.async { [weak self] in
            self?.release(work)
            if !work.lifetime.isCancelled { work.completion(image) }
        }
        pump()
    }
}
