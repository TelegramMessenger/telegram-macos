import Foundation
import Svg
import Vision
import DocumentXPC
import DocumentImportCore
import DocumentNative
import BoundedMemory
import PlatformDocumentMac
import PlatformRasterMac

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

enum DocumentParser {
    private static let recognitionQueue = DispatchQueue(label: "org.telegram.Document.qr", qos: .userInitiated, autoreleaseFrequency: .workItem)

    private static let pictures = DocumentPictureRenderer(open: MacDocumentPicture.init(data:))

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
        pictures.icon(input, fitting: imageSize, bitmapOnly: bitmapOnly, vector: renderFaviconSVG).flatMap { DocumentImagePreview(image: $0.image, size: $0.size) }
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
            pictures.attachment(bytes, filename: filename, isImageExtension: { document_extension_is_image($0 as CFString) }, isBitmap: MacDocumentPicture.isBitmap, pixels: DocumentImagePreview.pixels)
        })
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
