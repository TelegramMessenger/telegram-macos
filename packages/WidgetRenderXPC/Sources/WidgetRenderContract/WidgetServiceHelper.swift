import Foundation
import PlatformServices

public enum WidgetServiceRole: UInt16 {
    case engine = 1
    case renderer = 2
    case validator = 3
}

public extension IsolatedOperationID {
    static let decodeWidgetPayload = IsolatedOperationID(rawValue: UInt32(WidgetRenderOperation.decodePayload.rawValue))
}

public enum WidgetServiceHelper {
    public static let name = "WidgetService"
    public static let maximumMessageBytes = 33 << 20
    public static let maximumChannels = 1024
    private static let messages = IsolatedMessageLimits.channels(maximumMessageBytes: maximumMessageBytes, surfaces: 1)

    public static let helper: IsolatedHelper = {
        var limits = IsolatedLimits()
        limits.maximumRequests = WidgetRenderLimits.maxPendingPayloads
        limits.maximumBytes = WidgetRenderLimits.maxPendingPayloadBytes
        limits.startupTime = 15
        limits.cancellationGrace = 15
        let operation = WidgetRenderOperation.decodePayload
        return IsolatedHelper(name: name, operations: [
            IsolatedOperation(id: .decodeWidgetPayload, maximumRequestBytes: operation.maximumRequestBytes, maximumReplyBytes: operation.maximumReplyBytes, timeLimit: 15,
                              validateRequest: { WidgetRenderRequest(operation, body: $0) != nil },
                              validateReply: { WidgetRenderRequest(operation, body: $1)?.acceptsReply($0) == true }),
        ], maximumConcurrentRequests: 2, maximumWaitingRequests: 2, limits: limits, messages: messages)
    }()

    public static let channels = channels { Platform.current.isolatedService(helper) }

    public static func channels(over service: @escaping () -> IsolatedService) -> IsolatedChannels { IsolatedChannels(limits: messages, service: service) }

    public static func host(accept: @escaping (WidgetServiceRole, IsolatedChannel) -> IsolatedChannel.Handlers?) -> IsolatedChannelHost {
        IsolatedChannelHost(limits: messages, maximumChannels: maximumChannels) { channel, kind, body in
            guard body.isEmpty else { return nil }
            return WidgetServiceRole(rawValue: kind).flatMap { accept($0, channel) }
        }
    }
}

public extension IsolatedChannels {
    func open(_ role: WidgetServiceRole, onMessage: @escaping (IsolatedChannel.Message) -> Void = { _ in }, onEnd: @escaping () -> Void = {}) -> IsolatedChannel {
        open(role.rawValue, onMessage: onMessage, onEnd: onEnd)
    }
}
