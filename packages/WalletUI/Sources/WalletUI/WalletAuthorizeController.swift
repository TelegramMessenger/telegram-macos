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
}
