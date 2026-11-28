import Foundation
import Localization

public struct LocalAgentUpload: Equatable {
    public static let maximumBytes = 40 * 1024 * 1024

    public let name: String
    public let mimeType: String
    public let data: Data

    public init(name: String, mimeType: String, data: Data) {
        self.name = name
        self.mimeType = mimeType
        self.data = data
    }
}

public struct LocalAgentTask: Equatable {
    public enum Status: String {
        case running
        case finished
        case failed
        case stopped
    }

    public let id: Int
    public let title: String
    public let status: Status
    public let seconds: Int
    public let chat: String
    public let result: String?

    public init(id: Int, title: String, status: Status, seconds: Int, chat: String, result: String?) {
        self.id = id
        self.title = title
        self.status = status
        self.seconds = seconds
        self.chat = chat
        self.result = result
    }

    public init?(_ object: [String: Any]) {
        guard let id = (object["id"] as? NSNumber)?.intValue, let title = object["title"] as? String, let status = (object["status"] as? String).flatMap(Status.init) else {
            return nil
        }
        self.init(id: id, title: title, status: status, seconds: (object["seconds"] as? NSNumber)?.intValue ?? 0, chat: object["chat"] as? String ?? "", result: object["result"] as? String)
    }

    public func belongs(toAccount account: Int64) -> Bool {
        return AIAssistantConversation.parse(chatKey: chat)?.account == account
    }
}

public struct LocalAgentAutomation: Equatable {
    public enum Kind: String {
        case watch
        case schedule
    }

    public let id: Int
    public let kind: Kind
    public let title: String
    public let instructions: String
    public let everyMinutes: Int
    public let paused: Bool
    public let nextRun: Date?
    public let lastResult: String?
    public let chatKey: String
    public let agent: Int?

    public init(id: Int, kind: Kind, title: String, instructions: String, everyMinutes: Int, paused: Bool, nextRun: Date?, lastResult: String?, chatKey: String, agent: Int? = nil) {
        self.agent = agent
        self.id = id
        self.kind = kind
        self.title = title
        self.instructions = instructions
        self.everyMinutes = everyMinutes
        self.paused = paused
        self.nextRun = nextRun
        self.lastResult = lastResult
        self.chatKey = chatKey
    }

    public init?(_ object: [String: Any]) {
        guard let id = (object["id"] as? NSNumber)?.intValue, let kind = (object["kind"] as? String).flatMap(Kind.init), let title = object["title"] as? String else {
            return nil
        }
        self.init(id: id, kind: kind, title: title, instructions: object["instructions"] as? String ?? "", everyMinutes: (object["every_minutes"] as? NSNumber)?.intValue ?? 0, paused: object["paused"] as? Bool ?? false, nextRun: (object["next_run"] as? String).flatMap { ISO8601DateFormatter().date(from: $0) }, lastResult: object["last_result"] as? String, chatKey: object["chat_key"] as? String ?? "", agent: (object["agent"] as? NSNumber)?.intValue)
    }

    public func belongs(toAccount account: Int64) -> Bool {
        return AIAssistantConversation.parse(chatKey: chatKey)?.account == account
    }

    public var schedule: String {
        if paused {
            return strings().localAgentHarnessModelsPaused
        }
        if everyMinutes > 0 {
            if everyMinutes % 1440 == 0 {
                return everyMinutes == 1440 ? strings().localAgentHarnessModelsDaily : strings().localAgentHarnessModelsEveryDaysOther(everyMinutes / 1440)
            }
            if everyMinutes % 60 == 0 {
                return strings().localAgentHarnessModelsEveryHoursOther(everyMinutes / 60)
            }
            return strings().localAgentHarnessModelsEveryMinutesOther(everyMinutes)
        }
        guard let nextRun else {
            return ""
        }
        let formatter = DateFormatter()
        formatter.dateStyle = Calendar.current.isDateInToday(nextRun) ? .none : .short
        formatter.timeStyle = .short
        return formatter.string(from: nextRun)
    }
}

public struct LocalAgentAvatar: Equatable {
    public static let palettes = 12
    public static let shapes = 6
    public static let animals = ["🦊", "🐼", "🐨", "🐯", "🦁", "🐸", "🐵", "🐧", "🦉", "🐙", "🦄", "🐝", "🐢", "🦋", "🐳", "🦖", "🐰", "🐻", "🦝", "🐶", "🐱", "🦜", "🦒", "🦔"]
    public static let groupEmoji = ["🫧", "🪐", "🌈", "🎪", "🧩", "🚀", "🌋", "🎡"]

    public let emoji: String
    public let palette: Int
    public let shape: Int

    public init(emoji: String, palette: Int, shape: Int) {
        self.emoji = emoji
        self.palette = min(max(palette, 0), LocalAgentAvatar.palettes - 1)
        self.shape = min(max(shape, 0), LocalAgentAvatar.shapes - 1)
    }

    public init?(_ value: Any?) {
        guard let object = value as? [String: Any], let emoji = object["emoji"] as? String, !emoji.isEmpty else {
            return nil
        }
        self.init(emoji: emoji, palette: (object["palette"] as? NSNumber)?.intValue ?? 0, shape: (object["shape"] as? NSNumber)?.intValue ?? 0)
    }

    public static func `default`(for id: Int, group: Bool) -> LocalAgentAvatar {
        let emoji = group ? groupEmoji : animals
        let id = id.magnitude
        return LocalAgentAvatar(emoji: emoji[Int((id &* 7) % UInt(emoji.count))], palette: Int(id % UInt(palettes)), shape: Int((id / 3) % UInt(shapes)))
    }

    public var json: [String: Any] {
        return ["emoji": emoji, "palette": palette, "shape": shape]
    }
}

public struct LocalAgentCustomAgent: Equatable {
    public let id: Int
    public let name: String
    public let instructions: String
    public let speed: String
    public let created: Date?
    public let avatar: LocalAgentAvatar
    public let role: String
    public let routines: Int

    public init(id: Int, name: String, instructions: String, speed: String = "auto", created: Date? = nil, avatar: LocalAgentAvatar? = nil, role: String = "", routines: Int = 0) {
        self.id = id
        self.name = name
        self.instructions = instructions
        self.speed = speed
        self.created = created
        self.avatar = avatar ?? LocalAgentAvatar.default(for: id, group: false)
        self.role = role
        self.routines = routines
    }

    public init?(_ object: [String: Any]) {
        guard let id = (object["id"] as? NSNumber)?.intValue, let name = object["name"] as? String else {
            return nil
        }
        self.init(id: id, name: name, instructions: object["instructions"] as? String ?? "", speed: (object["speed"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "auto", created: (object["created"] as? String).flatMap { ISO8601DateFormatter().date(from: $0) }, avatar: LocalAgentAvatar(object["avatar"]), role: object["role"] as? String ?? "", routines: (object["routines"] as? NSNumber)?.intValue ?? 0)
    }
}

public struct LocalAgentHook: Equatable {
    public let id: Int
    public let event: String
    public let title: String
    public let instructions: String
    public let chats: [Int64]?
    public let paused: Bool
    public let runs: Int
    public let agent: Int?
    public let lastRun: Date?

    public init(id: Int, event: String, title: String, instructions: String, chats: [Int64]?, paused: Bool, runs: Int, agent: Int?, lastRun: Date? = nil) {
        self.id = id
        self.event = event
        self.title = title
        self.instructions = instructions
        self.chats = chats
        self.paused = paused
        self.runs = runs
        self.agent = agent
        self.lastRun = lastRun
    }

    public init?(_ object: [String: Any]) {
        guard let id = (object["id"] as? NSNumber)?.intValue, let event = object["event"] as? String, !event.isEmpty else {
            return nil
        }
        self.init(id: id, event: event, title: object["title"] as? String ?? "", instructions: object["instructions"] as? String ?? "", chats: (object["chats"] as? [Any])?.compactMap { Int64("\($0)") }, paused: object["paused"] as? Bool ?? false, runs: (object["runs"] as? NSNumber)?.intValue ?? 0, agent: (object["agent"] as? NSNumber)?.intValue, lastRun: (object["last_run"] as? String).flatMap { ISO8601DateFormatter().date(from: $0) })
    }

    public var appEvent: LocalAgentAppHook.Event? {
        return LocalAgentAppHook.Event(rawValue: event)
    }
}

public enum LocalAgentRoutine: Equatable {
    case automation(LocalAgentAutomation)
    case hook(LocalAgentHook)

    public init?(_ object: [String: Any]) {
        if object["type"] as? String == "hook" {
            guard let hook = LocalAgentHook(object) else {
                return nil
            }
            self = .hook(hook)
        } else {
            guard let automation = LocalAgentAutomation(object) else {
                return nil
            }
            self = .automation(automation)
        }
    }

    public var title: String {
        switch self {
        case let .automation(automation):
            return automation.title
        case let .hook(hook):
            return hook.title
        }
    }

    public var agent: Int? {
        switch self {
        case let .automation(automation):
            return automation.agent
        case let .hook(hook):
            return hook.agent
        }
    }

    public var paused: Bool {
        switch self {
        case let .automation(automation):
            return automation.paused
        case let .hook(hook):
            return hook.paused
        }
    }
}

public struct LocalAgentGroup: Equatable {
    public static let maximum = 20
    public static let maximumMembers = 8

    public let id: Int
    public let name: String
    public let members: [Int]
    public let discuss: Bool
    public let summary: Bool
    public let avatar: LocalAgentAvatar
    public let created: Date?

    public init(id: Int, name: String, members: [Int], discuss: Bool = false, summary: Bool = false, avatar: LocalAgentAvatar? = nil, created: Date? = nil) {
        self.id = id
        self.name = name
        self.members = members
        self.discuss = discuss
        self.summary = summary
        self.avatar = avatar ?? LocalAgentAvatar.default(for: id, group: true)
        self.created = created
    }

    public init?(_ object: [String: Any]) {
        guard let id = (object["id"] as? NSNumber)?.intValue, let name = object["name"] as? String else {
            return nil
        }
        self.init(id: id, name: name, members: (object["members"] as? [NSNumber])?.map(\.intValue) ?? [], discuss: object["discuss"] as? Bool ?? false, summary: object["summary"] as? Bool ?? false, avatar: LocalAgentAvatar(object["avatar"]), created: (object["created"] as? String).flatMap { ISO8601DateFormatter().date(from: $0) })
    }

    public var lead: Int? {
        return members.first
    }
}

public struct LocalAgentRemovedAgent: Equatable {
    public let automations: Int
    public let hooks: Int
    public let groups: [Int]

    public init(automations: Int = 0, hooks: Int = 0, groups: [Int] = []) {
        self.automations = automations
        self.hooks = hooks
        self.groups = groups
    }

    public init(_ object: [String: Any]?) {
        self.init(automations: (object?["automations"] as? NSNumber)?.intValue ?? 0, hooks: (object?["hooks"] as? NSNumber)?.intValue ?? 0, groups: (object?["groups"] as? [NSNumber])?.map(\.intValue) ?? [])
    }
}
