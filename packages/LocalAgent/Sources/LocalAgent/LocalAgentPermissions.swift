import Foundation
import LockdownMode

public enum LocalAgentRule: String, Codable, CaseIterable {
    case allow
    case confirm
    case deny
}

public struct LocalAgentPermissions: Codable, Equatable {
    public static var defaultActions: [String: LocalAgentRule] {
        return LocalAgentCatalog.defaultRules
    }
    public static let fileName = "telegram-permissions.json"
    public static let version = 2

    public var enabled: Bool
    public var fullAccess: Bool
    public var actions: [String: LocalAgentRule]
    public var blockedChats: [String]
    public var maxMessages: Int
    public var writeCap: LocalAgentRule?
    public var allowedChats: Set<String>?

    private enum CodingKeys: String, CodingKey {
        case version
        case enabled
        case fullAccess
        case actions
        case blockedChats
        case maxMessages
    }

    public init(enabled: Bool = true, fullAccess: Bool = false, actions: [String: LocalAgentRule] = LocalAgentPermissions.defaultActions, blockedChats: [String] = [], maxMessages: Int = 30) {
        self.enabled = enabled
        self.fullAccess = fullAccess
        self.actions = actions
        self.blockedChats = blockedChats
        self.maxMessages = maxMessages
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        let version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        self.fullAccess = (try container.decodeIfPresent(Bool.self, forKey: .fullAccess) ?? false) && version >= LocalAgentPermissions.version
        let raw = try container.decodeIfPresent([String: String].self, forKey: .actions) ?? [:]
        var actions = LocalAgentPermissions.defaultActions
        for (action, value) in raw {
            actions[action] = LocalAgentRule(rawValue: value) ?? .deny
        }
        self.actions = actions
        self.blockedChats = try container.decodeIfPresent([String].self, forKey: .blockedChats) ?? []
        self.maxMessages = max(1, min(100, try container.decodeIfPresent(Int.self, forKey: .maxMessages) ?? 30))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(LocalAgentPermissions.version, forKey: .version)
        try container.encode(enabled, forKey: .enabled)
        try container.encode(fullAccess, forKey: .fullAccess)
        try container.encode(actions.mapValues(\.rawValue), forKey: .actions)
        try container.encode(blockedChats, forKey: .blockedChats)
        try container.encode(maxMessages, forKey: .maxMessages)
    }

    public static let destructiveActions: Set<String> = [
        "delete_messages", "delete_member_messages", "delete_chat", "clear_history", "clear_call_history",
        "leave_chat", "block_user", "report", "remove_member", "restrict_member", "set_admin", "chat_permissions",
        "set_privacy", "privacy_exceptions", "edit_message", "delete_story", "delete_contact", "delete_folder",
        "revoke_invite_link", "delete_invite_link", "revoke_folder_link", "delete_business_link", "delete_quick_reply",
        "delete_shortcut", "archive_chat", "unpin_all", "auto_delete", "default_auto_delete", "convert_to_supergroup",
        "set_username",
    ]

    public static let lockdownDeniedActions: Set<String> = ["ui_press", "ui_action", "ui_set_value"]

    public var lockdown: Bool?

    public var isLockdown: Bool {
        return lockdown ?? (LockdownMode.effectiveRule(for: .assistant) != .allow)
    }

    private var deniesAssistantAccess: Bool {
        return lockdown == nil && LockdownMode.effectiveRule(for: .assistant) == .never
    }

    public static func lockdownCategory(for action: String, params: [String: Any] = [:]) -> LockdownMode.Category? {
        if action != "clear_call_history", destructiveActions.contains(action) {
            return .destructiveActions
        }
        let operation = (params["action"] as? String)?.lowercased()
        if action == "manage_scheduled" && operation == "cancel" || ["topic_action", "story_albums", "notification_sounds"].contains(action) && operation == "delete" {
            return .destructiveActions
        }
        return nil
    }

    public func isLockdownDenied(_ action: String) -> Bool {
        return enabled && (isLockdown && (deniesAssistantAccess || LocalAgentPermissions.lockdownDeniedActions.contains(action)) || LocalAgentPermissions.lockdownCategory(for: action).map { LockdownMode.effectiveRule(for: $0, scope: .extended) == .never } == true)
    }

    public func rule(for action: String) -> LocalAgentRule {
        guard enabled, LocalAgentPermissions.defaultActions[action] != nil else {
            return .deny
        }
        if deniesAssistantAccess {
            return .deny
        }
        let locked = isLockdown
        if locked, LocalAgentPermissions.lockdownDeniedActions.contains(action) {
            return .deny
        }
        var base: LocalAgentRule
        if fullAccess && !locked {
            base = LocalAgentPermissions.destructiveActions.contains(action) ? .confirm : .allow
        } else {
            base = actions[action] ?? .deny
        }
        if locked, base == .allow, LocalAgentPermissions.isWrite(action) {
            base = .confirm
        }
        if let category = LocalAgentPermissions.lockdownCategory(for: action) {
            switch LockdownMode.effectiveRule(for: category, scope: .extended) {
            case .allow:
                break
            case .ask:
                if base == .allow { base = .confirm }
            case .never:
                return .deny
            }
        }
        guard let writeCap, LocalAgentPermissions.isWrite(action) else {
            return base
        }
        switch (base, writeCap) {
        case (.deny, _), (_, .deny):
            return .deny
        case (.confirm, _), (_, .confirm):
            return .confirm
        default:
            return base
        }
    }

    public func isBlocked(_ chat: LocalAgentChat) -> Bool {
        if let allowedChats, !allowedChats.contains(chat.id) {
            return true
        }
        return isOnBlocklist(chat)
    }

    public func isOnBlocklist(_ chat: LocalAgentChat) -> Bool {
        let blocked = Set(blockedChats.map { $0.lowercased() })
        if blocked.contains(chat.id) {
            return true
        }
        if let username = chat.username?.lowercased(), blocked.contains("@" + username) {
            return true
        }
        return false
    }

    public static let sharedFolderName = "AgentHarness"

    public static var defaultURL: URL {
        let sandboxed = LocalAgentClient.isSandboxed
        let group = sandboxed ? FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: LocalAgentClient.appGroup) : nil
        return folder(override: LocalAgentClient.harnessHomeOverride, sandboxed: sandboxed, group: group, applicationSupport: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]).appendingPathComponent(fileName)
    }

    public static func folder(override: String?, sandboxed: Bool, group: URL?, applicationSupport: URL) -> URL {
        if let override, !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        if sandboxed, let group {
            return group.appendingPathComponent(sharedFolderName, isDirectory: true)
        }
        return applicationSupport.appendingPathComponent(sharedFolderName, isDirectory: true)
    }

    public static func decode(_ object: Any) -> LocalAgentPermissions {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object),
              let permissions = try? JSONDecoder().decode(LocalAgentPermissions.self, from: data) else {
            return LocalAgentPermissions(enabled: false)
        }
        return permissions
    }

    public static func load(from url: URL = LocalAgentPermissions.defaultURL) -> LocalAgentPermissions {
        guard let data = try? Data(contentsOf: url) else {
            return LocalAgentPermissions()
        }
        guard let permissions = try? JSONDecoder().decode(LocalAgentPermissions.self, from: data) else {
            return LocalAgentPermissions(enabled: false)
        }
        return permissions
    }
}
