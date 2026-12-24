import Foundation
import LoomCore
import Postbox
import TelegramCore

public struct ChatMessageFullDate {
    public enum UntilOnline {
        case none
        case replacesText
        case replacesTime
    }

    public let timestamp: Int32
    public let timeDifference: TimeInterval
    public let untilOnline: Bool
    public let untilOnlineTime: Bool
    public let signature: String?
    public let editDate: Int32?
    public let forwardDate: Int32?
    public let edited: Bool
    public let cloud: Bool
    public var autoDeleteIn: String?

    public init(_ message: Message, timeDifference: TimeInterval, untilOnline: UntilOnline = .none, signature: String?, editDate: Int32?, includesForward: Bool = true) {
        let scheduledUntilOnline = message.timestamp == scheduleWhenOnlineTimestamp
        timestamp = message.timestamp
        self.timeDifference = timeDifference
        self.untilOnline = scheduledUntilOnline && untilOnline == .replacesText
        untilOnlineTime = scheduledUntilOnline && untilOnline == .replacesTime
        self.signature = signature
        self.editDate = editDate
        forwardDate = includesForward ? message.forwardInfo?.date : nil
        edited = message.attributes.contains { ($0 as? EditedMessageAttribute)?.isHidden == false }
        cloud = message.id.namespace == Namespaces.Message.Cloud
    }

    public var facts: Value {
        var record: [String: Value] = [
            "timestamp": .int(Int(timestamp)),
            "timeDifference": .double(timeDifference),
            "untilOnline": .bool(untilOnline),
            "untilOnlineTime": .bool(untilOnlineTime),
            "edited": .bool(edited),
            "cloud": .bool(cloud)
        ]
        record["signature"] = signature.map(Value.string)
        record["editDate"] = editDate.map { .int(Int($0)) }
        record["forwardDate"] = forwardDate.map { .int(Int($0)) }
        record["autoDeleteIn"] = autoDeleteIn.map(Value.string)
        return .record(LoomRecord(record))
    }
}
