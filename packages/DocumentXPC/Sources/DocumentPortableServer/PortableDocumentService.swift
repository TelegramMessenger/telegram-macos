import DocumentIcons
import DocumentImportCore
import DocumentMessages
import DocumentTextCore
import DocumentXPC
import Foundation
import PlatformServices
import Svg

public enum PortableDocumentService {
    public static func prepare() {
        PortableFormulas.prepare()
        PortableFonts.prepare()
        PortableDocumentPDF.prepare()
    }

    public static func answer(_ request: IsolatedHelperRequest, isCancelled: @escaping () -> Bool) -> Result<Data, IsolatedFailureCode> {
        answer(request, isCancelled: isCancelled) { _, _, _ in throw IsolatedFailureCode.unsupportedInput }
    }

    public static func answer(_ request: IsolatedHelperRequest, isCancelled: @escaping () -> Bool,
                              readText: (DocumentSurface, IsolatedRequestControl, Bool) throws -> [DocumentRecognition]) -> Result<Data, IsolatedFailureCode> {
        guard let document = DocumentRequest(request.message, as: request.operation), let data = document.copyData() else { return .failure(.malformedInput) }
        switch document.kind {
        case .warmUp: return .success(Data())
        case let .text(format, lockdown) where format.isInlineMarkdown || format.sourceFormat == .html || format.sourceFormat == .rtf: return parse(.text(data, format, lockdown))
        case .text(.sanitizedRTFD, nil) where data.starts(with: "rtfd".utf8): return parse(.text(data, .sanitizedRTFD, nil))
        case .text(.preparedMarkdown, nil): return preparedMarkdown(data).map { .success($0) } ?? .failure(.malformedInput)
        case .text: return .failure(.unsupportedInput)
        case .native(.contact): return parse(.contact(data))
        case let .recognize(mode, reportsProgress):
            guard !isCancelled() else { return .failure(.cancelled) }
            guard let surface = document.surface else { return .failure(.malformedInput) }
            var values: [DocumentRecognition] = []
            if mode != .qr {
                do { values = try readText(surface, request.control, reportsProgress) }
                catch let failure as IsolatedFailureCode { return .failure(failure) }
                catch { return .failure(.internalError) }
            }
            if mode != .text {
                guard !isCancelled() else { return .failure(.cancelled) }
                guard let image = DocumentLimits.image(surface) else { return .failure(.malformedInput) }
                values += Platform.current.qrCodes.codes(in: image).map(recognition)
            }
            guard !isCancelled() else { return .failure(.cancelled) }
            guard let reply = DocumentRecordWire.encodeRecognitions(values) else { return .failure(.malformedInput) }
            return .success(reply)
        case .native, .naturalPDF, .liftSubject, .receivedPDF:
            return preview(document, data: data, control: request.control, isCancelled: isCancelled)
        }
    }

    private static func preview(_ document: DocumentRequest, data: Data, control: IsolatedRequestControl, isCancelled: @escaping () -> Bool) -> Result<Data, IsolatedFailureCode> {
        var failure: IsolatedFailureCode?
        let setFailure: (IsolatedFailureCode) -> Void = { failure = $0 }
        var previews = DocumentPreviewDispatcher(layout: DocumentLimits.surfaceLayout)
        previews.receivedPDF = { PortableDocumentPDF.received($0, isCancelled: isCancelled, rejected: $1) }
        previews.naturalPDF = { bytes, page, includeText in
            if DocumentReceivedMedia.requiresPDFService(bytes, isLocal: false) {
                return PortableDocumentPDF.natural(bytes, page: page, includeText: includeText, isCancelled: isCancelled)
            }
            return PortableDocumentPicture.renderer(failure: setFailure).page(page, of: bytes, includeText: includeText).flatMap(PortableDocumentPicture.encoded)
        }
        previews.boundedImage = { PortableDocumentPicture.renderer(failure: setFailure).bounded($0).flatMap(PortableDocumentPicture.encoded) }
        previews.favicon = { PortableDocumentPicture.icon($0, fitting: $1, failure: setFailure) }
        previews.preparedSVG = (validate: { validatePreparedSvg($0) { $0 <= 4096 && $1 <= 4096 } }, render: { PortableDocumentPicture.renderPreparedSVG($0, failure: setFailure) })
        previews.wallpaper = { PortableDocumentWallpaper.render($0, failure: setFailure) }
        previews.liftSubject = { surface, space, point, register in
            guard DocumentSubjectWire.decode(space) != nil,
                  let reader = PortableSubjectReader(surface.pixels, width: surface.width, height: surface.height, bytesPerRow: surface.bytesPerRow,
                                                     isBGRA: surface.pixelFormat == DocumentSurface.bgraFormat, point: point) else { return nil }
            return DocumentSubjectLift.reply(reader, at: point, register: register) { subject, rgba in
                DocumentSurface(width: subject.width, height: subject.height, bytesPerRow: subject.width * 4, pixelFormat: DocumentSurface.rgbaFormat, pixels: rgba)
            }
        }
        switch previews.reply(to: document.kind, data: data, surface: document.surface, isCancelled: isCancelled, whenCancelled: control.whenCancelled) {
        case let .bytes(reply):
            if case .native(.wallpaper) = document.kind, reply.count > IsolatedMessage.maximumInlineBytes { return .failure(.resourceLimit) }
            return .success(reply)
        case let .picture(metadata, picture): return .success(DocumentReply.picture(metadata, surface: picture).data)
        case .empty: return .success(Data())
        case .cancelled: return .failure(.cancelled)
        case .internalError: return .failure(.internalError)
        case .unavailable: return .failure(.unsupportedInput)
        case .malformedInput: return .failure(failure ?? .malformedInput)
        }
    }

    private static func recognition(_ code: PlatformQRCode) -> DocumentRecognition {
        let left = min(code.topLeft.x, code.topRight.x, code.bottomLeft.x, code.bottomRight.x)
        let right = max(code.topLeft.x, code.topRight.x, code.bottomLeft.x, code.bottomRight.x)
        let bottom = min(code.topLeft.y, code.topRight.y, code.bottomLeft.y, code.bottomRight.y)
        let top = max(code.topLeft.y, code.topRight.y, code.bottomLeft.y, code.bottomRight.y)
        let bounds = CGRect(x: left, y: bottom, width: right - left, height: top - bottom)
        return DocumentRecognition(kind: .qr, text: code.text, topLeft: code.topLeft, topRight: code.topRight,
                                   bottomLeft: code.bottomLeft, bottomRight: code.bottomRight, boundingBox: bounds)
    }

    private static func parse(_ request: DocumentImportRequest) -> Result<Data, IsolatedFailureCode> {
        let reply = DocumentImporter.reply(to: request)
        if case .rejected = reply { return .failure(.malformedInput) }
        return .success(reply.encode())
    }

    private static func preparedMarkdown(_ data: Data) -> Data? {
        guard let source = markdownPreparedSource(data: data), let markdown = DocumentMarkdownReader.read(source.text) else { return nil }
        let formulas = source.formulasByPlaceholder.values.map { ($0.placeholder, $0.latex, $0.mode == .block) }
        return DocumentPreparedMarkdown.build(markdown: markdown, formulas: formulas) { latex, block, limit in
            let picture = PortableFormulas.picture(latex, isBlock: block)
            guard picture?.byteCount ?? 0 <= limit else { return nil }
            return .some(picture?.draw())
        }.flatMap(DocumentWire.encode)
    }
}
