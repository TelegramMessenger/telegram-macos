import DocumentImportCore
import DocumentMessages
import DocumentTextCore
import DocumentXPC
import Foundation
import PhoneNumbers
import PlatformServices

public enum PortableDocumentService {
    private static let importer = DocumentImporter(formatPhone: formatPhone)

    public static func prepare() { PortableFormulas.prepare() }

    public static func answer(_ request: IsolatedHelperRequest, isCancelled: () -> Bool) -> Result<Data, IsolatedFailureCode> {
        guard let document = DocumentRequest(request.message, as: request.operation), let data = document.copyData() else { return .failure(.malformedInput) }
        switch document.kind {
        case .warmUp: return .success(Data())
        case let .text(format, lockdown) where format.isInlineMarkdown || format.sourceFormat == .html || format.sourceFormat == .rtf: return parse(.text(data, format, lockdown))
        case .text(.preparedMarkdown, nil): return preparedMarkdown(data).map { .success($0) } ?? .failure(.malformedInput)
        case .native(.contact): return parse(.contact(data))
        case .native(.phone):
            guard data.count <= 16384, let source = String(data: data, encoding: .utf8),
                  let formatted = formatPhone(source), let reply = DocumentWire.encode(DocumentPhone(formatted: formatted)) else { return .failure(.malformedInput) }
            return .success(reply)
        #if os(Linux)
        case .native(.wallpaper): return PortableDocumentWallpaper.answer(data)
        #endif
        case .native(.favicon), .native(.sizedImage): return icon(document.kind, data: data)
        case .native(.boundedImage), .naturalPDF: return PortableDocumentPicture.answer(document.kind, data: data)
        case .recognize(.qr, _):
            guard !isCancelled() else { return .failure(.cancelled) }
            guard let surface = document.surface, let image = DocumentLimits.image(surface) else { return .failure(.malformedInput) }
            let codes = Platform.current.qrCodes.codes(in: image).map(recognition)
            guard !isCancelled() else { return .failure(.cancelled) }
            guard let reply = DocumentRecordWire.encodeRecognitions(codes) else { return .failure(.malformedInput) }
            return .success(reply)
        case .text, .native, .receivedPDF, .recognize, .liftSubject: return .failure(.unsupportedInput)
        }
    }

    private static func icon(_ kind: DocumentRequestKind, data: Data) -> Result<Data, IsolatedFailureCode> {
        var previews = DocumentPreviewDispatcher(layout: DocumentLimits.surfaceLayout)
        var failure = IsolatedFailureCode.malformedInput
        previews.favicon = { input, size in
            guard let icon = PortableIcon(input.data) else {
                failure = .unsupportedInput
                return nil
            }
            let limit = min(DocumentTextAttachment.maximumBytes, IsolatedMessage.maximumInlineBytes - DocumentImageWire.previewHeaderBytes)
            return icon.preview(fitting: size, pixelLimit: limit / 4)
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
