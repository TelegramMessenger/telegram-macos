import Foundation
import PlatformServices

package struct WidgetCallbackBatch {
    package let session: Int
    package let first: Int
    package let callbacks: [WidgetEngineCallback]
}

package enum WidgetIsolatedPayload {
    package static func input(_ request: Data) -> (session: Int, input: WidgetEngineInput)? {
        IsolatedReader.read(request) { (try $0.number(), try WidgetEngineInput(&$0)) }
    }

    package static func client(_ request: Data) -> Int? { IsolatedReader.read(request) { try $0.number() } }

    package static func encode(_ batches: [(session: Int, first: Int, records: [Data])]) -> Data {
        var writer = IsolatedWriter()
        writer.put(batches) { $0.put([$1.session, $1.first, $1.records]) }
        return writer.data
    }

    package static func batches(_ reply: Data) -> [WidgetCallbackBatch]? {
        IsolatedReader.read(reply) { reader in
            try reader.array(maximum: WidgetEngineLimits.sessions) { reader in
                let session = try reader.number(), first = try reader.number()
                let records = try reader.array(maximum: WidgetEngineLimits.pendingCallbacks) { try $0.slice(maximum: WidgetEngineLimits.callbacks) }
                let callbacks = records.compactMap(WidgetEngineCallback.init)
                try reader.check(!callbacks.isEmpty && callbacks.count == records.count)
                return WidgetCallbackBatch(session: session, first: first, callbacks: callbacks)
            }
        }
    }

    package static func validatorRequest(_ request: Data) -> (session: Int, request: WidgetValidatorRequest)? {
        IsolatedReader.read(request) { (try $0.number(), try WidgetValidatorRequest(&$0)) }
    }

    package static func validatorReply(_ reply: Data, to request: Data) -> WidgetValidatorReply? {
        typealias Limits = WidgetValidatorXPCInterface
        guard let sent = validatorRequest(request),
              let answer = IsolatedReader.read(reply, { (session: try $0.number(), bytes: try $0.slice(maximum: Limits.maxReplyBytes)) }),
              answer.session == sent.session, let decoded = Limits.decode(WidgetValidatorReply.self, from: answer.bytes, max: Limits.maxReplyBytes),
              decoded.answers(sent.request.call, requestBytes: request.count) else { return nil }
        return decoded
    }
}

public extension IsolatedOperationID {
    static let widgetSend = IsolatedOperationID(rawValue: 1)
    static let widgetEvents = IsolatedOperationID(rawValue: 2)
    static let widgetValidate = IsolatedOperationID(rawValue: 3)
}

public extension IsolatedOperation {
    static let widgetSend = IsolatedOperation(
        id: .widgetSend, maximumRequestBytes: WidgetEngineLimits.input, maximumReplyBytes: 0, timeLimit: WidgetValidatorXPCInterface.callTimeout,
        validateRequest: { WidgetIsolatedPayload.input($0) != nil }, validateReply: { _, _ in true })
    static let widgetEvents = IsolatedOperation(
        id: .widgetEvents, maximumRequestBytes: 8, maximumReplyBytes: WidgetEngineLimits.callbacks, timeLimit: WidgetEngineLimits.timeout,
        validateRequest: { WidgetIsolatedPayload.client($0) != nil }, validateReply: { reply, _ in WidgetIsolatedPayload.batches(reply) != nil })
    static let widgetValidate = IsolatedOperation(
        id: .widgetValidate, maximumRequestBytes: 8 + WidgetValidatorXPCInterface.maxRequestBytes,
        maximumReplyBytes: 12 + WidgetValidatorXPCInterface.maxReplyBytes, timeLimit: WidgetValidatorXPCInterface.callTimeout,
        validateRequest: { WidgetIsolatedPayload.validatorRequest($0) != nil },
        validateReply: { WidgetIsolatedPayload.validatorReply($0, to: $1) != nil })
}

public extension IsolatedHelper {
    static let widgetEngine: IsolatedHelper = {
        var limits = IsolatedLimits()
        limits.startupTime = 10
        limits.maximumLossesPerMinute = 8
        return IsolatedHelper(name: "WidgetEngineHelper", operations: [.widgetSend, .widgetEvents, .widgetValidate],
                              maximumConcurrentRequests: 8, limits: limits, completesInOrder: true)
    }()
}
