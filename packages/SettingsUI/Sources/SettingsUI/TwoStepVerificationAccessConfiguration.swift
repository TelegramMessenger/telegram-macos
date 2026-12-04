import Foundation
import TelegramCore

public enum TwoStepVerificationUnlockSettingsControllerMode {
    case access(TwoStepVeriticationAccessConfiguration?)
}

public struct PendingEmailState : Equatable {
    public let email: TwoStepVerificationPendingEmail
    public init(email: TwoStepVerificationPendingEmail) {
        self.email = email
    }
}

public enum TwoStepVeriticationAccessConfiguration : Equatable {
    case notSet(pendingEmail: PendingEmailState?)
    case set(hint: String, hasRecoveryEmail: Bool, hasSecureValues: Bool, pendingResetTimestamp: Int32?)

    public init(configuration: TwoStepVerificationConfiguration) {
        switch configuration {
        case let .notSet(pendingEmail):
            self = .notSet(pendingEmail: pendingEmail.flatMap({ PendingEmailState(email: $0) }))
        case let .set(hint, hasRecoveryEmail, _, hasSecureValues, pendingResetTimestamp):
            self = .set(hint: hint, hasRecoveryEmail: hasRecoveryEmail, hasSecureValues: hasSecureValues, pendingResetTimestamp: pendingResetTimestamp)
        }
    }
}
