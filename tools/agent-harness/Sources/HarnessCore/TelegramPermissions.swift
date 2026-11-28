import CryptoKit
import Foundation

public struct TelegramPermissions: Equatable {
    public static let rules: Set<String> = ["allow", "confirm", "deny"]
    public static let defaultActions: [String: String] = TelegramCatalog.defaultRules
    public static let version = 2

    public var enabled = true
    public var fullAccess = false
    public var actions = TelegramPermissions.defaultActions
    public var blockedChats: [String] = []
    public var maxMessages = 30

    public init() {
    }

    public static func load(from url: URL) throws -> TelegramPermissions {
        let permissions = try loadUnsealed(from: url)
        guard let seal = StateSeal.current else {
            return permissions
        }
        return seal.resolve(permissions, at: url) { try? $0.save(to: url) }
    }

    public static func loadUnsealed(from url: URL) throws -> TelegramPermissions {
        var permissions = TelegramPermissions()
        guard let data = try? Data(contentsOf: url) else {
            return permissions
        }
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw HarnessError.invalidArgument("\(url.path) is not a JSON object")
        }
        permissions.enabled = object["enabled"] as? Bool ?? true
        permissions.fullAccess = object["fullAccess"] as? Bool == true && (object["version"] as? Int ?? 1) >= TelegramPermissions.version
        for (action, rule) in object["actions"] as? [String: String] ?? [:] {
            permissions.actions[action] = rule
        }
        permissions.blockedChats = object["blockedChats"] as? [String] ?? []
        permissions.maxMessages = object["maxMessages"] as? Int ?? 30
        return permissions
    }

    public var json: [String: Any] {
        ["version": TelegramPermissions.version, "enabled": enabled, "fullAccess": fullAccess, "actions": actions, "blockedChats": blockedChats, "maxMessages": maxMessages]
    }

    public static func policyVersion(from url: URL) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: policy(from: url), options: [.sortedKeys])) ?? Data()
        return SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    public static func policy(from url: URL) -> [String: Any] {
        guard let permissions = try? load(from: url) else {
            return ["enabled": false]
        }
        return permissions.json
    }

    public func save(to url: URL, mirror: URL? = nil) throws {
        let data = try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: url, options: .atomic)
        chmod(url.path, 0o600)
        StateSeal.current?.didWrite(self, at: url)
        if let mirror {
            TelegramPermissions.write(data, to: mirror)
        }
    }

    @discardableResult
    public static func mirror(from url: URL, to mirror: URL?) -> Bool {
        guard let mirror, let permissions = try? load(from: url), let data = try? JSONSerialization.data(withJSONObject: permissions.json, options: [.prettyPrinted, .sortedKeys]) else {
            return false
        }
        return write(data, to: mirror)
    }

    @discardableResult
    private static func write(_ data: Data, to url: URL) -> Bool {
        if (try? Data(contentsOf: url)) == data {
            return true
        }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            chmod(url.path, 0o600)
            return true
        } catch {
            return false
        }
    }

    private static let changeLock = NSLock()

    @discardableResult
    public static func change(at url: URL, mirror: URL? = nil, _ body: (inout TelegramPermissions) throws -> Void) throws -> TelegramPermissions {
        try StateSeal.refuseWhileLocked(url)
        changeLock.lock()
        defer { changeLock.unlock() }
        var permissions = try load(from: url)
        try body(&permissions)
        try permissions.save(to: url, mirror: mirror)
        return permissions
    }

    public mutating func apply(_ arguments: [String]) throws {
        switch arguments.first {
        case "set":
            guard arguments.count == 3, TelegramPermissions.defaultActions[arguments[1]] != nil, TelegramPermissions.rules.contains(arguments[2]) else {
                throw HarnessError.invalidArgument("usage: permissions set <\(TelegramPermissions.defaultActions.keys.sorted().joined(separator: "|"))> <allow|confirm|deny>")
            }
            actions[arguments[1]] = arguments[2]
        case "block", "unblock":
            guard arguments.count == 2 else {
                throw HarnessError.invalidArgument("usage: permissions \(arguments[0]) <chat id or @username>")
            }
            let chat = arguments[1].lowercased()
            blockedChats.removeAll { $0.lowercased() == chat }
            if arguments[0] == "block" {
                blockedChats.append(chat)
            }
        case "full-access":
            guard arguments.count == 2, ["on", "off"].contains(arguments[1]) else {
                throw HarnessError.invalidArgument("usage: permissions full-access on|off")
            }
            fullAccess = arguments[1] == "on"
        case "enable":
            enabled = true
        case "disable":
            enabled = false
        case "max-messages":
            guard arguments.count == 2, let value = Int(arguments[1]), (1 ... 100).contains(value) else {
                throw HarnessError.invalidArgument("usage: permissions max-messages <1-100>")
            }
            maxMessages = value
        case "reset":
            self = TelegramPermissions()
        default:
            throw HarnessError.invalidArgument("usage: permissions show|set|full-access|block|unblock|enable|disable|max-messages|reset")
        }
    }

    public static let fullAccessSummary = "on (what you ask for runs without asking, sending included; deleting, editing, blocking, leaving chats, privacy and admin changes and starting a live location share still ask, and so does anything a hook or an automation writes)"

    public var summary: String {
        var lines = ["Telegram actions for the agent: \(enabled ? "enabled" : "disabled")"]
        lines.append("Full access: \(fullAccess ? TelegramPermissions.fullAccessSummary : "off (rules below)")")
        for action in fullAccess ? [] : actions.keys.sorted() {
            lines.append("  \(action.padding(toLength: 17, withPad: " ", startingAt: 0)) \(actions[action] ?? "deny")")
        }
        lines.append("Blocked chats: \(blockedChats.isEmpty ? "none" : blockedChats.joined(separator: ", "))")
        lines.append("Always protected: secret chats, Telegram service notifications (777000)")
        lines.append("Max messages per read: \(maxMessages)")
        return lines.joined(separator: "\n")
    }
}
