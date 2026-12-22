import DocumentMessages
import DocumentRecords
import Foundation

public enum DocumentPreviewReply<Value> {
    case value(Value)
    case rejected
    case unavailable

    public func map<Result>(_ transform: (Value) -> Result?) -> DocumentPreviewReply<Result> {
        switch self {
        case let .value(value): return transform(value).map { .value($0) } ?? .rejected
        case .rejected: return .rejected
        case .unavailable: return .unavailable
        }
    }
}

extension DocumentPreviewReply where Value == Data {
    public var data: Data? {
        switch self {
        case let .value(data): return data
        case .rejected: return Data()
        case .unavailable: return nil
        }
    }
}

public struct DocumentPreviewContext {
    public let progress: ((Double) -> Void)?
    public let register: ((() -> Void)?) -> Void

    public init(progress: ((Double) -> Void)? = nil, register: @escaping ((() -> Void)?) -> Void = { _ in }) {
        self.progress = progress
        self.register = register
    }
}

public struct DocumentPreviewProviders<Pixels, Lifted> {
    public typealias Page = (DocumentPageRequest, _ bounds: DocumentFaviconInput?) -> DocumentPreviewReply<Data>
    public typealias Vector = (DocumentVectorRequest) -> DocumentPreviewReply<Data>
    public typealias Recognition = (Pixels, DocumentRecognitionMode, DocumentPreviewContext) -> DocumentPreviewReply<[DocumentRecognition]>
    public typealias Subject = (Pixels, CGPoint?, DocumentPreviewContext) -> DocumentPreviewReply<(subject: DocumentSubject, pixels: Lifted)>

    private let page: Page?
    private let vector: Vector?
    private let recognition: Recognition?
    private let subject: Subject?

    public init(page: Page? = nil, vector: Vector? = nil, recognition: Recognition? = nil, subject: Subject? = nil) {
        self.page = page
        self.vector = vector
        self.recognition = recognition
        self.subject = subject
    }

    public static func pages<Source: DocumentPageSource>(_ source: Source.Type, encode: @escaping (DocumentPDFMetadata, Source.Image) -> Data?) -> Page {
        return { request, bounds in
            var stage = "natural render"
            guard let (metadata, image) = DocumentPagePreview.render(source, request: request, bounds: bounds?.size, scale: bounds?.scale ?? 2, rejected: { stage = $0 }) else {
                return bounds == nil ? .value(DocumentNaturalFrame.failure(stage)) : .rejected
            }
            return .value(encode(metadata, image) ?? DocumentNaturalFrame.failure("pixel context"))
        }
    }

    public static func vectors<Renderer: DocumentVectorRenderer>(_ renderer: Renderer) -> Vector {
        return { request in
            DocumentVectorPreview.render(request, with: renderer).flatMap { DocumentImageWire.encode($0) }.map { .value($0) } ?? .rejected
        }
    }

    public func render(_ request: DocumentPageRequest) -> DocumentPreviewReply<Data> {
        page?(request, nil) ?? .unavailable
    }

    public func render(_ request: DocumentVectorRequest) -> DocumentPreviewReply<Data> {
        guard request.kind == .boundedImage else { return vector?(request) ?? .unavailable }
        guard let page else { return .unavailable }
        return DocumentPageRequest(data: request.input.data, page: 0, includeText: false).map { page($0, request.input) } ?? .rejected
    }

    public func recognize(_ pixels: Pixels, mode: DocumentRecognitionMode, context: DocumentPreviewContext) -> DocumentPreviewReply<Data> {
        (recognition?(pixels, mode, context) ?? .unavailable).map { DocumentRecordWire.isValid($0) ? DocumentRecordWire.encode($0) : nil }
    }

    public func liftSubject(_ pixels: Pixels, point: CGPoint?, context: DocumentPreviewContext) -> DocumentPreviewReply<(subject: DocumentSubject, pixels: Lifted)> {
        subject?(pixels, point, context) ?? .unavailable
    }
}

extension DocumentPreviewProviders where Pixels == DocumentPixels, Lifted == Data {
    public func reply(to request: Data, context: DocumentPreviewContext = DocumentPreviewContext()) -> Data? {
        switch DocumentPreviewRequest.decode(request) {
        case let .page(request):
            return render(request).data
        case let .vector(request):
            return render(request).data
        case let .recognition(pixels, mode, reportProgress):
            return recognize(pixels, mode: mode, context: DocumentPreviewContext(progress: reportProgress ? context.progress : nil, register: context.register)).data
        case let .subject(pixels, point):
            return liftSubject(pixels, point: point, context: context).map { DocumentSubjectFrame.encode($0.subject, pixels: $0.pixels) }.data
        case nil:
            return Data()
        }
    }
}
