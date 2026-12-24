import DocumentRecords
import Foundation
import PlatformServices

public enum DocumentFilePreview {
    public static let maximumImageSide: CGFloat = CGFloat(DocumentFilePreviewPolicy.maximumImageSide)
    static let imageScale: CGFloat = CGFloat(DocumentFilePreviewPolicy.imageScale)

    public static func format(extension value: String, mimeType: String? = nil) -> String? {
        DocumentFilePreviewPolicy.format(extension: value, mimeType: mimeType)
    }

    public static func requiresIsolation(extension value: String) -> Bool {
        DocumentFilePreviewPolicy.requiresIsolation(extension: value)
    }

    static func read(_ url: URL, formatHint: String? = nil) -> (data: Data, format: String)? {
        let ext = (formatHint ?? url.pathExtension).lowercased()
        guard url.isFileURL, requiresIsolation(extension: ext) else { return nil }
        let member = ext == "rtfd" ? "TXT.rtf" : nil
        guard let file = Platform.current.regularFiles.readFile(url, member: member, maximumBytes: DocumentTextPolicy.maximumInputBytes) else { return nil }
        return (Data(file.bytes), file.isMember ? "rtf" : ext)
    }

    @discardableResult
    public static func prepare(at url: URL, formatHint: String? = nil, size: CGSize = CGSize(width: 900, height: 1200), client: DocumentClient = .fast, raster: @escaping (Text, CGSize) -> DocumentPixelImage?, completion: @escaping (DocumentPixelImage?) -> Void) -> DocumentCancellation {
        guard DocumentFilePreviewPolicy.isValidImageBounds(width: Double(size.width), height: Double(size.height)) else {
            let cancellation = DocumentCancellation()
            DispatchQueue.global(qos: .userInitiated).async { if !cancellation.isCancelled { completion(nil) } }
            return cancellation
        }
        return importContent(at: url, formatHint: formatHint, imageBounds: size, client: client) { content in
            switch content {
            case let .image(image): completion(image)
            case let .text(text): completion(raster(text, size))
            case nil: completion(nil)
            }
        }
    }

    @discardableResult
    public static func prepareDocument(at url: URL, formatHint: String? = nil, client: DocumentClient = .fast, pdf: @escaping (Text) -> Data?, completion: @escaping ((data: Data, ext: String)?) -> Void) -> DocumentCancellation {
        importContent(at: url, formatHint: formatHint, imageBounds: CGSize(width: maximumImageSide, height: maximumImageSide), client: client) { content in
            switch content {
            case let .image(image):
                completion(pngData(image).map { ($0, "png") })
            case let .text(text):
                completion(pdf(text).map { ($0, "pdf") })
            case nil: completion(nil)
            }
        }
    }

    public enum Text {
        case rich(DocumentAttributedText)
        case markdown(DocumentInlineMarkdown)
    }

    private enum Content {
        case image(DocumentPixelImage)
        case text(Text)
    }

    private static func pngData(_ image: DocumentPixelImage) -> Data? {
        Platform.current.pngData(image)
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
                    finish(value.map { .text(.rich($0)) })
                }
            default:
                request = client.importInlineMarkdown(data: input.data) { value in
                    finish(value.map { .text(.markdown($0)) })
                }
            }
            cancellation.install { request.cancel() }
        }
        return cancellation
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
        return parseNative(data: bytes, kind: .boundedImage, decode: { reply in
            DocumentNaturalWire.decode(reply).flatMap { valid($0) ? $0 : nil }
        }, completion: completion)
    }
}
