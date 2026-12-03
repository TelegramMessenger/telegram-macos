import AppKit
import Svg
import CoreServices
import PDFKit
import Vision
import IOSurface
import DocumentXPC
import DocumentNative

public enum DocumentParser {
    private static let recognitionQueue = DispatchQueue(label: "org.telegram.Document.qr", qos: .userInitiated, autoreleaseFrequency: .workItem)

    public static func renderReceivedPDFSurface(data: Data, reusing: IOSurface? = nil, rejected: () -> Void = {}) -> (metadata: Data, surface: IOSurface)? {
        guard let (metadata, image) = renderReceivedPDFPreviewImage(data: data) else { rejected(); return nil }
        var nativeRejected = false
        if let result = DocumentReceivedPDFWire.encodeSurface(metadata: metadata, image: image, reusing: reusing, rejected: { nativeRejected = true }) { return result }
        guard nativeRejected else { return nil }
        guard let parts = receivedPDFPreviewParts(metadata: metadata, image: image) else { rejected(); return nil }
        return DocumentReceivedPDFWire.encodeSurface(metadata: parts.metadata, pixels: parts.pixels, reusing: reusing)
    }

    public static func renderReceivedPDFPreviewParts(data: Data) -> (metadata: Data, pixels: NSData)? {
        guard let (metadata, image) = renderReceivedPDFPreviewImage(data: data) else { return nil }
        return receivedPDFPreviewParts(metadata: metadata, image: image)
    }

    static func receivedPDFPreviewParts(metadata: DocumentPDFMetadata, image: CGImage) -> (metadata: Data, pixels: NSData)? {
        guard let parts = receivedPDFPreviewPixels(metadata: metadata, image: image), let pixels = document_xpc_data_from_immutable(parts.pixels) else { return nil }
        return (parts.metadata, pixels as NSData)
    }

    public static func renderReceivedPDFMappedPreviewParts(data: Data, rejected: () -> Void = {}) -> (metadata: Data, pixels: NSData)? {
        guard let (metadata, image) = renderReceivedPDFPreviewImage(data: data), let parts = receivedPDFPreviewPixels(metadata: metadata, image: image) else { rejected(); return nil }
        guard let pixels = DocumentMappedData(snapshot: parts.pixels), let metadata = DocumentReceivedPDFWire.mappedMetadata(parts.metadata, pixels: pixels) else { return nil }
        return (metadata, pixels.data)
    }

    public static func renderReceivedPDFBufferedPreviewParts(data: Data, buffer: IOSurface?, rejected: () -> Void = {}) -> (metadata: Data, pixels: NSData?)? {
        guard let (metadata, image) = renderReceivedPDFPreviewImage(data: data), let parts = receivedPDFPreviewPixels(metadata: metadata, image: image) else { rejected(); return nil }
        if let buffer, DocumentReceivedPDFWire.validBuffer(buffer), let metadata = DocumentReceivedPDFWire.bufferMetadata(parts.metadata, pixelCount: parts.pixels.length, capacity: buffer.allocationSize) {
            memcpy(buffer.baseAddress, parts.pixels.bytes, parts.pixels.length)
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

    public static func renderReceivedPDFPreviewReply(data: Data) -> Data? {
        guard let (metadata, image) = renderReceivedPDFPreviewImage(data: data) else { return nil }
        if let reply = DocumentReceivedPDFWire.encode(metadata: metadata, image: image) { return reply }
        return DocumentNaturalWire.encode(metadata: metadata) { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return false }
            copyNaturalRaster(image, to: context)
            return true
        }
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

    public static func renderNaturalReply(data: Data, page: Int, includeText: Bool) -> Data? {
        var failure = "natural render"
        guard let (metadata, image) = renderPDFNaturalImage(data: data, page: page, includeText: includeText, rejected: { failure = $0 }) else { return DocumentNaturalWire.failure(failure) }
        return naturalReply(metadata: metadata, image: image)
    }

    public static func renderBoundedReply(_ input: DocumentFaviconInput) -> Data? {
        guard input.isValid, input.size.width >= 1, input.size.height >= 1, input.size.width <= DocumentFilePreview.maximumImageSide, input.size.height <= DocumentFilePreview.maximumImageSide,
              let (metadata, image) = renderPDFNaturalImage(data: input.data, page: 0, includeText: false, bounds: input.size, scale: input.scale) else { return nil }
        return naturalReply(metadata: metadata, image: image)
    }

    private static func naturalReply(metadata: DocumentPDFMetadata, image: CGImage) -> Data? {
        DocumentNaturalWire.encode(metadata: metadata) { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return false }
            copyNaturalRaster(image, to: context)
            return true
        } ?? DocumentNaturalWire.failure("pixel context")
    }

    public static func renderFavicon(_ input: DocumentFaviconInput, imageSize: CGSize? = nil) -> DocumentImagePreview? {
        guard input.isValid else { return nil }
        var source: NSImage?
        if let image = NSImage(data: input.data) {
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
        guard let source, source.size.width.isFinite, source.size.height.isFinite, source.size.width > 0, source.size.height > 0, source.size.width <= 8192, source.size.height <= 8192, let image = source.cgImage(forProposedRect: nil, context: nil, hints: nil), DocumentLimits.validPixels(width: image.width, height: image.height, bytesPerRow: image.width * 4), image.width * image.height * 4 <= DocumentTextAttachment.maximumBytes, let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue), let pixels = context.data else { return nil }
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return DocumentImagePreview(data: Data(bytes: pixels, count: image.width * image.height * 4), width: image.width, height: image.height, size: source.size)
    }

    static func renderFaviconSVG(_ input: DocumentFaviconInput) -> NSImage? {
        guard input.isValid, input.allowSVG, DocumentSVGPreflight.isAcceptable(input.data), let prepared = prepareSvgImage(input.data), prepared.count >= 8 else { return nil }
        let width = prepared.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        let height = prepared.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: Int32.self) }
        guard width > 0, width <= 8192, height > 0, height <= 8192 else { return nil }
        return renderPreparedImage(prepared, input.size, .clear, input.scale)
    }

    public static func renderPDFNatural(data: Data, page: Int, includeText: Bool = true) -> (DocumentPDFMetadata, IOSurface)? {
        var surface: IOSurface?
        let metadata = renderPDFNatural(data: data, page: page, includeText: includeText, makeContext: { width, height in
            surface = DocumentLimits.makeSurface(width: width, height: height, bgra: true)
            return surface.flatMap { DocumentLimits.context($0, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!) }
        })
        guard let metadata, let surface else { return nil }
        return (metadata, surface)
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

    static func renderPDFNatural(data: Data, page: Int, includeText: Bool, makeContext: (Int, Int) -> CGContext?) -> DocumentPDFMetadata? {
        guard let (metadata, image) = renderPDFNaturalImage(data: data, page: page, includeText: includeText),
              let context = makeContext(image.width, image.height), context.width == image.width, context.height == image.height else { return nil }
        copyNaturalRaster(image, to: context)
        return metadata
    }

    static func copyNaturalRaster(_ image: CGImage, to context: CGContext) {
        if image.colorSpace == context.colorSpace, image.bitmapInfo.rawValue == context.bitmapInfo.rawValue,
           image.bitsPerComponent == 8, image.bitsPerPixel == 32, image.bytesPerRow >= image.width * 4,
           let target = context.data, let bytes = image.dataProvider?.data, CFDataGetLength(bytes) >= image.bytesPerRow * image.height,
           let source = CFDataGetBytePtr(bytes) {
            for row in 0 ..< image.height {
                memcpy(target.advanced(by: row * context.bytesPerRow), source.advanced(by: row * image.bytesPerRow), image.width * 4)
            }
        } else {
            context.setBlendMode(.copy)
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
    }

    public static func renderPDF(data: Data, page: Int, width: Int, height: Int, surface: IOSurface?, includeText: Bool = true) -> DocumentPDFMetadata? {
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

    public static func importText(data: Data, format: DocumentTextFormat) -> DocumentAttributedText? {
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
        let type = UTTypeCreatePreferredIdentifierForTag(kUTTagClassFilenameExtension, ext as CFString, nil)?.takeRetainedValue()
        guard imageExtensions.contains(ext) || type.map({ UTTypeConformsTo($0, kUTTypeImage) }) == true else {
            return DocumentTextAttachment(data: data, filename: filename)
        }
        guard NSBitmapImageRep(data: data) == nil else {
            return DocumentTextAttachment(data: data, filename: filename)
        }
        guard let source = NSImage(data: data), source.size.width.isFinite, source.size.height.isFinite, source.size.width >= 1, source.size.height >= 1, source.size.width <= 8192, source.size.height <= 8192, let image = source.cgImage(forProposedRect: nil, context: nil, hints: nil), DocumentLimits.validPixels(width: image.width, height: image.height, bytesPerRow: image.width * 4), image.width * image.height * 4 <= DocumentTextAttachment.maximumBytes - data.count, let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue), let pixels = context.data else { return DocumentTextAttachment(data: data, filename: filename) }
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let preview = DocumentImagePreview(data: Data(bytes: pixels, count: image.width * image.height * 4), width: image.width, height: image.height, size: source.size)
        return DocumentTextAttachment(data: data, filename: filename, preview: preview)
    }

    @available(macOS 10.15, *)
    public static func recognize(surface: IOSurface, mode: DocumentRecognitionMode, progress: ((Double) -> Void)? = nil, register: (([VNRequest]) -> Void)? = nil) -> [DocumentRecognition]? {
        recognizeSurface(preferred: {
            guard let image = DocumentSurfaceImage.make(surface) else { return nil }
            return recognize(image: image, mode: mode, progress: progress, register: register)
        }, fallback: {
            guard let buffer = DocumentSurfaceImage.makePixelBuffer(surface) else { return nil }
            return try? recognize(makeHandler: { VNImageRequestHandler(cvPixelBuffer: buffer) }, mode: mode, progress: progress, register: register)
        })
    }

    static func recognizeSurface(preferred: () -> [DocumentRecognition]?, fallback: () -> [DocumentRecognition]?) -> [DocumentRecognition]? {
        preferred() ?? fallback()
    }

    static func recognitionReply(preferred: () throws -> [DocumentRecognition]?, fallback: () throws -> [DocumentRecognition]?) -> Data? {
        var rejected = false
        do {
            if let result = try preferred() { return DocumentWire.encode(result) ?? Data() }
            rejected = true
        } catch {}
        do {
            if let result = try fallback() { return DocumentWire.encode(result) ?? Data() }
            rejected = true
        } catch {}
        return rejected ? Data() : nil
    }

    private enum RecognitionFailure: Error {
        case unavailable
    }

    @available(macOS 10.15, *)
    static func recognitionReply(pixels: NSData, offset: Int, width: Int, height: Int, bytesPerRow: Int, bgra: Bool, mode: DocumentRecognitionMode, progress: ((Double) -> Void)?, register: (([VNRequest]) -> Void)?, runtime: DocumentRecognitionRuntime? = nil) -> Data? {
        guard DocumentRecognitionPixels.valid(pixels, offset: offset, width: width, height: height, bytesPerRow: bytesPerRow) else { return Data() }
        let storage = pixels.copy() as! NSData
        return recognitionReply(preferred: {
            guard let image = DocumentSurfaceImage.make(owner: storage, bytes: storage.bytes.advanced(by: offset), width: width, height: height, bytesPerRow: bytesPerRow, allocationSize: bytesPerRow * height, bgra: bgra) else { throw RecognitionFailure.unavailable }
            return try recognize(makeHandler: { VNImageRequestHandler(cgImage: image) }, mode: mode, progress: progress, register: register, runtime: runtime)
        }, fallback: {
            guard let surface = DocumentLimits.makeSurface(width: width, height: height, clear: false, bgra: bgra) else { throw RecognitionFailure.unavailable }
            DocumentReceivedPDFWire.initializePixels(source: storage.bytes.advanced(by: offset), sourceRow: bytesPerRow, target: surface.baseAddress, targetRow: surface.bytesPerRow, activeRow: width * 4, height: height, allocationSize: surface.allocationSize)
            guard let buffer = DocumentSurfaceImage.makePixelBuffer(surface) else { throw RecognitionFailure.unavailable }
            return try recognize(makeHandler: { VNImageRequestHandler(cvPixelBuffer: buffer) }, mode: mode, progress: progress, register: register, runtime: runtime)
        })
    }

    @available(macOS 10.15, *)
    static func recognitionReply(surface: IOSurface, mode: DocumentRecognitionMode, progress: ((Double) -> Void)?, register: (([VNRequest]) -> Void)?, runtime: DocumentRecognitionRuntime? = nil) -> Data? {
        recognitionReply(preferred: {
            guard let image = DocumentSurfaceImage.make(surface) else { throw RecognitionFailure.unavailable }
            return try recognize(makeHandler: { VNImageRequestHandler(cgImage: image) }, mode: mode, progress: progress, register: register, runtime: runtime)
        }, fallback: {
            guard let buffer = DocumentSurfaceImage.makePixelBuffer(surface) else { throw RecognitionFailure.unavailable }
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
