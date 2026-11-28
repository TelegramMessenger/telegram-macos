import BuildConfig

enum ColdStartLockState: Equatable {
    case unlocked
    case passcode
    case opening
    case unavailable(AppEncryptionStatus)
    case unrecoverable(AppEncryptionStatus)

    init(status: AppEncryptionStatus, passcode: AppPasscodeState) {
        switch status {
        case .ok:
            self = .unlocked
        case .wrongPasscode, .recoveryPending:
            self = passcode == .set ? .passcode : .unavailable(status)
        case .deviceKeyUnavailable, .databaseUnavailable:
            self = .unavailable(status)
        case .deviceKeyMissing, .deviceKeyMismatch, .deviceKeyDamaged, .damaged:
            self = .unrecoverable(status)
        @unknown default:
            self = .unavailable(status)
        }
    }

    var showsPasscodeEntry: Bool {
        return self == .passcode
    }

    var showsLogOutLink: Bool {
        return self == .passcode
    }

    var offersRetry: Bool {
        switch self {
        case .unavailable, .unrecoverable(.damaged):
            return true
        default:
            return false
        }
    }

    var offersQuit: Bool {
        switch self {
        case .opening, .unavailable, .unrecoverable:
            return true
        default:
            return false
        }
    }

    var offersReset: Bool {
        switch self {
        case .unavailable, .unrecoverable:
            return true
        default:
            return false
        }
    }
}

func coldStartEraseNeedsNoPasscodeConfirmation(_ passcode: AppPasscodeState) -> Bool {
    return passcode != .set
}
