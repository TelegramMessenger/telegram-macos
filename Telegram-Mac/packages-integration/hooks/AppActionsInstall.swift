import Foundation; import LoomCore; import PlatformServices
import TelegramMedia
import AppAnalytics
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramCoreBackend
import TelegramContext
import ChatMessageContent
import ChatModeTypes
import InputTextView
import SettingsUI
import PremiumUI
import FeatureScreensUI
import ChatExportUI
import GroupCallScreenUI
import CallsUI
import StarsUI
import PeerInfoUI
import PreviewSenderUI
import ChatListUI
import ChatUI
import AIAssistantUI
import FeatureNavigation
import InputDataUI; import LoomPlugins
import LoomUI
import InstantPageRendering
import InstantPageUI
import StoriesUI
import EntertainmentUI
import WebAppUI
import StatisticsUI
import LockdownDialogs
import ImageCanvasUI
import ModelPreviewUI
import WalletUI
import TelegramHelpers
import QrStudioUI
import AvatarEditorUI
import HTMLBubbles
import TelegramTheme
import TelegramUtils
import ChatHistoryModel
import ColorPalette
import WalletContext
import InputView

extension StickerPremiumPreview: @retroactive AvatarEditorStickerPremiumPreview {}
extension AIAssistantMediaResource: @retroactive LocalMediaBoxResource {}

func pushController(_ controller: LoomScreenHost?, on context: any AccountContextProtocol) {
    if let controller { context.bindings.rootNavigation().push(controller) }
}

func registerForAccount<Input, Output>(_ action: AppAction<Input, Output>, whenUnavailable: @autoclosure @escaping () -> Output,
                                       _ handler: @escaping (AccountContext, Input) -> Output) {
    AppActions.register(action) { context, input in
        guard let context = context as? AccountContext else { return whenUnavailable() }
        return handler(context, input)
    }
}

func registerForAccount<Input>(_ action: AppAction<Input, Void>, _ handler: @escaping (AccountContext, Input) -> Void) {
    registerForAccount(action, whenUnavailable: (), handler)
}

@available(macOS 10.15, *)
func registerWalletAction<Input>(_ action: AppAction<Input, Void>, _ handler: @escaping (AccountContext, WalletContext, Input) -> Void) {
    registerForAccount(action) { context, input in
        guard let wallet = context.walletContext else { return }
        handler(context, wallet, input)
    }
}

func isExternalChatOpen(_ context: AccountContext) -> Bool {
    var isOpen = false
    appDelegate?.supportAccountContextValue?.enumerateExternalChatContext { if $0 === context { isOpen = true } }
    return isOpen
}

@available(macOS 10.15, *)
func refreshedWalletBalance(_ wallet: WalletContext) -> Signal<Int64?, NoError> {
    Signal { subscriber in
        let refresh = wallet.refreshBalance()
        let state = wallet.state.start(next: { subscriber.putNext($0.balance.currentValue) })
        return ActionDisposable { state.dispose(); refresh.dispose() }
    }
}

func installLoomScreens() {
    let screens: [() -> Void] = [
        PremiumLoomScreens.register, ChatLoomScreens.register, CommunityLoomScreens.register, StarsLoomScreens.register,
        {
            var aiWidgetHooks = AIAssistantWidgetHooks()
            aiWidgetHooks.renderHTMLWidgetSnapshot = HTMLWidgetSnapshot.render
            AIAssistantWidgetHooks.install(aiWidgetHooks)
        },
        InstantPageInlineViews.install, StoriesLoomScreens.register, WebAppLoomScreens.register, ModelPreviewLoomScreens.register, WalletLoomScreens.register,
    ]
    screens.forEach { $0() }
}

private enum AppActionHandlers {
    static func hasWallet(_ context: any AccountContextProtocol, _: Void) -> Bool {
        if #available(macOS 10.15, *) { return (context as! AccountContext).walletContext != nil }
        return false
    }

    static func downloadAndApplyCloudTheme(_ context: any AccountContextProtocol, _ input: (TelegramTheme, ColorPalette?, Bool)) -> Signal<Never, Void> {
        Telegram.downloadAndApplyCloudTheme(context: context as! AccountContext, theme: input.0, palette: input.1, install: input.2)
    }
}

func installAppActions() {
    AppHooks.install { appDelegate?.currentApplicationContext?.context }
    var navigation = AppHooks.featureNavigation
    navigation.isEmptyChatController = isEmptyChatPane
    navigation.emptyChatTakesTyping = { PluginMount.emptyPane($0)?.page?.takeTyping() ?? false }
    FeatureNavigationHooks.install(navigation)
    TelegramSkins.navigate = { account, destination in
        guard let context = account as? AccountContext, let main = MainShellSession.binding(context.bindings.mainController()) else { return }
        switch destination {
        case "story": AppActions.perform(.featureShowStoryCreator, context, (context.window, nil, nil))
        case "secret": context.composeCreateSecretChat()
        case "group": context.composeCreateGroup()
        case "channel": context.composeCreateChannel()
        case "saved": context.pushChat(context.peerId)
        case "calls": main.showCalls()
        case "settings": main.showPreferences()
        case "news", "newsFeed": main.showNews(inChatPane: destination == "newsFeed")
        case "contacts": main.showContacts()
        default: break
        }
    }
    TelegramSkins.hasNews = { account in
        guard let context = account as? AccountContext, let main = MainShellSession.binding(context.bindings.mainController()) else { return false }
        return main.hasNewsTab
    }
    AppActions.register(.notificationAuthorizationStatus) { context, _ in
        UNUserNotifications.recurrentAuthorizationStatus(context as! AccountContext)
    }
    sweepExportStaging()
    installQrStudioAppActions()
    registerForAccount(.imageCanvasMakeStickerPicker, whenUnavailable: nil) { context, _ in ImageCanvasStickerPickerImpl(context: context) }
    installPreviewSenderAppActions()
    installWalletAppActions()
    AppActions.register(.avatarEditorMakeStickerPremiumPreview) { context, _ in StickerPremiumPreview(account: context.account) }
    installCallsAppActions()
    installGroupCallScreenAppActions()
    installPeerInfoAppActions()
    installSettingsAppActions()
    installCallsCoreAppActions()
    installBrowserAppActions()
    AppActions.register(.entertainmentMakeStickerImage) { presentStickerImageEditor(context: $0, window: $1.0 as? HandlerWindow ?? $0.window, analyticsContext: $1.1, journey: $1.2, doneMenu: $1.3, completion: $1.4) }
    installStarsAppActions()
    installChatListAppActions()
}

private func installChatListAppActions() {
    AppActions.register(.chatListOpenPeerInNewWindow) { context, peerId in
        let context = context.concrete
        confirmLockdownChat(context: context, peerId: peerId) { appDelegate?.supportAccountContextValue?.openChat(peerId: peerId, parent: context) }
    }
    AppActions.register(.featureExternalContext) { appDelegate?.supportAccountContextValue?.getExternalContext(peerId: $1, accountId: $0.account.id) }
    AppActions.register(.chatListCrashReportCard) { context, _ in makeChatListCrashReportCard(context) }
}

private func installStarsAppActions() {
    registerForAccount(.starsGiftTransferBlockchainOption, whenUnavailable: nil) { makeGiftTransferBlockchainOption(context: $0, window: $1.0, gift: $1.1, reference: $1.2, profileGiftsContext: $1.3, analyticsContext: $1.4) }
    if #available(macOS 10.15, *) {
        registerForAccount(.starsCanManageOnchainGift, whenUnavailable: false) { WalletUI.canManageOnchainGift(peerId: $0.peerId, gift: $1, walletAddress: giftWalletAddress($0)) }
        registerForAccount(.starsCanMakeOnchainGiftOffer, whenUnavailable: false) { WalletUI.canMakeStarGiftOnchainOffer(context: $0, gift: $1, hooks: walletOnchainGiftHooks) }
        registerForAccount(.starsOpenMarketplaceWallet) { context, window in
            if context.walletContext != nil {
                WalletUI.showWallet(context: context, environment: makeAppWalletUIEnvironment(context), walletContext: context.walletContext, for: window)
            } else {
                context.showStars(currency: .ton, in: window)
            }
        }
        registerForAccount(.starsDepositForOnchainGiftOffer) { WalletUI.depositForOnchainGiftOffer(context: $0, window: $1.0, required: $1.1, hooks: walletOnchainGiftHooks) }
        AppActions.register(.starsSendOnchainGiftOffer) { context, input in
            guard let context = context as? AccountContext else { input.4?.finishPreparation(); return }
            let form = input.4.map { WalletGiftOfferFundingForm(close: $0.close, reopen: $0.reopen, isCurrent: $0.isCurrent, finishPreparation: $0.finishPreparation) }
            WalletUI.sendStarGiftOnchainOffer(context: context, window: input.0, gift: input.1, amount: input.2, duration: input.3, fundingForm: form, hooks: walletOnchainGiftHooks)
        }
        registerForAccount(.starsBuyCraftGift) { WalletUI.buyCraftGift(context: $0, window: $1.0, gift: $1.1, hooks: walletOnchainGiftHooks, ready: $1.2) }
        registerForAccount(.starsPerformOnchainGiftAction) { WalletUI.performOnchainGiftWalletAction(context: $0, window: $1.0, gift: $1.1, action: $1.2, hooks: walletOnchainGiftHooks, submitted: $1.3, failed: $1.4) }
        registerForAccount(.starsGiftMoveToGiftsAction, whenUnavailable: nil) { context, input in
            guard case let .address(address) = input.1.owner, let walletContext = context.walletContext, WalletContext.isSelfTransfer(recipient: address, walletAddress: giftWalletAddress(context)) else { return nil }
            let gift = input.1
            return { WalletUI.walletMoveCollectibleToGifts(context: context, environment: makeAppWalletUIEnvironment(context), walletContext: walletContext, collectible: nil, slug: gift.slug, name: "\(gift.title) #\(gift.number)", window: input.0) }
        }
    } else {
        AppActions.register(.starsCanManageOnchainGift) { _, _ in false }
        AppActions.register(.starsCanMakeOnchainGiftOffer) { _, _ in false }
        AppActions.register(.starsSendOnchainGiftOffer) { _, input in input.4?.finishPreparation() }
        AppActions.register(.starsOpenMarketplaceWallet) { _, _ in }
        AppActions.register(.starsDepositForOnchainGiftOffer) { _, _ in }
        AppActions.register(.starsBuyCraftGift) { _, _ in }
        AppActions.register(.starsPerformOnchainGiftAction) { _, _ in }
        AppActions.register(.starsGiftMoveToGiftsAction) { _, _ in nil }
    }
}

private func installBrowserAppActions() {
    AppActions.register(.browserOpenInvoice) { presentBrowserInvoice(context: $0, invoice: $1.0, slug: $1.1, window: $1.2, analyticsContext: $1.3, completion: $1.4) }
    registerForAccount(.browserUploadStory) { context, input in
        let (source, botPeer, text, window) = input
        _ = (Sender.generateMedia(for: .init(path: source), account: context.account, isSecretRelated: false, isUniquelyReferencedTemporaryFile: false) |> deliverOnMainQueue).startStandalone(next: { media, _ in
            LoomScreens.present("stories.privacy", context: context, state: ["caption": .string(text ?? "")], native: ["post": StoryPostMedia(context: context, presentation: theme, reason: .upload(media, .init(botPeer)))], window: window)
        })
    }

}

private func presentBrowserInvoice(context: any AccountContextProtocol, invoice: TelegramMediaInvoice, slug: String, window: PlatformWindow, analyticsContext: AnalyticsContext, completion: @escaping (String) -> Void) {
    let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
    let lifetime = origin.beginPresentation()
    let deliverResult: (String) -> Void = { status in
        let delivery = origin.beginPresentation()
        defer { delivery.end() }
        completion(status)
    }
    let purchase: ModalPresentable? = invoice.currency == XTR
        ? LoomScreens.modal("stars.purchase", context: context, native: ["invoice": invoice, "source": BotPaymentInvoiceSource.slug(slug), "type": invoice.subscriptionPeriod != nil ? StarPurchaseType.botSubscription(invoice) : StarPurchaseType.bot, "analyticsContext": origin, "completion": { (status: StarPurchaseCompletionStatus) in deliverResult(status.rawValue) }])
        : LoomScreens.modal("payments.checkout", context: context, state: ["slug": .string(slug)], native: ["invoice": invoice, "analyticsContext": origin], onResult: { deliverResult($0.text) })
    guard let controller = purchase else {
        deliverResult(StarPurchaseCompletionStatus.failed.rawValue)
        lifetime.end()
        return
    }
    let onDeinit = controller.onDeinit
    controller.onDeinit = { onDeinit?(); lifetime.end() }
    LoomScreens.present(controller, for: window)
}

private func installCallsCoreAppActions() {
    AppActions.register(.callsCorePresentUpgradedConferenceCall) { accountContext, input in
        guard let sharedContext = input.0 as? SharedAccountContext, let accountContext = accountContext as? AccountContext, let window = input.2 as? CallWindow else { return }
        let callContext = GroupCallContext(call: input.1, peerMemberContextsManager: accountContext.peerChannelMemberCategoriesContextsManager, window: window)
        sharedContext.dropCrossCall()
        sharedContext.peerCall?.contextObject = nil
        sharedContext.peerCall?.onCompletion?()
        applyGroupCallResult(sharedContext, callContext)
    }
}

private func installSettingsAppActions() {
    AppActions.register(.settingsWithWalletAvailability) { context, completion in
        if #available(macOS 10.15, *) { (context as! AccountContext).withWalletAvailability(completion) } else { completion(false) }
    }
    AppActions.register(.featureHasWallet, AppActionHandlers.hasWallet)
    registerForAccount(.settingsShowWallet) { context, input in
        if #available(macOS 10.15, *) { WalletUI.showWallet(context: context, environment: makeAppWalletUIEnvironment(context), walletContext: context.walletContext, for: input.0 ?? context.window, morphRegion: input.1.map { source in { source()?.appKitView.map { .init(view: $0, rect: $0.bounds) } } }) }
    }
    AppActions.register(.settingsWalletBalance) { context, _ in
        guard #available(macOS 10.15, *), let walletContext = (context as! AccountContext).walletContext else { return .single(nil) }
        return walletContext.state |> map { state -> Int64? in
            guard case .wallet = state.phase else { return nil }
            return state.balance.currentValue
        } |> distinctUntilChanged
    }
    AppActions.register(.settingsDownloadAndApplyCloudTheme, AppActionHandlers.downloadAndApplyCloudTheme)
    let preparedSettingsAvatarVideoImages: (Signal<VideoAvatarGeneratorState, NoError>) -> Signal<(SettingsAvatarVideoState, LoomPixelImage?), NoError> = { signal in
        prepareAvatarVideoImages(signal, includeCompleted: true) |> map { state, image in
            switch state {
            case let .start(thumb): return (.start(thumb: thumb), image)
            case let .progress(value): return (.progress(value), image)
            case let .complete(thumb, video, keyFrame): return (.complete(thumb: thumb, video: video, keyFrame: keyFrame), image)
            case .error: return (.error, image)
            }
        }
    }
    AppActions.register(.settingsSelectVideoAvatar) { context, input in
        selectVideoAvatar(context: context, path: input.0, localize: input.1, signal: { input.2(preparedSettingsAvatarVideoImages($0)) })
    }
    AppActions.register(.settingsShowAvatarConstructor) { context, input in
        presentAvatarConstructor(context: context, for: input.0) { object in
            input.1(SettingsAvatarConstructorSelection { updatePhoto, updateVideo in
                makeAvatarVideo(object, updatePhoto: updatePhoto, updateVideo: { updateVideo(preparedSettingsAvatarVideoImages($0)) })
            })
        }
    }
}

private func installPeerInfoAppActions() {
    if #available(macOS 10.15, *) {
        registerWalletAction(.peerInfoSendMoney) { showWalletSendMoney(context: $0, environment: makeAppWalletUIEnvironment($0), walletContext: $1, peer: $2.0, analyticsContext: $2.1) }
        registerForAccount(.peerInfoPreloadPeerCard) { preloadWalletPeerCard(context: $0, card: $1) }
        registerWalletAction(.peerInfoShowPeerBalance) { showWalletPeerBalance(context: $0, environment: makeAppWalletUIEnvironment($0), walletContext: $1, peer: $2.0, morphSource: $2.1, analyticsContext: $2.2) }
    } else {
        AppActions.register(.peerInfoSendMoney) { _, _ in }
        AppActions.register(.peerInfoPreloadPeerCard) { _, _ in }
        AppActions.register(.peerInfoShowPeerBalance) { _, _ in }
    }
    var loadingFragments = Set<PeerId>()
    registerForAccount(.peerInfoOpenFragment) { context, input in
        let peerId = input.0
        guard loadingFragments.insert(peerId).inserted else { return }
        let fragmentSubject: FragmentItemInfoScreenSubject
        switch input.1 {
        case let .username(value, _): fragmentSubject = .username(value)
        case let .phoneNumber(value): fragmentSubject = .phoneNumber(value)
        }
        let item = FragmentItemInitialData(context: context, peerId: peerId, subject: fragmentSubject)
            |> deliverOnMainQueue
            |> afterDisposed { loadingFragments.remove(peerId) }
        let lookup = peerInfoActionWait()?(item) ?? pendingToast(item, for: context.window)
        _ = lookup.startStandalone(next: { data in
            switch input.1 {
            case let .username(value, isMain):
                if !isMain, let data {
                    LoomScreens.present("wallet.collectible", context: context, state: data.screenState)
                } else {
                    let link = ShareLinkObject(context, link: "https://t.me/\(value)")
                    LoomScreens.present("share.modal", context: link.context, state: ["collectible": data?.usernameDetails ?? .null], native: ["share": link], window: context.window)
                }
            case let .phoneNumber(value):
                if let data {
                    LoomScreens.present("fragment.collectible", context: context, state: data.screenState)
                } else {
                    input.2(formatPhoneNumber(context: context, number: value))
                }
            }
        })
    }
}

private func installGroupCallScreenAppActions() {
    AppActions.register(.groupCallIsExternalChatOpen) { context, _ in isExternalChatOpen(context.concrete) }
    AppActions.register(.groupCallShowReactionsWindow) { context, input in
        ReactionsWindowController(context.concrete, peerId: input.0, selectedItems: [], react: input.1, onClose: input.2, presentation: input.3, name: input.4, moveTop: true, parentWindow: input.5 as? HandlerWindow).show(input.6)
    }
}

private func installCallsAppActions() {
    func joinConference(_ context: any AccountContextProtocol, _ input: (GroupCallInfo, InternalGroupCallReference)) -> Signal<ConferenceCallJoinResult, NoError> {
        requestOrJoinConferenceCall(context: context.concrete, initialInfo: input.0, reference: input.1) |> map { result in
            switch result {
            case let .success(callContext): return .success(callContext)
            case .fail: return .fail
            case let .samePeer(callContext): return .samePeer(callContext)
            }
        }
    }
    AppActions.register(.callsRequestOrJoinConferenceCall, joinConference)
}

let walletOnchainGiftHooks = WalletOnchainGiftHooks(
    restrictsCollectibleTrading: { StarsHooks.shared.restrictGiftResaleToStars },
    offerCard: { message in
        guard let card = StarGiftOnchainOfferCard(message: message) else { return nil }
        return WalletGiftOfferCard(offer: card.offer, messageId: card.messageId, allows: { decision, timestamp in
            switch decision {
            case .accept: return card.allows(.accept, at: timestamp)
            case .decline: return card.allows(.decline, at: timestamp)
            case .cancel: return card.allows(.cancel, at: timestamp)
            }
        })
    },
    offerRequestErrorMessage: { error in
        switch StarGiftOnchainOfferRequestFailure(code: Int(error.code), description: error.description) {
        case .walletSetup: return nil
        case let .message(text): return text
        }
    },
    withdrawalPasswordError: tonWalletWithdrawalPasswordError,
    platformFee: starGiftOnchainPlatformFee(_:basisPoints:),
    reviewHeader: { gift, context, close in
        let region = TransferUniqueGiftHeader.region(gift: gift, context: context, transferType: .onchainConfirmation(""), close: close)
        return WalletGiftReviewHeaderRegion(state: region.state, images: region.images, layers: region.layers, onEvent: region.onEvent)
    }
)

func makeAppWalletUIEnvironment(_ context: AccountContext) -> WalletAccountEnvironment {
    WalletAccountEnvironment(context: context, hooks: .init(
        restrictsCollectibleTrading: { StarsHooks.shared.restrictGiftResaleToStars },
        openChat: { context.pushChat($0) },
        openGift: { LoomScreens.present("stars.gift.nft", context: context, native: ["gift": StarGift.unique($0), "source": StarGiftNftSource.previewWear(.init(context.myPeer!), $0)]) },
        openGiftListing: { LoomScreens.present("stars.gift.nft", context: context, native: ["gift": StarGift.unique($0), "source": StarGiftNftSource.quickLook(nil, $0)]) },
        prepareOnrampNavigation: { url in
            let link = inApp(for: url.nsstring, context: context, openInfo: { peerId, _, messageId, initialAction in
                context.pushChat(peerId, focus: .init(messageId: messageId), action: initialAction)
            })
            guard case .followResolvedName = link else { return nil }
            return { execute(inapp: link, window: context.window) }
        },
        webFilePhoto: { chatMessageWebFilePhoto(account: $0, photo: $1, scale: $2, useActualDimensions: $3) }
    ))
}

private func installWalletAppActions() {
    if #available(macOS 10.15, *) {
        WalletUIHooks.install(.init(submit: LoomAppDataAccountBackend.submitTransfer,
            walletContext: { ($0 as? AccountContext)?.walletContext },
            makeEnvironment: { makeAppWalletUIEnvironment($0 as! AccountContext) },
            syncPasscodeCredential: syncPasscodeCredential(code:rootPath:),
            authenticateBiometrics: authenticateWalletBiometricsPrompt(namespace:lifetime:reason:completion:)
        ))
    }
    AppActions.register(.walletOpenGiftCraft) { context, input in
        let (gift, window) = input
        let owned = ProfileGiftsContext(account: context.account, peerId: context.peerId)
        openGiftCraft(context: context, gift: gift, profile: owned, pickFirst: false, demo: false, screen: nil, window: window, source: .automatic) { result in
            if let result {
                LoomScreens.present("stars.gift.nft", context: context, native: ["gift": StarGift.unique(result), "source": StarGiftNftSource.craftSuccess(result)], window: window)
            }
        }
    }
}

private func installPreviewSenderAppActions() {
    AppActions.register(.previewSenderMakeEmojies) { context, presentation in
        let panel = EmojiesPanel()
        guard let emojis = LoomScreens.controller("entertainment.emojies", context: context, native: ["panel": panel, "presentation": presentation as Any]) as? LoomScreenController else { return nil }
        return PreviewSenderEmojies(controller: emojis, update: { peerId, sendEmoji, sendAnimatedEmoji, chatInteraction in
            let interactions = EntertainmentInteractions(.emoji, peerId: peerId)
            interactions.sendEmoji = sendEmoji
            interactions.sendAnimatedEmoji = sendAnimatedEmoji
            panel.update(with: interactions, chatInteraction: chatInteraction as! ChatInteraction)
        })
    }
}

private func installQrStudioAppActions() {
    registerForAccount(.qrStudioShareImage) { context, input in
        LoomScreens.present("share.modal", context: context, native: ["share": LoomShareObject(context, path: input.0, link: input.1)], window: input.2)
    }
}
