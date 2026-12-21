public enum WalletUIPasscodeVerification {
    case authorized
    case invalidCode
    case cooldown(Int)
    case unavailable
    case cancelled
}

struct WalletUIAuthorizationPrompt {
    let verify: (String, @escaping (WalletUIPasscodeVerification) -> Void) -> Void
    let authenticateBiometrics: ((@escaping (WalletUIPasscodeVerification) -> Void) -> Void)?

    init(verify: @escaping (String, @escaping (WalletUIPasscodeVerification) -> Void) -> Void, authenticateBiometrics: ((@escaping (WalletUIPasscodeVerification) -> Void) -> Void)?) {
        self.verify = verify
        self.authenticateBiometrics = authenticateBiometrics
    }
}
