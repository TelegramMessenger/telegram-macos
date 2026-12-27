import LoomCore
import TelegramCore

enum TwoStepVeriticationAccessConfiguration : Equatable {
    case notSet(pendingEmail: TwoStepVerificationPendingEmail?)
    case set(hint: String, hasRecoveryEmail: Bool, hasSecureValues: Bool, pendingResetTimestamp: Int32?)

    var record: Value {
        switch self {
        case let .notSet(pending): return ["set": false, "pendingEmail": LoomPasswordFlow.email(pending)]
        case let .set(hint, recovery, secure, reset): return ["set": true, "hint": .string(hint), "hasRecoveryEmail": .bool(recovery),
                    "hasSecureValues": .bool(secure), "resetAt": reset.map { .int(Int($0)) } ?? .null]
        }
    }

    init(configuration: TwoStepVerificationConfiguration) {
        switch configuration {
        case let .notSet(pendingEmail):
            self = .notSet(pendingEmail: pendingEmail)
        case let .set(hint, hasRecoveryEmail, _, hasSecureValues, pendingResetTimestamp):
            self = .set(hint: hint, hasRecoveryEmail: hasRecoveryEmail, hasSecureValues: hasSecureValues, pendingResetTimestamp: pendingResetTimestamp)
        }
    }
}
