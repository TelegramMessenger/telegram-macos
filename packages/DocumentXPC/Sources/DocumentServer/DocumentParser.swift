import AppKit
import Svg
import CoreServices
import PDFKit
import Vision
import IOSurface
import DocumentMessages
import DocumentPreviewCore
import DocumentXPC
import DocumentNative
import BoundedMemory

enum DocumentParser {
    private static let recognitionQueue = DispatchQueue(label: "org.telegram.Document.qr", qos: .userInitiated, autoreleaseFrequency: .workItem)

    static func renderReceivedPDFSurface(data: Data, reusing: IOSurface? = nil, rejected: () -> Void = {}) -> (metadata: Data, surface: IOSurface)? {
        guard let (metadata, image) = renderReceivedPDFPreviewImage(data: data) else { rejected(); return nil }
        var nativeRejected = false
        if let result = DocumentReceivedPDFWire.encodeSurface(metadata: metadata, image: image, reusing: reusing, rejected: { nativeRejected = true }) { return result }
        guard nativeRejected else { return nil }
        guard let parts = receivedPDFPreviewParts(metadata: metadata, image: image) else { rejected(); return nil }
        return DocumentReceivedPDFWire.encodeSurface(metadata: parts.metadata, pixels: parts.pixels, reusing: reusing)
    }

    static func renderReceivedPDFPreviewParts(data: Data) -> (metadata: Data, pixels: NSData)? {
        guard let (metadata, image) = renderReceivedPDFPreviewImage(data: data) else { return nil }
        return receivedPDFPreviewParts(metadata: metadata, image: image)
    }

    static func receivedPDFPreviewParts(metadata: DocumentPDFMetadata, image: CGImage) -> (metadata: Data, pixels: NSData)? {
        guard let parts = receivedPDFPreviewPixels(metadata: metadata, image: image), let pixels = document_xpc_data_from_immutable(parts.pixels) else { return nil }
        return (parts.metadata, pixels as NSData)
    }

    static func renderReceivedPDFMappedPreviewParts(data: Data, rejected: () -> Void = {}) -> (metadata: Data, pixels: NSData)? {
        guard let (metadata, image) = renderReceivedPDFPreviewImage(data: data), let parts = receivedPDFPreviewPixels(metadata: metadata, image: image) else { rejected(); return nil }
        guard let pixels = DocumentMappedData(snapshot: parts.pixels), let metadata = DocumentReceivedPDFWire.mappedMetadata(parts.metadata, pixels: pixels) else { return nil }
        return (metadata, pixels.data)
    }

    static func renderReceivedPDFBufferedPreviewParts(data: Data, buffer: IOSurface?, rejected: () -> Void = {}) -> (metadata: Data, pixels: NSData?)? {
        guard let (metadata, image) = renderReceivedPDFPreviewImage(data: data), let parts = receivedPDFPreviewPixels(metadata: metadata, image: image) else { rejected(); return nil }
        if let buffer, DocumentReceivedPDFWire.validBuffer(buffer), let metadata = DocumentReceivedPDFWire.bufferMetadata(parts.metadata, pixelCount: parts.pixels.length, capacity: buffer.allocationSize),
           BMSurfaceWrite(buffer as IOSurfaceRef, 0, parts.pixels as CFData, 0, parts.pixels.length) {
            return (metadata, nil)
        }
        guard let pixels = DocumentMappedData(snapshot: parts.pixels), let metadata = DocumentReceivedPDFWire.mappedMetadata(parts.metadata, pixels: pixels) else { return nil }
        return (metadata, pixels.data)
    }

    private static func receivedPDFPreviewPixels(metadata: DocumentPDFMetadata, image: CGImage) -> (metadata: Data, pixels: NSData)? {
        if let parts = DocumentReceivedPDFWire.encodeParts(metadata: metadata, image: image) {
            return parts
        }
        guard metadata.isValid, metadata.renderedSize == CGSize(width: image.width, height: image.height),
              DocumentLimits.validPixels(width: image.width, height: image.height, bytesPerRow: image.width * 4),
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        copyNaturalRaster(image, to: context)
        guard let converted = context.makeImage() else { return nil }
        return DocumentReceivedPDFWire.encodeParts(metadata: metadata, image: converted)
    }

    static func renderReceivedPDFPreviewReply(data: Data) -> Data? {
        guard let (metadata, image) = renderReceivedPDFPreviewImage(data: data) else { return nil }
        if let reply = DocumentReceivedPDFWire.encode(metadata: metadata, image: image) { return reply }
        return DocumentNaturalWire.encode(metadata: metadata, image: image)
    }

    static func renderReceivedPDFPreviewImage(data: Data) -> (DocumentPDFMetadata, CGImage)? {
        guard !data.isEmpty, data.count <= DocumentLimits.maximumInputBytes, DocumentReceivedMedia.requiresPDFService(data, isLocal: false) else { return nil }
        return DocumentPagePreview.receivedPage(DocumentPicture.self, data: data)
    }

    static func renderFavicon(_ input: DocumentFaviconInput) -> DocumentImagePreview? {
        DocumentVectorRequest(kind: .favicon, input: input).flatMap { DocumentVectorPreview.render($0, with: DocumentImageRenderer()) }
    }

    static func copyNaturalRaster(_ image: CGImage, to context: CGContext) {
        guard image.colorSpace == context.colorSpace, image.bitmapInfo.rawValue == context.bitmapInfo.rawValue,
              image.bitsPerComponent == 8, image.bitsPerPixel == 32, image.bytesPerRow >= image.width * 4,
              let bytes = image.dataProvider?.data, CFDataGetLength(bytes) >= image.bytesPerRow * image.height,
              document_bitmap_copy_rows(context, bytes, image.bytesPerRow, image.width * 4, image.height) else {
            context.setBlendMode(.copy)
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return
        }
    }

    static func renderPDF(data: Data, page: Int, width: Int, height: Int, surface: IOSurface?, includeText: Bool = true) -> DocumentPDFMetadata? {
        guard let surface, surface.width == width, surface.height == height else { return nil }
        return renderPDF(data: data, page: page, width: width, height: height, context: DocumentLimits.context(surface), includeText: includeText)
    }

    static func renderPDF(data: Data, page: Int, width: Int, height: Int, context: CGContext?, includeText: Bool = true) -> DocumentPDFMetadata? {
        guard !data.isEmpty, data.count <= DocumentLimits.maximumInputBytes, page >= 0, width > 0, height > 0, width <= 8192, height <= 8192, let document = PDFDocument(data: data), document.pageCount <= 100000, let page = document.page(at: page) else { return nil }
        let bounds = page.bounds(for: .mediaBox)
        let text = includeText ? page.string ?? "" : ""
        guard let context, context.width == width, context.height == height else { return nil }
        let thumbnail = page.thumbnail(of: CGSize(width: width, height: height), for: .mediaBox)
        guard let image = thumbnail.cgImage(forProposedRect: nil, context: nil, hints: nil), image.width <= width, image.height <= height else { return nil }
        let metadata = DocumentPDFMetadata(text: text, pageCount: document.pageCount, pageSize: bounds.size, renderedSize: CGSize(width: image.width, height: image.height))
        guard metadata.isValid else { return nil }
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        context.draw(image, in: CGRect(x: 0, y: height - image.height, width: image.width, height: image.height))
        return metadata
    }

    static func importText(data: Data, format: DocumentTextFormat) -> DocumentAttributedText? {
        guard !data.isEmpty, data.count <= DocumentLimits.maximumRichTextBytes else { return nil }
        let sanitized = format.isSanitized
        guard !sanitized || data.count <= DocumentTextPolicy.maximumInputBytes else { return nil }
        let format = format.sourceFormat
        let type: NSAttributedString.DocumentType
        switch format {
        case .rtf: type = .rtf
        case .rtfd: type = .rtfd
        case .html: type = .html
        default: return nil
        }
        var options: [NSAttributedString.DocumentReadingOptionKey: Any] = [.documentType: type]
        if format == .html { options[.characterEncoding] = String.Encoding.utf8.rawValue }
        var imported: NSAttributedString?
        let completed = document_catch_exception {
            if format == .rtf {
                imported = (try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtfd], documentAttributes: nil)) ?? (try? NSAttributedString(data: data, options: options, documentAttributes: nil))
            } else {
                imported = try? NSAttributedString(data: data, options: options, documentAttributes: nil)
            }
        }
        guard completed else { return nil }
        guard let imported, imported.length <= (sanitized ? DocumentTextPolicy.maximumTextUnits : DocumentLimits.maximumTextUnits) else { return nil }
        let string: NSAttributedString
        if sanitized {
            let clean = NSMutableAttributedString(attributedString: imported)
            var attachments: [NSRange] = []
            clean.enumerateAttribute(.attachment, in: NSRange(location: 0, length: clean.length)) { value, range, _ in
                if value != nil { attachments.append(range) }
            }
            for range in attachments.reversed() { clean.deleteCharacters(in: range) }
            clean.mutableString.replaceOccurrences(of: "\u{fffc}", with: "", range: NSRange(location: 0, length: clean.length))
            string = clean
        } else {
            string = imported
        }
        var runs: [DocumentTextRun] = []
        var attachmentsValid = true
        func color(_ value: Any?) -> [Double]? {
            guard let color = (value as? NSColor)?.usingColorSpace(.deviceRGB) else { return nil }
            return [Double(color.redComponent), Double(color.greenComponent), Double(color.blueComponent), Double(color.alphaComponent)].map { min(1, max(0, $0)) }
        }
        string.enumerateAttributes(in: NSRange(location: 0, length: string.length)) { attributes, range, stop in
            guard runs.count < (sanitized ? DocumentTextPolicy.maximumRuns : DocumentLimits.maximumRuns) else { stop.pointee = true; return }
            let font = attributes[.font] as? NSFont
            let traits = font.map { NSFontManager.shared.traits(of: $0) } ?? []
            let rawLink = (attributes[.link] as? URL)?.absoluteString ?? (attributes[.link] as? String)
            let link = sanitized ? DocumentTextPolicy.safeLink(rawLink) : rawLink
            var attachment: DocumentTextAttachment?
            if let value = attributes[.attachment] as? NSTextAttachment {
                guard let wrapper = value.fileWrapper, wrapper.isRegularFile, let bytes = wrapper.regularFileContents else { attachmentsValid = false; stop.pointee = true; return }
                let filename = wrapper.filename ?? wrapper.preferredFilename ?? "attachment"
                guard let safeAttachment = prepareAttachment(bytes, filename: (filename as NSString).lastPathComponent) else { attachmentsValid = false; stop.pointee = true; return }
                attachment = safeAttachment
            }
            runs.append(DocumentTextRun(location: range.location, length: range.length, fontName: font?.fontName, fontSize: font.map { Double($0.pointSize) }, bold: traits.contains(.boldFontMask), italic: traits.contains(.italicFontMask), underline: (attributes[.underlineStyle] as? NSNumber)?.intValue, strikethrough: (attributes[.strikethroughStyle] as? NSNumber)?.intValue, foreground: color(attributes[.foregroundColor]), background: color(attributes[.backgroundColor]), link: link, alignment: (attributes[.paragraphStyle] as? NSParagraphStyle)?.alignment.rawValue, attachment: attachment))
        }
        guard attachmentsValid, (runs.last.map { $0.location + $0.length } ?? 0) == string.length else { return nil }
        let result = DocumentAttributedText(text: string.string, runs: runs)
        return result.isValid && (!sanitized || result.isSanitized) ? result : nil
    }

    private static func prepareAttachment(_ data: Data, filename: String) -> DocumentTextAttachment? {
        guard data.count <= DocumentTextAttachment.maximumBytes else { return nil }
        let ext = (filename as NSString).pathExtension.lowercased()
        let imageExtensions: Set<String> = [
            "art", "avif", "bm", "bmp", "dwg", "dxf", "fif", "flo", "fpx", "g3",
            "gif", "heic", "heif", "icns", "ico", "ief", "iefs", "jfif", "jp2", "jpe",
            "jpeg", "jpg", "jps", "jut", "mcf", "nap", "naplps", "nif", "niff", "pbm",
            "pct", "pcx", "pgm", "pic", "pict", "pm", "png", "pnm", "ppm", "psd",
            "qif", "qti", "qtif", "ras", "rast", "rf", "rgb", "rp", "svf", "svg",
            "tif", "tiff", "turbot", "wbmp", "webp", "xbm", "xif", "xpm", "xwd",
        ]
        guard imageExtensions.contains(ext) || document_extension_is_image(ext as CFString) else {
            return DocumentTextAttachment(data: data, filename: filename)
        }
        guard NSBitmapImageRep(data: data) == nil else {
            return DocumentTextAttachment(data: data, filename: filename)
        }
        guard let source = NSImage(data: data), source.size.width.isFinite, source.size.height.isFinite, source.size.width >= 1, source.size.height >= 1, source.size.width <= 8192, source.size.height <= 8192, let image = source.cgImage(forProposedRect: nil, context: nil, hints: nil), DocumentLimits.validPixels(width: image.width, height: image.height, bytesPerRow: image.width * 4), image.width * image.height * 4 <= DocumentTextAttachment.maximumBytes - data.count, let pixels = DocumentImagePreview.pixels(of: image) else { return DocumentTextAttachment(data: data, filename: filename) }
        let preview = DocumentImagePreview(data: pixels, width: image.width, height: image.height, size: source.size)
        return DocumentTextAttachment(data: data, filename: filename, preview: preview)
    }

    private enum RecognitionFailure: Error {
        case unavailable
    }

    @available(macOS 10.15, *)
    static func recognize(_ source: DocumentPixelSource, mode: DocumentRecognitionMode, progress: ((Double) -> Void)?, register: (([VNRequest]) -> Void)?, runtime: DocumentRecognitionRuntime?) -> DocumentPreviewReply<[DocumentRecognition]> {
        guard let source = source.snapshot() else { return .rejected }
        return DocumentRecognitionPreview.recognize(preferred: {
            guard let image = source.makeImage() else { throw RecognitionFailure.unavailable }
            return try recognize(makeHandler: { VNImageRequestHandler(cgImage: image) }, mode: mode, progress: progress, register: register, runtime: runtime)
        }, fallback: {
            guard let buffer = source.makePixelBuffer() else { throw RecognitionFailure.unavailable }
            return try recognize(makeHandler: { VNImageRequestHandler(cvPixelBuffer: buffer) }, mode: mode, progress: progress, register: register, runtime: runtime)
        })
    }

    @available(macOS 10.15, *)
    static func recognize(image: CGImage, mode: DocumentRecognitionMode, progress: ((Double) -> Void)? = nil, register: (([VNRequest]) -> Void)? = nil, runtime: DocumentRecognitionRuntime? = nil) -> [DocumentRecognition]? {
        try? recognize(makeHandler: { VNImageRequestHandler(cgImage: image) }, mode: mode, progress: progress, register: register, runtime: runtime)
    }

    @available(macOS 10.15, *)
    static func recognitionRequests(progress: ((Double) -> Void)?) -> (text: VNRecognizeTextRequest, qr: VNDetectBarcodesRequest) {
        let text = VNRecognizeTextRequest()
        text.preferBackgroundProcessing = true
        text.usesLanguageCorrection = true
        text.recognitionLevel = .accurate
        if #available(macOS 13.0, *) {
            text.revision = VNRecognizeTextRequestRevision3
            text.automaticallyDetectsLanguage = true
        }
        if let progress { text.progressHandler = { _, fraction, _ in progress(fraction) } }
        let qr = VNDetectBarcodesRequest()
        qr.preferBackgroundProcessing = true
        qr.symbologies = [.qr]
        return (text, qr)
    }

    @available(macOS 10.15, *)
    static func performRecognitionRequests(mode: DocumentRecognitionMode, text: VNRecognizeTextRequest, qr: VNDetectBarcodesRequest, performQR: (([VNRequest]) throws -> Void)? = nil, perform: ([VNRequest]) throws -> Void) throws {
        if mode == .textAndQR, let performQR, !Thread.isMainThread {
            let work = DispatchWorkItem {
                DocumentCrashMarker.prepareThread()
                try? performQR([qr])
            }
            recognitionQueue.async(execute: work)
            defer { work.wait() }
            try perform([text])
            return
        }
        switch mode {
        case .textAndQR:
            do { try perform([qr, text]) }
            catch {
                try? perform([qr])
                try perform([text])
            }
        case .qr:
            try perform([qr])
        case .text:
            try perform([text])
        }
    }

    @available(macOS 10.15, *)
    static func recognize(makeHandler: @escaping () -> VNImageRequestHandler, mode: DocumentRecognitionMode, progress: ((Double) -> Void)?, register: (([VNRequest]) -> Void)?, runtime: DocumentRecognitionRuntime? = nil) throws -> [DocumentRecognition]? {
        let runtime = runtime ?? DocumentRecognitionRuntime()
        return try runtime.withRequests(progress: progress) { requests in
            try recognize(makeHandler: makeHandler, mode: mode, text: requests.text, qr: requests.qr, register: register)
        }
    }

    @available(macOS 10.15, *)
    private static func recognize(makeHandler: @escaping () -> VNImageRequestHandler, mode: DocumentRecognitionMode, text: VNRecognizeTextRequest, qr: VNDetectBarcodesRequest, register: (([VNRequest]) -> Void)?) throws -> [DocumentRecognition]? {
        let handler = makeHandler()
        register?([text, qr])
        defer { register?([]) }
        var qrSucceeded = false
        try performRecognitionRequests(mode: mode, text: text, qr: qr, performQR: { requests in
            try makeHandler().perform(requests)
            qrSucceeded = true
        }, perform: { requests in
            try handler.perform(requests)
            if requests.contains(where: { $0 === qr }) { qrSucceeded = true }
        })
        return DocumentRecognitionPreview.collect(text: mode == .qr ? [] : text.results, codes: qrSucceeded ? qr.results ?? [] : [], textRecord: { observation in
            guard let candidate = observation.topCandidates(1).first, candidate.confidence > 0.25 else { return nil }
            return record(.text, candidate.string, observation)
        }, codeRecord: { observation in
            guard let payload = observation.payloadStringValue, !payload.isEmpty else { return nil }
            return record(.qr, payload, observation)
        })
    }

    @available(macOS 10.15, *)
    private static func record(_ kind: DocumentRecognition.Kind, _ text: String, _ observation: VNRectangleObservation) -> DocumentRecognition {
        DocumentRecognition(kind: kind, text: text, topLeft: observation.topLeft, topRight: observation.topRight, bottomLeft: observation.bottomLeft, bottomRight: observation.bottomRight, boundingBox: observation.boundingBox)
    }
}

extension CoreGraphics.CGImage: DocumentPreviewCore.DocumentRaster {}

struct DocumentPicture: DocumentPageSource {
    private let data: Data
    private let source: NSImage
    private let representation: NSPDFImageRep?

    init?(data: Data) {
        guard let source = NSImage(data: data) else { return nil }
        self.data = data
        self.source = source
        representation = source.representations.first as? NSPDFImageRep
    }

    var pageCount: Int? { representation?.pageCount }
    var isBitmap: Bool { source.representations.first is NSBitmapImageRep }
    var size: CGSize { source.size }

    func select(_ page: Int) {
        guard let representation, representation.currentPage != page else { return }
        representation.currentPage = page
        source.size = representation.size
    }

    func image(scale: CGFloat?) -> CGImage? {
        guard let scale else { return source.cgImage(forProposedRect: nil, context: nil, hints: nil) }
        var rect = CGRect(origin: .zero, size: source.size)
        return source.cgImage(forProposedRect: &rect, context: nil, hints: [.ctm: AffineTransform(scale: scale)])
    }

    func content(page: Int, includeText: Bool) -> (text: String, size: CGSize)? {
        if includeText {
            guard let page = PDFDocument(data: data)?.page(at: page) else { return nil }
            return (page.string ?? "", page.bounds(for: .mediaBox).size)
        }
        guard let provider = CGDataProvider(data: data as CFData), let document = CGPDFDocument(provider), document.numberOfPages == pageCount, let page = document.page(at: page + 1) else { return nil }
        return ("", page.getBoxRect(.mediaBox).size)
    }
}

struct DocumentImageRenderer: DocumentVectorRenderer {
    func decode(_ data: Data) -> NSImage? { NSImage(data: data) }
    func prepare(_ svg: Data) -> Data? { prepareSvgImage(svg) }
    func size(of image: NSImage) -> CGSize { image.size }

    func image(_ bitmap: CGImage, size: CGSize) -> NSImage { NSImage(cgImage: bitmap, size: size) }
    func bitmap(of image: NSImage) -> CGImage? { image.cgImage(forProposedRect: nil, context: nil, hints: nil) }

    func render(prepared: Data, size: CGSize, scale: CGFloat) -> CGImage? {
        createPreparedSvgImage(prepared, size, .clear, scale)
    }

    func resize(_ image: NSImage, to size: CGSize) -> NSImage? {
        guard let representation = image.bestRepresentation(for: CGRect(origin: .zero, size: size), context: nil, hints: nil) else { return nil }
        let resized = NSImage(size: size)
        resized.addRepresentation(representation)
        return resized
    }

    func preview(_ bitmap: CGImage, size: CGSize) -> DocumentImagePreview? {
        DocumentImagePreview(image: bitmap, size: size)
    }
}

extension DocumentPreviewProviders where Pixels == DocumentPixelSource, Lifted == IOSurface {
    static func native(runtime: Any?) -> DocumentPreviewProviders {
        var recognition: Recognition?
        var subject: Subject?
        if #available(macOS 10.15, *) {
            recognition = { pixels, mode, context in
                DocumentParser.recognize(pixels, mode: mode, progress: context.progress, register: context.registerRequests, runtime: runtime as? DocumentRecognitionRuntime)
            }
        }
        if #available(macOS 14.0, *) {
            subject = { pixels, point, context in
                DocumentSubjectLifting.reply(image: pixels.makeImage(), point: point, register: context.registerRequests)
            }
        }
        return DocumentPreviewProviders(page: pages(DocumentPicture.self) { DocumentNaturalWire.encode(metadata: $0, image: $1) }, vector: vectors(DocumentImageRenderer()), recognition: recognition, subject: subject)
    }
}

extension DocumentPreviewContext {
    func registerRequests(_ requests: [VNRequest]) {
        register(requests.isEmpty ? nil : { cancelVisionRequests(requests) })
    }
}
