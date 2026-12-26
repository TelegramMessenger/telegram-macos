import Foundation
import LoomCore
import TelegramCore

public struct UserPresenceReading: Equatable {
    public enum Kind: String {
        case online, lastSeen, recently, lastWeek, lastMonth, longAgo
    }

    public let kind: Kind
    public let at: Int32
    public let isHidden: Bool

    public init(kind: Kind, at: Int32 = 0, isHidden: Bool = false) {
        (self.kind, self.at, self.isHidden) = (kind, at, isHidden)
    }

    public var isOnline: Bool { kind == .online }
}

public func readUserPresence(_ presence: TelegramUserPresence, timeDifference: TimeInterval, relativeTo timestamp: Int32) -> UserPresenceReading {
    let hidden = UserPresenceFacts.isHidden(presence)
    switch relativeUserPresenceStatus(presence, timeDifference: timeDifference, relativeTo: timestamp) {
    case .offline: return UserPresenceReading(kind: .longAgo)
    case let .online(until): return UserPresenceReading(kind: .online, at: until, isHidden: hidden)
    case let .lastSeen(seen): return UserPresenceReading(kind: .lastSeen, at: seen)
    case .recently: return UserPresenceReading(kind: .recently, isHidden: hidden)
    case .lastWeek: return UserPresenceReading(kind: .lastWeek, isHidden: hidden)
    case .lastMonth: return UserPresenceReading(kind: .lastMonth, isHidden: hidden)
    }
}

public func readUserPresence(_ presence: EnginePeer.Presence, timeDifference: TimeInterval, relativeTo timestamp: Int32) -> UserPresenceReading {
    readUserPresence(presence._asPresence(), timeDifference: timeDifference, relativeTo: timestamp)
}

public enum UserPresenceFacts {
    public static func word(_ presence: TelegramUserPresence) -> String {
        switch presence.status {
        case .none: return "none"
        case .present: return "present"
        case .recently: return "recently"
        case .lastWeek: return "lastWeek"
        case .lastMonth: return "lastMonth"
        }
    }

    public static func isHidden(_ presence: TelegramUserPresence) -> Bool {
        switch presence.status {
        case let .recently(hidden), let .lastWeek(hidden), let .lastMonth(hidden): return hidden
        case .none, .present: return false
        }
    }

    public static func record(_ presence: TelegramUserPresence?) -> Value {
        guard let presence else { return .null }
        let status = Value.string(word(presence))
        switch presence.status {
        case .none: return .record(["status": status])
        case let .present(until): return .record(["status": status, "timestamp": .int(Int(until))])
        case .recently: return .record(["status": status, "lastActivity": .int(Int(presence.lastActivity)), "hidden": .bool(isHidden(presence))])
        case .lastWeek, .lastMonth: return .record(["status": status, "hidden": .bool(isHidden(presence))])
        }
    }
}
