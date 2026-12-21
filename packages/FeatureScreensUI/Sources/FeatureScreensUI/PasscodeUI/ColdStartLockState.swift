import BuildConfig

enum ColdStartLockState: Equatable {
    case unlocked, passcode, opening
    case unavailable(AppEncryptionStatus)
    case unrecoverable(AppEncryptionStatus)
    init(status: AppEncryptionStatus, passcode: AppPasscodeState) {
        switch status {
        case .ok: self = .unlocked
        case .wrongPasscode, .recoveryPending: self = passcode == .set ? .passcode : .unavailable(status)
        case .deviceKeyUnavailable, .databaseUnavailable: self = .unavailable(status)
        case .deviceKeyMissing, .deviceKeyMismatch, .deviceKeyDamaged, .damaged:
            self = .unrecoverable(status)
        @unknown default:
            self = .unavailable(status)
        }
    }
}

func coldStartEraseNeedsNoPasscodeConfirmation(_ passcode: AppPasscodeState) -> Bool { passcode != .set }
