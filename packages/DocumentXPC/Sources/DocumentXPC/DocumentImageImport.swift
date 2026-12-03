import AppKit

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

    public static let imageTypes = [.pdf, NSPasteboard.PasteboardType("public.svg-image")] + NSImage.imageTypes.map { NSPasteboard.PasteboardType($0) }
    private let queue = DispatchQueue(label: "org.telegram.Document.image-import", qos: .userInitiated, autoreleaseFrequency: .workItem)
    private let lock = NSLock()
    private var lifetime = DocumentCancellation()
    private var admittedCount = 0
    private var admittedBytes = 0
    private var pending: [Work] = []
    private var active: Work?
    private let preserveBitmapRepresentations: Bool
    private let render: (Data, @escaping (NSImage?) -> Void) -> DocumentCancellation

    public convenience init(client: DocumentClient = .shared, preserveBitmapRepresentations: Bool = false) {
        self.init(preserveBitmapRepresentations: preserveBitmapRepresentations) { data, completion in
            client.renderPDFNatural(data: data, includeText: false) { page in
                completion(page.map { NSImage(cgImage: $0.image, size: $0.imageSize) })
            }
        }
    }

    public convenience init(imageSize: CGSize, client: DocumentClient = .shared) {
        self.init(preserveBitmapRepresentations: true) { data, completion in
            let input = DocumentFaviconInput(data: data, size: imageSize, scale: 1, allowSVG: false)
            return client.parseNative(data: input.isValid && imageSize.width >= 1 && imageSize.height >= 1 ? DocumentWire.encode(input) ?? Data() : Data(), kind: DocumentNativeKind.sizedImage.rawValue, validate: { bytes in
                guard let preview = DocumentWire.decode(DocumentImagePreview.self, data: bytes) else { return false }
                return preview.isValid && preview.size == imageSize
            }, completion: { bytes in
                let preview = DocumentWire.decode(DocumentImagePreview.self, data: bytes)
                completion(preview.flatMap { value in value.makeImage().map { NSImage(cgImage: $0, size: value.size) } })
            })
        }
    }

    public convenience init(faviconSize: CGSize, scale: CGFloat, allowSVG: Bool, client: DocumentClient = .shared) {
        self.init { data, completion in
            let input = DocumentFaviconInput(data: data, size: faviconSize, scale: scale, allowSVG: allowSVG)
            return client.parseNative(data: input.isValid ? DocumentWire.encode(input) ?? Data() : Data(), kind: DocumentNativeKind.favicon.rawValue, validate: { bytes in
                DocumentWire.decode(DocumentImagePreview.self, data: bytes)?.isValid == true
            }, completion: { bytes in
                let preview = DocumentWire.decode(DocumentImagePreview.self, data: bytes)
                completion(preview.flatMap { value in value.makeImage().map { NSImage(cgImage: $0, size: value.size) } })
            })
        }
    }

    init(preserveBitmapRepresentations: Bool = false, render: @escaping (Data, @escaping (NSImage?) -> Void) -> DocumentCancellation) {
        self.preserveBitmapRepresentations = preserveBitmapRepresentations
        self.render = render
    }

    deinit {
        lifetime.cancel()
        active?.request?.cancel()
    }

    public static func canRead(_ pasteboard: NSPasteboard) -> Bool {
        pasteboard.availableType(from: imageTypes + [.fileURL, NSPasteboard.PasteboardType("NSFilenamesPboardType")]) != nil
    }

    public static func source(_ pasteboard: NSPasteboard) -> Source? {
        if let type = pasteboard.availableType(from: imageTypes), let data = pasteboard.data(forType: type) { return .data(data) }
        if let path = pasteboard.string(forType: .fileURL), let url = URL(string: path), url.isFileURL { return .file(url) }
        if let paths = pasteboard.propertyList(forType: NSPasteboard.PasteboardType("NSFilenamesPboardType")) as? [String], let path = paths.first { return .file(URL(fileURLWithPath: path)) }
        return nil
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
        let representations = preserveBitmapRepresentations ? NSBitmapImageRep.imageReps(with: data) : NSBitmapImageRep(data: data).map { [$0] } ?? []
        if let representation = representations.first {
            if preserveBitmapRepresentations {
                guard representations.count <= 128 else { finish(work, image: nil); return }
                var total = 0
                for item in representations {
                    guard let bitmap = item as? NSBitmapImageRep, bitmap.pixelsWide > 0, bitmap.pixelsHigh > 0, bitmap.bytesPerRow > 0,
                          bitmap.pixelsHigh <= DocumentLimits.maximumPendingBytes / bitmap.bytesPerRow else { finish(work, image: nil); return }
                    let cost = bitmap.bytesPerRow * bitmap.pixelsHigh
                    guard cost <= DocumentLimits.maximumPendingBytes - total else { finish(work, image: nil); return }
                    total += cost
                }
            }
            let image = NSImage(size: representation.size)
            image.addRepresentations(representations)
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
