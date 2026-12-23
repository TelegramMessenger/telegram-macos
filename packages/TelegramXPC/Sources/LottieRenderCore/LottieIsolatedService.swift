import PlatformServices

extension LottieOperation {
    package var id: IsolatedOperationID { IsolatedOperationID(rawValue: rawValue) }
    package init?(_ id: IsolatedOperationID) { self.init(rawValue: id.rawValue) }

    var maximumRequestBytes: Int {
        switch self {
        case .open: return 8 + LottieRenderLimits.maximumOptionsSize + LottieRenderLimits.maximumJSONSize
        case .render, .draw, .drawOnto: return 36 + LottieRenderLimits.maximumColors * (28 + LottieRenderLimits.maximumKeyPathLength)
        case .close: return 8
        default: return 0
        }
    }

    var maximumReplyBytes: Int {
        switch self {
        case .open: return 20
        case .render: return IsolatedFrame.maximumPayloadBytes
        case .draw, .drawOnto: return LottieRenderReply.timingBytes
        case .close, .warmUp: return 0
        #if DEBUG
        case .bootstrapStatus: return 4096
        #endif
        }
    }

    fileprivate var isolated: IsolatedOperation {
        IsolatedOperation(
            id: id, maximumRequestBytes: maximumRequestBytes, maximumReplyBytes: maximumReplyBytes, timeLimit: LottieRenderLimits.renderWatchdog,
            requestAttachments: IsolatedAttachmentCount(surfaces: self == .drawOnto ? 1 : 0), replyAttachments: .none,
            validateRequest: { LottiePayload(self, body: $0.data) != nil },
            validateReply: { reply, request in LottiePayload(self, body: request.data)?.acceptsReply(reply.data) == true })
    }
}

public extension IsolatedHelper {
    static let lottieRender = IsolatedHelper(name: "LottieRenderService", operations: LottieOperation.allCases.map(\.isolated),
                                             maximumConcurrentRequests: 16, limits: lottieLimits, blamesCrashes: true, completesInOrder: true)

    private static let lottieLimits: IsolatedLimits = {
        var limits = IsolatedLimits()
        limits.maximumRequests = 4096
        limits.maximumBytes = 128 << 20
        limits.startupTime = 10
        limits.maximumRelaunchDelay = 8
        limits.maximumLossesPerMinute = 8
        limits.idleTime = 600
        return limits
    }()
}
