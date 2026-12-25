import Foundation
import PlatformServices

public enum ImageDecodeOperation: UInt32, CaseIterable {
    case warmUp = 1
    case decode
    case decodeShared

    public var id: IsolatedOperationID { IsolatedOperationID(rawValue: rawValue) }
    public init?(_ id: IsolatedOperationID) { self.init(rawValue: id.rawValue) }

    fileprivate var isolated: IsolatedOperation {
        if self == .warmUp {
            return IsolatedOperation(id: id, maximumRequestBytes: 0, maximumReplyBytes: 0, timeLimit: ImageDecodeLimits.timeout,
                                     validateRequest: { $0.isEmpty }, validateReply: { reply, _ in reply.isEmpty })
        }
        return IsolatedOperation(
            id: id, maximumRequestBytes: IsolatedFrame.maximumPayloadBytes, maximumReplyBytes: IsolatedFrame.maximumPayloadBytes,
            timeLimit: ImageDecodeLimits.timeout, requestAttachments: self == .decodeShared ? ImageDecodeLimits.surfaceAttachments : .none,
            replyAttachments: ImageDecodeLimits.surfaceAttachments, validateRequest: ImageDecodeRequest.accepts,
            validateReply: { reply, request in
                guard let reply = ImageDecodeReply(reply), let request = ImageDecodeRequest(describing: request) else { return false }
                return reply.answers(request)
            })
    }
}

public extension IsolatedHelper {
    static let imageDecode = imageDecode(workers: ImageDecodeLimits.workerCount)

    static func imageDecode(workers: Int) -> IsolatedHelper {
        IsolatedHelper(name: "ImageDecodeService", operations: ImageDecodeOperation.allCases.map(\.isolated), maximumConcurrentRequests: workers,
                       maximumWaitingRequests: workers, limits: imageDecodeLimits, blamesCrashes: true, completesInOrder: true)
    }

    static let imageDecodeLimits: IsolatedLimits = {
        var limits = IsolatedLimits()
        limits.maximumRequests = 1024
        limits.maximumBytes = 192 << 20
        limits.requestLifetime = 600
        limits.startupTime = ImageDecodeLimits.timeout
        limits.maximumRelaunchDelay = 8
        limits.maximumLossesPerMinute = 8
        limits.idleTime = 30
        limits.refusesPausedRequests = true
        return limits
    }()
}
