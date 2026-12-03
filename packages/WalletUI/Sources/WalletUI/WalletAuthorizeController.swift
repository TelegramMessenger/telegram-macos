import Cocoa
import InputDataUI
import LoomCore
import TelegramTheme
import TGUIKit

public enum WalletUIPasscodeVerification {
    case authorized
    case invalidCode
    case cooldown(Int)
    case unavailable
    case cancelled
}

public struct WalletUIAuthorizationPrompt {
    public let verify: (String, @escaping (WalletUIPasscodeVerification) -> Void) -> Void
    public let authenticateBiometrics: ((@escaping (WalletUIPasscodeVerification) -> Void) -> Void)?

    public init(verify: @escaping (String, @escaping (WalletUIPasscodeVerification) -> Void) -> Void, authenticateBiometrics: ((@escaping (WalletUIPasscodeVerification) -> Void) -> Void)?) {
        self.verify = verify
        self.authenticateBiometrics = authenticateBiometrics
    }
}

@available(macOS 10.15, *)
final class WalletAuthorizeLoomModalController: WalletLoomModalController {
    static func closeGlassAppearance(_ theme: TelegramPresentationTheme) -> Value {
        .string(theme.colors.listBackground.lightness < 0.5 ? "dark" : "light")
    }

    override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        if let theme = theme as? TelegramPresentationTheme {
            screen.set("closeGlassAppearance", Self.closeGlassAppearance(theme))
        }
    }
}
