import Postbox

public struct SlowMode: Equatable {
    public let validUntil: Int32?
    public let timeout: Int32?
    public let sendingIds: [MessageId]

    public init(validUntil: Int32? = nil, timeout: Int32? = nil, sendingIds: [MessageId] = []) {
        self.validUntil = validUntil
        self.timeout = timeout.flatMap { $0 > 0 ? $0 : nil }
        self.sendingIds = sendingIds
    }

    public func withUpdatedValidUntil(_ validUntil: Int32?) -> SlowMode {
        SlowMode(validUntil: validUntil, timeout: timeout, sendingIds: sendingIds)
    }

    public func withUpdatedTimeout(_ timeout: Int32?) -> SlowMode {
        SlowMode(validUntil: validUntil, timeout: timeout, sendingIds: sendingIds)
    }

    public func withUpdatedSendingIds(_ sendingIds: [MessageId]) -> SlowMode {
        SlowMode(validUntil: validUntil, timeout: timeout, sendingIds: sendingIds)
    }

    public var hasLocked: Bool { timeout != nil || !sendingIds.isEmpty }

    public var errorText: String? {
        if let timeout { return slowModeTooltipText(timeout) }
        return sendingIds.isEmpty ? nil : L.slowMode.multipleError
    }
}
