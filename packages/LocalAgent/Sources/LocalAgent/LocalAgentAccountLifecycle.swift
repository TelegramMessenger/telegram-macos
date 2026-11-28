import Foundation

public enum LocalAgentAccountLifecycle {
    public static let didRemoveAccounts = Notification.Name("LocalAgentAccountLifecycle.didRemoveAccounts")
    public static let accountsKey = "accounts"

    private static let lock = NSLock()
    private static var gates: [Int64: LocalAgentPasscodeGate] = [:]

    public static func gate(for account: Int64) -> LocalAgentPasscodeGate {
        lock.lock()
        defer { lock.unlock() }
        if let gate = gates[account] {
            return gate
        }
        let gate = LocalAgentPasscodeGate(locked: false)
        gates[account] = gate
        return gate
    }

    public static func accountsRemoved(_ accounts: Set<Int64>?) {
        lock.lock()
        let revoked: [LocalAgentPasscodeGate]
        if let accounts {
            revoked = accounts.compactMap { gates.removeValue(forKey: $0) }
        } else {
            revoked = Array(gates.values)
            gates.removeAll()
        }
        lock.unlock()
        revoked.forEach { $0.setLocked(true) }
        NotificationCenter.default.post(name: didRemoveAccounts, object: nil, userInfo: accounts.map { [accountsKey: $0] })
    }

    public static func removed(_ notification: Notification) -> Set<Int64>? {
        return notification.userInfo?[accountsKey] as? Set<Int64>
    }

    public static func includes(_ notification: Notification, account: Int64) -> Bool {
        return removed(notification).map { $0.contains(account) } ?? true
    }
}
