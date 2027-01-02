import PlatformServices

extension LottieOperation {
    package var id: IsolatedOperationID { IsolatedOperationID(rawValue: rawValue) }
    package init?(_ id: IsolatedOperationID) { self.init(rawValue: id.rawValue) }

    var byteLimits: (request: Int, reply: Int) {
        switch self {
        case .open:
            return (8 + LottieRenderLimits.maximumOptionsSize + LottieRenderLimits.maximumJSONSize, LottieIsolatedAnimation.byteCount)
        case .render:
            return (36 + LottieRenderLimits.maximumColors * (28 + LottieRenderLimits.maximumKeyPathLength), IsolatedFrame.maximumPayloadBytes)
        case .close: return (8, 0)
        case .identify: return (20, 1)
        #if DEBUG
        case .bootstrapStatus:
            return (0, 4096)
        #endif
        default:
            return (0, 0)
        }
    }

    fileprivate var isolated: IsolatedOperation {
        IsolatedOperation(
            id: id,
            maximumRequestBytes: byteLimits.request,
            maximumReplyBytes: byteLimits.reply,
            timeLimit: LottieRenderLimits.renderWatchdog,
            validateRequest: { self == .open ? self.validatesOpen($0) : LottiePayload(self, body: $0) != nil },
            validateReply: { reply, request in
                self == .open
                    ? self.validatesOpen(request) && LottieIsolatedAnimation(reply) != nil
                    : LottiePayload(self, body: request)?.acceptsReply(reply) == true
            })
    }
}

public extension IsolatedHelper {
    static let lottieRender = IsolatedHelper(name: "LottieRenderService", operations: LottieOperation.allCases.map(\.isolated),
                                             maximumConcurrentRequests: 16, limits: lottieLimits, blamesCrashes: true, completesInOrder: true)

    private static let lottieLimits: IsolatedLimits = {
        var limits = IsolatedLimits()
        limits.maximumRequests = 4096
        limits.maximumBytes = 128 << 20
        limits.maximumRelaunchDelay = 8
        limits.maximumLossesPerMinute = 8
        limits.idleTime = 600
        return limits
    }()
}
