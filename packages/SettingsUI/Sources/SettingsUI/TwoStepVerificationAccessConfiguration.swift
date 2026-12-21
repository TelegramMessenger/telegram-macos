import TelegramCore

enum TwoStepVeriticationAccessConfiguration : Equatable {
    case notSet(pendingEmail: TwoStepVerificationPendingEmail?)
    case set(hint: String, hasRecoveryEmail: Bool, hasSecureValues: Bool, pendingResetTimestamp: Int32?)

    init(configuration: TwoStepVerificationConfiguration) {
        switch configuration {
        case let .notSet(pendingEmail):
            self = .notSet(pendingEmail: pendingEmail)
        case let .set(hint, hasRecoveryEmail, _, hasSecureValues, pendingResetTimestamp):
            self = .set(hint: hint, hasRecoveryEmail: hasRecoveryEmail, hasSecureValues: hasSecureValues, pendingResetTimestamp: pendingResetTimestamp)
        }
    }
}
