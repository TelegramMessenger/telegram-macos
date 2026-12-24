public enum LinuxPasskeyText: Equatable {
    case title, insertKey, touchKey, touchChosenKey, scanFinger, wrongFinger
    case enterPIN(relyingParty: String), pinLabel, wrongPIN(triesLeft: Int), unusualPIN(minimum: Int)
    case chooseAccount(name: String), logIn, otherAccount
    case noAccess, noPINProgram, noPasskey(relyingParty: String), keyFull, pinBlocked, pinPaused, pinMissing, pinExpired, timedOut, failed

    public var english: String {
        switch self {
        case .title: return "Passkey"
        case .insertKey: return "Insert your security key."
        case .touchKey: return "Touch your security key."
        case .touchChosenKey: return "Touch the security key that you want to use."
        case .scanFinger: return "Put your finger on the sensor of your security key."
        case .wrongFinger: return "The security key didn't recognize the finger. Try again."
        case let .enterPIN(relyingParty): return "Enter the PIN of your security key to use a passkey for \(relyingParty)."
        case .pinLabel: return "PIN:"
        case let .wrongPIN(triesLeft): return "Wrong PIN. Tries left: \(triesLeft)."
        case let .unusualPIN(minimum): return "The PIN has \(minimum) to 63 characters."
        case let .chooseAccount(name): return "Log in as \(name)?"
        case .logIn: return "Log in"
        case .otherAccount: return "Other account"
        case .noAccess: return "This user has no access to the security key. Install the udev rules for FIDO devices."
        case .noPINProgram: return "The security key needs its PIN. Install pinentry for your desktop to enter it."
        case let .noPasskey(relyingParty): return "This security key has no passkey for \(relyingParty)."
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
