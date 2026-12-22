import AppKit
import DocumentRecords

public final class DocumentImageImport {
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
        let completion: (NSImage?) -> Void
        var request: DocumentCancellation?
        var released = false

        init(source: Source, lifetime: DocumentCancellation, completion: @escaping (NSImage?) -> Void) {
            self.source = source
            self.lifetime = lifetime
            self.completion = completion
        }
    }

    static let bitmapFileExtensions = Set(NSBitmapImageRep.imageUnfilteredFileTypes().map { $0.lowercased() })

    private let queue = DispatchQueue(label: "org.telegram.Document.image-import", qos: .userInitiated, autoreleaseFrequency: .workItem)
    private let lock = NSLock()
    private var lifetime = DocumentCancellation()
    private var admittedCount = 0
    private var admittedBytes = 0
    private var pending: [Work] = []
    private var active: Work?
    private let render: (Data, @escaping (NSImage?) -> Void) -> DocumentCancellation

    public convenience init(faviconSize: CGSize, scale: CGFloat, allowSVG: Bool, client: DocumentClient = .shared) {
        self.init { data, completion in
            let input = DocumentFaviconInput(data: data, size: faviconSize, scale: scale, allowSVG: allowSVG)
            return client.parseNativeValue(data: input.isValid ? DocumentWire.encode(input) ?? Data() : Data(), kind: .favicon, decode: { bytes -> DocumentImagePreview? in
                guard let preview = DocumentWire.decode(DocumentImagePreview.self, data: bytes), preview.isValid else { return nil }
                return preview
            }, completion: { preview in
                completion(preview.flatMap { value in value.makeImage().map { NSImage(cgImage: $0, size: value.size) } })
            })
        }
    }

    init(render: @escaping (Data, @escaping (NSImage?) -> Void) -> DocumentCancellation) {
        self.render = render
    }

    deinit {
        lifetime.cancel()
        active?.request?.cancel()
    }

    public func load(_ source: Source, completion: @escaping (NSImage?) -> Void) {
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
        if let representation = NSBitmapImageRep(data: data) {
            let image = NSImage(size: representation.size)
            image.addRepresentation(representation)
            finish(work, image: image)
        } else {
            if case let .file(url) = work.source, Self.bitmapFileExtensions.contains(url.pathExtension.lowercased()) {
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

    private func finish(_ work: Work, image: NSImage?) {
        guard active === work else { return }
        active = nil
        DispatchQueue.main.async { [weak self] in
            self?.release(work)
            if !work.lifetime.isCancelled { work.completion(image) }
        }
        pump()
    }
}
