import DocumentRecords
import Foundation

public final class DocumentImageImport<Image> {
    public enum Source {
        case data(Data)
        case file(URL)
        case read(() -> Data?)

        fileprivate var cost: Int {
            switch self {
            case let .data(data): return data.count
            case .file, .read: return DocumentLimits.maximumInputBytes
            }
        }
    }

    private final class Work {
        let source: Source
        let lifetime: DocumentCancellation
        let completion: (Image?) -> Void
        var request: DocumentCancellation?
        var released = false

        init(source: Source, lifetime: DocumentCancellation, completion: @escaping (Image?) -> Void) {
            self.source = source
            self.lifetime = lifetime
            self.completion = completion
        }
    }

    private let queue = DispatchQueue(label: "org.telegram.Document.image-import", qos: .userInitiated, autoreleaseFrequency: .workItem)
    private let lock = NSLock()
    private var lifetime = DocumentCancellation()
    private var admittedCount = 0
    private var admittedBytes = 0
    private var pending: [Work] = []
    private var active: Work?
    private let bitmap: (Data) -> Image?
    private let isBitmapFile: (URL) -> Bool
    private let render: (Data, @escaping (Image?) -> Void) -> DocumentCancellation

    public convenience init(faviconSize: CGSize, scale: CGFloat, allowSVG: Bool, client: DocumentClient = .shared, bitmap: @escaping (Data) -> Image?, preview: @escaping (DocumentImagePreview) -> Image?) {
        self.init(bitmap: bitmap) { data, completion in
            let input = DocumentFaviconInput(data: data, size: faviconSize, scale: scale, allowSVG: allowSVG)
            return client.parseNativeValue(data: input.isValid ? DocumentWire.encode(input) ?? Data() : Data(), kind: .favicon, decode: { bytes -> DocumentImagePreview? in
                guard let value = DocumentWire.decode(DocumentImagePreview.self, data: bytes), value.isValid else { return nil }
                return value
            }, completion: { completion($0.flatMap(preview)) })
        }
    }

    init(bitmap: @escaping (Data) -> Image?, isBitmapFile: @escaping (URL) -> Bool = { _ in false }, render: @escaping (Data, @escaping (Image?) -> Void) -> DocumentCancellation) {
        self.bitmap = bitmap
        self.isBitmapFile = isBitmapFile
        self.render = render
    }

    deinit {
        lifetime.cancel()
        active?.request?.cancel()
    }

    public func load(_ source: Source, completion: @escaping (Image?) -> Void) {
        lock.lock()
        let lifetime = self.lifetime
        let accepted = source.cost <= DocumentLimits.maximumInputBytes && admittedCount < DocumentLimits.maximumQueued && source.cost <= DocumentLimits.maximumPendingBytes - admittedBytes
        if accepted { admittedCount += 1; admittedBytes += source.cost }
        lock.unlock()
        guard accepted else {
            DispatchQueue.main.async { if !lifetime.isCancelled { completion(nil) } }
            return
        }
        let work = Work(source: source, lifetime: lifetime, completion: completion)
        queue.async { [weak self] in
            guard let self else { return }
            guard !lifetime.isCancelled else { self.release(work); return }
            self.pending.append(work)
            self.pump()
        }
    }

    private func release(_ work: Work) {
        lock.lock()
        if !work.released {
            work.released = true
            admittedCount -= 1
            admittedBytes -= work.source.cost
        }
        lock.unlock()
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
        let data: Data?
        switch work.source {
        case let .data(bytes): data = bytes
        case let .read(read): data = read()
        case let .file(url):
            if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= DocumentLimits.maximumInputBytes {
                data = try? Data(contentsOf: url)
            } else { data = nil }
        }
        guard let data, !data.isEmpty, data.count <= DocumentLimits.maximumInputBytes else { finish(work, image: nil); return }
        if let image = bitmap(data) {
            finish(work, image: image)
        } else {
            if case let .file(url) = work.source, isBitmapFile(url) {
                finish(work, image: nil)
                return
            }
            guard !work.lifetime.isCancelled else { finish(work, image: nil); return }
            work.request = render(data) { [weak self, weak work] image in
                self?.queue.async { [weak self, weak work] in
                    guard let self, let work else { return }
                    self.finish(work, image: image)
                }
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
