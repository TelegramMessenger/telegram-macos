import AppKit

public struct DocumentImagePreview: Codable {
    public let data: Data
    public let width: Int
    public let height: Int
    public let size: CGSize

    public init(data: Data, width: Int, height: Int, size: CGSize) {
        self.data = data
        self.width = width
        self.height = height
        self.size = size
    }

    public init?(image: CGImage, size: CGSize) {
        guard DocumentLimits.validPixels(width: image.width, height: image.height, bytesPerRow: image.width * 4), image.width * image.height * 4 <= DocumentTextAttachment.maximumBytes,
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue), let pixels = context.data else { return nil }
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        self.init(data: Data(bytes: pixels, count: image.width * image.height * 4), width: image.width, height: image.height, size: size)
        guard isValid else { return nil }
    }

    public var isValid: Bool {
        width > 0 && width <= 8192 && height > 0 && height <= 8192 && data.count <= DocumentTextAttachment.maximumBytes && data.count == width * height * 4 && size.width.isFinite && size.height.isFinite && size.width > 0 && size.height > 0 && size.width <= 8192 && size.height <= 8192
    }

    public func makeImage(maximumDimension: Int? = nil) -> CGImage? {
        guard isValid, let provider = CGDataProvider(data: data as CFData) else { return nil }
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: info), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        guard let maximumDimension else { return image }
        guard maximumDimension > 0 else { return nil }
        guard max(width, height) > maximumDimension else { return image }
        let scale = Double(maximumDimension) / Double(max(width, height))
        let targetWidth = max(1, Int((Double(width) * scale).rounded()))
        let targetHeight = max(1, Int((Double(height) * scale).rounded()))
        guard let context = CGContext(data: nil, width: targetWidth, height: targetHeight, bitsPerComponent: 8, bytesPerRow: targetWidth * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info) else { return nil }
        context.interpolationQuality = .high
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))
        return context.makeImage()
    }

    public static func attachment(_ attachment: NSTextAttachment) -> DocumentImagePreview? {
        (attachment as? DocumentOpaqueAttachment)?.preview
    }

    public static func store(attachment: NSTextAttachment, at url: URL) {
        guard let preview = Self.attachment(attachment), preview.isValid else { return }
        DocumentPreviewFiles.shared.store(preview, at: url)
    }

    public static func stored(at url: URL) -> DocumentImagePreview? {
        DocumentPreviewFiles.shared.get(url)
    }

    public static func requiresPreparation(at url: URL) -> Bool {
        !DocumentImageImport.bitmapFileExtensions.contains(url.pathExtension.lowercased()) && stored(at: url) == nil
    }

    @discardableResult
    public static func prepare(at url: URL, client: DocumentClient = .shared, completion: @escaping (DocumentImagePreview?) -> Void) -> DocumentCancellation {
        prepare(at: url, render: { data, completion in
            client.renderPDFNatural(data: data, includeText: false) { page in
                completion(page.map { NSImage(cgImage: $0.image, size: $0.imageSize) })
            }
        }, completion: completion)
    }

    static func prepare(at url: URL, render: @escaping (Data, @escaping (NSImage?) -> Void) -> DocumentCancellation, completion: @escaping (DocumentImagePreview?) -> Void) -> DocumentCancellation {
        let cancellation = DocumentCancellation()
        DispatchQueue.global(qos: .userInitiated).async {
            guard !cancellation.isCancelled else { return }
            if let preview = stored(at: url) { completion(preview); return }
            guard let identity = DocumentPreviewFiles.Identity(url), identity.size <= DocumentLimits.maximumInputBytes,
                  let data = try? Data(contentsOf: url), !data.isEmpty, data.count <= DocumentLimits.maximumInputBytes,
                  DocumentPreviewFiles.Identity(url) == identity else { completion(nil); return }
            guard NSBitmapImageRep(data: data) == nil else { completion(nil); return }
            guard !cancellation.isCancelled else { return }
            let request = render(data) { source in
                guard !cancellation.isCancelled else { return }
                guard let source, let image = source.cgImage(forProposedRect: nil, context: nil, hints: nil),
                      DocumentLimits.validPixels(width: image.width, height: image.height, bytesPerRow: image.width * 4),
                      image.width * image.height * 4 <= DocumentTextAttachment.maximumBytes,
                      let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
                      let pixels = context.data else { completion(nil); return }
                context.setBlendMode(.copy)
                context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
                let preview = DocumentImagePreview(data: Data(bytes: pixels, count: image.width * image.height * 4), width: image.width, height: image.height, size: source.size)
                guard !cancellation.isCancelled else { return }
                guard preview.isValid, DocumentPreviewFiles.Identity(url) == identity else { completion(nil); return }
                DocumentPreviewFiles.shared.store(preview, at: url, identity: identity)
                completion(preview)
            }
            cancellation.install { request.cancel() }
        }
        return cancellation
    }

    public static func image(at url: URL) -> NSImage? {
        if let preview = stored(at: url), let image = preview.makeImage() {
            return NSImage(cgImage: image, size: preview.size)
        }
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= DocumentLimits.maximumInputBytes, let data = try? Data(contentsOf: url), data.count <= DocumentLimits.maximumInputBytes, let representation = NSBitmapImageRep(data: data) else { return nil }
        var imageSize = representation.size
        if imageSize == CGSize(width: representation.pixelsWide, height: representation.pixelsHigh) {
            let name = url.deletingPathExtension().lastPathComponent
            let scale: CGFloat = name.hasSuffix("@2x") ? 2 : name.hasSuffix("@3x") ? 3 : 1
            imageSize = CGSize(width: imageSize.width / scale, height: imageSize.height / scale)
        }
        let image = NSImage(size: imageSize)
        image.addRepresentation(representation)
        return image
    }
}

final class DocumentPreviewFiles {
    static let shared = DocumentPreviewFiles()
    fileprivate struct Identity: Equatable {
        let inode: UInt64
        let size: UInt64
        let modified: Date
        let created: Date

        init?(_ url: URL) {
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path), let inode = attributes[.systemFileNumber] as? NSNumber, let size = attributes[.size] as? NSNumber, let modified = attributes[.modificationDate] as? Date, let created = attributes[.creationDate] as? Date else { return nil }
            self.inode = inode.uint64Value
            self.size = size.uint64Value
            self.modified = modified
            self.created = created
        }
    }
    private struct Entry {
        let preview: DocumentImagePreview
        let identity: Identity
        let expiry: TimeInterval
    }
    private let lock = NSLock()
    private var entries: [URL: Entry] = [:]
    private let maximumBytes: Int
    private let maximumCount: Int
    private let lifetime: TimeInterval
    private let now: () -> TimeInterval
    private let cleanup: DispatchSourceTimer

    init(maximumBytes: Int = 64 * 1024 * 1024, maximumCount: Int = 128, lifetime: TimeInterval = 900, now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.maximumBytes = maximumBytes
        self.maximumCount = maximumCount
        self.lifetime = lifetime
        self.now = now
        self.cleanup = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        cleanup.schedule(deadline: .now() + 60, repeating: 60, leeway: .seconds(10))
        cleanup.setEventHandler { [weak self] in self?.removeExpired() }
        cleanup.resume()
    }

    deinit { cleanup.cancel() }

    private func removeExpired() {
        lock.lock()
        defer { lock.unlock() }
        let time = now()
        entries = entries.filter { $0.value.expiry > time }
    }

    func store(_ preview: DocumentImagePreview, at url: URL) {
        guard let identity = Identity(url) else { return }
        store(preview, at: url, identity: identity)
    }

    fileprivate func store(_ preview: DocumentImagePreview, at url: URL, identity: Identity) {
        guard preview.isValid, preview.data.count <= maximumBytes else { return }
        lock.lock()
        defer { lock.unlock() }
        let time = now()
        entries = entries.filter { $0.value.expiry > time && $0.key != url }
        var bytes = entries.values.reduce(0) { $0 + $1.preview.data.count }
        while entries.count >= maximumCount || bytes > maximumBytes - preview.data.count {
            guard let oldest = entries.min(by: { $0.value.expiry < $1.value.expiry }) else { return }
            bytes -= oldest.value.preview.data.count
            entries.removeValue(forKey: oldest.key)
        }
        entries[url] = Entry(preview: preview, identity: identity, expiry: time + lifetime)
    }

    func get(_ url: URL) -> DocumentImagePreview? {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = entries[url] else { return nil }
        guard entry.expiry > now(), Identity(url) == entry.identity else {
            entries.removeValue(forKey: url)
            return nil
        }
        return entry.preview
    }
}
