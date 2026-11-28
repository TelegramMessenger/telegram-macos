import Foundation

public enum LocalAgentAccessLock: Equatable {
    case pending
    case locked
    case open
}

public enum LocalAgentLockPolicy {
    public static let didChange = Notification.Name("LocalAgentLockPolicy.didChange")
    static let locksWithScreenKey = "local_agent_locks_with_screen"

    public static var locksWithScreen: Bool {
        get {
            return locksWithScreen(in: .standard)
        }
        set {
            setLocksWithScreen(newValue, in: .standard)
        }
    }

    public static func locksWithScreen(in defaults: UserDefaults) -> Bool {
        return defaults.object(forKey: locksWithScreenKey) as? Bool ?? false
    }

    public static func setLocksWithScreen(_ value: Bool, in defaults: UserDefaults) {
        let changed = locksWithScreen(in: defaults) != value
        defaults.set(value, forKey: locksWithScreenKey)
        if changed {
            NotificationCenter.default.post(name: didChange, object: nil)
        }
    }

    public static func access(passcodeEnabled: Bool?, screenLocked: Bool, passcodeLocked: Bool, locksWithScreen: Bool) -> LocalAgentAccessLock {
        if passcodeLocked {
            return .locked
        }
        if screenLocked, passcodeEnabled != false || locksWithScreen {
            return .locked
        }
        return passcodeEnabled == nil ? .pending : .open
    }
}
