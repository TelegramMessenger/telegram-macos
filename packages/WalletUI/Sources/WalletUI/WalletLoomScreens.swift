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
import LoomAppKit; import TelegramTheme
import WalletContext

public extension AppAction where Input == Void, Output == Signal<Bool, NoError> {
    static var walletAppPasslock: Self { .init("wallet.appPasslock") }
}

public extension AppAction where Input == Void, Output == Void {
    static var walletOpenTonEarnings: Self { .init("wallet.openTonEarnings") }
}

public extension AppAction where Input == (StarGift.UniqueGift, Window), Output == Void {
    static var walletOpenGiftCraft: Self { .init("wallet.openGiftCraft") }
}

public enum WalletLoomScreens {
    public static func register() {
        LoomAsk.palettes["wallet"] = { walletAlertPresentation }
        LoomScreenRegistry.registerScreen("wallet.recipientInfo", bundle: .module) { _, _ in
            LoomScreenConfiguration(presentation: walletAlertPresentation)
        }
        LoomScreenRegistry.registerScreen("wallet.collectible", bundle: .module, requiresAccount: true) { base, args in
            let environment = walletLoomEnvironment(base)
            if case var .record(fields)? = args.state["item"], fields["kind"] == "username" {
                fields["kind"] = "profileUsername"
                fields["ready"] = true
                fields["scale"] = .double(System.backingScale)
                return LoomScreenConfiguration(environment: environment, state: ["data": .record(fields)], presentation: walletAlertPresentation, meta: ["button": "Modal.CopyLink", "analytics": "peer_info.collectible"])
            }
            guard #available(macOS 10.15, *), let context = args.context, let wallet: WalletContext = args.native("wallet"),
                  let services: WalletUIEnvironment = args.native("environment"), let collectible: WalletContext.Collectible = args.native("collectible") else { return nil }
            let details = WalletCollectibleAssets.make(context: context, environment: services, walletContext: wallet, collectible: collectible, cardStage: args.native("stage"))
            return LoomScreenConfiguration(environment: environment, layers: details.layers, images: details.images, modal: details.modal, presentation: walletAlertPresentation, onClose: details.deactivate)
        }
        if #available(macOS 10.15, *) {
            LoomScreenRegistry.registerScreen("wallet.moveGiftToWallet", bundle: .module) { _, _ in
                guard let environment = InputDataUIHooks.shared.loomEnvironment(walletAlertPresentation) else { return nil }
                return LoomScreenConfiguration(environment: environment, libraries: LoomLibraries(LoomTelegramLibraries.declarations), presentation: walletAlertPresentation)
            }
            LoomScreenRegistry.registerScreen("wallet.giftDepositConfirmation", bundle: .module, requiresAccount: true) { base, args in
                guard let deposit: WalletGiftDeposit = args.native("deposit") else { return nil }
                return LoomScreenConfiguration(environment: walletLoomEnvironment(base), presentation: walletAlertPresentation, onResult: { if $0 == .bool(true) { deposit.finish() } }, configure: {
                    _ = ($0 as? LoomScreenModal)?.screen.hostObject("giftDeposit") { deposit }
                })
            }
            LoomScreenRegistry.registerScreen("wallet.giftReview", bundle: .module, requiresAccount: true) { _, args in
                guard let input = args.state["review"], let header: (@escaping () -> Void) -> WalletGiftReviewHeaderRegion = args.native("header") else { return nil }
                let compact = LoomMenuHost.evaluate("wallet.giftReview", bundle: .module, handler: "resolve", arguments: [input])?.isTruthy == true
                weak var presented: LoomScreenModal?
                let region = compact ? nil : header { presented?.close() }
                return LoomScreenConfiguration(state: ["compact": .bool(compact), "giftHeader": region?.state["header"] ?? .null], layers: region?.layers, images: region?.images,
                    presentation: walletAlertPresentation, meta: compact ? ["button": .null] : [:], configure: { controller in
                        presented = controller as? LoomScreenModal
                        if let event = region?.onEvent { presented?.screen.onEvent = event }
                    })
            }
            LoomScreenRegistry.registerScreen("wallet.import", bundle: .module, requiresAccount: true) { base, args in
                guard let context = args.context, let wallet: WalletContext = args.native("wallet") else { return nil }
                let mode: WalletImportMode = args.native("mode") ?? .importWallet
                let words = WalletPhraseInput(context: context, walletContext: wallet, mode: mode, onVerified: args.native("verify"))
                let libraries = LoomLibraries([LoomTelegramLibraries.app])
                words.installClipboard(in: libraries)
                var meta: [String: Value] = ["analytics": .string(WalletPhraseInput.analytics(for: mode).rawValue)]
                if args.state["backupVerification"]?.isTruthy == true { meta["presentation"] = "page" }
                return LoomScreenConfiguration(environment: walletLoomEnvironment(base), libraries: libraries, presentation: walletAlertPresentation, meta: meta, configure: {
                    _ = (($0 as? LoomScreenModal)?.screen ?? $0 as? LoomScreenController)?.hostObject("protectedWords") { words }
                })
            }
            LoomScreenRegistry.registerScreen("wallet.sendComment", bundle: .module, requiresAccount: true) { base, _ in
                LoomScreenConfiguration(environment: walletLoomEnvironment(base), presentation: walletAlertPresentation)
            }
            registerTransfer("wallet.recipient") { context, services, wallet, args in
                let parsed = args.state["initialAddress"]?.asString.flatMap { $0.isEmpty ? nil : walletParseRecipient($0) }
                let mode: WalletRecipientMode = args.native("mode") ?? .transfer
                let avatars = FeaturePeerAvatars.make(account: context.account)
                let recipient = WalletDestination(query: parsed?.address ?? "", context: context, environment: services, walletContext: wallet, mode: mode, initialAmount: args.state["initialAmount"]?.asInt.map { Int64($0) }, transferAnimation: args.native("animation"), onSuccess: args.native("success"), avatars: avatars)
                return LoomScreenConfiguration(state: recipient.collectibleState, images: avatars, modal: recipient.modalBuilder,
                    meta: mode == .transfer ? [:] : ["analytics": .string(AnalyticsScreen.walletCollectibleRecipient.rawValue)])
            }
            registerTransfer("wallet.send") { context, services, wallet, args in
                let parent: LoomScreenModal? = args.native("parent")
                let staking = args.state["stakingMode"]?.asString
                let send = WalletSendSession.make(context: context, environment: services, walletContext: wallet,
                    initialAddress: args.state["initialAddress"]?.asString, initialRecipientPublicKey: args.native("publicKey"), peer: args.native("peer"),
                    initialAmount: args.state["initialAmount"]?.asInt.map { Int64($0) }, initialComment: args.state["initialComment"]?.asString,
                    transferAnimation: args.native("animation"), transferAnimationWillStart: args.native("willStart"), completed: args.native("completed"), staking: staking != nil)
                var meta: [String: Value] = parent == nil ? [:] : ["presentation": "page"]
                if let staking { meta["analytics"] = .string("wallet." + staking) }
                return LoomScreenConfiguration(state: ["drawsFooter": .bool(parent == nil)], libraries: send.libraries, media: send.media, images: send.images, meta: meta, configure: { controller in
                    if let modal = controller as? LoomScreenModal { send.bind(modal.screen, modal) }
                    if let parent, let page = controller as? LoomScreenController {
                        send.bind(page, parent)
                        page.analyticsContext = parent.screen.analyticsContext ?? parent.analyticsContext
                        page.leftModalHeader = ModalHeaderData(image: theme.icons[.chatNavigationBack], handler: { [weak page] in page?.handle("back") }, isCloseButton: false)
                    }
                })
            }
            registerTransfer("wallet.transaction") { context, services, wallet, args in
                guard let subject: WalletTransactionSubject = args.native("subject"), let base = (context as? LoomUIContextProviding)?.loomUI else { return nil }
                let built = WalletTransferAuthorization.make(baseEnvironment: base, context: context, environment: services, walletContext: wallet, subject: subject,
                    origin: args.state["fromChat"]?.isTruthy == true ? .chat : .wallet, decryptCommentOnOpen: args.state["decrypt"]?.isTruthy == true, transferAnimation: args.native("animation"), onSuccess: args.native("success"))
                return LoomScreenConfiguration(environment: built.environment, libraries: built.libraries, media: built.media, layers: built.layers, images: built.images, meta: built.meta, onClose: built.onClose, configure: {
                    guard let screen = ($0 as? LoomScreenModal)?.screen else { return }
                    _ = screen.hostObject("transferReview") { built.authorization }
                    _ = screen.hostObject("playback.collectible") { built.authorization.collectibleHero }
                })
            }
            LoomScreenRegistry.registerScreen("wallet.password", bundle: .module, requiresAccount: true) { base, arguments in
                guard let libraries = arguments.native("libraries", as: LoomLibraries.self) else { return nil }
                return LoomScreenConfiguration(environment: walletLoomEnvironment(base), libraries: libraries, presentation: walletAlertPresentation)
            }
            LoomScreenRegistry.registerScreen("wallet.receive", bundle: .module, requiresAccount: true) { base, arguments in
                guard let environment: WalletUIEnvironment = arguments.native("environment") else { return nil }
                let slot = LoomOnramp(address: arguments.state["address"]?.text ?? "", navigate: environment.prepareOnrampNavigation)
                var appeared: (() -> Void)? = arguments.native("appeared")
                var configuration = LoomScreenConfiguration(environment: walletLoomEnvironment(base), modal: { screen, interactions, size in
                    _ = screen.hostObject("onramp") { slot }
                    let modal = LoomScreenModal(screen, modalInteractions: interactions, size: size)
                    modal.onAppear = { _ in let callback = appeared; appeared = nil; callback?() }
                    return modal
                }, presentation: walletAlertPresentation, onClose: slot.stop)
                #if arch(arm64)
                let visuals = RefractiveVisuals()
                configuration.media = visuals.media
                configuration.layers = visuals.layers
                #endif
                return configuration
            }
            LoomScreenRegistry.registerScreen("wallet.words", bundle: .module, requiresAccount: true) { base, arguments in
                guard let words: [String] = arguments.native("words") else { return nil }
                let verify: ((LoomScreenController) -> Void)? = arguments.native("verify")
                return LoomScreenConfiguration(
                    environment: walletLoomEnvironment(base),
                    state: ["backup": .bool(verify != nil)],
                    libraries: .secretTexts(words, prefix: "wallet.word.", verify: verify),
                    presentation: walletAlertPresentation
                )
            }
            for id in ["wallet.connectedApps", "wallet.connectedApp"] {
                LoomScreenRegistry.registerScreen(id, bundle: .module, requiresAccount: true) { base, arguments in
                    guard let context = arguments.context else { return nil }
                    let icons = WalletAppIcons(context: context)
                    return LoomScreenConfiguration(environment: walletLoomEnvironment(base), images: icons.images, presentation: walletAlertPresentation, configure: { modal in
                        _ = (modal as? LoomScreenModal)?.screen.hostObject("walletIcons") { icons }
                    })
                }
            }
            LoomScreenRegistry.registerScreen("wallet.staking", bundle: .module, requiresAccount: true) { base, _ in
                let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
                let hero = WalletAmountHeroLoom()
                hero.implement(libraries)
                return LoomScreenConfiguration(environment: walletLoomEnvironment(base), state: ["backingScale": .double(Double(System.backingScale))], libraries: libraries, media: hero.media, layers: hero.layers(libraries))
            }
            LoomScreenRegistry.registerScreen("wallet.info", bundle: .module, requiresAccount: true) { base, _ in
                let libraries = LoomLibraries([LoomTelegramLibraries.app])
                let hero = WalletAmountHeroLoom()
                return LoomScreenConfiguration(environment: walletLoomEnvironment(base), libraries: libraries, media: hero.media, layers: hero.layers(libraries), presentation: walletAlertPresentation)
            }
            LoomScreenRegistry.registerScreen("wallet.recoveryWarning", bundle: .module, requiresAccount: true) { base, _ in
                LoomScreenConfiguration(environment: walletLoomEnvironment(base), presentation: walletAlertPresentation)
            }
            LoomScreenRegistry.registerScreen("wallet.settings", bundle: .module, requiresAccount: true) { base, arguments in
                guard let context = arguments.context, let environment: WalletUIEnvironment = arguments.native("environment"),
                      let wallet: WalletContext = arguments.native("wallet") else { return nil }
                let keys = WalletKeyAccess(context: context, environment: environment, walletContext: wallet)
                let libraries = LoomLibraries([LoomTelegramLibraries.app])
                installWalletAuthorizationPrompt(on: libraries)
                return LoomScreenConfiguration(environment: walletLoomEnvironment(base), libraries: libraries, presentation: walletAlertPresentation, onClose: keys.close, configure: { controller in
                    _ = (controller as? LoomScreenModal)?.screen.hostObject("walletKeys") { keys }
                })
            }
            LoomScreenRegistry.registerScreen("wallet.authorize", bundle: .module) { environment, arguments in
                guard let prompt = arguments.native("prompt", as: WalletUIAuthorizationPrompt.self) else {
                    return nil
                }
                let walletEnvironment = walletLoomEnvironment(environment)
                let authorizeEnvironment = walletEnvironment.derived {
                    var context = walletEnvironment.refresh()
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
                    ],
                    libraries: prompt.bindings,
                    presentation: walletAlertPresentation
                )
            }
        }
    }

    @available(macOS 10.15, *)
    public static func transferScreen(_ address: String) -> String {
        WalletContext.transferAddress(from: walletParseRecipient(address).address) == nil ? "wallet.recipient" : "wallet.send"
    }

    @available(macOS 10.15, *)
    private static func registerTransfer(_ id: String, make: @escaping (any AccountContextProtocol, WalletUIEnvironment, WalletContext, LoomScreenArguments) -> LoomScreenConfiguration?) {
        LoomScreenRegistry.registerScreen(id, bundle: .module, requiresAccount: true) { base, args in
            guard let context = args.context, let wallet: WalletContext = args.native("wallet"),
                  let services: WalletUIEnvironment = args.native("environment") ?? WalletUIHooks.shared?.makeEnvironment(context),
                  var config = make(context, services, wallet, args) else { return nil }
            config.environment = config.environment ?? walletLoomEnvironment(base)
            config.presentation = walletAlertPresentation
            return config
        }
    }

    @available(macOS 10.15, *)
    static func replace(context: any AccountContextProtocol, environment: WalletUIEnvironment, wallet: WalletContext, window: Window) {
        guard let base = (context as? LoomUIContextProviding)?.loomUI else { return }
        func reopen(_ notice: String) {
            LoomModals.closeAll(in: window)
            showWalletNotice(notice, environment: environment, for: window)
            showWallet(context: context, environment: environment, walletContext: wallet, for: window)
        }
        guard let modal = LoomScreens.make(.bundled(id: "wallet.replace", bundle: .module), environment: walletLoomEnvironment(base), account: context,
                                           presentation: walletAlertPresentation, onResult: { result in
            if result == "created" { reopen("walletCreated") }
            if result == "import" {
                LoomScreens.present("wallet.import", context: context, native: ["wallet": wallet], window: window, onResult: { if $0 == "imported" { reopen("walletImported") } })
            }
        }) as? LoomScreenModal else { return }
        _ = modal.screen.hostObject("walletKeyCreation") { WalletKeyCreation(context: context, wallet: wallet, window: window) }
        LoomScreens.present(modal, for: window)
    }

    static func ensureRegistered() {
        if LoomScreenRegistry.entry("wallet.authorize") == nil {
            register()
        }
    }
}
