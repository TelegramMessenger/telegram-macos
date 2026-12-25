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
            guard data.count <= 16384, let source = String(data: data, encoding: .utf8),
                  let formatted = formatPhone(source), let reply = DocumentWire.encode(DocumentPhone(formatted: formatted)) else { return .failure(.malformedInput) }
            return .success(reply)
        #if os(Linux) || os(Windows)
        case .native(.wallpaper): return PortableDocumentWallpaper.answer(data)
        #endif
        case .native(.favicon), .native(.sizedImage): return icon(document.kind, data: data)
        case .native(.preparedSVG): return PortableDocumentPicture.preparedSVG(data)
        case .native(.boundedImage), .naturalPDF: return PortableDocumentPicture.answer(document.kind, data: data)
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
        case .receivedPDF: return PortableDocumentPDF.answerReceived(data)
        case .text, .native: return .failure(.unsupportedInput)
        }
    }

    private static func subject(_ document: DocumentRequest, data: Data, control: IsolatedRequestControl, isCancelled: @escaping () -> Bool) -> Result<Data, IsolatedFailureCode> {
        var previews = DocumentPreviewDispatcher(layout: DocumentLimits.surfaceLayout)
        previews.liftSubject = { surface, space, point, register in
            guard DocumentSubjectWire.decode(space) != nil,
                  let reader = PortableSubjectReader(surface.pixels, width: surface.width, height: surface.height, bytesPerRow: surface.bytesPerRow,
                                                     isBGRA: surface.pixelFormat == DocumentSurface.bgraFormat, point: point),
                  let lifted = DocumentSubjectLift.lift(reader, at: point, register: register, output: { subject, rgba -> (Data, DocumentSurface)? in
                      guard let metadata = DocumentWire.encode(subject),
                            let picture = DocumentSurface(width: subject.width, height: subject.height, bytesPerRow: subject.width * 4, pixelFormat: DocumentSurface.rgbaFormat, pixels: rgba) else { return nil }
                      return (metadata, picture)
                  }) else { return nil }
            return lifted.map { ($0.0, $0.1) } ?? (Data(), nil)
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
        var previews = DocumentPreviewDispatcher(layout: DocumentLimits.surfaceLayout)
        var failure = IsolatedFailureCode.malformedInput
        previews.favicon = { input, size in
            if let icon = PortableIcon(input.data) {
                let limit = min(DocumentTextAttachment.maximumBytes, IsolatedMessage.maximumInlineBytes - DocumentImageWire.previewHeaderBytes)
                return icon.preview(fitting: size, pixelLimit: limit / 4)
            }
            guard PortableDocumentPicture.isMarkup(input.data) else {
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
        var formulas: [DocumentPreparedMarkdown.Formula] = [], remainingBytes = DocumentPreparedMarkdown.maximumImageBytes
        for formula in source.formulasByPlaceholder.values {
            let picture = PortableFormulas.picture(formula.latex, isBlock: formula.mode == .block)
            guard picture?.byteCount ?? 0 <= remainingBytes else { return nil }
            let raster = picture?.draw()
            remainingBytes -= raster?.image.data.count ?? 0
            formulas.append(.init(placeholder: formula.placeholder, latex: formula.latex, block: formula.mode == .block, raster: raster))
        }
        return DocumentWire.encode(DocumentPreparedMarkdown(markdown: markdown, formulas: formulas))
    }
}
