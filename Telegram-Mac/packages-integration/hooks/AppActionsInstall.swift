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
import DataUsageUI
import FeatureScreensUI
import ChannelSettingsUI
import ChatExportUI
import GroupCallScreenUI
import CallsUI
import StarsUI
import PeerInfoUI
import PreviewSenderUI
import ChatListUI
import ChatUI
import AIAssistantUI
import GalleryUI
import FeatureNavigation
import InputDataUI; import LoomPlugins
import LoomUI
import AuthUI
import InstantPageRendering
import InstantPageUI
import NewsUI
import StoriesUI
import EntertainmentUI
import PeerModerationUI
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
import ObjectiveC
import LockdownMode
import ColorPalette
import RichTextEditorCore
import WalletContext
import InputView
import TelegramLinks
import UniqueGiftBackground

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

func registerForConcreteAccount<Input, Output>(_ action: AppAction<Input, Output>, _ handler: @escaping (AccountContext, Input) -> Output) {
    AppActions.register(action) { handler($0 as! AccountContext, $1) }
}

@available(macOS 10.15, *)
func registerWalletAction<Input>(_ action: AppAction<Input, Void>, _ handler: @escaping (AccountContext, WalletContext, Input) -> Void) {
    registerForConcreteAccount(action) { context, input in
        guard let wallet = context.walletContext else { return }
        handler(context, wallet, input)
    }
}

final class AppEmojiPicker {
    let controller: LoomScreenController
    let panel: EmojiesPanel
    let interactions: EntertainmentInteractions
    let chatInteraction: ChatInteraction

    init?(
        _ context: any AccountContextProtocol,
        mode: EmojiesControllerMode = .emoji,
        presentation: TelegramPresentationTheme? = nil,
        ignorePremium: Bool = false,
        glass: Bool = false,
        glassSurface: Bool = false,
        staticEmojiFilter: ((String) -> Bool)? = nil,
        analyticsScreen: AnalyticsScreen? = nil,
        analyticsContext: AnalyticsContext? = nil,
        sendEmoji: ((String, CGRect?) -> Void)? = nil,
        sendAnimatedEmoji: ((StickerPackItem, StarGift.UniqueGift?, StickerPackCollectionInfo?, Int32?, CGRect?) -> Void)? = nil
    ) {
        panel = EmojiesPanel()
        guard let controller = LoomScreens.controller("entertainment.emojies", context: context, state: ["mode": .string(mode.rawValue), "ignorePremium": .bool(ignorePremium), "glass": .bool(glass), "glassSurface": .bool(glassSurface)], native: ["panel": panel, "presentation": presentation as Any, "staticEmojiFilter": staticEmojiFilter as Any]) as? LoomScreenController else {
            return nil
        }
        if let analyticsContext { controller.analyticsContext = analyticsContext }
        if let analyticsScreen { controller.analyticsScreen = analyticsScreen }
        interactions = EntertainmentInteractions(.emoji, peerId: context.peerId)
        if let sendEmoji { interactions.sendEmoji = sendEmoji }
        if let sendAnimatedEmoji { interactions.sendAnimatedEmoji = sendAnimatedEmoji }
        chatInteraction = ChatInteraction(chatLocation: .peer(context.peerId), context: context)
        if let analyticsContext { chatInteraction.inheritedAnalyticsContext = analyticsContext }
        panel.update(with: interactions, chatInteraction: chatInteraction)
        self.controller = controller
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
        PremiumLoomScreens.register, ChatLoomScreens.register, CommunityLoomScreens.register, CallsLoomScreens.register, StarsLoomScreens.register,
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

    static func updateBirthday(_ context: any AccountContextProtocol, _ date: Date) { editAccountUpdateBirthday(date, context: context) }

    static func downloadAndApplyCloudTheme(_ context: any AccountContextProtocol, _ input: (TelegramTheme, ColorPalette?, Bool)) -> Signal<Never, Void> {
        Telegram.downloadAndApplyCloudTheme(context: context as! AccountContext, theme: input.0, palette: input.1, install: input.2)
    }
}

func installAppActions() {
    AppActions.register(.linkOpen) { context, input in
        let (url, confirm, analyticsContext, completed, openPeer) = input
        execute(inapp: inApp(for: url.nsstring, context: context.concrete, openInfo: openPeer ?? { peerId, toChat, messageId, action in
            toChat || messageId != nil || action != nil ? context.pushChat(peerId, focus: .init(messageId: messageId), action: action) : context.openProfile(peerId)
        }, confirm: confirm), afterComplete: completed, analyticsContext: analyticsContext)
    }
    AppActions.register(.linkInText) { entityLinkValue($1.0, $1.1, at: $1.2, context: $0, openInfo: $1.3) }
    TelegramSkins.navigate = { account, destination in
        guard let context = account as? AccountContext, let main = MainShellSession.binding(context.bindings.mainController()) else { return }
        switch destination {
        case "story": AppActions.perform(.featureShowStoryCreator, context, (context.window, nil, nil))
        case "secret": AppActions.perform(.chatListComposeCreateSecretChat, context, ())
        case "group": AppActions.perform(.chatListComposeCreateGroup, context, ())
        case "channel": AppActions.perform(.chatListComposeCreateChannel, context, ())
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
    AppActions.register(.hiddenChatsLeave) { _, _ in HiddenChatsCoordinator.shared.leaveAll(animated: true) }
    AppActions.register(.notificationAuthorizationStatus) { context, _ in
        UNUserNotifications.recurrentAuthorizationStatus(context as! AccountContext)
    }
    AppActions.register(.channelSettingsToggleReactionInput) { _, input in
        guard let control = LoomRichInputControl.find(in: input.0, id: input.1) else { return false }
        if !control.removeCustomEmoji(input.2), let item = input.3() {
            control.insert(item.file.map { .animated($0, text: item.text) } ?? .animated(item.fileId, text: item.text), at: input.4)
        }
        return true
    }
    AppActions.register(.qrStudioMoveWallpaperToCache) { moveWallpaperToCache(postbox: $0.account.postbox, wallpaper: $1) }
    AppActions.register(.chatExportFileStatus) { chatMessageFileStatus(context: $0, message: $1.0, file: $1.1) }
    installTranslateAppActions()
    installLocationAppActions()
    installChatExportAppActions()
    AppActions.register(.phoneNumberCurrentCountriesConfiguration) { context, _ in (context as! AccountContext).currentCountriesConfiguration }
    installQrStudioAppActions()
    AppActions.register(.monetizationAdMenuItems) { chatMenuItems(for: $1.0, entry: nil, textLayout: nil, chatInteraction: $1.1 as! ChatInteraction, fromAdPromo: true) }
    registerForAccount(.linkPreview, whenUnavailable: nil) { context, preview in
        context.loomAppData.linkPreview(existing: preview.existingURL) { [weak preview] url, webpage in
            preview?.prepare(url, webpage: webpage) ?? .complete()
        }
    }
    registerForAccount(.imageCanvasMakeStickerPicker, whenUnavailable: nil) { context, _ in ImageCanvasStickerPickerImpl(context: context) }
    installPreviewSenderAppActions()
    installWalletAppActions()
    installAvatarEditorAppActions()
    installDataUsageAppActions()
    installCallsAppActions()
    installGroupCallScreenAppActions()
    installPeerInfoAppActions()
    installSettingsAppActions()
    installPremiumAppActions()
    installNewsAppActions()
    installInstantPageAppActions()
    installInputTextViewAppActions()
    installCallsCoreAppActions()
    installGalleryAppActions()
    installBrowserAppActions()
    installStoriesAppActions()
    installEntertainmentAppActions()
    installStarsAppActions()
    installChatListAppActions()
    installFeatureNavigationAppActions()
}

private func installFeatureNavigationAppActions() {
    AppActions.register(.aboutFeatureOpenLink) { context, input in
        let (link, origin) = input
        let current = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: origin)
        let presentation = current.beginPresentation()
        defer { presentation.end() }
        let parsed = ChatHistoryLink.inApp(for: link.nsstring, context: context, openInfo: { peerId, toChat, messageId, initialAction in
            let destination = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: current)
            let presentation = destination.beginPresentation()
            defer { presentation.end() }
            if toChat || initialAction != nil {
                context.pushChat(peerId, focus: .init(messageId: messageId), action: initialAction, analyticsContext: destination)
            } else {
                PeerInfoSession.push(navigation: context.bindings.rootNavigation(), context: context.concrete, peerId: peerId, analyticsContext: destination)
            }
            context.window.makeKeyAndOrderFront(nil)
        }, confirm: false)
        ChatHistoryLink.execute(inapp: parsed, analyticsContext: current)
        if case .external = parsed.chatHistoryInAppLink { return false }
        return true
    }
    PremiumAppActions.installLimit()
    DateSelectorAppActions.install()
    InactiveChannelsAppActions.install()
    ReportAppActions.install()
    BoostHooks.installFeatureInfoAction()
    AppActions.register(.featureUpdateAccountBirthday, AppActionHandlers.updateBirthday)
}

private func installChatListAppActions() {
    AppActions.register(.chatListFilterContextMenuItems) { filterContextMenuItems($1.0, unreadCount: $1.1, includeAllMuted: $1.2, context: $0, environment: $0.concrete) }
    AppActions.register(.chatListComposeCreateGroup) { context, _ in context.concrete.composeCreateGroup() }
    AppActions.register(.chatListComposeCreateSecretChat) { context, _ in context.concrete.composeCreateSecretChat() }
    AppActions.register(.chatListComposeCreateChannel) { context, _ in context.concrete.composeCreateChannel() }
    AppActions.register(.chatListOpenPrivacySettings) { context, _ in execute(inapp: .settings(link: "tg://settings/privacy", context: context.concrete, section: .privacy(nil))) }
    AppActions.register(.chatListUpdateGlobalPeer) { context, _ in context.concrete.updateGlobalPeer() }
    AppActions.register(.chatListCollapseOrExpandArchive) { context, _ in context.concrete.bindings.mainViewController?.chatList.collapseOrExpandArchive() }
    AppActions.register(.chatListToggleHideArchive) { context, _ in context.concrete.bindings.mainViewController?.chatList.toggleHideArchive() }
    AppActions.register(.chatListSetAnimateGroupNextTransition) { $0.concrete.bindings.mainViewController?.chatList.setAnimateGroupNextTransition($1) }
    AppActions.register(.chatListHidePromoItem) { $0.concrete.bindings.mainViewController?.chatList.hidePromoItem($1) }
    AppActions.register(.chatListOpenPeerInNewWindow) { context, peerId in
        let context = context.concrete
        confirmLockdownChat(context: context, peerId: peerId) { appDelegate?.supportAccountContextValue?.openChat(peerId: peerId, parent: context) }
    }
    AppActions.register(.chatListInApp) { context, input in
        guard case let .followResolvedName(_, username, postId, _, account, _, _) = inApp(for: input.0 as NSString, context: context.concrete, peerId: input.1, openInfo: { _, _, _, _ in }, hashtag: nil, command: nil, applyProxy: nil, confirm: false) else { return nil }
        return (username, postId, account)
    }
    AppActions.register(.featureExternalContext) { appDelegate?.supportAccountContextValue?.getExternalContext(peerId: $1, accountId: $0.account.id) }
    AppActions.register(.chatListMainEffectiveNavigation) { context, _ in context.concrete.bindings.mainViewController?.navigation ?? context.concrete.bindings.rootNavigation() }
    AppActions.register(.chatListCrashReportCard) { context, _ in makeChatListCrashReportCard(context) }
    AppActions.register(.chatListOpenDemoAccount) { $0.concrete.sharedContext.openAccount(id: $1) }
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

private func installEntertainmentAppActions() {
    AppActions.register(.entertainmentMakeChatInteraction) { ChatInteraction(chatLocation: .peer($1), context: $0) }
    AppActions.register(.entertainmentCurrentChatInteraction) { context, _ in ChatController.binding(context.bindings.rootNavigation().controller)?.chatInteraction }
    AppActions.register(.entertainmentMakeStickerImage) { presentStickerImageEditor(context: $0, window: $1.0 as? HandlerWindow ?? $0.window, analyticsContext: $1.1, journey: $1.2, doneMenu: $1.3, completion: $1.4) }
    AppActions.register(.entertainmentDiceEmojies) { context, source in
        switch source {
        case .statusSmall: return context.diceCache.emojies_status_small
        case .status: return context.diceCache.emojies_status
        case let .reactionsSmall(limit): return context.diceCache.emojies_reactions_small(limit)
        case let .reactions(limit): return context.diceCache.emojies_reactions(limit)
        }
    }
}

private func installStoriesAppActions() {
}

private func installBrowserAppActions() {
    registerForAccount(.browserClassifyLink, whenUnavailable: .other) { context, url in
        if #available(macOS 10.15, *), WalletContext.isTonConnectUrl(normalizedTelegramLinkQuery(url)) { return .tonConnect }
        switch inApp(for: url.nsstring, context: context) {
        case .external: return .external
        case .shareUrl: return .shareUrl
        case let .tonsite(link, _): return .tonsite(link)
        case .instantView: return .instantView
        default: return .other
        }
    }
    registerForAccount(.browserOpenLink) { context, input in
        let (url, window, confirm, navigatedAway) = input
        let link = inApp(for: url.nsstring, context: context, openInfo: { peerId, toChat, messageId, initialAction in
            if context.isExternal, !isExternalChatOpen(context) { return }
            if toChat || initialAction != nil {
                context.openChat(.peer(peerId), focus: .init(messageId: messageId), action: initialAction, additional: true, opened: { $0.window?.makeKeyAndOrderFront(nil) })
            } else {
                PeerInfoSession.push(navigation: context.bindings.rootNavigation(), context: context, peerId: peerId)
                context.window.makeKeyAndOrderFront(nil)
            }
            navigatedAway()
        }, hashtag: nil, command: nil, applyProxy: { proxy in
            context.window.makeKeyAndOrderFront(nil)
            applyExternalProxy(proxy, accountManager: context.sharedContext.accountManager)
        }, confirm: confirm)
        execute(inapp: link, window: window)
    }
    registerForAccount(.browserOpenTelegramLink) { context, input in
        let (url, window, navigatedAway) = input
        let path = URL(string: url)?.pathComponents
        let isMTProto = path == ["/", "proxy"]
        if isMTProto || path == ["/", "socks"] {
            let link = inApp(for: url.nsstring, context: context, applyProxy: { proxy in
                guard let mainWindow = appDelegate?.currentContext?.window else { return }
                mainWindow.deminiaturize(nil)
                mainWindow.makeKeyAndOrderFront(nil)
                applyExternalProxy(proxy, accountManager: context.sharedContext.accountManager)
            })
            if case let .socks(_, settings, _, _) = link,
               (1...65535).contains(settings.port),
               !settings.host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                switch (isMTProto, settings.connection) {
                case (true, .mtp), (false, .socks5):
                    execute(inapp: link, window: window)
                    return
                default: break
                }
            }
        }
        AppActions.perform(.browserOpenLink, context, (url, window, false, navigatedAway))
    }
    registerForAccount(.browserResolveInstantView, whenUnavailable: .single(nil)) { context, url in
        resolveInstantViewUrl(account: context.account, url: url) |> map { result in
            if case let .instantView(_, webPage, _) = result { return webPage }
            return nil
        }
    }
    registerForAccount(.browserShareInlineQuery) { context, input in
        let (inputQuery, chatTypes, peerId, completed) = input
        let action: ChatInitialAction = .inputText(text: .init(inputText: inputQuery), behavior: .automatic)
        if let chatTypes {
            LoomScreens.present("share.modal", context: context, native: ["share": SharefilterCallbackObject(context, limits: chatTypes, callback: { peerId, threadId in
                if let threadId {
                    _ = (ForumUI.openTopic(threadId, peerId: peerId, context: context, animated: true, addition: true, initialAction: action) |> take(1)).start()
                } else {
                    context.openChat(.peer(peerId), action: action, additional: true)
                }
                return .complete()
            })])
        } else if let peerId {
            context.openChat(.peer(peerId), action: action, additional: true)
        }
        completed()
    }
    registerForAccount(.browserShareViaCallback) { context, input in
        LoomScreens.present("share.modal", context: context, native: ["share": ShareCallbackObject(context, callback: { input.1($0); return .complete() })], window: input.0)
    }
    AppActions.register(.browserOpenInvoice) { presentBrowserInvoice(context: $0, invoice: $1.0, slug: $1.1, window: $1.2, analyticsContext: $1.3, completion: $1.4) }
    registerForAccount(.browserShowLoginWidget) { context, input in
        let (domain, bot, clientData, flags, matchCodes, userIdHint, oauthUrl, inAppOrigin, completion) = input
        let widgetData = LoginWidgetData(domain: domain, bot: EnginePeer(bot), clientData: clientData, flags: flags, subject: .url(url: oauthUrl, inAppOrigin: inAppOrigin), matchCodes: matchCodes, userIdHint: userIdHint)
        showLoginWidgetConfirmation(context: context, data: widgetData) { result in
            switch result {
            case let .accepted(url): completion(.accepted(url: url))
            case .cancelled: completion(.cancelled)
            case .failed: completion(.failed)
            }
        }
    }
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

private func installGalleryAppActions() {
    registerForAccount(.galleryCaptionLink, whenUnavailable: nil) { context, input in
        let (message, type, text, close) = input
        if case let .FormattedDate(format, date) = type { return ChatMessageEntities.formattedDateData(format, date: date, message: message, context: context) }
        if case .BotCommand = type, message.peers[message.id.peerId]?.isMonoForum == true { return nil }
        return ChatMessageEntities.linkValue(type, text: text, message: message, context: context, openInfo: { peerId, toChat, postId, action in
            toChat ? context.pushChat(peerId, focus: .init(messageId: postId), action: action, additional: true, reuse: .focus(.CenterEmpty)) : context.openProfile(peerId)
            close()
        }, botCommand: { commandText in
            close()
            let input = ChatTextInputState(inputText: commandText)
            guard let interaction = ChatController.binding(context.bindings.rootNavigation().controller)?.chatInteraction, interaction.peerId == message.id.peerId else {
                _ = Sender.enqueue(input: input, context: context, peerId: message.id.peerId, replyId: nil, threadId: message.threadId, atDate: nil).start()
                return
            }
            confirmChatPaidMessages(interaction, count: chatPaidMessageTextCount(input), analyticsContext: interaction.captureAnalyticsContext(), invoke: { [weak interaction] in
                guard let interaction else { return }
                _ = Sender.enqueue(input: input, context: context, peerId: message.id.peerId, replyId: nil, threadId: message.threadId, atDate: nil, sendPaidMessageStars: interaction.presentation.sendPaidMessageStars).start()
            })
        }, hashtag: { hashtag in
            context.bindings.globalSearch(hashtag, message.id.peerId, nil)
            close()
        }, applyProxy: { server in
            applyExternalProxy(server, accountManager: context.sharedContext.accountManager)
            close()
        }, openBank: { _ in }, openPhoneNumber: nil, openTonAddress: nil, confirm: true)
    }
    registerForAccount(.galleryCanSendHere, whenUnavailable: false) { context, message in
        let controller = context.bindings.rootNavigation().controller
        return message.peers[message.id.peerId]?.canSendMessage(media: message.media.first) == true && ChatController.binding(controller) != nil
    }
    registerForAccount(.gallerySendHere) { context, path in
        guard let controller = ChatController.binding(context.bindings.rootNavigation().controller) else { return }
        LoomScreens.present("media.preview_sender", context: context, state: ["openEditor": true], native: ["urls": [URL(fileURLWithPath: path)], "interaction": controller.chatInteraction])
    }
    registerForAccount(.galleryOpenDownloadSearch) { context, _ in context.bindings.mainViewController?.makeDownloadSearch() }
    registerForAccount(.galleryStickerSender, whenUnavailable: nil) { context, message in
        guard let controller = ChatController.binding(context.bindings.rootNavigation().controller), controller.chatInteraction.peerId == message.id.peerId else { return nil }
        let sticker = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 0), partialReference: nil, resource: LocalFileMediaResource(fileId: 0), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/webp", size: nil, attributes: [.Sticker(displayText: "", packReference: nil, maskData: nil)], alternativeRepresentations: [])
        guard let peer = controller.chatInteraction.peer, peer.canSendMessage(controller.chatInteraction.mode.isThreadMode, media: sticker, threadData: controller.chatInteraction.presentation.threadInfo, cachedData: controller.chatInteraction.presentation.cachedData) else { return nil }
        return { [weak controller] path in
            guard let interaction = controller?.chatInteraction else { return }
            confirmChatPaidMessages(interaction, count: 1, analyticsContext: interaction.captureAnalyticsContext(), invoke: { [weak interaction] in
                interaction?.sendMedia([MediaSenderContainer(path: path, isFile: false)])
            })
        }
    }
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
    AppActions.register(.callsCoreCachedGroupCallContexts) { context, _ in context.concrete.cachedGroupCallContexts }
}

private func installInputTextViewAppActions() {
    registerForAccount(.inputTextViewShowTranslate) { context, input in
        let (window, from, draft, analyticsContext, onUse) = input
        LoomScreens.present("translate.modal", context: context, state: ["from": .string(from ?? ""), "toLang": .string(appAppearance.languageCode), "text": .string(draft.inputText)], native: ["entities": draft.messageTextEntities(), "draft": draft, "onUse": onUse, "analyticsContext": analyticsContext], window: window)
    }
}

private func installInstantPageAppActions() {
    registerForAccount(.articleData, whenUnavailable: nil) { context, article in
        context.loomAppData.article(InstantPageStoredState.self) { [weak article] source, widths, update in
            article?.subscribe(source, widths: widths, update: update) ?? {}
        }
    }
    registerForAccount(.instantPageOpenUrl) { context, input in
        let (url, webpageId, progress, setDisposable) = input
        setDisposable(nil)
        progress(0.07)
        let result = inApp(for: url.nsstring, context: context, openInfo: { $1 ? context.openChat(.peer($0), focus: .init(messageId: $2), action: $3) : context.openProfile($0) }, applyProxy: { applyExternalProxy($0, accountManager: context.sharedContext.accountManager) })
        if case let .external(externalUrl, _) = result, let webpageId, LockdownMode.effectiveRule(for: .links) == .allow {
            let anchor = externalUrl.range(of: "#").map { String(externalUrl[$0.upperBound...]) }
            setDisposable((webpagePreviewWithProgress(account: context.account, urls: [externalUrl], webpageId: webpageId) |> deliverOnMainQueue).start(next: { result in
                switch result {
                case let .result(webpage):
                    if let webpage {
                        progress(1.0)
                        BrowserStateContext.get(context).open(tab: .instantView(url: externalUrl, webPage: webpage.webpage, anchor: anchor))
                    }
                case let .progress(value):
                    progress(CGFloat(0.07 + value * (1.0 - 0.07)))
                }
            }))
        } else {
            progress(1.0)
            execute(inapp: result)
        }
    }
}

#if DEBUG
private let newsTracesChatBubbles = ProcessInfo.processInfo.environment["TG_NEWS_TRACE_FILE"]?.isEmpty == false
#endif

private final class NewsChannelInteractions {
    private struct Key: Hashable {
        let account: PeerId
        let peer: PeerId
    }

    private struct Entry {
        weak var interaction: ChatInteraction?
        let peer: Peer?
    }

    private let lock = NSLock()
    private var entries: [Key: Entry] = [:]
    private var order: [Key] = []
    private let limit = 64

    func interaction(for message: Message, context: any AccountContextProtocol) -> ChatInteraction {
        let key = Key(account: context.peerId, peer: message.id.peerId)
        let peer = message.peers[message.id.peerId]
        lock.lock()
        let cached = entries[key]
        lock.unlock()
        if let cached, let interaction = cached.interaction, samePeer(cached.peer, peer) { return interaction }
        let interaction = newsPostInteraction(message, context: context)
        lock.lock()
        entries[key] = Entry(interaction: interaction, peer: peer)
        order.removeAll { $0 == key }
        order.append(key)
        if order.count > limit { entries[order.removeFirst()] = nil }
        lock.unlock()
        return interaction
    }

    private func samePeer(_ lhs: Peer?, _ rhs: Peer?) -> Bool {
        guard let lhs, let rhs else { return lhs == nil && rhs == nil }
        return lhs.isEqual(rhs)
    }
}

private let newsChannelInteractions = NewsChannelInteractions()

private func newsPostInteraction(_ message: Message, context: any AccountContextProtocol) -> ChatInteraction {
    let interaction = ChatInteraction(chatLocation: .peer(message.id.peerId), context: context, isLogInteraction: true, disableSelectAbility: true)
    interaction.update(animated: false) { $0.updatingHeader { ($0.peer, $0.mainPeer) = (message.peers[message.id.peerId], message.peers[message.id.peerId]) } }
    interaction.vote = { id, options, _ in _ = context.engine.messages.requestMessageSelectPollOption(messageId: id, opaqueIdentifiers: options).startStandalone() }
    return interaction
}

private let newsPresentations = Atomic<[CGFloat: (theme: TelegramPresentationTheme, presentation: TelegramPresentationTheme)]>(value: [:])

private func newsPresentation(fontSize: CGFloat) -> TelegramPresentationTheme {
    let current = theme
    if let cached = newsPresentations.with({ $0[fontSize] }), cached.theme === current { return cached.presentation }
    let made = TelegramPresentationTheme(colors: current.colors, cloudTheme: current.cloudTheme, search: current.search, chatList: current.chatList, tabBar: current.tabBar, icons: current.icons, bubbled: false, fontSize: fontSize, wallpaper: current.wallpaper, emoticonThemes: current.emoticonThemes, backgroundSize: current.backgroundSize)
    _ = newsPresentations.modify { value in
        var value = value.filter { $0.value.theme === current }
        value[fontSize] = (current, made)
        return value
    }
    return made
}

private func installNewsAppActions() {
    registerForAccount(.newsNavigationGuard, whenUnavailable: nil) { context, _ in context.bindings.mainViewController?.newsChannelNavigationGuard() }
    AppActions.register(.newsMakePostContent) { context, input in
        let (message, column, fontSize, report, openPeer) = input
        guard !message.text.isEmpty || !message.media.isEmpty || message.attributes.contains(where: { $0 is RichTextMessageAttribute }) else { return nil }
        let presentationStarted = CACurrentMediaTime()
        let presentation = newsPresentation(fontSize: fontSize)
        let interactionStarted = CACurrentMediaTime()
        let interaction = newsChannelInteractions.interaction(for: message, context: context)
        let bind: () -> Void = {
            interaction.reportFeedEvent = report
            interaction.openInfo = { peerId, _, target, _ in openPeer(peerId, target) }
        }
        let key = "\(message.id)_\(message.stableVersion)_\(message.text.hashValue)_\(message.media.map { $0.id })_\(column)_\(presentation.fontSize)_\(ObjectIdentifier(theme))_\(appAppearance.language.languageCode)"
        let contentStarted = CACurrentMediaTime()
        func appendTrace(_ timings: inout String) {
            #if DEBUG
            if newsTracesChatBubbles {
                let bubble = ChatMessagePreview.chatBubblePrepareCost(for: message, width: column + 120, interaction: interaction, presentation: presentation)
                timings += bubble.map { String(format: " chat %.2f", $0) } ?? " chat -"
            }
            #endif
        }
        if message.media.isEmpty, let body = ChatMessagePreview.makeNewsBody(for: message, column: column, interaction: interaction, presentation: presentation) {
            let bodyEnded = CACurrentMediaTime()
            var drawn = NewsNativePostContent(key: key, size: body.size, textOrigin: body.textOrigin, collapsedHeight: body.collapsedHeight, shortCollapsedHeight: body.shortCollapsedHeight, shortCollapsedLineEnd: body.shortCollapsedLineEnd)
            drawn.drawn = NewsDrawnPostBody(text: body.text, linkInfo: body.linkInfo, openLink: { bind(); return body.openLink($0) })
            drawn.timings = String(format: "theme %.2f interaction %.2f content %.2f ", (interactionStarted - presentationStarted) * 1000, (contentStarted - interactionStarted) * 1000, (bodyEnded - contentStarted) * 1000) + body.sections
            appendTrace(&drawn.timings)
            return drawn
        }
        if message.text.isEmpty, !message.media.isEmpty, let preview = ChatMessagePreview.makeNewsPreview(for: message, column: column, interaction: interaction, presentation: presentation) {
            let previewEnded = CACurrentMediaTime()
            var drawn = NewsNativePostContent(key: key, size: preview.size, textOrigin: preview.origin, collapsedHeight: nil)
            drawn.drawnPreview = NewsDrawnPostPreview(origin: preview.origin, parts: preview.parts, under: preview.under, over: preview.over, anchors: preview.anchors, openLink: { bind(); return preview.openLink($0) }, open: { bind(); return preview.open($0) })
            drawn.timings = String(format: "theme %.2f interaction %.2f content %.2f ", (interactionStarted - presentationStarted) * 1000, (contentStarted - interactionStarted) * 1000, (previewEnded - contentStarted) * 1000) + preview.sections
            appendTrace(&drawn.timings)
            return drawn
        }
        let native = newsPostInteraction(message, context: context)
        native.reportFeedEvent = report
        native.openInfo = { peerId, _, target, _ in openPeer(peerId, target) }
        guard let content = ChatMessagePreview.makeNewsContent(for: message, column: column, interaction: native, presentation: presentation) else { return nil }
        let contentEnded = CACurrentMediaTime()
        var result = NewsNativePostContent(key: key, size: content.size, textOrigin: content.textOrigin, collapsedHeight: content.collapsedHeight, shortCollapsedHeight: content.shortCollapsedHeight, shortCollapsedLineEnd: content.shortCollapsedLineEnd, makeView: content.makeView)
        result.openLink = ChatMessagePreview.openNativeLink
        result.claimOwner = content.claimOwner
        result.timings = String(format: "theme %.1f interaction %.1f content %.1f ", (interactionStarted - presentationStarted) * 1000, (contentStarted - interactionStarted) * 1000, (contentEnded - contentStarted) * 1000) + content.sections
        return result
    }
    AppActions.register(.newsDrawnImageSource) { _, _ in ChatMessagePreview.drawnImageSource }
    registerForAccount(.newsOpenComments) { context, input in
        let canPresent = context.bindings.mainViewController?.newsChannelNavigationGuard()
        let resolved = fetchAndPreloadReplyThreadInfo(context: context, subject: .channelPost(input), preload: false)
            |> take(1)
            |> deliverOnMainQueue
            |> mapToSignal { result -> Signal<LoomScreenHost, FetchChannelReplyThreadMessageError> in
                let mode: ReplyThreadMode = result.isChannelPost ? .comments(origin: input) : .replies(origin: input)
                let controller = LoomScreens.controller("chat.screen", context: context, native: ["location": ChatLocation.thread(result.message), "mode": ChatMode.thread(mode: mode), "holder": result.contextHolder as Any]) as! LoomScreenController
                if result.isChannelPost, !result.message.isNotAvailable, let opening = ChatController.binding(controller)?.preloadOpeningComments() {
                    return (opening |> map { _ in controller }) |> castError(FetchChannelReplyThreadMessageError.self)
                }
                return .single(controller)
            }
        _ = withLoomSpinner(resolved |> deliverOnMainQueue, progress: LoomSpinnerBinding.current, window: context.window).start(next: { controller in
            guard canPresent?() != false else { return }
            ChatController.binding(controller)?.applyHiddenChatsCommentsFloor()
            let navigation = context.bindings.rootNavigation()
            if let canPresent {
                navigation.push(controller, true, while: canPresent)
            } else { navigation.push(controller) }
        }, error: { _ in })
    }
    AppActions.register(.newsReactionsPanel) { context, input in
        let (list, react) = input
        guard !list.isEmpty else { return nil }
        let rect = CGRect(x: 0, y: 0, width: ContextAddReactionsListView.width(for: list.count, maxCount: 7, allowToAll: false) + 40, height: 60)
        let view = ContextAddReactionsListView.make(frame: rect, context: context, list: list, add: { value, _, fromRect in react(value, fromRect) })
        let appearance = ContextAddReactionsListView.owner(of: view)
        let cursor = appearance?.canAppearFromCursor == true
        return LoomMenuPresenter.TopPanel(view: view, size: rect.size, extra: cursor ? LoomMenuPresenter.topPanelOverlap : 0,
                                          appear: cursor ? { [weak appearance] in appearance?.appearFromCursor($0) } : nil)
    }
    AppActions.register(.newsReactionEffect) { context, landing in
        guard let context = context as? AccountContext, !context.isLite(.emoji_effects) else { landing.landed(); return }
        NewsReactionEffects.play(context: context, landing: landing)
    }
}

private func installPremiumAppActions() {
    registerForAccount(.premiumOpenBusinessFeature) { context, input in
        let id: String
        switch input.0 {
        case .business_location: id = "business.location"
        case .business_hours: id = "business.hours"
        case .quick_replies: id = "business.quickreplies"
        case .greeting_message, .away_message: id = "business.message"
        case .business_bots: id = "business.chatbot"
        case .business_intro: id = "business.intro"
        case .business_links: id = "business.links"
        default: return
        }
        let page = LoomScreens.controller(id, context: context, state: input.0 == .away_message ? ["kind": "away"] : [:])
        trackNavigationChild(page, analyticsContext: input.1)
        pushController(page as? LoomScreenHost, on: context)
    }
    registerForAccount(.premiumPreloadVideo, whenUnavailable: .complete()) { preloadVideoPrefix(postbox: $0.account.postbox, userLocation: .other, userContentType: .init(file: $1), resourceReference: .standalone(resource: $1.resource), duration: 3.0) }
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
    registerForAccount(.settingsCloudThemes, whenUnavailable: .single(CloudThemesCachedData(themes: []))) { context, _ in context.cloudThemeList |> map { CloudThemesCachedData(themes: $0) } }
    registerForAccount(.settingsUpdatePrivacy) { $0.updatePrivacy($1.0, kind: $1.1) }
    registerForAccount(.settingsOpenAccount) { $0.sharedContext.openAccount(id: $1) }
    AppActions.register(.settingsAccountUnreadCount) { context, account in
        Signal<Int32, NoError>.single(0) |> then(accountBadgeCount(account, sharedContext: context.sharedContext)) |> runOn(.mainQueue())
    }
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
        registerForConcreteAccount(.peerInfoPreloadPeerCard) { preloadWalletPeerCard(context: $0, card: $1) }
        registerWalletAction(.peerInfoShowPeerBalance) { showWalletPeerBalance(context: $0, environment: makeAppWalletUIEnvironment($0), walletContext: $1, peer: $2.0, morphSource: $2.1, analyticsContext: $2.2) }
    } else {
        AppActions.register(.peerInfoSendMoney) { _, _ in }
        AppActions.register(.peerInfoPreloadPeerCard) { _, _ in }
        AppActions.register(.peerInfoShowPeerBalance) { _, _ in }
    }
    AppActions.register(.featureOpenQrStudio) { showQrStudio(context: $0, peerId: $1.0, morphSource: $1.1, analyticsContext: $1.2) }
    AppActions.register(.peerInfoWelcomeContents) { welcomeChatContents(context: $0, peerId: $1) }
    var loadingFragments = Set<PeerId>()
    registerForConcreteAccount(.peerInfoOpenFragment) { context, input in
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
    AppActions.register(.peerInfoPeerColors) { settingsPeerColorsLabelValue(peer: $1, context: $0) }
    AppActions.register(.peerInfoShowDisableSharingModal) { showDisableSharingModal(context: $0 as! AccountContext, peerId: $1.0, toggle: $1.1) }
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

private func installDataUsageAppActions() {
    AppActions.register(.dataUsageShowQuickLookPreview) { $0.openGallery(.file($1.0, $1.1), from: $1.2) }
    AppActions.register(.dataUsageOpenForum) { ForumUI.open($1.0, addition: $1.1, context: $0 as! AccountContext, threadId: $1.2) }
    AppActions.register(.dataUsageShowChatGallery) { $0.openGallery(.message($1.0), from: $1.1) }
    AppActions.register(.dataUsageClearWidgetStorage) { HTMLWidgetStorage.shared.removeAll(basePath: $0.account.basePath, peerId: $1) }
}

private func installAvatarEditorAppActions() {
    AppActions.register(.avatarEditorMakeStickerPremiumPreview) { context, _ in StickerPremiumPreview(account: context.account) }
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
    AppActions.register(.walletAppPasslock) { _, _ in (Platform.current.application.delegate as? AppDelegate)?.passlock ?? .single(false) }
    AppActions.register(.walletOpenTonEarnings) { context, _ in context.showStars(currency: .ton) }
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
    AppActions.register(.previewSenderAvailableMessageEffects) { context, _ in context.diceCache.availableMessageEffects |> map { $0?.messageEffects ?? [] } }
}

private func installQrStudioAppActions() {
    AppActions.register(.shareTarget) { LoomShareArtwork.target($0.engine, $1, $0.privacy) }
    AppActions.register(.stickerResourcePath) { LoomStickerBrowser.resourcePath($0.engine, $1) }
    registerForAccount(.qrStudioShareImage) { context, input in
        LoomScreens.present("share.modal", context: context, native: ["share": LoomShareObject(context, path: input.0, link: input.1)], window: input.2)
    }
    AppActions.register(.qrStudioCachedPatternGlyph) { _, file in UniqueGiftPatternGlyphs.shared.cachedGlyph(fileId: UniqueGiftBackgroundContent.Pattern.file(file).fileId)?.template }
    AppActions.register(.qrStudioLoadPatternGlyph) { UniqueGiftPatternGlyphs.shared.glyph(context: $0, pattern: .file($1)) |> map(\.template) }
    AppActions.register(.qrStudioGiftImages) { context, _ in
        let images = UniqueGiftLoomImages(context: context)
        return (images, { gift, height in UniqueGiftBackgroundContent(gift: gift).map { images.backdrop($0, giftCenterY: height * 0.5, cornerRadius: 16) } })
    }
    registerForAccount(.qrStudioMakeEmojiPicker, whenUnavailable: nil) { context, input in
        guard let picker = AppEmojiPicker(context, mode: .emoji, presentation: input.0, glass: true, staticEmojiFilter: input.1, sendEmoji: { emoji, _ in input.2(nil, emoji) }, sendAnimatedEmoji: { sticker, _, _, _, _ in input.2(sticker.file._parse(), nil) }) else {
            return nil
        }
        let chatInteraction = picker.chatInteraction
        return QrStudioEmojiPicker(controller: picker.controller, setSelected: { [weak panel = picker.panel] fileIds, unicode in
            _ = chatInteraction
            let custom = fileIds.sorted(by: { ($0.value, $0.key) < ($1.value, $1.key) }).map { EmojiesSectionRowItem.SelectedItem(source: .custom($0.key), type: .normal, index: $0.value) }
            let builtin = unicode.sorted(by: { ($0.value, $0.key) < ($1.value, $1.key) }).map { EmojiesSectionRowItem.SelectedItem(source: .builtin($0.key), type: .normal, index: $0.value) }
            panel?.setSelectedItems(custom + builtin)
        })
    }
}

private func installChatExportAppActions() {
    registerForAccount(.chatExportLoadHistoryPage, whenUnavailable: .never()) { context, input in
        let location: ChatHistoryLocation = .Navigation(index: input.1, anchorIndex: input.1, count: input.2, side: .lower)
        return chatHistoryViewForLocation(location, context: context, chatLocation: .peer(input.0), fixedCombinedReadStates: nil, tag: nil, orderStatistics: [.combinedLocation], chatLocationContextHolder: input.3, chatLocationInput: input.4)
        |> mapToSignal { update -> Signal<MessageHistoryView, NoError> in
            guard case let .HistoryView(view, _, _, _) = update, !view.isLoading else { return .never() }
            return .single(view)
        }
    }
    AppActions.register(.chatExportServiceMessageText) { context, message in
        let (text, entities, _) = serviceMessageText(message, account: context.account)
        return (text, entities)
    }
    sweepExportStaging()
}

private func installLocationAppActions() {
    AppActions.register(.locationConfirmSend) { _, input in
        let (interaction, analyticsContext, invoke) = input
        let accountContext = interaction.locationContext
        let getAnalyticsContext = { Analytics.shared.captureContext(engine: accountContext.engine, peerId: interaction.locationPeerId, inherited: analyticsContext) }
        let analyticsPresentation = getAnalyticsContext().beginPresentation()
        defer { analyticsPresentation.end() }
        guard let chatInteraction = interaction as? ChatInteraction else { invoke(); return }
        let context = chatInteraction.context
        confirmLocationSendPayment(chatInteraction, presentation: chatInteraction.presentation, context: context, analyticsContext: getAnalyticsContext, showPurchase: { price, analyticsContext in
            context.showStars(.buy(amount: price), analyticsContext: analyticsContext)
        }, invoke: invoke)
    }
}

private final class AppTranslateRichLayout: TranslateRichLayout {
    let layout: InstantPageV2Layout
    let theme: InstantPageTheme
    let fullHeight: CGFloat
    let collapsedHeight: CGFloat

    init(layout: InstantPageV2Layout, theme: InstantPageTheme, fullHeight: CGFloat, collapsedHeight: CGFloat) {
        self.layout = layout
        self.theme = theme
        self.fullHeight = fullHeight
        self.collapsedHeight = collapsedHeight
    }
}

extension ArticlePreview: @retroactive TranslateRichPreviewSurface {
    public func update(layout: any TranslateRichLayout) {
        guard let wrapped = layout as? AppTranslateRichLayout else { return }
        update(layout: wrapped.layout, theme: wrapped.theme)
    }
}

private func installTranslateAppActions() {
    var hooks = TranslateHooks()
    hooks.aiEditorCloudStyle = { settings in
        ChatAIEditorSettings(kind: ChatAIEditorSettings.Kind(rawValue: settings.kind.rawValue) ?? .style, language: settings.language, emojify: settings.emojify, style: settings.style).cloudStyle
    }
    hooks.clearAIEditorSettings = { ChatAIEditorSettings.save(nil, postbox: $0, peerId: $1) }
    hooks.observeAIEditorSettings = { engine, peerId in
        ChatAIEditorSettings.observe(engine: engine, peerId: peerId) |> map { saved in
            saved.map { TranslateAIEditorSettings(kind: TranslateAIEditorSettings.Kind(rawValue: $0.kind.rawValue) ?? .style, language: $0.language, emojify: $0.emojify, style: $0.style) }
        }
    }
    hooks.richTextInstantPageFromBlocks = { richTextInstantPage(from: outgoingBlocks(fromSelection: $0), media: [:]) }
    hooks.richTextPlainPreview = richTextPlainPreview(from:)
    hooks.richTextCoreBlocks = { coreBlocks(fromOutgoing: richTextOutgoing(from: $0).0) }
    hooks.layoutRichPage = { page, available, collapsedLimit, presentation in
        let webpage = TelegramMediaWebpage(
            webpageId: MediaId(namespace: 0, id: 0),
            content: .Loaded(TelegramMediaWebpageLoadedContent(
                url: "", displayUrl: "", hash: 0, type: nil,
                websiteName: nil, title: nil, text: nil,
                embedUrl: nil, embedType: nil, embedSize: nil, duration: nil,
                author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false,
                image: nil, file: nil, story: nil, attributes: [],
                instantPage: page
            ))
        )
        let ipTheme = ChatInstantPageTheme.buildInstantPageTheme(for: presentation, isIncoming: true, isBubbled: false)
        let layout = layoutInstantPageV2(webpage: webpage, instantPage: page, boundingWidth: available, horizontalInset: 0, theme: ipTheme)
        let fullHeight = layout.items.map(\.frame.maxY).max() ?? layout.contentSize.height
        var snapped: CGFloat = 0
        for item in layout.items {
            if case let .text(textValue) = item {
                for line in textValue.textItem.lines {
                    let bottom = textValue.frame.minY + line.frame.maxY
                    if bottom <= collapsedLimit { snapped = max(snapped, bottom) }
                }
            } else if item.frame.maxY <= collapsedLimit { snapped = max(snapped, item.frame.maxY) }
        }
        return AppTranslateRichLayout(layout: layout, theme: ipTheme, fullHeight: fullHeight, collapsedHeight: snapped > 0 ? snapped + 2 : collapsedLimit)
    }
    hooks.makeRichPreviewSurface = { context in
        guard let rich = ArticlePreview() else { return nil }
        rich.view.layer?.masksToBounds = true
        rich.context = context
        return rich
    }
    TranslateHooks.install(hooks)
}

private func entityLinkValue(_ entities: [MessageTextEntity], _ text: String, at location: Int, context: any AccountContextProtocol,
                             openInfo: @escaping (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void) -> Any? {
    let source = text.normalizedMarkOrder as NSString
    let covering = concatMessageAttributes(entities)
        .filter { $0.range.lowerBound <= location && location < min($0.range.upperBound, source.length) }
        .sorted { $0.range.lowerBound < $1.range.lowerBound }
    for entity in covering {
        let range = NSRange(location: entity.range.lowerBound, length: min(entity.range.upperBound, source.length) - entity.range.lowerBound)
        if let value = ChatMessageEntities.linkValue(entity.type, text: source.substring(with: range), message: nil, context: context, openInfo: openInfo,
                                                     botCommand: { _ in }, hashtag: { _ in }, applyProxy: { _ in }, openBank: { _ in },
                                                     openPhoneNumber: nil, openTonAddress: nil, confirm: true) { return value }
    }
    return nil
}
