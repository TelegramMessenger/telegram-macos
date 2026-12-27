import DocumentRecords
import Foundation
#if canImport(CoreGraphics)
import MacPixels
#endif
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
    public static func prepare(at url: URL, formatHint: String? = nil, size: CGSize = CGSize(width: 900, height: 1200), client: DocumentClient = .fast, raster: @escaping (Text, CGSize) -> PlatformImage?, completion: @escaping (PlatformImage?) -> Void) -> DocumentCancellation {
        guard DocumentFilePreviewPolicy.isValidImageBounds(width: Double(size.width), height: Double(size.height)) else { return client.deliver(nil, to: completion) }
        return importContent(at: url, formatHint: formatHint, imageBounds: size, client: client,
                             image: { $0.raster }, text: { raster($0, size) }, completion: completion)
    }

    @discardableResult
    public static func prepareDocument(at url: URL, formatHint: String? = nil, client: DocumentClient = .fast, allowPlainText: Bool = false, pdf: @escaping (Text) -> Data?, completion: @escaping ((data: Data, ext: String)?) -> Void) -> DocumentCancellation {
        importContent(at: url, formatHint: formatHint, client: client,
                      image: { $0.raster.png.map { ($0, "png") } }, text: { $0.document(pdf: pdf($0), allowPlainText: allowPlainText) }, completion: completion)
    }

    public enum Text {
        case rich(DocumentAttributedText)
        case markdown(DocumentInlineMarkdown)

        func document(pdf: Data?, allowPlainText: Bool) -> (data: Data, ext: String)? {
            if let pdf { return (pdf, "pdf") }
            guard allowPlainText else { return nil }
            let string: String
            switch self {
            case let .rich(value) where value.isSanitized: string = value.text
            case let .markdown(value) where value.isValid:
                guard !value.entities.contains(where: { $0.type == .Spoiler || $0.type == .BlockQuote(isCollapsed: true) }) else { return nil }
                string = value.text
            default: return nil
            }
            guard string.utf8.count <= DocumentTextPolicy.maximumInputBytes, PortablePDF.needsShaping(string) else { return nil }
            return (Data(string.utf8), "txt")
        }
    }

    private static func importContent<Output>(at url: URL, formatHint: String?, imageBounds: CGSize = CGSize(width: maximumImageSide, height: maximumImageSide), client: DocumentClient,
                                              image: @escaping (DocumentPDFPage) -> Output?, text: @escaping (Text) -> Output?,
                                              completion: @escaping (Output?) -> Void) -> DocumentCancellation {
        let cancellation = DocumentCancellation()
        DispatchQueue.global(qos: .userInitiated).async {
            guard !cancellation.isCancelled else { return }
            guard let input = read(url, formatHint: formatHint) else { completion(nil); return }
            func finish(_ convert: @autoclosure () -> Output?) {
                guard !cancellation.isCancelled else { return }
                let result = convert()
                if !cancellation.isCancelled { completion(result) }
            }
            let request: DocumentCancellation
            switch input.format {
            case "svg":
                request = client.renderBoundedImage(data: input.data, bounds: imageBounds, scale: imageScale) { finish($0.flatMap(image)) }
            case "rtf", "rtfd":
                request = client.importSanitizedText(data: input.data, format: input.format == "rtf" ? .rtf : .rtfd) { finish($0.flatMap { text(.rich($0)) }) }
            default:
                request = client.importInlineMarkdown(data: input.data) { finish($0.flatMap { text(.markdown($0)) }) }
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
        guard input.isValid, DocumentFilePreviewPolicy.isValidImageBounds(width: Double(bounds.width), height: Double(bounds.height)), let bytes = DocumentWire.encode(input) else {
            return deliver(nil, to: completion)
        }
        return parseNative(data: bytes, kind: .boundedImage, decode: { reply in
            guard let page = DocumentNaturalWire.decode(reply), page.pageCount >= 1,
                  CGFloat(page.raster.width) <= bounds.width, CGFloat(page.raster.height) <= bounds.height else { return nil }
            return page
        }, completion: completion)
    }
}
