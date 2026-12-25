import Foundation
import PlatformServices
#if os(Linux)
import PlatformLinux
#endif

/// The passkeys of the Linux app: a security key, asked through the notices and the PIN question of the desktop. The texts are the app's own strings.
public enum StartPasskeys {
    #if os(Linux)
    public static func make() -> PlatformPasskeys {
        LinuxPasskeys(text: text)
    }

    /// Looked up when a notice is shown, not when the service is made: the strings of the app are not loaded yet when the services are installed.
    static func text(_ notice: LinuxPasskeyText) -> String {
        switch notice {
        case .title: return L.privacySettings.passkey
        case .insertKey: return L.passkeys.securityKeyInsert
        case .touchKey: return L.passkeys.securityKeyTouch
        case .touchChosenKey: return L.passkeys.securityKeyTouchChosen
        case .scanFinger: return L.passkeys.securityKeyScanFinger
        case .wrongFinger: return L.passkeys.securityKeyWrongFinger
        case let .enterPIN(relyingParty): return L.passkeys.securityKeyEnterPin(relyingParty)
        case .pinLabel: return L.passkeys.securityKeyPinLabel
        case let .wrongPIN(triesLeft): return L.passkeys.securityKeyWrongPin(triesLeft)
        case let .unusualPIN(minimum): return L.passkeys.securityKeyUnusualPin(minimum)
        case let .chooseAccount(name): return L.passkeys.securityKeyChooseAccount(name)
        case .logIn: return L.loginWidget.logIn
        case .otherAccount: return L.passkeys.securityKeyOtherAccount
        case .noAccess: return L.passkeys.securityKeyNoAccess
        case .noPINProgram: return L.passkeys.securityKeyNoPinProgram
        case let .noPasskey(relyingParty): return L.passkeys.securityKeyNoPasskey(relyingParty)
        case .keyFull: return L.passkeys.securityKeyKeyFull
        case .pinBlocked: return L.passkeys.securityKeyPinBlocked
        case .pinPaused: return L.passkeys.securityKeyPinPaused
        case .pinMissing: return L.passkeys.securityKeyPinMissing
        case .pinExpired: return L.passkeys.securityKeyPinExpired
        case .timedOut: return L.passkeys.securityKeyTimedOut
        case .failed: return L.passkeys.securityKeyFailed
        }
    }
    #endif
}
