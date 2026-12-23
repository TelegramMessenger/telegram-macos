import AppKit
import Svg
import PDFKit
import Vision
import DocumentXPC
import DocumentImportCore
import DocumentNative
import BoundedMemory
import PlatformRasterMac

enum DocumentParser {
    private static let recognitionQueue = DispatchQueue(label: "org.telegram.Document.qr", qos: .userInitiated, autoreleaseFrequency: .workItem)

    static let previews = {
        var previews = DocumentPreviewDispatcher(layout: DocumentLimits.surfaceLayout)
        previews.receivedPDF = { data, rejected in
            guard let page = renderReceivedPDFSurface(data: data, rejected: rejected) else { return nil }
            return (page.metadata, page.surface, DocumentReceivedPDFWire.colorSpaceCount)
        }
        previews.naturalPDF = renderNaturalReply
        previews.favicon = { renderFavicon($0, imageSize: $1) }
        previews.preparedSVG = { input in
            guard let raster = createPreparedSvgImage(input.data, input.size, .clear, input.scale) else { return nil }
            return DocumentImagePreview(image: raster, size: CGSize(width: raster.width, height: raster.height))
        }
        previews.wallpaper = wallpaperSVG
        previews.boundedImage = renderBoundedReply
        if #available(macOS 14.0, *) {
            previews.liftSubject = { surface, data, point, register in
                guard let space = DocumentSubjectWire.decode(data) else { return nil }
                return DocumentSubjectLifting.reply(surface: surface, colorSpace: space, point: point, register: register)
            }
        }
        return previews
    }()

    static func renderReceivedPDFSurface(data: Data, rejected: () -> Void = {}) -> (metadata: Data, surface: IOSurface)? {
        guard let (metadata, image) = renderReceivedPDFPreviewImage(data: data) else { rejected(); return nil }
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

    static func renderReceivedPDFPreviewImage(data: Data) -> (DocumentPDFMetadata, CGImage)? {
        guard !data.isEmpty, data.count <= DocumentLimits.maximumInputBytes, DocumentReceivedMedia.requiresPDFService(data, isLocal: false),
              let source = NSImage(data: data), let representation = source.representations.first as? NSPDFImageRep else { return nil }
        let imageSize = source.size
        guard imageSize.width.isFinite, imageSize.height.isFinite, imageSize.width >= 1, imageSize.height >= 1, imageSize.width <= 8192, imageSize.height <= 8192,
              let image = source.cgImage(forProposedRect: nil, context: nil, hints: nil),
              DocumentLimits.validPixels(width: image.width, height: image.height, bytesPerRow: image.width * 4) else { return nil }
        let metadata = DocumentPDFMetadata(text: "", pageCount: representation.pageCount, pageSize: imageSize, renderedSize: CGSize(width: image.width, height: image.height), imageSize: imageSize)
        guard metadata.isValid else { return nil }
        return (metadata, image)
    }

    static func renderNaturalReply(data: Data, page: Int, includeText: Bool) -> Data? {
        renderPDFNaturalImage(data: data, page: page, includeText: includeText).flatMap(DocumentNaturalWire.encode)
    }

    static func renderBoundedReply(_ input: DocumentFaviconInput) -> Data? {
        guard input.isValid, input.size.width >= 1, input.size.height >= 1, input.size.width <= DocumentFilePreview.maximumImageSide, input.size.height <= DocumentFilePreview.maximumImageSide,
              let (metadata, image) = renderPDFNaturalImage(data: input.data, page: 0, includeText: false, bounds: input.size, scale: input.scale) else { return nil }
        return DocumentNaturalWire.encode(metadata: metadata, image: image)
    }

    static func renderFavicon(_ input: DocumentFaviconInput, imageSize: CGSize? = nil, bitmapOnly: Bool = false) -> DocumentImagePreview? {
        guard input.isValid else { return nil }
        var source: NSImage?
        if let image = NSImage(data: input.data), !bitmapOnly || image.representations.first is NSBitmapImageRep {
            source = image
        } else if input.allowSVG {
            source = renderFaviconSVG(input)
        } else {
            source = nil
        }
        if let imageSize {
            guard imageSize.width.isFinite, imageSize.height.isFinite, imageSize.width >= 1, imageSize.height >= 1, imageSize.width <= 8192, imageSize.height <= 8192,
                  let representation = source?.bestRepresentation(for: CGRect(origin: .zero, size: imageSize), context: nil, hints: nil) else { return nil }
            let resized = NSImage(size: imageSize)
            resized.addRepresentation(representation)
            source = resized
        }
        guard let source, source.size.width.isFinite, source.size.height.isFinite, source.size.width > 0, source.size.height > 0, source.size.width <= 8192, source.size.height <= 8192, let image = source.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return DocumentImagePreview(image: image, size: source.size)
    }

    static func renderFaviconSVG(_ input: DocumentFaviconInput) -> NSImage? {
        guard input.isValid, input.allowSVG, DocumentSVGPreflight.isAcceptable(input.data), let prepared = prepareSvgImage(input.data), prepared.count >= 8 else { return nil }
        let width = prepared.prefix(4).reversed().reduce(0) { ($0 << 8) | Int($1) }
        let height = prepared.dropFirst(4).prefix(4).reversed().reduce(0) { ($0 << 8) | Int($1) }
        guard width > 0, width <= 8192, height > 0, height <= 8192 else { return nil }
        return createPreparedSvgImage(prepared, input.size, .clear, input.scale).map { NSImage(cgImage: $0, size: input.size) }
    }

    static func naturalScale(imageSize: CGSize, bounds: CGSize?, scale: CGFloat, vector: Bool) -> CGFloat? {
        var result: CGFloat
        if let bounds {
            result = min(scale, bounds.width / imageSize.width, bounds.height / imageSize.height)
        } else if vector, imageSize.width * imageSize.height * 4 > CGFloat(DocumentLimits.maximumVectorPixels) {
            result = min(2, (CGFloat(DocumentLimits.maximumVectorPixels) / (imageSize.width * imageSize.height)).squareRoot())
        } else {
            return nil
        }
        let limit = bounds.map { (width: $0.width, height: $0.height, pixels: $0.width * $0.height) } ?? (width: 8192, height: 8192, pixels: CGFloat(DocumentLimits.maximumVectorPixels))
        for _ in 0 ..< 64 {
            let width = (imageSize.width * result).rounded(.up), height = (imageSize.height * result).rounded(.up)
            if width <= limit.width, height <= limit.height, width * height <= limit.pixels { return result }
            result *= 0.99
        }
        return nil
    }

    static func renderPDFNaturalImage(data: Data, page: Int, includeText: Bool = true, bounds: CGSize? = nil, scale: CGFloat = 2, rejected: (String) -> Void = { _ in }) -> (DocumentPDFMetadata, CGImage)? {
        guard !data.isEmpty, data.count <= DocumentLimits.maximumInputBytes, page >= 0 else { rejected("input bounds"); return nil }
        guard let source = NSImage(data: data) else { rejected("image import"); return nil }
        let representation = source.representations.first as? NSPDFImageRep
        let pageCount = representation?.pageCount ?? 1
        guard pageCount > 0, pageCount <= 100000, page < pageCount, representation != nil || !includeText else { rejected("page selection"); return nil }
        if let representation, representation.currentPage != page {
            representation.currentPage = page
            source.size = representation.size
        }
        let imageSize = source.size
        guard imageSize.width.isFinite, imageSize.height.isFinite, imageSize.width >= 1, imageSize.height >= 1, imageSize.width <= 8192, imageSize.height <= 8192 else { rejected("logical dimensions"); return nil }
        let vector = representation == nil && !(source.representations.first is NSBitmapImageRep)
        let rasterScale = naturalScale(imageSize: imageSize, bounds: bounds, scale: scale, vector: vector)
        guard bounds == nil || rasterScale != nil else { rejected("raster bounds"); return nil }
        let raster: CGImage?
        if let rasterScale {
            var rect = CGRect(origin: .zero, size: imageSize)
            raster = source.cgImage(forProposedRect: &rect, context: nil, hints: [.ctm: AffineTransform(scale: rasterScale)])
        } else {
            raster = source.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }
        guard let image = raster, DocumentLimits.validPixels(width: image.width, height: image.height, bytesPerRow: image.width * 4) else { rejected("raster creation"); return nil }
        if let bounds {
            guard CGFloat(image.width) <= bounds.width, CGFloat(image.height) <= bounds.height else { rejected("raster bounds"); return nil }
        } else if vector {
            guard image.width * image.height <= DocumentLimits.maximumVectorPixels else { rejected("raster bounds"); return nil }
        }
        let width = image.width, height = image.height
        let text: String
        let pageSize: CGSize
        if includeText {
            guard let document = PDFDocument(data: data), let pdfPage = document.page(at: page) else { rejected("PDF text"); return nil }
            text = pdfPage.string ?? ""
            pageSize = pdfPage.bounds(for: .mediaBox).size
        } else if representation != nil {
            guard let provider = CGDataProvider(data: data as CFData), let document = CGPDFDocument(provider), document.numberOfPages == pageCount, let pdfPage = document.page(at: page + 1) else { rejected("PDF geometry"); return nil }
            text = ""
            pageSize = pdfPage.getBoxRect(.mediaBox).size
        } else {
            text = ""
            pageSize = imageSize
        }
        let metadata = DocumentPDFMetadata(text: text, pageCount: pageCount, pageSize: pageSize, renderedSize: CGSize(width: width, height: height), imageSize: imageSize)
        guard metadata.isValid else { rejected("metadata"); return nil }
        return (metadata, image)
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
            runs.append(DocumentTextRun(location: range.location, length: range.length, fontName: font?.fontName, fontSize: font.map { Double($0.pointSize) }, bold: traits.contains(.boldFontMask), italic: traits.contains(.italicFontMask), monospaced: font?.fontDescriptor.symbolicTraits.contains(.monoSpace) == true, underline: (attributes[.underlineStyle] as? NSNumber)?.intValue, strikethrough: (attributes[.strikethroughStyle] as? NSNumber)?.intValue, foreground: color(attributes[.foregroundColor]), background: color(attributes[.backgroundColor]), link: link, alignment: (attributes[.paragraphStyle] as? NSParagraphStyle)?.alignment.rawValue, attachment: attachment))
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

    static func recognize(preferred: () throws -> [DocumentRecognition]?, fallback: () throws -> [DocumentRecognition]?) throws -> [DocumentRecognition]? {
        do {
            if let values = try preferred() { return values }
        } catch { return try fallback() }
        return try? fallback()
    }

    private enum RecognitionFailure: Error {
        case unavailable
    }

    @available(macOS 10.15, *)
    private static func cancellationHandler(_ register: (([() -> Void]) -> Void)?) -> ([VNRequest]) -> Void {
        { requests in register?(requests.map { request in { request.cancel() } }) }
    }

    @available(macOS 14.0, *)
    static func liftSubject(_ input: DocumentSubjectLifting, register: (([() -> Void]) -> Void)?) -> DocumentSubjectLifting.Output?? {
        let handler = VNImageRequestHandler(cgImage: input.image, options: [:])
        let request = VNGenerateForegroundInstanceMaskRequest()
        let registerRequests = cancellationHandler(register)
        registerRequests([request])
        defer { registerRequests([]) }
        do {
            try handler.perform([request])
            guard let observation = request.results?.first else { return .some(nil) }
            let mask = observation.instanceMask
            let instances = DocumentSubject.instances(observation.allInstances, at: input.point, width: CVPixelBufferGetWidth(mask), height: CVPixelBufferGetHeight(mask)) { x, y in
                Int(document_pixel_buffer_byte(mask, y, x))
            }
            guard !instances.isEmpty else { return .some(nil) }
            let buffer = try observation.generateMaskedImage(ofInstances: instances, from: handler, croppedToInstancesExtent: false)
            return DocumentSubjectLifting.subject(buffer)
        } catch {
            return .some(nil)
        }
    }

    @available(macOS 10.15, *)
    static func recognize(surface: IOSurface, mode: DocumentRecognitionMode, progress: ((Double) -> Void)?, register: (([() -> Void]) -> Void)?, runtime: DocumentRecognitionRuntime? = nil) throws -> [DocumentRecognition]? {
        try recognize(preferred: {
            guard let image = DocumentSurfaceImage.make(surface) else { throw RecognitionFailure.unavailable }
            return try recognize(makeHandler: { VNImageRequestHandler(cgImage: image) }, mode: mode, progress: progress, register: cancellationHandler(register), runtime: runtime)
        }, fallback: {
            guard let buffer = DocumentSurfaceImage.makePixelBuffer(surface) else { throw RecognitionFailure.unavailable }
            return try recognize(makeHandler: { VNImageRequestHandler(cvPixelBuffer: buffer) }, mode: mode, progress: progress, register: cancellationHandler(register), runtime: runtime)
        })
    }

    @available(macOS 10.15, *)
    static func recognize(image: CGImage, mode: DocumentRecognitionMode, progress: ((Double) -> Void)? = nil, register: (([VNRequest]) -> Void)? = nil, runtime: DocumentRecognitionRuntime? = nil) -> [DocumentRecognition]? {
        try? recognize(makeHandler: { VNImageRequestHandler(cgImage: image) }, mode: mode, progress: progress, register: register, runtime: runtime)
    }

    @available(macOS 10.15, *)
    static func recognitionRequests() -> (text: VNRecognizeTextRequest, qr: VNDetectBarcodesRequest) {
        let text = VNRecognizeTextRequest()
        text.preferBackgroundProcessing = true
        text.usesLanguageCorrection = true
        text.recognitionLevel = .accurate
        if #available(macOS 13.0, *) {
            text.revision = VNRecognizeTextRequestRevision3
            text.automaticallyDetectsLanguage = true
        }
        let qr = VNDetectBarcodesRequest()
        qr.preferBackgroundProcessing = true
        qr.symbologies = [.qr]
        return (text, qr)
    }

    @available(macOS 10.15, *)
    static func performRecognitionRequests(mode: DocumentRecognitionMode, text: VNRecognizeTextRequest, qr: VNDetectBarcodesRequest, performQR: (([VNRequest]) throws -> Void)? = nil, perform: ([VNRequest]) throws -> Void) throws {
        if mode == .textAndQR, let performQR, !Thread.isMainThread {
            let work = DispatchWorkItem(block: BoardCrashMarker.carrying { try? performQR([qr]) })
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
        var result: [DocumentRecognition] = []
        var qrSucceeded = false
        try performRecognitionRequests(mode: mode, text: text, qr: qr, performQR: { requests in
            try makeHandler().perform(requests)
            qrSucceeded = true
        }, perform: { requests in
            try handler.perform(requests)
            if requests.contains(where: { $0 === qr }) { qrSucceeded = true }
        })
        if mode == .text || mode == .textAndQR {
            guard let observations = text.results, observations.count <= DocumentLimits.maximumObservations else { return nil }
            for observation in observations {
                guard let candidate = observation.topCandidates(1).first, candidate.confidence > 0.25 else { continue }
                result.append(DocumentRecognition(kind: .text, text: candidate.string, topLeft: observation.topLeft, topRight: observation.topRight, bottomLeft: observation.bottomLeft, bottomRight: observation.bottomRight, boundingBox: observation.boundingBox))
            }
        }
        for observation in (qrSucceeded ? qr.results ?? [] : []) {
            guard result.count < DocumentLimits.maximumObservations else { return nil }
            if let payload = observation.payloadStringValue, !payload.isEmpty {
                result.append(DocumentRecognition(kind: .qr, text: payload, topLeft: observation.topLeft, topRight: observation.topRight, bottomLeft: observation.bottomLeft, bottomRight: observation.bottomRight, boundingBox: observation.boundingBox))
            }
        }
        return result.allSatisfy(\.isValid) ? result : nil
    }
}

@available(macOS 10.15, *)
typealias DocumentRecognitionRuntime = DocumentRecognitionCache<(text: VNRecognizeTextRequest, qr: VNDetectBarcodesRequest)>

@available(macOS 10.15, *)
extension DocumentRecognitionRuntime {
    convenience init() {
        self.init(make: DocumentParser.recognitionRequests) { requests, progress in
            if let progress {
                requests.text.progressHandler = { _, fraction, _ in progress(fraction) }
            } else {
                requests.text.setValue(nil, forKey: "progressHandler")
            }
        }
    }
}
