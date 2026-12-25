import Foundation
import PlatformServices

public struct CaptionCall: Equatable {
    public let session: UInt64
    public let request: CaptionRequest

    public init(session: UInt64, request: CaptionRequest) {
        self.session = session
        self.request = request
    }

    public init?(_ operation: CaptionOperation, _ data: Data) {
        guard data.count <= operation.maximumCallBytes,
              let call = IsolatedReader.read(data, { reader in
                  CaptionCall(session: try reader.integer(in: 1 ... .max), request: try CaptionRequest.read(operation, from: &reader))
              }), call.request.isValid else { return nil }
        self = call
    }

    public func encode() -> Data? {
        guard request.isValid else { return nil }
        return IsolatedWriter.write {
            $0.put(session)
            request.write(to: &$0)
        }
    }

    public func accepts(_ reply: Data) -> Bool { CaptionReply(reply, answering: request) != nil }
}

public extension CaptionOperation {
    init?(_ id: IsolatedOperationID) {
        guard let operation = UInt16(exactly: id.rawValue).flatMap(CaptionOperation.init(rawValue:)) else { return nil }
        self = operation
    }

    var id: IsolatedOperationID { IsolatedOperationID(rawValue: UInt32(rawValue)) }
    var maximumCallBytes: Int { 8 + maximumRequestBytes }

    var timeLimit: TimeInterval {
        switch self {
        case .finishLoad: return 60
        case .append, .finish: return 30
        case .beginLoad, .modelPart, .open, .close, .release: return 15
        }
    }
}

public extension IsolatedHelper {
    static let liveCaptions = liveCaptions()

    static func liveCaptions(timeLimit: (CaptionOperation) -> TimeInterval = \.timeLimit) -> IsolatedHelper {
        var limits = IsolatedLimits()
        limits.maximumRequests = 256
        limits.requestLifetime = 90
        limits.startupTime = 10
        limits.idleTime = 10
        return IsolatedHelper(name: "LiveCaptionsService", operations: CaptionOperation.allCases.map { operation in
            IsolatedOperation(id: operation.id, maximumRequestBytes: operation.maximumCallBytes, maximumReplyBytes: operation.maximumReplyBytes,
                              timeLimit: timeLimit(operation), validateRequest: { CaptionCall(operation, $0) != nil },
                              validateReply: { reply, request in CaptionCall(operation, request)?.accepts(reply) ?? false })
        }, maximumConcurrentRequests: IsolatedHelper.concurrentRequestCeiling, limits: limits)
    }
}
