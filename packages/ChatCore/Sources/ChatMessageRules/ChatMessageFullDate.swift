import Foundation
import LoomApp
import TelegramCore

public struct ChatMessageFullDate {
    public enum UntilOnline {
        case none
        case replacesText
        case replacesTime
    }

    private let message: EngineMessage
    private let timeDifference: TimeInterval
    private let untilOnline: UntilOnline
    private let signature: String?
    private let editDate: Int32?
    private let includesForward: Bool
    private let edited: Bool
    public var autoDeleteIn: String?

    public init(_ message: EngineMessage, timeDifference: TimeInterval, untilOnline: UntilOnline = .none, signature: String?, editDate: Int32?, includesForward: Bool = true) {
        self.message = message
        self.timeDifference = timeDifference
        self.untilOnline = message.timestamp == scheduleWhenOnlineTimestamp ? untilOnline : .none
        self.signature = signature
        self.editDate = editDate
        self.includesForward = includesForward
        edited = message.attributes.contains { ($0 as? EditedMessageAttribute)?.isHidden == false }
    }

    public var facts: Value {
        var record: [String: Value] = [
            "timestamp": .int(Int(message.timestamp)),
            "timeDifference": .double(timeDifference),
            "untilOnline": .bool(untilOnline == .replacesText),
            "untilOnlineTime": .bool(untilOnline == .replacesTime),
            "edited": .bool(edited),
            "cloud": .bool(message.id.namespace == Namespaces.Message.Cloud),
            "imported": .bool(message.forwardInfo?.flags.contains(.isImported) == true)
        ]
        record["signature"] = signature.map(Value.string)
        record["editDate"] = editDate.map { .int(Int($0)) }
        if includesForward { record["forwardDate"] = message.forwardInfo.map { .int(Int($0.date)) } }
        record["autoDeleteIn"] = autoDeleteIn.map(Value.string)
        return .record(LoomRecord(record))
    }
}
