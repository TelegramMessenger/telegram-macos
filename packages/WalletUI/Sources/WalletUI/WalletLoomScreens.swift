import Foundation
import FeatureNavigation
import AppAnalytics
import InputDataUI
import LoomCore
import LoomTelegram
import LoomTelegramAPI
import SwiftSignalKit
import TelegramCore
import TelegramContext
import LoomUI; import PlatformServices; import TelegramTheme
import WalletContext

public extension AppAction where Input == Void, Output == Signal<Bool, NoError> {
    static var walletAppPasslock: Self { .init("wallet.appPasslock") }
}

public extension AppAction where Input == Void, Output == Void {
    static var walletOpenTonEarnings: Self { .init("wallet.openTonEarnings") }
}

public extension AppAction where Input == (StarGift.UniqueGift, PlatformWindow), Output == Void {
    static var walletOpenGiftCraft: Self { .init("wallet.openGiftCraft") }
}

public enum WalletLoomScreens {
    static let usernameRecipientMeta: [String: Value] = ["button": .null, "rightButton": .null, "titleState": "pickerTitle", "analytics": "wallet.collectible.recipient"]

    public static func register() {
        LoomAsk.palettes["wallet"] = { walletAlertPresentation }
        if #available(macOS 10.15, *) {
            LoomNativeSlots.register("wallet.card") { (frame: CGRect) in
                let card = WalletChatCardView(frame: frame)
                return LoomViewSlot(card.view, owner: card)
            }
        }
    }

    @available(macOS 10.15, *)
    public static func transferScreen(_ address: String) -> String {
        WalletContext.transferAddress(from: walletParseRecipient(address).address) == nil ? "wallet.recipient" : "wallet.send"
    }

    @available(macOS 10.15, *)
    static func replace(context: any AccountContextProtocol, environment: WalletUIEnvironment, wallet: WalletContext, window: PlatformWindow) {
        func reopen(_ notice: String) {
            LoomModals.closeAll(in: window)
            showWalletNotice(notice, environment: environment, for: window)
            showWallet(context: context, environment: environment, walletContext: wallet, for: window)
        }
        guard let modal = LoomScreens.modal("wallet.replace", context: context, onResult: { result in
            if result == "created" { reopen("walletCreated") }
            if result == "import" {
                LoomScreens.present("wallet.import", context: context, native: ["wallet": wallet], window: window, onResult: { if $0 == "imported" { reopen("walletImported") } })
            }
        }) else { return }
        _ = modal.screen.hostObject("walletKeyCreation") { WalletKeyCreation(context: context, wallet: wallet, window: window) }
        LoomScreens.present(modal, for: window)
    }
}

@available(macOS 10.15, *)
extension LoomScreenArguments {
    var walletServices: (context: any AccountContextProtocol, environment: WalletUIEnvironment, wallet: WalletContext)? {
        guard let context, let wallet: WalletContext = native("wallet"),
              let environment: WalletUIEnvironment = native("environment") ?? WalletUIHooks.shared?.makeEnvironment(context) else { return nil }
        return (context, environment, wallet)
    }
}

public final class WalletTheme: LoomBoundLibrary {
    private let base: LoomUIEnvironment?

    public init?(_ arguments: LoomScreenArguments) { base = arguments.environment }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        if screen.environment === base { screen.environment = base.map(walletLoomEnvironment) }
        screen.presentation = walletAlertPresentation
    }
}

public final class WalletAlertTheme: LoomBoundLibrary {
    private let environment: LoomUIEnvironment

    public init?(_ arguments: LoomScreenArguments) {
        guard let environment = InputDataUIHooks.shared.loomEnvironment(walletAlertPresentation) else { return nil }
        self.environment = environment
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        (screen.environment, screen.presentation) = (environment, walletAlertPresentation)
        screen.libraries = LoomLibraries(LoomTelegramLibraries.declarations)
    }
}

public final class WalletCollectible: LoomBoundLibrary {
    private let username: LoomRecord?, details: LoomScreenLibrary?

    public init?(_ arguments: LoomScreenArguments) {
        if case let .record(fields)? = arguments.state["item"], fields["kind"] == "username" {
            (username, details) = (fields, nil)
        } else if #available(macOS 10.15, *), let assets = WalletCollectibleAssets(arguments) {
            (username, details) = (nil, assets)
        } else {
            return nil
        }
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        details?.bind(&screen)
        guard var fields = username else { return }
        fields["kind"] = "profileUsername"
        fields["ready"] = true
        fields["scale"] = .double(System.backingScale)
        screen.state["data"] = .record(fields)
        screen.meta.merge(["button": "Modal.CopyLink", "analytics": "peer_info.collectible"]) { $1 }
    }

    public func attach(_ screen: LoomScreenController) { details?.attach(screen) }
    public func close() { details?.close() }
}

@available(macOS 10.15, *)
public final class WalletRequest: LoomBoundLibrary {
    private let approval: WalletApproval

    public init?(_ arguments: LoomScreenArguments) {
        guard let approval: WalletApproval = arguments.native("session") else { return nil }
        self.approval = approval
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        (screen.libraries, screen.images) = (approval.controls, approval.images)
        screen.meta["analytics"] = .string(approval.analytics)
        screen.buttonTheme = { walletModalTheme }
    }

    public func attach(_ screen: LoomScreenController) { screen.hostModal.map(approval.attach) }
}

@available(macOS 10.15, *)
public final class WalletReceive: LoomBoundLibrary {
    private let slot: LoomOnramp
    private var appeared: (() -> Void)?

    public init?(_ arguments: LoomScreenArguments) {
        guard let environment: WalletUIEnvironment = arguments.native("environment") else { return nil }
        slot = LoomOnramp(address: arguments.state["address"]?.text ?? "", navigate: environment.prepareOnrampNavigation)
        appeared = arguments.native("appeared")
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        #if arch(arm64)
        let visuals = RefractiveVisuals()
        (screen.media, screen.layers) = (visuals.media, visuals.layers)
        #endif
    }

    public func attach(_ screen: LoomScreenController) {
        _ = screen.hostObject("onramp") { slot }
        screen.hostModal?.onAppear = { [weak self] _ in
            let callback = self?.appeared
            self?.appeared = nil
            callback?()
        }
    }

    public func close() { slot.stop() }
}

struct WalletSecretWords {
    let words: [String]
}

@available(macOS 10.15, *)
public final class WalletWords: LoomBoundLibrary {
    private let words: [String], verify: ((LoomScreenController) -> Void)?

    public init?(_ arguments: LoomScreenArguments) {
        guard let secret: WalletSecretWords = arguments.native("words") else { return nil }
        (words, verify) = (secret.words, arguments.native("verify"))
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        screen.state["backup"] = .bool(verify != nil)
        screen.libraries = .secretTexts(words, prefix: "wallet.word.", verify: verify)
    }
}

@available(macOS 10.15, *)
public final class WalletHero: LoomBoundLibrary {
    private let hero: WalletAmountHeroLoom, base: LoomUIEnvironment?

    public init?(_ arguments: LoomScreenArguments) { (base, hero) = (arguments.environment, WalletAmountHeroLoom(arguments)) }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        hero.implement(libraries)
        screen.environment = base.map(walletLoomEnvironment)
        screen.state["backingScale"] = .double(Double(System.backingScale))
        (screen.libraries, screen.media, screen.layers) = (libraries, hero.media, hero.layers(libraries))
    }
}

@available(macOS 10.15, *)
public final class WalletPrompt: LoomBoundLibrary {
    private let prompt: WalletUIAuthorizationPrompt, base: LoomUIEnvironment?

    public init?(_ arguments: LoomScreenArguments) {
        guard let prompt: WalletUIAuthorizationPrompt = arguments.native("prompt") else { return nil }
        (self.prompt, base) = (prompt, arguments.environment)
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        screen.environment = base.map(walletLoomEnvironment).map { wallet in
            wallet.derived {
                var context = wallet.refresh()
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
        }
        screen.state["touchId"] = .bool(prompt.authenticateBiometrics != nil)
        screen.libraries = prompt.bindings
    }
}
