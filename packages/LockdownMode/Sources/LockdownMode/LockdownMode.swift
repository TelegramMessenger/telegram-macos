import Foundation

public enum LockdownMode {
    public enum Rule: String, CaseIterable {
        case allow
        case ask
        case never

        public func isStricter(than other: Rule) -> Bool {
            let strictness: [Rule] = [.allow, .ask, .never]
            return strictness.firstIndex(of: self)! > strictness.firstIndex(of: other)!
        }
    }

    public enum Scope {
        case baseline
        case extended
    }

    public enum Category: String, CaseIterable {
        case nonContactChats
        case bots
        case media
        case automaticMedia
        case riskyFiles
        case links
        case miniApps
        case webEmbeds
        case webPayments
        case advancedWebFeatures
        case rareImageFormats
        case destructiveActions
        case assistant

        public var supportedRules: [Rule] {
            switch self {
            case .automaticMedia, .webEmbeds, .webPayments, .advancedWebFeatures, .rareImageFormats:
                return [.allow, .never]
            default:
                return [.allow, .ask, .never]
            }
        }

        public var defaultRule: Rule {
            switch self {
            case .bots, .webEmbeds:
                return .allow
            case .automaticMedia, .webPayments, .advancedWebFeatures, .rareImageFormats:
                return .never
            default:
                return .ask
            }
        }

        var key: String {
            return "lockdown_mode_rule_" + rawValue
        }
    }

    public static let changed = Notification.Name("LockdownModeChanged")
    static let key = "lockdown_mode_enabled"
    static let nonContactKey = "lockdown_mode_confirm_non_contact_chats"
    static var defaults: UserDefaults = .standard

    public static var isEnabled: Bool {
        get {
            return defaults.bool(forKey: key)
        }
        set {
            guard newValue != isEnabled else {
                return
            }
            defaults.set(newValue, forKey: key)
            NotificationCenter.default.post(name: changed, object: nil, userInfo: ["enabled": newValue])
        }
    }

    public static var confirmNonContactChats: Bool {
        get { rule(for: .nonContactChats) != .allow }
        set { setRule(newValue ? .ask : .allow, for: .nonContactChats) }
    }

    public static var requiresNonContactChatConfirmation: Bool {
        return effectiveRule(for: .nonContactChats) == .ask
    }

    public static var requiresChatAuthorization: Bool {
        return requiresChatAuthorization(scope: .baseline)
    }

    public static func requiresChatAuthorization(scope: Scope) -> Bool {
        return effectiveRule(for: .nonContactChats, scope: scope) != .allow || effectiveRule(for: .bots, scope: scope) != .allow
    }

    public static func rule(for category: Category) -> Rule {
        if let stored = defaults.object(forKey: category.key) {
            guard let raw = stored as? String, let rule = Rule(rawValue: raw), category.supportedRules.contains(rule) else {
                return category.defaultRule
            }
            return rule
        }
        if category == .nonContactChats {
            let rule: Rule = defaults.object(forKey: nonContactKey) as? Bool == false ? .allow : .ask
            defaults.set(rule.rawValue, forKey: category.key)
            return rule
        }
        return category.defaultRule
    }

    public static func effectiveRule(for category: Category, scope: Scope = .baseline) -> Rule {
        guard isEnabled else { return .allow }
        let rule = rule(for: category)
        switch scope {
        case .baseline:
            return rule
        case .extended:
            return rule.isStricter(than: category.defaultRule) ? rule : .allow
        }
    }

    public static func authorize(_ category: Category, scope: Scope = .baseline, confirm: (@escaping (Bool) -> Void) -> Void, blocked: () -> Void, completion: @escaping (Bool) -> Void) {
        switch effectiveRule(for: category, scope: scope) {
        case .allow:
            completion(true)
        case .ask:
            confirm { confirmed in
                completion(confirmed && effectiveRule(for: category, scope: scope) != .never)
            }
        case .never:
            blocked()
            completion(false)
        }
    }

    public static func setRule(_ rule: Rule, for category: Category) {
        guard category.supportedRules.contains(rule), rule != self.rule(for: category) else {
            return
        }
        defaults.set(rule.rawValue, forKey: category.key)
        if category == .nonContactChats {
            defaults.set(rule != .allow, forKey: nonContactKey)
        }
        NotificationCenter.default.post(name: changed, object: nil, userInfo: ["enabled": isEnabled])
    }

    public static func observe(_ handler: @escaping (Bool) -> Void) -> NSObjectProtocol {
        return NotificationCenter.default.addObserver(forName: changed, object: nil, queue: .main) { _ in
            handler(isEnabled)
        }
    }
}
