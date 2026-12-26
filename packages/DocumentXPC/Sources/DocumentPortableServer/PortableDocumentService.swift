import DocumentIcons
import DocumentImportCore
import DocumentMessages
import DocumentTextCore
import DocumentXPC
import Foundation
import PhoneNumbers
import PlatformServices

public enum PortableDocumentService {
    private static let importer = DocumentImporter(formatPhone: formatPhone)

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
        case .native(.contact): return parse(.contact(data))
        case .native(.phone):
            return DocumentPhone.answer(data, format: formatPhone).map(Result.success) ?? .failure(.malformedInput)
        #if os(Linux) || os(Windows)
        case .native(.wallpaper): return PortableDocumentWallpaper.answer(data)
        #endif
        case .native(.favicon), .native(.sizedImage): return icon(document.kind, data: data)
        case .native(.preparedSVG): return PortableDocumentPicture.preparedSVG(data)
        case .native(.boundedImage), .naturalPDF: return PortableDocumentPicture.answer(document.kind, data: data, isCancelled: isCancelled)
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
        case .liftSubject: return subject(document, data: data, control: request.control, isCancelled: isCancelled)
        case .receivedPDF: return PortableDocumentPDF.answerReceived(data, isCancelled: isCancelled)
        case .text, .native: return .failure(.unsupportedInput)
        }
    }

    private static func subject(_ document: DocumentRequest, data: Data, control: IsolatedRequestControl, isCancelled: @escaping () -> Bool) -> Result<Data, IsolatedFailureCode> {
        var previews = DocumentPreviewDispatcher(layout: DocumentLimits.surfaceLayout)
        previews.liftSubject = { surface, space, point, register in
            guard DocumentSubjectWire.decode(space) != nil,
                  let reader = PortableSubjectReader(surface.pixels, width: surface.width, height: surface.height, bytesPerRow: surface.bytesPerRow,
                                                     isBGRA: surface.pixelFormat == DocumentSurface.bgraFormat, point: point) else { return nil }
            return DocumentSubjectLift.reply(reader, at: point, register: register) { subject, rgba in
                DocumentSurface(width: subject.width, height: subject.height, bytesPerRow: subject.width * 4, pixelFormat: DocumentSurface.rgbaFormat, pixels: rgba)
            }
        }
        switch previews.reply(to: document.kind, data: data, surface: document.surface, isCancelled: isCancelled, whenCancelled: control.whenCancelled) {
        case let .picture(metadata, picture): return .success(DocumentReply.picture(metadata, surface: picture).data)
        case .empty: return .success(Data())
        case .cancelled: return .failure(.cancelled)
        case .internalError: return .failure(.internalError)
        case .bytes, .malformedInput, .unavailable: return .failure(.malformedInput)
        }
    }

    private static func icon(_ kind: DocumentRequestKind, data: Data) -> Result<Data, IsolatedFailureCode> {
        var previews = DocumentPreviewDispatcher(layout: DocumentLimits.surfaceLayout), failure = IsolatedFailureCode.malformedInput
        previews.favicon = { input, size in
            if let icon = PortableIcon(input.data) {
                let limit = min(DocumentTextAttachment.maximumBytes, IsolatedMessage.maximumInlineBytes - DocumentImageWire.previewHeaderBytes)
                return icon.preview(fitting: size, pixelLimit: limit / 4)
            }
            guard isSVGMarkup(input.data) else {
                failure = .unsupportedInput
                return nil
            }
            switch PortableDocumentPicture.icon(input, fitting: size) {
            case let .success(preview): return preview
            case let .failure(code): failure = code
            }
            return nil
        }
        guard case let .bytes(reply) = previews.reply(to: kind, data: data) else { return .failure(failure) }
        return .success(reply)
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

    private static func formatPhone(_ source: String) -> String? {
        guard source.utf16.prefix(4097).count <= 4096 else { return nil }
        return PhoneNumber(source)?.international ?? source
    }

    private static func parse(_ request: DocumentImportRequest) -> Result<Data, IsolatedFailureCode> {
        let reply = importer.reply(to: request)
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
