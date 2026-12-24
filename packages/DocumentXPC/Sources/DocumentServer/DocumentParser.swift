import Foundation
import Svg
import DocumentXPC
import DocumentImportCore
import DocumentNative
import BoundedMemory
import MacPixels
import PlatformDocumentMac
import PlatformRasterMac
import PlatformServices

extension MacDocumentPicture: @retroactive DocumentPicture {}

extension MacRichText: @retroactive DocumentRichText {
    init?(data: Data, formats: [DocumentTextFormat]) {
        self.init(data: data, formats: formats.compactMap { [.rtf: .rtf, .rtfd: .rtfd, .html: .html][$0] }, catching: document_catch_exception)
    }

    public func visitRuns(_ visit: (DocumentTextRun, File?) -> Bool) {
        visitRuns { run in
            visit(DocumentTextRun(location: run.range.location, length: run.range.length, fontName: run.font?.name, fontSize: run.font?.size, bold: run.font?.isBold == true, italic: run.font?.isItalic == true, monospaced: run.font?.isMonospaced == true, underline: run.underline, strikethrough: run.strikethrough, foreground: run.foreground, background: run.background, link: run.link, alignment: run.alignment), run.attachment)
        }
    }
}

@available(macOS 10.15, *)
extension MacDocumentReader: @retroactive DocumentReader {
    public func read(_ kinds: [DocumentRecognition.Kind], in session: Session) throws {
        try read(kinds.map { $0 == .text ? Kind.text : .qr }, in: session)
    }
}

enum DocumentParser {
    static let recognizer = DocumentRecognizer(carrying: BoardCrashMarker.carrying)

    private static let pictures = DocumentPictureRenderer(open: MacDocumentPicture.init(data:))

    static let previews = {
        var previews = DocumentPreviewDispatcher(layout: DocumentLimits.surfaceLayout)
        previews.receivedPDF = { data, rejected in
            guard let page = renderReceivedPDFSurface(data: data, rejected: rejected) else { return nil }
            return (page.metadata, page.surface, DocumentReceivedPDFWire.colorSpaceCount)
        }
        previews.naturalPDF = renderNaturalReply
        previews.favicon = { renderFavicon($0, imageSize: $1) }
        previews.preparedSVG = (validate: { data in
            validatePreparedSvg(data) { $0 <= 4096 && $1 <= 4096 }
        }, render: { input in
            guard let raster = createPreparedSvgImage(input.data, input.size, .clear, input.scale) else { return nil }
            return DocumentImagePreview(image: PlatformImage(raster), size: CGSize(width: raster.width, height: raster.height))
        })
        previews.wallpaper = wallpaperSVG
        previews.boundedImage = renderBoundedReply
        if #available(macOS 14.0, *) {
            previews.liftSubject = { surface, data, point, register in
                guard let space = DocumentSubjectWire.decode(data).flatMap(MacColorSpaces.native) else { return nil }
                return DocumentSubjectLifting.reply(surface: surface, colorSpace: space, point: point, register: register)
            }
        }
        return previews
    }()

    static func renderReceivedPDFSurface(data: Data, rejected: () -> Void = {}) -> (metadata: Data, surface: IOSurface)? {
        guard let (metadata, image) = pictures.receivedPDF(data) else { rejected(); return nil }
        return receivedPDFSurface(metadata: metadata, image: image, rejected: rejected)
    }

    static func receivedPDFSurface(metadata: DocumentPDFMetadata, image: CGImage, rejected: () -> Void = {}) -> (metadata: Data, surface: IOSurface)? {
        var needsConversion = false
        if let result = DocumentReceivedPDFWire.encodeSurface(metadata: metadata, image: image, rejected: { needsConversion = true }) { return result }
        guard needsConversion else { return nil }
        guard metadata.isValid, metadata.renderedSize == CGSize(width: image.width, height: image.height),
              DocumentLimits.validPixels(width: image.width, height: image.height, bytesPerRow: image.width * 4),
              let converted = MacRaster.image(width: image.width, height: image.height, space: CGColorSpace(name: CGColorSpace.sRGB)!, .bgra, bytesPerRow: image.width * 4, draw: { context in
                  context.setBlendMode(.copy)
                  context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
              }) else { rejected(); return nil }
        return DocumentReceivedPDFWire.encodeSurface(metadata: metadata, image: converted, rejected: rejected)
    }

    static func renderNaturalReply(data: Data, page: Int, includeText: Bool) -> Data? {
        renderPDFNaturalImage(data: data, page: page, includeText: includeText).flatMap(DocumentNaturalWire.encode)
    }

    static func renderBoundedReply(_ input: DocumentFaviconInput) -> Data? {
        pictures.bounded(input).flatMap(DocumentNaturalWire.encode)
    }

    static func renderPDFNaturalImage(data: Data, page: Int, includeText: Bool = true) -> (DocumentPDFMetadata, CGImage)? {
        pictures.page(page, of: data, includeText: includeText)
    }

    static func renderFavicon(_ input: DocumentFaviconInput, imageSize: CGSize? = nil, bitmapOnly: Bool = false) -> DocumentImagePreview? {
        pictures.icon(input, fitting: imageSize, bitmapOnly: bitmapOnly, vector: renderFaviconSVG).flatMap { DocumentImagePreview(image: PlatformImage($0.image), size: $0.size) }
    }

    static func renderFaviconSVG(_ input: DocumentFaviconInput) -> MacDocumentPicture? {
        guard input.isValid, input.allowSVG, DocumentSVGPreflight.isAcceptable(input.data), let prepared = prepareSvgImage(input.data), prepared.count >= 8 else { return nil }
        let width = prepared.prefix(4).reversed().reduce(0) { ($0 << 8) | Int($1) }
        let height = prepared.dropFirst(4).prefix(4).reversed().reduce(0) { ($0 << 8) | Int($1) }
        guard width > 0, width <= 8192, height > 0, height <= 8192 else { return nil }
        return createPreparedSvgImage(prepared, input.size, .clear, input.scale).map { MacDocumentPicture(image: $0, size: input.size) }
    }

    static func importText(data: Data, format: DocumentTextFormat) -> DocumentAttributedText? {
        DocumentRichTextImport.text(data, format: format, read: MacRichText.init, attach: { bytes, filename in
            pictures.attachment(bytes, filename: filename, isImageExtension: { document_extension_is_image($0 as CFString) }, isBitmap: MacDocumentPicture.isBitmap, pixels: { PlatformImage($0).deviceRGBA(limit: DocumentTextAttachment.maximumBytes) })
        })
    }

    @available(macOS 10.15, *)
    static func recognize(surface: IOSurface, mode: DocumentRecognitionMode, progress: ((Double) -> Void)?, register: (([() -> Void]) -> Void)?, runtime: DocumentRecognitionRuntime? = nil) throws -> [DocumentRecognition]? {
        try recognizer.recognize(preferred: { DocumentSurfaceImage.make(surface).map(MacDocumentReader.Picture.image) },
                                 fallback: { DocumentSurfaceImage.makePixelBuffer(surface).map(MacDocumentReader.Picture.buffer) },
                                 mode: mode, progress: progress, register: register, readers: { runtime ?? DocumentRecognitionRuntime() })
    }

    @available(macOS 10.15, *)
    static func recognize(image: CGImage, mode: DocumentRecognitionMode, runtime: DocumentRecognitionRuntime? = nil) -> [DocumentRecognition]? {
        try? recognizer.recognize(MacDocumentReader.Picture.image(image), mode: mode, readers: runtime ?? DocumentRecognitionRuntime())
    }
}

@available(macOS 10.15, *)
typealias DocumentRecognitionRuntime = DocumentRecognitionCache<MacDocumentReader>

@available(macOS 10.15, *)
extension DocumentRecognitionRuntime {
    convenience init() { self.init(make: MacDocumentReader.init) { $0.report($1) } }
}
