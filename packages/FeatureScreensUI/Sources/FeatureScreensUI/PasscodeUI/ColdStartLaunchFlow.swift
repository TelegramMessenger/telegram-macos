import BuildConfig
import TelegramCore

public func databaseKeyAfterUnlock(_ encryption: AppEncryptionParameters, unlocked: DeviceSpecificEncryptionParameters) -> DeviceSpecificEncryptionParameters {
    guard unlocked.previousKey == nil, encryption.rotationRequested() else {
        return unlocked
    }
    let began = encryption.beginRotation()
    guard let rotated = encryption.decrypt() else {
        Logger.shared.log("DatabaseKey", "rotation began: \(began), the envelope could not be read again; keeping the unlocked key")
        return unlocked
    }
    let opensUnlocked = rotated.key == unlocked.key && rotated.salt == unlocked.salt
    let keepsUnlocked = rotated.previousKey == unlocked.key && rotated.previousSalt == unlocked.salt
    Logger.shared.log("DatabaseKey", "rotation began: \(began), rotating: \(keepsUnlocked)")
    return opensUnlocked || keepsUnlocked ? rotated : unlocked
}

public final class ColdStartLaunchFlow {
    private let encryption: AppEncryptionParameters
    private let openAccountsMetadata: () -> AppEncryptionStatus
    private let launch: (DeviceSpecificEncryptionParameters) -> AppEncryptionStatus
    private let passcodeAccepted: (String) -> Void
    private var launched = false

    public init(encryption: AppEncryptionParameters, openAccountsMetadata: @escaping () -> AppEncryptionStatus, launch: @escaping (DeviceSpecificEncryptionParameters) -> AppEncryptionStatus, passcodeAccepted: @escaping (String) -> Void) {
        self.encryption = encryption
        self.openAccountsMetadata = openAccountsMetadata
        self.launch = launch
        self.passcodeAccepted = passcodeAccepted
    }

    private func launchOnce(_ unlocked: DeviceSpecificEncryptionParameters) -> AppEncryptionStatus {
        guard !launched else { return .ok }
        let status = launch(unlocked)
        launched = status == .ok
        return status
    }

    public func launchWithoutPasscode() -> Bool {
        guard !launched else { return true }
        guard openAccountsMetadata() == .ok, !encryption.hasPasscode(), let unlocked = encryption.decrypt() else {
            return false
        }
        return launchOnce(unlocked) == .ok
    }

    private func withMetadata(_ body: () -> AppEncryptionStatus) -> AppEncryptionStatus {
        guard !launched else { return .ok }
        let metadata = openAccountsMetadata()
        return metadata == .ok ? body() : metadata
    }

    public func initialStatus() -> AppEncryptionStatus {
        withMetadata { encryption.status() }
    }

    public func retry() -> AppEncryptionStatus {
        guard !launched else { return .ok }
        encryption.retryAccess()
        return withMetadata {
            encryption.applyPasscode(AppEncryptionParameters.defaultKey())
            let status = encryption.status()
            guard status == .ok else {
                return status
            }
            if !encryption.hasPasscode(), let unlocked = encryption.decrypt() {
                return launchOnce(unlocked)
            }
            return encryption.passcodeState() == .set ? .wrongPasscode : .deviceKeyUnavailable
        }
    }

    public func passcodeState() -> AppPasscodeState {
        return launched ? .notSet : encryption.passcodeState()
    }

    public func check(_ passcode: String) -> AppEncryptionStatus {
        guard !launched else { return .ok }
        guard passcode != AppEncryptionParameters.defaultKey() else {
            return .wrongPasscode
        }
        return withMetadata {
            encryption.applyPasscode(passcode)
            if let unlocked = encryption.decrypt() {
                passcodeAccepted(passcode)
                return launchOnce(unlocked)
            }
            let status = encryption.status()
            return status == .ok ? retry() : status
        }
    }
}
