import Foundation
import PlatformServices

package struct LottieRenderReply {
    static let timingBytes = 8
    package static let maximumFrameBytes = IsolatedFrame.maximumPayloadBytes - timingBytes
    static let longestRender = LottieRenderLimits.renderWatchdog * 2

    package let frames: [Data]
    package let duration: TimeInterval

    package init?(_ body: Data, batch: LottieFrameBatch) {
        guard body.count == batch.byteCount + Self.timingBytes else { return nil }
        var timing = body.suffix(Self.timingBytes)
        guard let nanoseconds: UInt64 = timing.take(), Double(nanoseconds) <= Self.longestRender * 1e9 else { return nil }
        let start = body.startIndex, size = batch.frameByteCount
        frames = (0 ..< batch.frameCount).map { Data(body[start + $0 * size ..< start + ($0 + 1) * size]) }
        duration = Double(nanoseconds) / 1e9
    }

    package static func encode(_ frames: Data, duration: TimeInterval) -> Data {
        var body = frames
        body.put(UInt64(min(max(duration, 0), longestRender) * 1e9))
        return body
    }
}

extension LottieOperation {
    package var id: IsolatedOperationID {
        switch self {
        case .open: return .lottieOpen
        case .setColor: return .lottieSetColor
        case .render: return .lottieRender
        case .close: return .lottieClose
        }
    }

    package init?(_ id: IsolatedOperationID) {
        guard let operation = Self.allCases.first(where: { $0.id == id }) else { return nil }
        self = operation
    }

    var maximumRequestBytes: Int {
        switch self {
        case .open: return 4 + LottieRenderLimits.maximumOptionsSize + LottieRenderLimits.maximumJSONSize
        case .setColor: return 32 + LottieRenderLimits.maximumKeyPathLength
        case .render: return 32
        case .close: return 8
        }
    }

    var maximumReplyBytes: Int {
        switch self {
        case .open: return 20
        case .setColor, .close: return 0
        case .render: return IsolatedFrame.maximumPayloadBytes
        }
    }
}

public extension IsolatedHelper {
    static let lottieRender = IsolatedHelper(name: "LottieRenderHelper", operations: LottieOperation.allCases.map(IsolatedOperation.lottie))
}

public extension IsolatedOperationID {
    static let lottieOpen = IsolatedOperationID(rawValue: 1)
    static let lottieSetColor = IsolatedOperationID(rawValue: 2)
    static let lottieRender = IsolatedOperationID(rawValue: 3)
    static let lottieClose = IsolatedOperationID(rawValue: 4)
}

extension IsolatedOperation {
    static func lottie(_ operation: LottieOperation) -> IsolatedOperation {
        IsolatedOperation(
            id: operation.id, maximumRequestBytes: operation.maximumRequestBytes, maximumReplyBytes: operation.maximumReplyBytes,
            timeLimit: LottieRenderLimits.renderWatchdog, validateRequest: { LottiePayload(operation, body: $0) != nil },
            validateReply: { reply, request in LottiePayload(operation, body: request)?.acceptsReply(reply) == true })
    }
}
