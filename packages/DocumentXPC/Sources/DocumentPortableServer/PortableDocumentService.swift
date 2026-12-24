import DocumentImportCore
import DocumentMessages
import DocumentXPC
import Foundation
import PlatformServices

public enum PortableDocumentService {
    private static let importer = DocumentImporter { $0 }

    public static func answer(_ request: IsolatedHelperRequest, isCancelled _: () -> Bool) -> Result<Data, IsolatedFailureCode> {
        guard let document = DocumentRequest(request.message, as: request.operation), let data = document.copyData() else { return .failure(.malformedInput) }
        switch document.kind {
        case .warmUp: return .success(Data())
        case let .text(format, lockdown) where format.isInlineMarkdown || format.sourceFormat == .html || format.sourceFormat == .rtf: return parse(.text(data, format, lockdown))
        case .native(.contact): return parse(.contact(data))
        case .native(.favicon), .native(.sizedImage): return icon(document.kind, data: data)
        case .text, .native, .receivedPDF, .naturalPDF, .recognize, .liftSubject: return .failure(.unsupportedInput)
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

    private static func parse(_ request: DocumentImportRequest) -> Result<Data, IsolatedFailureCode> {
        let reply = importer.reply(to: request)
        if case .rejected = reply { return .failure(.malformedInput) }
        return .success(reply.encode())
    }
}
