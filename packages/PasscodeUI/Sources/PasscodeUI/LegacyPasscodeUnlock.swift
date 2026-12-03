import BuildConfig
import TelegramCore

enum LegacyPasscodeUnlockResult: Equatable {
    case rejected
    case accepted(migrated: Bool)
}

func unlockLegacyPasscode(_ passcode: String, challenge: PostboxAccessChallengeData, encryption: AppEncryptionParameters) -> LegacyPasscodeUnlockResult {
    let expected: String
    switch challenge {
    case let .numericalPassword(value), let .plaintextPassword(value):
        expected = value
    default:
        return .rejected
    }
    guard !expected.isEmpty, expected == passcode, !encryption.hasPasscode() else { return .rejected }
    encryption.applyPasscode(AppEncryptionParameters.defaultKey())
    guard encryption.decrypt() != nil else { return .rejected }
    let migrated = encryption.change(passcode) && encryption.hasPasscode() && encryption.decrypt() != nil
    if migrated {
        PasscodeCredentialHooks.shared.passcodeMigrated(passcode, encryption)
    }
    return .accepted(migrated: migrated)
}
