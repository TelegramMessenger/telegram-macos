enum PasscodeMode: Equatable {
    case install, change, disable
    case walletProtection(enabled: Bool)
    case walletBiometrics(enabled: Bool)
    init?(id: String?, enabled: Bool) {
        switch id {
        case "install": self = .install
        case "change": self = .change
        case "disable": self = .disable
        case "walletProtection": self = .walletProtection(enabled: enabled)
        case "walletBiometrics": self = .walletBiometrics(enabled: enabled)
        default: return nil
        }
    }
}
