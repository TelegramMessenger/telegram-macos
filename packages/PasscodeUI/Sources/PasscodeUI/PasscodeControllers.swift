public enum PasscodeMode: Equatable {
    case install
    case change
    case disable
    case walletProtection(enabled: Bool)
    case walletBiometrics(enabled: Bool)
}
