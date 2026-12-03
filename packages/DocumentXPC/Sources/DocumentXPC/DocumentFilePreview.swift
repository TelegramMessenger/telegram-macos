import AppKit
import Darwin
import CoreText

public enum DocumentFilePreview {
    public static let maximumImageSide: CGFloat = 2048
    static let imageScale: CGFloat = 2

    public static func format(extension value: String, mimeType: String? = nil) -> String? {
        let ext = value.lowercased()
        if requiresIsolation(extension: ext) { return ext }
        switch mimeType?.lowercased().split(separator: ";", maxSplits: 1).first?.trimmingCharacters(in: .whitespacesAndNewlines) {
        case "image/svg+xml": return "svg"
        case "application/rtf", "text/rtf", "application/x-rtf": return "rtf"
        case "application/rtfd", "text/rtfd", "application/x-rtfd": return "rtfd"
        case "text/markdown", "text/x-markdown": return "md"
        default: return nil
        }
    }

    public static func requiresIsolation(extension value: String) -> Bool {
        ["svg", "rtf", "rtfd", "md", "markdown"].contains(value.lowercased())
    }

    static func read(_ url: URL, formatHint: String? = nil) -> (data: Data, format: String)? {
        let ext = (formatHint ?? url.pathExtension).lowercased()
        guard url.isFileURL, requiresIsolation(extension: ext) else { return nil }
        let descriptor = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        var info = stat()
        guard fstat(descriptor, &info) == 0 else { return nil }
        let file: Int32
        let format: String
        if info.st_mode & S_IFMT == S_IFDIR, ext == "rtfd" {
            file = openat(descriptor, "TXT.rtf", O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
            format = "rtf"
        } else {
            file = dup(descriptor)
            format = ext
        }
        guard file >= 0 else { return nil }
        defer { close(file) }
        guard fstat(file, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_size > 0, info.st_size <= DocumentTextPolicy.maximumInputBytes else { return nil }
        let handle = FileHandle(fileDescriptor: file, closeOnDealloc: false)
        let data = handle.readData(ofLength: DocumentTextPolicy.maximumInputBytes + 1)
        guard !data.isEmpty, data.count <= DocumentTextPolicy.maximumInputBytes else { return nil }
        return (data, format)
    }

    @discardableResult
    public static func prepare(at url: URL, formatHint: String? = nil, size: CGSize = CGSize(width: 900, height: 1200), client: DocumentClient = .fast, completion: @escaping (CGImage?) -> Void) -> DocumentCancellation {
        guard size.width.isFinite, size.height.isFinite, size.width >= 1, size.height >= 1, size.width <= maximumImageSide, size.height <= maximumImageSide else {
            let cancellation = DocumentCancellation()
            DispatchQueue.global(qos: .userInitiated).async { if !cancellation.isCancelled { completion(nil) } }
            return cancellation
        }
        return importContent(at: url, formatHint: formatHint, imageBounds: size, client: client) { content in
            switch content {
            case let .image(image): completion(image)
            case let .text(text): completion(raster(text, size: size))
            case nil: completion(nil)
            }
        }
    }

    @discardableResult
    public static func prepareDocument(at url: URL, formatHint: String? = nil, client: DocumentClient = .fast, completion: @escaping ((data: Data, ext: String)?) -> Void) -> DocumentCancellation {
        importContent(at: url, formatHint: formatHint, imageBounds: CGSize(width: maximumImageSide, height: maximumImageSide), client: client) { content in
            switch content {
            case let .image(image):
                completion(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]).map { ($0, "png") })
            case let .text(text):
                completion(pdf(text).map { ($0, "pdf") })
            case nil: completion(nil)
            }
        }
    }

    private enum Content {
        case image(CGImage)
        case text(NSAttributedString)
    }

    private static func importContent(at url: URL, formatHint: String?, imageBounds: CGSize, client: DocumentClient, completion: @escaping (Content?) -> Void) -> DocumentCancellation {
        let cancellation = DocumentCancellation()
        DispatchQueue.global(qos: .userInitiated).async {
            guard !cancellation.isCancelled else { return }
            guard let input = read(url, formatHint: formatHint) else { completion(nil); return }
            let finish: (Content?) -> Void = { content in
                if !cancellation.isCancelled { completion(content) }
            }
            let request: DocumentCancellation
            switch input.format {
            case "svg":
                request = client.renderBoundedImage(data: input.data, bounds: imageBounds, scale: imageScale) { finish($0.map { .image($0.image) }) }
            case "rtf", "rtfd":
                request = client.importSanitizedText(data: input.data, format: input.format == "rtf" ? .rtf : .rtfd) { value in
                    finish(value?.makeAttributedString().map { .text($0) })
                }
            default:
                request = client.importInlineMarkdown(data: input.data) { value in
                    finish(value?.makeAttributedString().map { .text($0) })
                }
            }
            cancellation.install { request.cancel() }
        }
        return cancellation
    }

    static func pdf(_ text: NSAttributedString) -> Data? {
        guard text.length <= DocumentTextPolicy.maximumTextUnits, text.string.utf8.count <= DocumentTextPolicy.maximumInputBytes else { return nil }
        let data = NSMutableData()
        var page = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: &page, nil) else { return nil }
        let setter = CTFramesetterCreateWithAttributedString(text)
        let path = CGPath(rect: page.insetBy(dx: 36, dy: 36), transform: nil)
        var offset = 0
        var pages = 0
        repeat {
            let frame = CTFramesetterCreateFrame(setter, CFRange(location: offset, length: 0), path, nil)
            let visible = CTFrameGetVisibleStringRange(frame)
            guard text.length == 0 || visible.length > 0, pages < 1024 else { context.closePDF(); return nil }
            context.beginPDFPage(nil)
            context.textMatrix = .identity
            CTFrameDraw(frame, context)
            context.endPDFPage()
            offset += visible.length
            pages += 1
            guard data.length <= 32 * 1024 * 1024 else { context.closePDF(); return nil }
        } while offset < text.length
        context.closePDF()
        return data.length <= 32 * 1024 * 1024 ? data as Data : nil
    }

    private static func raster(_ text: NSAttributedString, size: CGSize) -> CGImage? {
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: Int(size.width) * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(NSColor.white.cgColor)
        context.fill(CGRect(origin: .zero, size: size))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        text.draw(with: CGRect(x: 16, y: 16, width: max(1, size.width - 32), height: max(1, size.height - 32)), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()
    }
}

extension DocumentClient {
    @discardableResult
    func renderBoundedImage(data: Data, bounds: CGSize, scale: CGFloat, completion: @escaping (DocumentPDFPage?) -> Void) -> DocumentCancellation {
        let input = DocumentFaviconInput(data: data, size: bounds, scale: scale, allowSVG: false)
        guard input.isValid, bounds.width >= 1, bounds.height >= 1, bounds.width <= DocumentFilePreview.maximumImageSide, bounds.height <= DocumentFilePreview.maximumImageSide, let bytes = DocumentWire.encode(input) else {
            let cancellation = DocumentCancellation()
            DispatchQueue.global(qos: .userInitiated).async { if !cancellation.isCancelled { completion(nil) } }
            return cancellation
        }
        let valid: (DocumentPDFPage) -> Bool = { page in
            page.pageCount >= 1 && CGFloat(page.image.width) <= bounds.width && CGFloat(page.image.height) <= bounds.height
        }
        return parseNative(data: bytes, kind: DocumentNativeKind.boundedImage.rawValue, validate: { reply in
            DocumentNaturalWire.decode(reply).map(valid) == true
        }, completion: { reply in
            completion(reply.flatMap { DocumentNaturalWire.decode($0) }.flatMap { valid($0) ? $0 : nil })
        })
    }
}
