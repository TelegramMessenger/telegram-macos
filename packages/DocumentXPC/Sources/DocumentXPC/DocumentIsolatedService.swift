import Foundation
import DocumentMessages
import DocumentRecords
#if canImport(IsolatedBulk)
import IsolatedBulk
#endif
import PlatformServices

public struct DocumentRequest {
    public typealias Kind = DocumentRequestKind

    public let kind: Kind
    public let surface: DocumentSurface?
    private let count: Int
    private let read: () -> Data?

    public init(_ kind: Kind, data: Data = Data(), surface: DocumentSurface? = nil) {
        self.kind = kind
        self.surface = surface
        count = data.count
        read = { data }
    }

    public init?(_ message: IsolatedMessage, as id: IsolatedOperationID) {
        guard let operation = DocumentOperation(id), let parts = DocumentBulkMessage(message), let kind = Kind.decode(operation, parts.head) else { return nil }
        self.kind = kind
        surface = parts.surface
        count = parts.count
        read = parts.copyBytes
        guard isValid else { return nil }
    }

    public var operation: DocumentOperation { kind.operation }
    public func copyData() -> Data? { read() }

    public var isValid: Bool {
        kind.accepts(bytes: count, image: surface.map { ($0.width, $0.height) }) && surface.map(DocumentLimits.validSurface) != false
    }

    public var message: IsolatedMessage? {
        guard isValid, let data = read() else { return nil }
        let message = IsolatedMessage(head: kind.head, bulk: data, surface: surface)
        return message.attachments.isEmpty && data.count > IsolatedMessage.maximumInlineBytes ? nil : message
    }
}

public enum DocumentReply {
    public static func picture(_ metadata: Data, surface: DocumentSurface) -> IsolatedMessage { IsolatedMessage(head: metadata, bulk: Data(), surface: surface) }

    static func picture(_ reply: IsolatedMessage) -> (metadata: Data, surface: DocumentSurface)? {
        guard let parts = DocumentBulkMessage(reply), parts.count == 0, let surface = parts.surface else { return nil }
        return (Data(parts.head), surface)
    }

    static func maximumBytes(_ kind: DocumentRequest.Kind) -> Int {
        switch kind {
        case .naturalPDF, .native(.boundedImage): return DocumentNaturalWire.maximumReplyBytes
        case .native(.contact): return DocumentContactLimits.maximumReplyBytes
        default: return DocumentLimits.maximumReplyBytes
        }
    }

    static func accepts(_ reply: IsolatedMessage, to request: DocumentRequest) -> Bool {
        switch request.kind {
        case .warmUp: return reply.data.isEmpty && reply.attachments.isEmpty
        case .receivedPDF: return picture(reply).map { DocumentReceivedPDFWire.accepts(metadata: $0.metadata, surface: $0.surface) } == true
        case .liftSubject:
            if reply.data.isEmpty { return reply.attachments.isEmpty }
            return picture(reply).map { DocumentSubjectWire.accepts($0.metadata, surface: $0.surface) != nil } == true
        case .naturalPDF, .text, .native, .recognize: return reply.bulkCount.map { (1 ... maximumBytes(request.kind)).contains($0) } == true
        }
    }
}

private extension DocumentOperation {
    static let maximumFrameBytes = IsolatedMessage.maximumInlineBytes + 64 << 10

    var isolated: IsolatedOperation {
        IsolatedOperation(id: id, maximumRequestBytes: Self.maximumFrameBytes, maximumReplyBytes: Self.maximumFrameBytes, timeLimit: DocumentLimits.watchdog,
                          requestAttachments: DocumentLimits.requestAttachments, replyAttachments: DocumentLimits.replyAttachments,
                          lane: self == .liftSubject || self == .warmUpSubject ? 2 : 1, reportsProgress: self == .recognize,
                          validateRequest: { DocumentRequest($0, as: self.id) != nil },
                          validateReply: { reply, request in DocumentRequest(request, as: self.id).map { DocumentReply.accepts(reply, to: $0) } == true })
    }
}

public extension IsolatedHelper {
    static let document = document("DocumentService")
    static let documentFast = document("DocumentFastService")
    static let documentRecognition = document("DocumentRecognitionService", concurrency: 2)
    static let documentHelpers = [document, documentFast, documentRecognition]

    private static func document(_ name: String, concurrency: Int = 1) -> IsolatedHelper {
        var limits = IsolatedLimits()
        limits.maximumRequests = DocumentLimits.maximumQueued + DocumentLimits.maximumQueuedMessages
        limits.requestLifetime = IsolatedOperation.maximumTimeLimit
        limits.startupTime = 5
        limits.cancellationGrace = DocumentLimits.watchdog
        return IsolatedHelper(name: name, operations: DocumentOperation.allCases.map(\.isolated), maximumConcurrentRequests: concurrency,
                              limits: limits, blamesCrashes: true, completesInOrder: true, files: ["SwiftMath_SwiftMath.resources", "SwiftMath_SwiftMath.bundle"])
    }
}
