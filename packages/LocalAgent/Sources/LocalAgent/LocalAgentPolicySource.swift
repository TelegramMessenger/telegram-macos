import Foundation

extension LocalAgentRule {
    var strictness: Int {
        switch self {
        case .deny:
            return 0
        case .confirm:
            return 1
        case .allow:
            return 2
        }
    }

    static func stricter(_ left: LocalAgentRule, _ right: LocalAgentRule) -> LocalAgentRule {
        return left.strictness <= right.strictness ? left : right
    }
}

extension LocalAgentPermissions {
    public func meet(_ other: LocalAgentPermissions) -> LocalAgentPermissions {
        var result = self
        result.enabled = enabled && other.enabled
        result.fullAccess = fullAccess && other.fullAccess
        for action in Set(actions.keys).union(other.actions.keys) {
            result.actions[action] = LocalAgentRule.stricter(actions[action] ?? .deny, other.actions[action] ?? .deny)
        }
        let blocked = Set(blockedChats.map { $0.lowercased() })
        result.blockedChats = blockedChats + other.blockedChats.filter { !blocked.contains($0.lowercased()) }
        result.maxMessages = min(maxMessages, other.maxMessages)
        return result
    }

    public func cappedToAsk() -> LocalAgentPermissions {
        var result = self
        result.fullAccess = false
        for (action, rule) in actions where rule == .allow {
            result.actions[action] = .confirm
        }
        return result
    }
}

public final class LocalAgentPolicySource {
    public static let shared = LocalAgentPolicySource()

    private let lock = NSLock()
    private var fromDictator: LocalAgentPermissions?

    public init() {
    }

    public func note(_ policy: LocalAgentPermissions?) {
        guard let policy else { return }
        lock.lock()
        fromDictator = policy
        lock.unlock()
    }

    public func current(file: LocalAgentPermissions) -> LocalAgentPermissions {
        lock.lock()
        let trusted = fromDictator
        lock.unlock()
        guard let trusted else {
            return file.cappedToAsk()
        }
        return trusted.meet(file)
    }

    public func current() -> LocalAgentPermissions {
        return current(file: LocalAgentPermissions.load())
    }
}
