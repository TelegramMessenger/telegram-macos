import Cocoa
import InputDataUI
import LoomCore
import LoomTelegram
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TGUIKit

public extension AppAction where Input == Void, Output == Signal<Bool, NoError> {
    static var walletAppPasslock: Self { .init("wallet.appPasslock") }
}

public extension AppAction where Input == Void, Output == Void {
    static var walletOpenTonEarnings: Self { .init("wallet.openTonEarnings") }
}

public extension AppAction where Input == (StarGift.UniqueGift, String), Output == Void {
    static var walletOpenGiftVariants: Self { .init("wallet.openGiftVariants") }
}

public enum WalletLoomScreens {
    public static func register() {
        if #available(macOS 10.15, *) {
            LoomScreenRegistry.registerScreen("wallet.authorize", bundle: .module) { environment, arguments in
                guard let prompt = arguments.native("prompt", as: WalletUIAuthorizationPrompt.self) else {
                    return nil
                }
                let walletEnvironment = walletLoomEnvironment(environment)
                let authorizeEnvironment = walletEnvironment.derived {
                    var context = walletEnvironment.refresh()
                    context.theme.colors["fieldCaret"] = context.theme.colors["text"]
                    let makeControl = context.makeNativeControl
                    context.makeNativeControl = { element, changed in
                        let control = makeControl?(element, changed)
                        if element.style.id == "passcode", let input = control as? LoomMutableTextInput {
                            input.allowsTextMutation = { [weak element] in element?.style.disabled == false }
                        }
                        return control
                    }
                    return context
                }
                return LoomScreenConfiguration(
                    environment: authorizeEnvironment,
                    state: [
                        "touchId": .bool(prompt.authenticateBiometrics != nil),
                        "closeGlassAppearance": WalletAuthorizeLoomModalController.closeGlassAppearance(theme),
                    ],
                    libraries: WalletAuthorizeLoomLibrary.make(prompt: prompt),
                    modal: { WalletAuthorizeLoomModalController($0, modalInteractions: $1, size: $2) }
                )
            }
        }
    }

    static func ensureRegistered() {
        if LoomScreenRegistry.entry("wallet.authorize") == nil {
            register()
        }
    }
}

@available(macOS 10.15, *)
func makeWalletStakingSheet(context: any AccountContextProtocol, staking: WalletStakingSession, mode: String, amount: Value, closesAt: Value, onResult: ((String) -> Void)?) -> ModalViewController? {
    guard let base = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
    let hero = WalletAmountHeroLoom()
    staking.implement(libraries)
    WalletDetailsLoomLibrary.implementPure(libraries)
    hero.implement(libraries)
    return LoomScreens.make(.bundled(id: "wallet.staking", bundle: .module), environment: walletInfoLoomEnvironment(base), account: context,
                            state: ["mode": .string(mode), "amount": amount, "closesAt": closesAt], libraries: libraries,
                            media: { [hero] element, changed in hero.media(element, changed) ?? walletInfoMedia(element, changed) },
                            images: hero.images, hostTextRegistry: hero.hostTextRegistry, buttonTheme: { walletModalTheme },
                            onResult: { onResult?($0.text) }) as? ModalViewController
}
