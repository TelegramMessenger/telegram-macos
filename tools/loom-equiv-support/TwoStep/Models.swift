public struct TwoStepVerificationPendingEmail: Equatable {
    let pattern: String
    let codeLength: Int32?
}

public enum TwoStepVerificationConfiguration {
    case notSet(pendingEmail: TwoStepVerificationPendingEmail?)
    case set(hint: String, hasRecoveryEmail: Bool, pendingEmail: TwoStepVerificationPendingEmail?, hasSecureValues: Bool, pendingResetTimestamp: Int32?)
}

enum UpdateTwoStepVerificationPasswordResult {
    case none
    case password(password: String, pendingEmail: TwoStepVerificationPendingEmail?)
}

struct TwoStepVerificationSettings {
    let email: String
    let secureSecret: Bool?
}
