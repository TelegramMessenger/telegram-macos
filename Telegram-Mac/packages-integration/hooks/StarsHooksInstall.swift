import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import StarsUI
import GiftCraftingUI
import TelegramMedia
import InputView
import InputDataUI
import InputTextView
import LoomCore
import LoomUI
import MonetizationUI
import AppAnalytics
import WalletUI
import WalletContext
import TelegramMediaUtils
import TelegramContext
import TelegramTheme
import AlertsUI
import ChatUI
import PremiumUI
import Reactions
import UniqueGiftBackground
import SelectPeersUI

private final class StarsGiftCraftingAreaAdapter: GiftCraftingAreaProviding {
    private let controller: GiftCraftingAreaController

    var onState: ((Value) -> Void)? {
        get { controller.onState }
        set { controller.onState = newValue }
    }

    init(context: any AccountContextProtocol, backdrops: UniqueGiftLoomImages) {
        self.controller = GiftCraftingAreaController(context: context, backdrops: backdrops, makeButtonEffect: {
            let effect = StarsButtonEffectLayer()
            effect.color = NSColor.white.withAlphaComponent(0.6)
            return (effect, { [weak effect] size in
                effect?.update(size: size)
            })
        })
    }

    func handle(_ event: String, _ arguments: [Value]) {
        controller.handle(event, arguments)
    }

    func apply(_ data: GiftCraftingAreaData?) {
        controller.apply(data.map(Self.mapInput))
    }

    func handlesImage(_ name: String) -> Bool {
        controller.handlesImage(name)
    }

    func loadImage(_ name: String, update: @escaping (CGImage?, Bool) -> Void) {
        controller.loadImage(name, update: update)
    }

    func inlineMedia(_ id: String, size: CGSize) -> LoomInlineMedia? {
        controller.inlineMedia(id, size: size)
    }

    func makeLayer(_ name: String) -> LoomHostedLayer? {
        controller.makeLayer(name)
    }

    func makeMedia(_ name: String) -> LoomNativeControl? {
        controller.makeMedia(name)
    }

    private static func mapChance(_ indicator: GiftCraftChanceIndicator) -> GiftCraftingChanceBadge {
        let style: GiftCraftingChanceBadge.Style
        switch indicator.style {
        case let .backdrop(colors):
            style = .backdrop(colors)
        case let .pattern(fileId):
            style = .pattern(fileId: fileId)
        }
        return GiftCraftingChanceBadge(style: style, name: indicator.name, percent: indicator.percent)
    }

    private static func mapState(_ state: GiftCraftingState) -> GiftCraftingSlotState {
        switch state {
        case .idle:
            return .idle
        case .crafting:
            return .crafting
        case let .failed(gifts):
            return .failed(gifts: gifts)
        }
    }

    private static func mapInput(_ data: GiftCraftingAreaData) -> GiftCraftingAreaInput {
        GiftCraftingAreaInput(
            context: data.context,
            selectedSlots: data.selectedSlots,
            selectedCount: data.selectedCount,
            successChance: data.successChance,
            variantsCount: data.variantsCount,
            giftFile: data.giftFile,
            initialGiftRef: data.initialGiftRef,
            backdropChances: data.backdropChances.map(mapChance),
            patternChances: data.patternChances.map(mapChance),
            craftingState: mapState(data.craftingState),
            dismiss: data.dismiss,
            craft: data.craft,
            removeGift: data.removeGift,
            showModels: data.showModels,
            showMarketplace: data.showMarketplace,
            showAbout: data.showAbout,
            showBackdropChanceHint: data.showBackdropChanceHint,
            showPatternChanceHint: data.showPatternChanceHint,
            craftAnother: data.craftAnother,
            showSuccess: data.showSuccess
        )
    }
}

private func giftsContext(_ context: any AccountContextProtocol) -> AccountContext? {
    return context as? AccountContext
}

func installStarsUIHooks() {
    var hooks = StarsHooks(makeCraftingArea: { context, backdrops in
        return StarsGiftCraftingAreaAdapter(context: context, backdrops: backdrops)
    })
    hooks.onchainGiftOwnerAddressLayout = { address in
        guard #available(macOS 10.15, *), let formattedAddress = WalletContext.transferAddress(from: address) else {
            return nil
        }
        return walletAddressGrid(formattedAddress, font: .code(.text))
    }
    hooks.selectGiftPeers = { window, context, title, limit, blocks, additionTopItem, defaultSelected, savedStatus, morphSource, confirmation in
        let mappedBlocks = blocks.map { SelectPeersBlock(separator: $0.separator, peerIds: $0.peerIds) }
        let mappedTopItem = additionTopItem.map { SelectPeers_AdditionTopItem(title: $0.title, color: $0.color, icon: $0.icon, callback: $0.callback) }
        let behavior = SelectContactsBehavior(settings: [.contacts, .remote, .excludeBots], excludePeerIds: [], limit: limit, blocks: mappedBlocks, additionTopItem: mappedTopItem, defaultSelected: defaultSelected, isLookSavedMessage: false, savedStatus: savedStatus)
        return selectModalPeers(window: window, context: context, title: title, behavior: behavior, confirmation: confirmation, selectedPeerIds: Set(behavior.defaultSelected), morphSource: morphSource)
    }
    hooks.setReactionStatus = { context, file, peer, timestamp, starGift in
        context.reactions.setStatus(file, peer: peer, timestamp: timestamp, timeout: nil, fromRect: nil, starGift: starGift)
    }
    hooks.sendStarsReaction = { context, messageId, count, privacy, fromRect in
        context.reactions.sendStarsReaction(messageId, count: count, privacy: privacy, fromRect: fromRect)
    }
    hooks.forceSendStarReactions = { context in
        context.reactions.forceSendStarReactions?()
    }
    hooks.openPremiumLimitedGift = { context, gift, window in
        prem(with: PremiumBoardingController(context: context, source: .limitedGift(gift)), for: window)
    }
    hooks.openPremiumEmojiStatus = { context, window in
        prem(with: PremiumBoardingController(context: context, source: .emoji_status, openFeatures: true), for: window)
    }
    hooks.makePremiumBoardingFeaturesController = { context, value, configuration, frame, back in
        PremiumBoardingFeaturesController(context, presentation: theme, value: value, stickers: [], configuration: configuration, frame: frame, back: back, makeAcceptView: { nil })
    }
    hooks.makeGiftPromoSlideView = { phone in
        let slide = PremiumFeatureSlideView(position: .top, decoration: "badgeStars", phone: phone)
        return (slide, { [weak slide] context, video in
            slide?.setup(context: context, video: video)
        })
    }
    hooks.makePremiumDiamondSceneView = { frame, fallbackContext in
        let diamond = PremiumDiamondSceneView(frame: frame)
        if let fallbackContext {
            diamond.initFallbackView(context: fallbackContext)
        }
        return (diamond, { [weak diamond] color in
            diamond?.sceneBackground = color
        }, { [weak diamond] size, transition in
            diamond?.updateLayout(size: size, transition: transition)
        })
    }
    hooks.premiumValueIcon = { perk, index in
        perk.icon(index, business: perk.isBusiness, presentation: theme)
    }
    hooks.premiumValueTitleAndInfo = { perk, limits in
        (perk.title(limits), perk.info(limits))
    }
    hooks.premiumValueIsBusiness = { perk in
        perk.isBusiness
    }
    #if APP_STORE
    hooks.restrictGiftResaleToStars = true
    #endif
    installStarsHooks(hooks)
    AppActions.register(.monetizationMakeStarTransactionModal) { context, input in
        return Star_TransactionScreen(context: context, fromPeerId: input.0, peer: input.1, transaction: input.2)
    }
    AppActions.register(.monetizationMakeGiftStickerLayer) { context, file in
        return GiftStickerHost(account: context.account, file: file, playPolicy: .onceEnd)
    }
    AppActions.register(.monetizationTransactionRowPresentation) { _, value in
        let source: Star_TransactionType.Source
        let peer: EnginePeer?
        switch value.peer {
        case let .peer(value): source = .peer; peer = value
        case .appStore: source = .appstore; peer = nil
        case .fragment: source = .fragment; peer = nil
        case .playMarket: source = .playmarket; peer = nil
        case .premiumBot: source = .premiumbot; peer = nil
        case .unsupported: source = .unknown; peer = nil
        case .ads: source = .ads; peer = nil
        case .apiLimitExtension: source = .apiLimitExtension; peer = nil
        }
        let type: Star_TransactionType = value.count.amount > .zero ? .incoming(source) : .outgoing(source)
        let transaction = Star_Transaction(id: value.id, currency: value.count.currency, amount: value.count.amount, date: value.date, name: "", peer: peer, type: type, native: value)
        let presentation = StarTransactionRowPresentation(transaction)
        return (title: presentation.title, date: presentation.date, detail: presentation.detail)
    }
}

extension MediaAnimatedStickerView: @retroactive StarsStickerView {
    public var starsStickerReady: Signal<Bool, NoError> {
        return firstFrameReady
    }

    public func updateStarsSticker(file: TelegramMediaFile, size: NSSize, context: any AccountContextProtocol, colors: [LottieColor], playback: StarsStickerPlayback, animated: Bool) {
        guard let context = context as? AccountContext else { return }
        let parameters: ChatAnimatedStickerMediaLayoutParameters?
        switch playback {
        case .standard:
            parameters = colors.isEmpty ? nil : ChatAnimatedStickerMediaLayoutParameters(playPolicy: .loop, alwaysAccept: true, media: file, colors: colors, noThumb: true)
        case .lastFrame:
            parameters = ChatAnimatedStickerMediaLayoutParameters(playPolicy: .toEnd(from: .max), alwaysAccept: true, cache: .some(.none), media: file, noThumb: true)
        case .onceEnd:
            parameters = ChatAnimatedStickerMediaLayoutParameters(playPolicy: .onceEnd, media: file)
        case .loopHidden:
            let value = ChatAnimatedStickerMediaLayoutParameters(playPolicy: .loop, hidePlayer: true, media: file)
            value.colors = colors
            parameters = value
        }
        if let parameters = parameters {
            self.update(with: file, size: size, context: context, parameters: parameters, animated: animated)
        } else {
            self.update(with: file, size: size, context: context, animated: animated)
        }
    }
}

@available(macOS 10.15, *)
func giftWalletAddress(_ context: any AccountContextProtocol) -> String? {
    guard let context = giftsContext(context), let walletContext = context.walletContext, case let .wallet(info) = walletContext.stateValue.phase else {
        return nil
    }
    return info.address
}

@available(macOS 10.15, *)
private func confirmMoveGiftToWallet(context: AccountContext, window: Window, reference: StarGiftReference, giftsContext: ProfileGiftsContext, address: String, analyticsContext: AnalyticsContext) {
    let presentation = analyticsContext.beginPresentation()
    guard giftWalletAddress(context) == address else {
        alert(for: window, header: L.wallet.settingsControllerWalletChanged, info: L.wallet.settingsControllerWalletChangedInfo, onDeinit: { presentation.end() })
        return
    }
    let withdraw: (String?) -> Signal<Never, WithdrawStarGiftError> = { password in
        return context.engine.wallet.getState()
        |> mapError { _ -> WithdrawStarGiftError in .generic }
        |> deliverOnMainQueue
        |> mapToSignal { state -> Signal<Never, WithdrawStarGiftError> in
            guard case let .ready(_, _, _, currentAddress, _, _) = state,
                  currentAddress == address,
                  giftWalletAddress(context) == address else {
                return .fail(.serverProvided(text: L.wallet.settingsControllerWalletChangedInfo))
            }
            return giftsContext.withdrawStarGift(reference: reference, keepOnProfile: false, password: password)
        }
        |> deliverOnMainQueue
    }
    let errorValue: (WithdrawStarGiftError) -> InputPasswordValueError = { error in
        switch error {
        case .invalidPassword:
            return .wrong
        case .limitExceeded:
            return .custom(L.twoStepAuth.floodError)
        case let .serverProvided(text):
            return .custom(text)
        default:
            return .custom(L.unscoped.unknownError)
        }
    }
    let moved = {
        let feedbackPresentation = analyticsContext.beginPresentation()
        closeAllModals(window: window)
        showModalText(for: window, text: L.gift.moveToWalletSuccess, button: L.alert.view, callback: { _ in
            withExtendedLifetime(feedbackPresentation) {
                showWallet(context: context, for: window, analyticsContext: analyticsContext, opensCollectibles: true)
            }
        })
    }
    let requestPassword = {
        let passwordPresentation = analyticsContext.beginPresentation()
        guard let controller = InputPasswordController(context: context, title: L.monetization.withdrawEnterPasswordTitle, desc: L.monetization.withdrawEnterPasswordText, checker: { value in
            return analyticsContext.preservingPresentation(withdraw(value)
            |> mapError(errorValue)
            |> afterCompleted(moved))
        }) else {
            passwordPresentation.end()
            return
        }
        controller.analyticsContext = analyticsContext
        controller.screen.analyticsContext = analyticsContext
        let onDeinit = controller.onDeinit
        controller.onDeinit = {
            onDeinit?()
            passwordPresentation.end()
        }
        showModal(with: controller, for: window)
    }
    guard let controller = walletMoveGiftToWalletController(address: address, copyAddress: {
        walletCopyAddress(address, context: context, window: window)
    }, confirmed: {
        _ = analyticsContext.preservingPresentation(withdraw(nil)).start(error: { error in
            let mapped: RequestStarGiftWithdrawalError
            switch error {
            case .generic:
                mapped = .generic
            case .twoStepAuthMissing:
                mapped = .twoStepAuthMissing
            case let .twoStepAuthTooFresh(value):
                mapped = .twoStepAuthTooFresh(value)
            case let .authSessionTooFresh(value):
                mapped = .authSessionTooFresh(value)
            case .limitExceeded:
                mapped = .limitExceeded
            case .requestPassword:
                mapped = .requestPassword
            case .invalidPassword:
                mapped = .invalidPassword
            case let .serverProvided(text):
                mapped = .serverProvided(text: text)
            }
            guard case .requestPassword = mapped else {
                presentGiftWithdrawalError(context: context, window: window, error: mapped, requestPassword: requestPassword, analyticsContext: analyticsContext)
                return
            }
            _ = analyticsContext.preservingPresentation(context.engine.payments.checkStarGiftWithdrawalAvailability(reference: reference)
            |> deliverOnMainQueue).start(error: { error in
                presentGiftWithdrawalError(context: context, window: window, error: error, requestPassword: requestPassword, analyticsContext: analyticsContext)
            })
        }, completed: moved)
    }, closed: {
        presentation.end()
    }) else {
        alert(for: window, header: L.gift.moveToWalletTitle, info: L.gift.moveToWalletText + "\n" + address, onDeinit: { presentation.end() })
        return
    }
    showModal(with: controller, for: window, animationType: .scaleCenter)
}

func makeGiftTransferBlockchainOption(context: AccountContext, window: Window, gift: StarGift.UniqueGift, reference: StarGiftReference, profileGiftsContext: ProfileGiftsContext, analyticsContext: AnalyticsContext) -> (title: String, icon: NSImage, action: () -> Void)? {
    if #available(macOS 10.15, *), let walletAddress = giftWalletAddress(context) {
        let icon = WalletUI.walletMoveActionIcon("Icon_MoveToWallet").map { NSImage(cgImage: $0, size: NSMakeSize(40, 40)) } ?? NSImage(resource: .iconMoveToWallet)
        return (title: L.gift.transferMoveToWallet, icon: icon, action: {
            confirmMoveGiftToWallet(context: context, window: window, reference: reference, giftsContext: profileGiftsContext, address: walletAddress, analyticsContext: analyticsContext)
        })
    }
    return (title: L.gift.transferSendViaBlockchain, icon: NSImage(resource: .iconSendViaTon), action: {
        let presentation = analyticsContext.beginPresentation()
        let data = ModalAlertData(title: nil, info: L.gift.withdrawText(gift.title + " #\(gift.number)"), description: nil, ok: L.gift.withdrawProceed, options: [], header: TransferUniqueGiftHeader.header(gift: gift, toPeer: .init(context.myPeer!), context: context), footer: makeStarGiftAttributesFooter(gift: gift), width: 340, showCloseButton: true)
        showModalAlert(for: window, data: data, completion: { _ in
            let requestPassword = {
                let passwordPresentation = analyticsContext.beginPresentation()
                guard let controller = InputPasswordController(context: context, title: L.gift.withdrawTitle, desc: L.monetization.withdrawEnterPasswordText, checker: { value in
                    return analyticsContext.preservingPresentation(context.engine.payments.requestStarGiftWithdrawalUrl(reference: reference, password: value)
                    |> deliverOnMainQueue
                    |> afterNext { url in
                        execute(inapp: .external(link: url, false))
                    }
                    |> ignoreValues
                    |> mapError { error in
                        switch error {
                        case .invalidPassword:
                            return .wrong
                        case .limitExceeded:
                            return .custom(L.login.floodWait)
                        case .generic:
                            return .generic
                        default:
                            return .custom(L.monetization.withdrawErrorText)
                        }
                    })
                }) else {
                    passwordPresentation.end()
                    return
                }
                controller.analyticsContext = analyticsContext
                controller.screen.analyticsContext = analyticsContext
                let onDeinit = controller.onDeinit
                controller.onDeinit = {
                    onDeinit?()
                    passwordPresentation.end()
                }
                showModal(with: controller, for: context.window)
            }
            _ = analyticsContext.preservingPresentation(context.engine.payments.requestStarGiftWithdrawalUrl(reference: reference, password: nil)
            |> deliverOnMainQueue).start(next: { url in
                execute(inapp: .external(link: url, false))
            }, error: { error in
                switch error {
                case .limitExceeded:
                    showGiftTransferError(window: window, info: L.login.floodWait, analyticsContext: analyticsContext)
                case let .serverProvided(text):
                    showGiftTransferError(window: window, info: text, analyticsContext: analyticsContext)
                default:
                    requestPassword()
                }
            })
        }, onDeinit: { presentation.end() })
    })
}

private func showGiftTransferError(window: Window, info: String, analyticsContext: AnalyticsContext) {
    let presentation = analyticsContext.beginPresentation()
    alert(for: window, info: info, onDeinit: { presentation.end() })
}

private func presentGiftWithdrawalError(context: AccountContext, window: Window, error: RequestStarGiftWithdrawalError, requestPassword: @escaping () -> Void, analyticsContext: AnalyticsContext) {
    let presentation = analyticsContext.beginPresentation()
    switch error {
    case .requestPassword:
        requestPassword()
    case let .serverProvided(text):
        alert(for: window, info: text, onDeinit: { presentation.end() })
    case .limitExceeded:
        alert(for: window, info: L.twoStepAuth.floodError, onDeinit: { presentation.end() })
    case .twoStepAuthTooFresh, .authSessionTooFresh:
        alert(for: window, header: L.gift.withdrawSecurityCheck, info: L.gift.withdrawSecurityRequirements + L.gift.withdrawComeBackLater, onDeinit: { presentation.end() })
    case .twoStepAuthMissing:
        verifyAlert(for: window, header: L.gift.withdrawSecurityCheck, information: L.gift.withdrawSecurityRequirements, ok: L.gift.withdrawSetupTwoStepAuth, cancel: L.modal.cancel, successHandler: { _ in
            let actionPresentation = analyticsContext.beginPresentation()
            defer { actionPresentation.end() }
            closeAllModals(window: window)
            let presentController: (ViewController, Bool, Bool) -> Void = { controller, _, animated in
                controller.analyticsContext = analyticsContext
                let navigation = context.bindings.rootNavigation()
                if !animated {
                    navigation.stackInsert(controller, at: navigation.stackCount)
                } else {
                    navigation.push(controller)
                }
            }
            if let controller = LoomScreens.controller("settings.twostep", context: context, native: ["presentController": presentController]) {
                controller.analyticsContext = analyticsContext
                context.bindings.rootNavigation().push(controller)
            }
        }, onDeinit: { presentation.end() })
    case .generic, .invalidPassword:
        alert(for: window, info: L.unscoped.unknownError, onDeinit: { presentation.end() })
    }
}
