import PlatformServices

public enum LinuxPasskeyText: Equatable {
    case title, insertKey, touchKey, touchChosenKey, scanFinger, wrongFinger
    case enterPIN, pinLabel, wrongPIN(triesLeft: Int), unusualPIN(minimum: Int)
    case chooseAccount(name: String), logIn, otherAccount
    case noAccess, noPINProgram, noPasskey, keyFull, pinBlocked, pinPaused, pinMissing, pinExpired, timedOut, failed

    public func english(for request: PlatformPasskeyClientData) -> String {
        let domain = request.relyingParty, purpose = request.ceremony == .signIn ? "log in to \(domain)" : "create a passkey for \(domain)"
        switch self {
        case .title: return "Passkey"
        case .insertKey: return "Insert your security key to \(purpose)."
        case .touchKey: return "Touch your security key to \(purpose)."
        case .touchChosenKey: return "Touch the security key that you want to use to \(purpose)."
        case .scanFinger: return "Put your finger on the sensor of your security key to \(purpose)."
        case .wrongFinger: return "The security key didn't recognize the finger. Try again to \(purpose)."
        case .enterPIN: return "Enter the PIN of your security key to \(purpose)."
        case .pinLabel: return "PIN:"
        case let .wrongPIN(triesLeft): return "Wrong PIN. Tries left: \(triesLeft)."
        case let .unusualPIN(minimum): return "The PIN has \(minimum) to 63 characters."
        case let .chooseAccount(name): return "Log in to \(domain) as \(name)?"
        case .logIn: return "Log in"
        case .otherAccount: return "Other account"
        case .noAccess: return "This user has no access to the security key. Install the udev rules for FIDO devices."
        case .noPINProgram: return "The security key needs its PIN. Install pinentry for your desktop to enter it."
        case .noPasskey: return "This security key has no passkey for \(domain)."
        case .keyFull: return "The security key has no room for another passkey."
        case .pinBlocked: return "The PIN of the security key is blocked after too many wrong tries. Only a reset of the key helps."
        case .pinPaused: return "Too many wrong PINs. Remove the security key and insert it again."
        case .pinMissing: return "The security key has no PIN yet. Set one first."
        case .pinExpired: return "The security key wants a new PIN. Change it first."
        case .timedOut: return "There was no answer in time."
        case .failed: return "The security key didn't accept the request."
        }
    }
}
