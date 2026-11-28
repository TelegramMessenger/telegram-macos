import Foundation

extension Harness {
    public static let lockdownChanged = Notification.Name("HarnessLockdownChanged")

    public var isLockdown: Bool {
        stateLock.lock()
        if let value = lockdownValue {
            stateLock.unlock()
            return value
        }
        stateLock.unlock()
        let value = (try? loadConfig())?.lockdown ?? false
        guard activeSeal?.canVerify ?? true else {
            return value
        }
        stateLock.lock()
        if lockdownValue == nil {
            lockdownValue = value
        }
        let current = lockdownValue ?? value
        stateLock.unlock()
        return current
    }

    public func setLockdown(_ enabled: Bool, source: String) -> Result<Bool, HarnessFailure> {
        do {
            let changed = try changeConfig({ $0.applyLockdown(enabled) }, afterSave: { [self] config in
                stateLock.lock()
                lockdownValue = config.lockdown
                stateLock.unlock()
            })
            guard changed else {
                return .success(false)
            }
            journal.log("config", "Lockdown Mode \(enabled ? "on" : "off") (from \(source)); the VM restarts \(enabled ? "without internet" : "with its previous settings") once the agent is idle")
            NotificationCenter.default.post(name: Harness.lockdownChanged, object: self, userInfo: ["enabled": enabled])
            pushSecrets()
            restartWhenIdle(reason: enabled ? "Lockdown Mode turned on" : "Lockdown Mode turned off")
            return .success(true)
        } catch {
            return .failure(HarnessFailure(error))
        }
    }

    public var lockdownStatus: [String: Any] {
        let on = isLockdown
        stateLock.lock()
        let restarting = pendingRestart != nil
        stateLock.unlock()
        return ["enabled": on, "restarting": on && restarting, "disabled": on ? LockdownPolicy.disabledSummary : []]
    }
}
