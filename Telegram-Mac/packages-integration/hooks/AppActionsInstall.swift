import Cocoa
import TelegramMedia
import AppAnalytics
import Postbox
import SwiftSignalKit
import LoomAppKit; import FoundationUtils
import TelegramCore
import TelegramCoreBackend
import TelegramContext
import ChatMessageContent
import ChatModeTypes
import InputTextView
import SettingsUI
import PremiumUI
import DataUsageUI
import BusinessUI
import FeatureScreensUI
import ChannelSettingsUI
import ChatExportUI
import InviteLinksUI
import PollResultsUI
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
import InputDataUI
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
import PrivateCallScreen
import ImageCanvasUI
import ModelPreviewUI
import WalletUI
import TelegramHelpers
import QrStudioUI
import AvatarEditorUI
import HTMLBubbles
import TelegramMediaPlayer
import TelegramTheme
import TelegramUtils
import ChatHistoryModel
import ObjectiveC
import LockdownMode
import ColorPalette
import RichTextEditorCore
import WalletContext
import InputView
import LocalAnimations
import TelegramLinks
import UniqueGiftBackground
import SceneEffects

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
        sendAnimatedEmoji: ((StickerPackItem, StarGift.UniqueGift?, StickerPackCollectionInfo?, Int32?, NSRect?) -> Void)? = nil
    ) {
        panel = EmojiesPanel()
        guard let controller = EmojiesController(context, mode: mode, panel: panel, presentation: presentation, ignorePremium: ignorePremium, glass: glass, glassSurface: glassSurface, staticEmojiFilter: staticEmojiFilter) else {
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

func makeIntroStickersPicker(
    _ context: AccountContext,
    peerId: PeerId? = nil,
    chatInteraction: ChatInteraction? = nil,
    owner: LoomScreenController? = nil,
    onSend: @escaping (TelegramMediaFile) -> Void
) -> LoomScreenController? {
    let targetPeerId = peerId ?? context.peerId
    let chat = owner?.hostObject("ui.popover.sticker.chat") { StickersPanelChat() } ?? StickersPanelChat()
    let interactions = chat.interactions ?? EntertainmentInteractions(.stickers, peerId: targetPeerId)
    if chat.interactions == nil {
        chat.update(interactions: interactions, chatInteraction: chatInteraction ?? ChatInteraction(chatLocation: .peer(targetPeerId), context: context))
    }
    let key = "ui.popover.sticker"
    let controller: LoomScreenController? = owner?.hostObject(key) ?? StickersPanelController(context, mode: .intro, chat: chat)
    if let controller { _ = owner?.hostObject(key) { controller } }
    interactions.sendSticker = { [weak controller] file, _, _, _ in
        onSend(file)
        controller?.closePopover()
    }
    return controller
}

func openChatWithLockdown(
    _ context: AccountContext,
    peerId: PeerId,
    navigation: LoomNavigationHost? = nil,
    focusTarget: ChatFocusTarget? = nil,
    initialAction: ChatInitialAction? = nil,
    analyticsContext: AnalyticsContext? = nil,
    additional: Bool = false,
    beforePush: (() -> Void)? = nil
) {
    confirmLockdownChatNavigation(context: context, peerId: peerId) {
        beforePush?()
        let presentation = analyticsContext?.beginPresentation()
        defer { presentation?.end() }
        let controller = ChatController.makePage(context: context, chatLocation: .peer(peerId), focusTarget: focusTarget, initialAction: initialAction, additional: additional)
        if let analyticsContext { ChatController.binding(controller)?.inheritAnalyticsContext(analyticsContext) }
        (navigation ?? context.bindings.rootNavigation()).push(controller)
    }
}

func openOrFocusChat(
    _ context: AccountContext,
    peerId: PeerId,
    messageId: MessageId? = nil,
    initialAction: ChatInitialAction? = nil,
    scrollState: TableScrollState = TableScrollState.CenterEmpty,
    useNavigate: Bool = false
) {
    let navigation = context.bindings.rootNavigation()
    if let controller = ChatController.binding(navigation.controller), controller.chatInteraction.peerId == peerId {
        if let messageId { controller.chatInteraction.focusMessageId(nil, .init(messageId: messageId, string: nil), scrollState) }
    } else if useNavigate {
        navigateToChat(navigation: navigation, context: context, chatLocation: .peer(peerId), focusTarget: .init(messageId: messageId), initialAction: initialAction)
    } else { openChatWithLockdown(context, peerId: peerId, navigation: navigation, focusTarget: .init(messageId: messageId), initialAction: initialAction, additional: true) }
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
        SettingsLoomScreens.register, SessionsLoomScreens.register, NewsLoomScreens.register, PremiumLoomScreens.register,
        StickerSettingsLoomScreens.register, DataUsageLoomScreens.register, PasskeysLoomScreens.register, BusinessLoomScreens.register,
        AddTonBalanceLoomScreens.register, VerifyAgeLoomScreens.register, GigagroupLoomScreens.register, ForumSettingsLoomScreens.register,
        BoostLoomScreens.register, SidebarLoomScreens.register, ChannelAdminLoomScreens.register, ChannelSettingsLoomScreens.register, ChatExportLoomScreens.register, CommunityLoomScreens.register,
        InviteLinksLoomScreens.register, PollResultsLoomScreens.register, GroupCallScreenLoomScreens.register, CallsLoomScreens.register,
        SelectCountryLoomScreens.register, QrCard.register, StarsLoomScreens.register, ReportLoomScreens.register, PaymentsLoomScreens.register,
        PeerInfoLoomScreens.register, PreviewSenderLoomScreens.register, MonetizationLoomScreens.register, ChatListLoomScreens.register,
        ChatLoomScreens.register, AIAssistantLoomScreens.register, ContextAddReactionsListView.registerHostedStrip,
        {
            var aiWidgetHooks = AIAssistantWidgetHooks()
            aiWidgetHooks.renderHTMLWidgetSnapshot = HTMLWidgetSnapshot.render
            AIAssistantWidgetHooks.install(aiWidgetHooks)
        },
        ComposeLoomScreens.register, GalleryLoomScreens.register, InputDataLoomScreens.register, FeatureLoomScreens.register,
        AuthLoomScreens.register, ChangePhoneNumberLoomScreens.register, InstantPageLoomScreens.register, StoriesLoomScreens.register,
        WidgetLoomScreens.register, EditTagLabelLoomScreens.register, EntertainmentLoomScreens.register, PeerModerationLoomScreens.register,
        WebAppLoomScreens.register, StatisticsLoomScreens.register, AffiliateLoomScreens.register, InactiveChannelsLoomScreens.register,
        LocationLoomScreens.register, LoomAlertsBackend.install,
        { LockdownDialogsLoomScreens.register(bundle: AlertsLoomScreens.loomBundle) },
        ProxyLoomScreens.register, PasscodeLoomScreens.register, PrivateCallScreenLoomScreens.register, { ImageCanvasLoomScreens.register(paint: previewPaintInputs) },
        ModelPreviewLoomScreens.register, WalletLoomScreens.register, SelectColorLoomScreens.register
    ]
    screens.forEach { $0() }
}

private enum AppActionHandlers {
    static func openRelatedChat(_ context: AccountContext, _ input: (PeerId, AnalyticsContext)) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: input.0, inherited: input.1)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        openChatWithLockdown(context, peerId: input.0, analyticsContext: origin, additional: true)
    }

    static func shareLinkInWindow(_ context: any AccountContextProtocol, _ input: (String, Window)) {
        LoomScreens.present("share.modal", context: context, state: ["link": .string(input.0)], window: input.1)
    }

    static func hasWallet(_ context: any AccountContextProtocol, _: Void) -> Bool {
        if #available(macOS 10.15, *) { return (context as! AccountContext).walletContext != nil }
        return false
    }

    static func pushPeerInfo(_ context: any AccountContextProtocol, _ input: (LoomNavigationHost, PeerId)) {
        PeerInfoSession.push(navigation: input.0, context: context as! AccountContext, peerId: input.1)
    }

    static func openPeerInfo(_ context: AccountContext, _ peerId: PeerId) {
        PeerInfoSession.push(navigation: context.bindings.rootNavigation(), context: context, peerId: peerId)
    }

    static func openChat(_ context: any AccountContextProtocol, _ input: (LoomNavigationHost?, ChatLocation)) {
        navigateToChat(navigation: input.0, context: context as! AccountContext, chatLocation: input.1)
    }


    static func updateBirthday(_ context: any AccountContextProtocol, _ date: Date) { editAccountUpdateBirthday(date, context: context) }

    static func downloadAndApplyCloudTheme(_ context: any AccountContextProtocol, _ input: (TelegramTheme, ColorPalette?, Bool)) -> Signal<Never, Void> {
        Telegram.downloadAndApplyCloudTheme(context: context as! AccountContext, theme: input.0, palette: input.1, install: input.2)
    }

    static func showTranslateModal(_ context: AccountContext, _ input: (String?, String, String, Window)) {
        LoomScreens.present("translate.modal", context: context, state: ["from": .string(input.0 ?? ""), "toLang": .string(input.1), "text": .string(input.2), "standalone": true], window: input.3)
    }

    static func galleryOpenInfo(_ context: AccountContext, _ input: (PeerId, Bool, MessageId?, ChatInitialAction?)) {
        let (peerId, toChat, messageId, initialAction) = input
        if toChat {
            openOrFocusChat(context, peerId: peerId, messageId: messageId, initialAction: initialAction)
        } else { openPeerInfo(context, peerId) }
    }
}

func installAppActions() {
    AppActions.register(.messageEntityLink) { context, input in
        let (entities, text, offset, openInfo) = input
        guard let entity = entities.first(where: { $0.range.lowerBound == offset }) else { return nil }
        return entityLinkValue([entity], text, at: offset, context: context, openInfo: openInfo)
    }
    TelegramSkins.navigate = { account, destination in
        guard let context = account as? AccountContext, let main = MainShellSession.binding(context.bindings.mainController()) else { return }
        switch destination {
        case "story": AppActions.perform(.featureShowStoryCreator, context, (context.window, nil))
        case "secret": AppActions.perform(.chatListComposeCreateSecretChat, context, ())
        case "group": AppActions.perform(.chatListComposeCreateGroup, context, ())
        case "channel": AppActions.perform(.chatListComposeCreateChannel, context, ())
        case "saved": openChatWithLockdown(context, peerId: context.peerId)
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
    AffiliateUIHooks.makeCoinScene = { size in
        let scene = PremiumCoinSceneView(frame: CGRect(origin: .zero, size: size))
        scene.mode = .affiliate
        scene.updateLayout(size: size, transition: .immediate)
        return AffiliateCoinSceneHost(view: scene.sceneView, playAgain: scene.playAgain)
    }
    registerForAccount(.groupsInCommonOpenChat, AppActionHandlers.openRelatedChat)
    AppActions.register(.peerModerationPushPeerInfo, AppActionHandlers.pushPeerInfo)
    registerForAccount(.widgetShowStickerPackPreview) { context, input in
        LoomScreens.present("stickers.set", context: context, native: ["references": [StickerPackPreviewSource.stickers(.name(input.0))]], onResult: { if $0.isTruthy { input.1() } })
    }
    AppActions.register(.composeNavigateToChat, AppActionHandlers.openChat)
    AppActions.register(.composeMakeChannelVisibilityController) { context, input in
        guard let setup = ChannelVisibilityController(context: context, peerId: input.0, isChannel: input.1, isNew: input.2) else { return nil }
        return (controller: setup.controller, completion: setup.onComplete)
    }
    AppActions.register(.composeMakeChatController) { ChatController.makePage(context: $0 as! AccountContext, chatLocation: .peer($1)) }
    AppActions.register(.composeCropSquareCirclePhoto) { context, input in
        loadEditImageModalController(input.0, context: context, settings: .avatar, onResult: { url, _ in input.1(url) }, onClose: input.2, completion: input.3)
    }
    AppActions.register(.composeMakeNewGroupSelectPeersController) { LoomPeerPicker.makeGroupMembersController(context: $0, title: $1.0, done: $1.1, selectedPeers: $1.2, onComplete: $1.3) }
    installTranslateAppActions()
    AppActions.register(.peerMediaHasNonEmptyRichText) { _, text in instantPageText(text, styleStack: InstantPageTextStyleStack()).length > 0 }
    registerForAccount(.communitySelectChatToAdd, whenUnavailable: .single([])) { LoomPeerPicker.present(window: $0.window, context: $0, title: $1.0, source: .communityChats(excludePeerIds: $1.1), limit: 1) }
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
    installBusinessAppActions()
    installAvatarEditorAppActions()
    registerForAccount(.pollResultsOpenPeerInfo, AppActionHandlers.openPeerInfo)
    registerForAccount(.pollResultsMakeStickersPicker, whenUnavailable: nil) { context, input in
        guard let chatInteraction = input.1 as? ChatInteraction else { return nil }
        return makeIntroStickersPicker(context, peerId: input.0, chatInteraction: chatInteraction, onSend: input.2)
    }
    AppActions.register(.shareMakeChatController) { ChatController.makePage(context: $0.concrete, chatLocation: $1.0, initialAction: $1.1) }
    AppActions.register(.channelAdminPushPeerInfo, AppActionHandlers.pushPeerInfo)
    AppActions.register(.channelAdminParticipantModerationMenuItems) { channelParticipantModerationMenuItems(context: $0, channel: $1.0, member: $1.1, participant: $1.2) }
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
    PremiumAppActions.installBoarding()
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
                let controller = ChatController.makePage(context: context.concrete, chatLocation: .peer(peerId), focusTarget: .init(messageId: messageId), initialAction: initialAction)
                ChatController.binding(controller)?.inheritAnalyticsContext(destination)
                context.bindings.rootNavigation().push(controller)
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
    StarsHooks.installPurchaseAppActions()
    DateSelectorAppActions.install()
    InactiveChannelsAppActions.install()
    ReportAppActions.install()
    StatisticsAppActions.installStoryStatsAction()
    BoostHooks.installFeatureInfoAction()
    AppActions.register(.featureMakeCalendarController) { calendarPickerController(context: $0, current: $1.0, options: .init(modalHeight: $1.3, lowYear: $1.1, canBeNoYear: $1.2), select: $1.4) }
    AppActions.register(.featureOpenInstantView) { BrowserStateContext.get($0).open(tab: .instantView(url: $1.0, webPage: $1.1, anchor: nil)) }
    AppActions.register(.featureMakeGroupCallAvatarMenuItem) { GroupCallAvatarMenuItem($1, context: $0) }
    AppActions.register(.featureUpdateAccountBirthday, AppActionHandlers.updateBirthday)
}

private func installChatListAppActions() {
    AppActions.register(.chatListPushPeerInfo, AppActionHandlers.pushPeerInfo)
    registerForConcreteAccount(.chatListForumAction) { performForumAction(context: $0, peerId: $1.0.peer.id, view: $1.0.peerView, action: $1.1) }
    AppActions.register(.chatListFilterContextMenuItems) { filterContextMenuItems($1.0, unreadCount: $1.1, includeAllMuted: $1.2, context: $0, environment: $0.concrete) }
    AppActions.register(.chatListComposeCreateGroup) { context, _ in context.concrete.composeCreateGroup() }
    AppActions.register(.chatListComposeCreateSecretChat) { context, _ in context.concrete.composeCreateSecretChat() }
    AppActions.register(.chatListComposeCreateChannel) { context, _ in context.concrete.composeCreateChannel() }
    AppActions.register(.chatListNavigateToChat) { navigateToChat(navigation: $1.0, context: $0.concrete, chatLocation: $1.1, focusTarget: $1.2, initialAction: $1.3, additional: $1.4, animated: $1.5, navigationStyle: $1.6, instantSelection: $1.7) }
    AppActions.register(.chatListMakeChatControllerWithMode) { ChatController.makePage(context: $0.concrete, chatLocation: $1.0, mode: $1.1, chatLocationContextHolder: $1.2) }
    AppActions.register(.chatListMakeChatAdditionController) { ChatController.makePage(context: $0.concrete, chatLocation: $1, additional: true) }
    AppActions.register(.chatListMakeChatAdditionControllerWithFocus) { ChatController.makePage(context: $0.concrete, chatLocation: $1.0, focusTarget: $1.1, initialAction: $1.2, additional: true) }
    AppActions.register(.chatListMakeChatAdditionControllerWithMode) { ChatController.makePage(context: $0.concrete, chatLocation: $1.0, mode: $1.1, additional: true) }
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
    AppActions.register(.chatListNavigateToChatWithCallback) { context, input in
        let (navigation, chatLocation, mode, focusTarget, initialAction, holder, additional, style, analyticsContext, callback) = input
        navigateToChat(navigation: navigation, context: context.concrete, chatLocation: chatLocation, mode: mode, focusTarget: focusTarget, initialAction: initialAction, chatLocationContextHolder: holder, additional: additional, navigationStyle: style, callback: { chat in
            if let page = chat.page { callback(page) }
        }, analyticsContext: analyticsContext)
    }
    AppActions.register(.chatListMainEffectiveNavigation) { context, _ in context.concrete.bindings.mainViewController?.navigation ?? context.concrete.bindings.rootNavigation() }
    AppActions.register(.chatListMakeCreateForumTopicController) { ForumTopicInfoController(context: $0.concrete, purpose: .create, peerId: $1) }
    AppActions.register(.chatListMakeEditForumTopicController) { ForumTopicInfoController(context: $0.concrete, purpose: .edit($1.1, $1.2), peerId: $1.0) }
    AppActions.register(.chatListCrashReportCard) { context, _ in makeChatListCrashReportCard(context) }
    AppActions.register(.chatListOpenDemoAccount) { $0.concrete.sharedContext.openAccount(id: $1) }
}

private func installStarsAppActions() {
    registerForAccount(.starsOpenChat) { openChatWithLockdown($0, peerId: $1.0, initialAction: $1.1) }
    registerForAccount(.starsOpenChatAt) { openChatWithLockdown($0, peerId: $1.peerId, focusTarget: .init(messageId: $1)) }
    registerForAccount(.starsOpenChatIfNotCurrent) { openOrFocusChat($0, peerId: $1) }
    registerForAccount(.starsOpenPeerInfo, AppActionHandlers.openPeerInfo)
    registerForAccount(.starsOpenGiftsProfile) { PeerInfoSession.push(navigation: $0.bindings.rootNavigation(), context: $0, peerId: $1.0, mediaMode: .gifts, shake: false, starGiftsProfile: $1.1) }
    AppActions.register(.starsMessageEntityLink) { context, input in
        let (entities, text, location, openPeer) = input
        return entityLinkValue(entities, text, at: location, context: context, openInfo: { peerId, _, _, _ in openPeer(peerId) })
    }
    registerForAccount(.starsOpenLink) { execute(inapp: inApp(for: $1.0.nsstring, context: $0, openInfo: $1.1)) }
    registerForAccount(.starsGiftTransferBlockchainOption, whenUnavailable: nil) { makeGiftTransferBlockchainOption(context: $0, window: $1.0, gift: $1.1, reference: $1.2, profileGiftsContext: $1.3, analyticsContext: $1.4) }
    if #available(macOS 10.15, *) {
        registerForAccount(.starsCanManageOnchainGift, whenUnavailable: false) { WalletUI.canManageOnchainGift(peerId: $0.peerId, gift: $1, walletAddress: giftWalletAddress($0)) }
        registerForAccount(.starsCanMakeOnchainGiftOffer, whenUnavailable: false) { WalletUI.canMakeStarGiftOnchainOffer(context: $0, gift: $1, hooks: walletOnchainGiftHooks) }
        registerForAccount(.starsOpenMarketplaceWallet) { context, window in
            if context.walletContext != nil {
                WalletUI.showWallet(context: context, environment: makeAppWalletUIEnvironment(context), walletContext: context.walletContext, for: window)
            } else {
                LoomScreens.present("stars.list", context: context, native: ["currency": CurrencyAmount.Currency.ton, "source": Star_ListScreenSource.account], window: window)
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
    registerForAccount(.starsSelectContact, whenUnavailable: .single([])) { LoomPeerPicker.present(window: $0.window, context: $0, title: $1.1, limit: 1, confirmation: $1.2) }
    registerForAccount(.starsShowGalleryMedia) { showGalleryMedia(context: $0, medias: $1.0, parent: $1.1, firstIndex: 0, firstStableId: ChatHistoryEntryId.mediaId(0, $1.1), $1.2, nil) }
}

private func installEntertainmentAppActions() {
    AppActions.register(.entertainmentMakeChatInteraction) { ChatInteraction(chatLocation: .peer($1), context: $0) }
    AppActions.register(.entertainmentCurrentChatInteraction) { context, _ in ChatController.binding(context.bindings.rootNavigation().controller)?.chatInteraction }
    AppActions.register(.entertainmentMakeStickerImage) { presentStickerImageEditor(context: $0, window: $1.0, analyticsContext: $1.1, journey: $1.2, doneMenu: $1.3, completion: $1.4) }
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
    AppActions.register(.storiesPushMyStories) { context, _ in pushPeerMediaLoomMyStories(context: context as! AccountContext) }
    AppActions.register(.storiesShowListStory) { context, input in
        if let analyticsContext = input.3 {
            StoryModalController.ShowListStory(context: context as! AccountContext, listContext: input.0, peerId: input.1, initialId: input.2, analyticsContext: analyticsContext)
        } else { StoryModalController.ShowListStory(context: context as! AccountContext, listContext: input.0, peerId: input.1, initialId: input.2) }
    }
    AppActions.register(.storiesMakeStoryCanvas) { makeStoryCanvasController(context: $0, image: $1.0, setup: $1.1, previous: $1.2, apply: $1.3, cancel: $1.4) }
    AppActions.register(.storiesCropStoryPhoto) { context, input in
        let (window, url, completion) = input
        var completed = false
        let finish: (URL?) -> Void = { result in
            guard !completed else { return }
            completed = true
            completion(result)
        }
        loadEditImageModalController(url, context: context, settings: .story, canCutOut: true, allowsAnimation: true, onResult: { editedURL, _ in
            finish(editedURL == url ? nil : editedURL)
        }, onClose: { finish(nil) }) { editor in
            guard let editor else {
                finish(nil)
                LoomAppUI.info(L.unscoped.unknownError, for: window)
                return
            }
            LoomScreens.present(editor, for: window)
        }
    }
    AppActions.register(.storiesShowShareLink, AppActionHandlers.shareLinkInWindow)
    AppActions.register(.storiesPushPeerInfoIfNeeded) { context, peerId in
        let controller = PeerInfoSession.binding(context.bindings.rootNavigation().controller)
        if controller?.peerId != peerId {
            PeerInfoSession.push(navigation: context.bindings.rootNavigation(), context: context as! AccountContext, peerId: peerId)
        }
    }
    AppActions.register(.storiesShowShareStory) { context, input in
        let (media, hasLink, storyId, repostAction, presentation) = input
        let additionTopItems: ShareAdditionItems = .init(items: [.init(peer: TelegramStoryRepostPeerObject(), status: L.story.repostToMy)], topSeparator: "", bottomSeparator: "", selectable: false)
        LoomScreens.present("share.modal", context: context, native: ["share": ShareStoryObject(context, media: media, hasLink: hasLink, storyId: storyId, additionTopItems: additionTopItems, repostAction: repostAction), "presentation": presentation as Any])
    }
    AppActions.register(.storiesMakeInAppLink) { inApp(for: $1.0, context: $0 as? AccountContext, openInfo: $1.1) }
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
                navigateToChat(navigation: context.bindings.rootNavigation(), context: context, chatLocation: .peer(peerId), focusTarget: .init(messageId: messageId), initialAction: initialAction, additional: true, callback: { $0.page?.window?.makeKeyAndOrderFront(nil) })
            } else {
                PeerInfoSession.push(navigation: context.bindings.rootNavigation(), context: context, peerId: peerId)
                context.window.makeKeyAndOrderFront(nil)
            }
            navigatedAway()
        }, hashtag: nil, command: nil, applyProxy: nil, confirm: confirm)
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
                    navigateToChat(navigation: context.bindings.rootNavigation(), context: context, chatLocation: .peer(peerId), initialAction: action, additional: true)
                }
                return .complete()
            })])
        } else if let peerId {
            navigateToChat(navigation: context.bindings.rootNavigation(), context: context, chatLocation: .peer(peerId), initialAction: action, additional: true)
        }
        completed()
    }
    registerForAccount(.browserShareViaCallback) { context, input in
        LoomScreens.present("share.modal", context: context, native: ["share": ShareCallbackObject(context, callback: { input.1($0); return .complete() })], window: input.0)
    }
    registerForAccount(.browserOpenPeerInfo, AppActionHandlers.openPeerInfo)
    registerForAccount(.browserOpenChat) { navigateToChat(navigation: $0.bindings.rootNavigation(), context: $0, chatLocation: .peer($1.0), analyticsContext: $1.1) }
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
    registerForAccount(.browserShowSavedToDownloads) { _ = showSaveModal(for: $1.0, context: $0, animation: LocalAnimatedSticker.success_saved, shouldBlur: false, kind: $1.1, onReveal: $1.2, delay: 3.0).start() }
    registerForAccount(.browserUploadStory) { context, input in
        let (source, botPeer, text, window) = input
        _ = (Sender.generateMedia(for: .init(path: source), account: context.account, isSecretRelated: false, isUniquelyReferencedTemporaryFile: false) |> deliverOnMainQueue).startStandalone(next: { media, _ in
            LoomScreens.present("stories.privacy", context: context, native: ["presentation": theme, "reason": StoryPrivacyReason.upload(media, .init(botPeer)), "text": text as Any], window: window)
        })
    }
    registerForAccount(.browserSelectPeerForWebView) { LoomPeerPicker.selectSpecificPeerForWebView(context: $0, peerType: $1.0, botPeerId: $1.1, requestId: $1.2, buttonId: $1.3, maxQuantity: $1.4, window: $1.5, completion: $1.6) }

}

private func presentBrowserInvoice(context: any AccountContextProtocol, invoice: TelegramMediaInvoice, slug: String, window: Window, analyticsContext: AnalyticsContext, completion: @escaping (String) -> Void) {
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
    registerForAccount(.galleryOpenAdUrl) { execute(inapp: inApp(for: $1.0.nsstring, context: $0, peerId: nil, openInfo: $1.1, hashtag: nil, command: nil, applyProxy: nil, confirm: false)) }
    registerForAccount(.galleryOpenInfo, AppActionHandlers.galleryOpenInfo)
    registerForAccount(.galleryShowShare) { context, input in
        let (message, messages, window, analyticsContext) = input
        let journey = AnalyticsShareJourney(context: analyticsContext, entry: messages == nil ? .gallerySelection : .galleryGroup, source: .mediaViewer)
        if let controller = LoomScreens.modal("share.modal", context: context, native: ["share": ShareMessageObject(context, message, messages ?? []), "analyticsContext": analyticsContext as Any, "shareJourney": journey as Any]) {
            LoomScreens.present(controller, for: window)
        } else { journey.discard() }
    }
    registerForAccount(.galleryCaptionLink, whenUnavailable: nil) { context, input in
        let (message, type, text, close) = input
        if case let .FormattedDate(format, date) = type { return ChatMessageEntities.formattedDateData(format, date: date, message: message, context: context) }
        if case .BotCommand = type, message.peers[message.id.peerId]?.isMonoForum == true { return nil }
        return ChatMessageEntities.linkValue(type, text: text, message: message, context: context, openInfo: { peerId, toChat, postId, action in
            AppActionHandlers.galleryOpenInfo(context, (peerId, toChat, postId, action))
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
    AppActions.register(.galleryShowAdAbout) { LoomScreens.present("monetization.fragment_ads_info", context: $0, state: ["searchAd": true], window: $1) }
    registerForAccount(.galleryShowTranslate, AppActionHandlers.showTranslateModal)
    registerForAccount(.galleryCanSendHere, whenUnavailable: false) { context, message in
        let controller = context.bindings.rootNavigation().controller
        return message.peers[message.id.peerId]?.canSendMessage(media: message.media.first) == true && ChatController.binding(controller) != nil
    }
    registerForAccount(.gallerySendHere) { context, path in
        guard let controller = ChatController.binding(context.bindings.rootNavigation().controller) else { return }
        LoomScreens.present("media.preview_sender", context: context, state: ["openEditor": true], native: ["urls": [URL(fileURLWithPath: path)], "interaction": controller.chatInteraction])
    }
    registerForAccount(.galleryOpenSharedMedia) { pushController(PeerMediaLoomPage(context: $0, peerId: $1, isBot: false), on: $0) }
    registerForAccount(.galleryOpenDownloadSearch) { context, _ in context.bindings.mainViewController?.makeDownloadSearch() }
    registerForAccount(.galleryOpenRecognizedLink) { execute(inapp: inApp(for: $1.0.nsstring, context: $0, peerId: nil, openInfo: $1.1, confirm: true), afterComplete: $1.2) }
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
        guard let sharedContext = input.0 as? SharedAccountContext, let accountContext = accountContext as? AccountContext else { return }
        let callContext = GroupCallContext(call: input.1, peerMemberContextsManager: accountContext.peerChannelMemberCategoriesContextsManager, window: input.2)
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
    AppActions.register(.inputTextViewMakeEmojiPicker) { context, insert in
        AppActions.perform(.chatInputMakeEmojiPicker, context, ({ sticker, _, _, _, _ in
            let file = sticker.file._parse()
            insert(.animated(file, text: file.customEmojiText ?? file.stickerText ?? clown))
        }, { string, _ in
            insert(Updated_ChatTextInputState(string: string))
        })) ?? nil
    }
}

private func installInstantPageAppActions() {
    registerForAccount(.articleData, whenUnavailable: nil) { context, article in
        context.loomAppData.article(InstantPageStoredState.self) { [weak article] source, width, update in
            article?.subscribe(source, width: width, update: update) ?? {}
        }
    }
    registerForAccount(.instantPageOpenPeer) { context, input in
        let (peerId, openChat, messageId, action) = input
        if openChat {
            confirmLockdownChat(context: context, peerId: peerId) {
                context.bindings.rootNavigation().push(ChatController.makePage(context: context, chatLocation: .peer(peerId), focusTarget: .init(messageId: messageId), initialAction: action))
            }
        } else { AppActionHandlers.openPeerInfo(context, peerId) }
    }
    registerForAccount(.instantPageOpenUrl) { context, input in
        let (url, webpageId, progress, openPeer, setDisposable) = input
        setDisposable(nil)
        progress(0.07)
        let result = inApp(for: url.nsstring, context: context, openInfo: { openPeer($0, $1, $2, $3) }, applyProxy: { applyExternalProxy($0, accountManager: context.sharedContext.accountManager) })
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
    registerForAccount(.instantPageShowGallery) { showInstantViewGallery(context: $0, medias: $1.0.map(galleryInstantMedia), firstIndex: $1.1, $1.2 as? InteractionContentViewProtocol) }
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
    interaction.update(animated: false) { $0.updatedPeer { _ in message.peers[message.id.peerId] }.updatedMainPeer(message.peers[message.id.peerId]) }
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
    registerForAccount(.newsOpenMessage) { context, input in
        let canPresent = context.bindings.mainViewController?.newsChannelNavigationGuard()
        var focusTarget = ChatFocusTarget(messageId: input.0, string: nil)
        focusTarget.cachedAnchor = true
        navigateToChat(navigation: context.bindings.rootNavigation(), context: context, chatLocation: .peer(input.0.peerId), focusTarget: focusTarget, additional: canPresent != nil, newsRecommendationVisit: NewsRecommendationVisit(attribution: input.1, translation: input.2), canPresent: canPresent)
    }
    registerForAccount(.newsOpenPeer) { context, input in
        let canPresent = context.bindings.mainViewController?.newsChannelNavigationGuard()
        navigateToChat(navigation: context.bindings.rootNavigation(), context: context, chatLocation: .peer(input.0), additional: canPresent != nil, newsRecommendationVisit: NewsRecommendationVisit(attribution: input.1, translation: input.2), canPresent: canPresent)
    }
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
    registerForAccount(.newsSendStarsReaction) { sendNewsStarsReaction(context: $0, messageId: $1.0, sent: $1.1) }
    registerForAccount(.newsStarReactionsSheet) { context, messageId in
        _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Messages.Message(id: messageId)) |> deliverOnMainQueue).startStandalone(next: { message in
            guard let message = message?._asMessage() else { return }
            LoomScreens.present("stars.reaction", context: context, native: ["message": message])
        })
    }
    registerForAccount(.newsOpenComments) { context, input in
        let canPresent = context.bindings.mainViewController?.newsChannelNavigationGuard()
        let resolved = fetchAndPreloadReplyThreadInfo(context: context, subject: .channelPost(input), preload: false)
            |> take(1)
            |> deliverOnMainQueue
            |> mapToSignal { result -> Signal<LoomScreenHost, FetchChannelReplyThreadMessageError> in
                let mode: ReplyThreadMode = result.isChannelPost ? .comments(origin: input) : .replies(origin: input)
                let controller = ChatController.makePage(context: context, chatLocation: .thread(result.message), mode: .thread(mode: mode), focusTarget: nil, initialAction: nil, chatLocationContextHolder: result.contextHolder)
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
        let rect = NSMakeRect(0, 0, ContextAddReactionsListView.width(for: list.count, maxCount: 7, allowToAll: false) + 40, 60)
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
    AppActions.register(.newsOpenGallery) { context, input in
        let (media, parent, index, source, onViewingEnd) = input
        let transition = NewsFeedGalleryTransition(source: source, ids: media.indices.map { AnyHashable(ChatHistoryEntryId.mediaId($0, parent)) })
        newsFeedGalleryTransition = transition
        showGalleryMedia(context: context, medias: media, parent: parent, firstIndex: index, firstStableId: nil, transition, nil, onViewingEnd: onViewingEnd)
    }
    AppActions.register(.newsForward) { context, input in
        let (ids, onCopyLink) = input
        _ = (context.engine.data.get(EngineDataMap(ids.map { TelegramEngine.EngineData.Item.Messages.Message(id: $0) })) |> deliverOnMainQueue).startStandalone(next: { values in
            let messages = ids.compactMap { (values[$0] ?? nil)?._asMessage() }
            guard let first = messages.first, !messages.contains(where: { $0.isCopyProtected() }) else { return }
            let share = ShareMessageObject(context, first, messages)
            share.onCopyLink = onCopyLink
            LoomScreens.present("share.modal", context: share.context, native: ["share": share], window: context.window)
        })
    }
    AppActions.register(.newsQuickLook) { QuickLookPreview.current.show(context: $0, with: $1.0, stableId: .message($1.1), nil) }
}

private var newsFeedGalleryTransition: NewsFeedGalleryTransition?

private final class NewsFeedGalleryTransition: InteractionContentViewProtocol {
    private let source: (Int) -> NSView?
    private let ids: [AnyHashable]
    init(source: @escaping (Int) -> NSView?, ids: [AnyHashable]) { self.source = source; self.ids = ids }
    func contentInteractionView(for stableId: AnyHashable, animateIn: Bool) -> NSView? { ids.firstIndex(of: stableId).flatMap(source) }
    func interactionControllerDidFinishAnimation(interactive _: Bool, for stableId: AnyHashable) {
        if newsFeedGalleryTransition === self { newsFeedGalleryTransition = nil }
    }
    func addAccesoryOnCopiedView(for stableId: AnyHashable, view: NSView) {}
}

private func installPremiumAppActions() {
    registerForAccount(.premiumOpenChat) { context, input in
        let navigation = context.bindings.rootNavigation()
        if let chat = ChatController.binding(navigation.stack.first { ChatController.binding($0) != nil }), chat.chatInteraction.peerId == input.0 {
            chat.inheritAnalyticsContext(input.2)
            navigation.back()
            if let action = input.1 { chat.chatInteraction.invokeInitialAction(action: action) }
        } else { navigateToChat(navigation: navigation, context: context, chatLocation: .peer(input.0), initialAction: input.1, analyticsContext: input.2) }
    }
    registerForAccount(.premiumOpenBusinessFeature) { context, input in
        pushController(analyticsNavigationChild(analyticsContext: input.1) { makePremiumBusinessController(context: context, value: input.0) } as? LoomScreenHost, on: context)
    }
    registerForAccount(.premiumPreloadVideo, whenUnavailable: .complete()) { preloadVideoPrefix(postbox: $0.account.postbox, userLocation: .other, userContentType: .init(file: $1), resourceReference: .standalone(resource: $1.resource), duration: 3.0) }
    registerForAccount(.premiumOpenLink) { execute(inapp: inApp(for: $1.0.nsstring, context: $0, openInfo: $1.1), analyticsContext: $1.2) }
}

private func installSettingsAppActions() {
    AppActions.register(.settingsWithWalletAvailability) { context, completion in
        if #available(macOS 10.15, *) { (context as! AccountContext).withWalletAvailability(completion) } else { completion(false) }
    }
    AppActions.register(.settingsHasWallet, AppActionHandlers.hasWallet)
    registerForAccount(.settingsShowWallet) { context, input in
        if #available(macOS 10.15, *) { WalletUI.showWallet(context: context, environment: makeAppWalletUIEnvironment(context), walletContext: context.walletContext, for: input.0, morphSource: input.1) }
    }
    AppActions.register(.settingsWalletBalance) { context, _ in
        guard #available(macOS 10.15, *), let walletContext = (context as! AccountContext).walletContext else { return .single(nil) }
        return walletContext.state |> map { state -> Int64? in
            guard case .wallet = state.phase else { return nil }
            return state.balance.currentValue
        } |> distinctUntilChanged
    }
    AppActions.register(.settingsOpenQrStudio) { showQrStudio(context: $0, peerId: $0.peerId, morphSource: $1.0, analyticsContext: $1.1) }
    AppActions.register(.settingsPrefetchQrStudio) { context, _ in LoomShareArtwork.preload(context.engine) }
    registerForConcreteAccount(.settingsShowStarsList) { context, input in
        let controller = input.0 == .ton ? LoomScreens.modal("stars.list", context: context, native: ["currency": CurrencyAmount.Currency.ton, "source": Star_ListScreenSource.account]) : LoomScreens.modal("stars.list", context: context, native: ["source": Star_ListScreenSource.account])
        _ = LoomModalMorphContext.withSource(input.1 ?? LoomModalMorphContext.current) {
            LoomScreens.present(controller, for: context.window)
        }
    }
    AppActions.register(.settingsMakePremiumBoardingController) { PremiumBoardingController(context: $0, source: mapSettingsPremiumSource($1)) as? LoomScreenHost }
    AppActions.register(.settingsShowPremiumBoarding) { prem(with: PremiumBoardingController(context: $0, source: mapSettingsPremiumSource($1.0), openFeatures: $1.1), for: $1.2, morphSource: $1.3) }
    AppActions.register(.settingsShowPhotosGallery) { showPhotosGallery(context: $0, peerId: $1.0, firstStableId: $1.1, $1.2, nil) }
    AppActions.register(.settingsOpenWebBot) { openWebBot($1.0, context: $0, analyticsContext: $1.1) }
    AppActions.register(.settingsOpenInstantView) { BrowserStateContext.get($0).open(tab: .instantView(url: $1.0, webPage: $1.1, anchor: $1.2)) }
    AppActions.register(.settingsCachedInstantPage) { cachedInstantPage(postbox: $0.account.postbox, url: $1) |> map { $0.map { SettingsCachedInstantPage(webPage: $0.webPage, timestamp: $0.timestamp) } } }
    AppActions.register(.settingsUpdateCachedInstantPage) { updateCachedInstantPage(postbox: $0.account.postbox, url: $1.0, webPage: $1.1) }
    registerForAccount(.settingsSelectPrivacyPeers, whenUnavailable: .single([])) { LoomPeerPicker.present(window: $1.0, context: $0, title: $1.1, source: .chats(settings: [.groups, .contacts, .remote, .bots], premiumBlock: $1.2, miniappsBlock: $1.3), limit: 0, selectedPeerIds: $1.4) }
    AppActions.register(.settingsDownloadAndApplyCloudTheme, AppActionHandlers.downloadAndApplyCloudTheme)
    AppActions.register(.settingsInAppLink) { mapAppearanceInAppLink(inApp(for: $1, context: $0 as? AccountContext)) }
    registerForAccount(.settingsCloudThemes, whenUnavailable: .single(CloudThemesCachedData(themes: []))) { context, _ in context.cloudThemeList |> map { CloudThemesCachedData(themes: $0) } }
    registerForAccount(.settingsUpdatePrivacy) { $0.updatePrivacy($1.0, kind: $1.1) }
    AppActions.register(.selectColorMakeEmojisController) { context, input in
        let panel = EmojiesPanel(selectedItems: input.0.map { [EmojiesSectionRowItem.SelectedItem(source: .custom($0), type: .normal)] } ?? [])
        guard let emojis = EmojiesController(context, mode: .backgroundIcon, panel: panel, color: input.1) else { return nil }
        panel.update(with: input.2 as? EntertainmentInteractions, chatInteraction: ChatInteraction(chatLocation: input.3, context: context as! AccountContext))
        return emojis
    }
    AppActions.register(.settingsMakeChatController) { ChatController.makePage(context: $0.concrete, chatLocation: $1) }
    registerForAccount(.settingsPushPeerInfo) { PeerInfoSession.push(navigation: $1.0, context: $0, peerId: $1.1, animated: $1.2) }
    registerForAccount(.settingsOpenAccount) { $0.sharedContext.openAccount(id: $1) }
    AppActions.register(.settingsAccountUnreadCount) { context, account in
        Signal<Int32, NoError>.single(0) |> then(accountBadgeCount(account, sharedContext: context.sharedContext)) |> runOn(.mainQueue())
    }
    registerForAccount(.settingsShowStories) { StoryModalController.ShowStories(context: $0, isHidden: $1.0, initialId: $1.1, singlePeer: $1.2, analyticsContext: $1.3) }
    let preparedSettingsAvatarVideoImages: (Signal<VideoAvatarGeneratorState, NoError>) -> Signal<(SettingsAvatarVideoState, NSImage?), NoError> = { signal in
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
        LoomScreens.present("avatar.constructor", context: context, native: ["deliver": { (object: MediaObjectToAvatar) in
            input.1(SettingsAvatarConstructorSelection { updatePhoto, updateVideo in
                makeAvatarVideo(object, updatePhoto: updatePhoto, updateVideo: { updateVideo(preparedSettingsAvatarVideoImages($0)) })
            })
        }], window: input.0)
    }
}

private func installPeerInfoAppActions() {
    registerForAccount(.similarPeersOpenChat, AppActionHandlers.openRelatedChat)
    AppActions.register(.peerInfoHasWallet, AppActionHandlers.hasWallet)
    if #available(macOS 10.15, *) {
        registerWalletAction(.peerInfoSendMoney) { showWalletSendMoney(context: $0, environment: makeAppWalletUIEnvironment($0), walletContext: $1, peer: $2.0, analyticsContext: $2.1) }
        registerForConcreteAccount(.peerInfoPreloadPeerCard) { preloadWalletPeerCard(context: $0, card: $1) }
        registerWalletAction(.peerInfoShowPeerBalance) { showWalletPeerBalance(context: $0, environment: makeAppWalletUIEnvironment($0), walletContext: $1, peer: $2.0, morphSource: $2.1, analyticsContext: $2.2) }
    } else {
        AppActions.register(.peerInfoSendMoney) { _, _ in }
        AppActions.register(.peerInfoPreloadPeerCard) { _, _ in }
        AppActions.register(.peerInfoShowPeerBalance) { _, _ in }
    }
    AppActions.register(.peerInfoMakeGroupsInCommonController) { context, input in
        let colors = input.1 |> map { $0.map { GroupsInCommonColors(text: $0.text, background: $0.background, border: $0.border) } }
        return GroupsInCommonViewController(context: context, peerId: input.0, profileColors: colors, analyticsContext: input.2)
    }
    AppActions.register(.peerInfoOpenQrStudio) { showQrStudio(context: $0, peerId: $1.0, morphSource: $1.1, analyticsContext: $1.2) }
    AppActions.register(.peerInfoPrefetchQrStudio) { LoomShareArtwork.preload($0.engine, peer: $1) }
    registerForConcreteAccount(.peerInfoShowTranslateModal) { AppActionHandlers.showTranslateModal($0, ($1.0, $1.1, $1.2, $0.window)) }
    AppActions.register(.peerInfoMakeChannelVisibilityController) { ChannelVisibilityController(context: $0, peerId: $1.0, isChannel: $1.1, linksManager: $1.2) }
    AppActions.register(.peerInfoMakeChannelDiscussionSetupController) { ChannelDiscussionSetupController(context: $0, peer: $1) ?? LoomScreenHost() }
    AppActions.register(.peerInfoMakeWelcomeMessageController) { WelcomeMessageController(context: $0 as! AccountContext, peerId: $1) }
    AppActions.register(.peerInfoMakeGroupReactionsSettingsController) { ReactionsSettingsController(context: $0 as! AccountContext, peerId: $1.0, allowedReactions: $1.1, mode: .group) ?? LoomScreenHost() }
    registerForConcreteAccount(.peerInfoShowChannelReactions) { context, input in
        LoomScreens.open("channel.reactions", context: context, state: ChannelSettingsLoomScreens.channelReactionsState(context: context, peerId: input.0, allowed: input.1, maximum: input.3, paid: input.4), native: ["peerId": input.0, "availableReactions": input.2], presentation: .modal)
    }
    AppActions.register(.peerInfoMakeForumTopicEditController) { ForumTopicInfoController(context: $0 as! AccountContext, purpose: .edit($1.1, $1.2), peerId: $1.0) }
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
    AppActions.register(.peerInfoShowChannelParticipant) { LoomScreens.present("channel.participant", context: $0, state: ["peerId": .string(String($1.0.toInt64()))], native: ["participant": $1.1, "analyticsContext": $1.2 as Any]) }
    AppActions.register(.peerInfoPeerColors) { settingsPeerColorsLabelValue(peer: $1, context: $0) }
    registerForConcreteAccount(.peerInfoFormatPhoneNumber) { formatPhoneNumber(context: $0, number: $1) }
    AppActions.register(.peerInfoShowDisableSharingModal) { showDisableSharingModal(context: $0 as! AccountContext, peerId: $1.0, toggle: $1.1) }
    AppActions.register(.peerInfoExecuteNftLink) { execute(inapp: .nft(link: $1.0, slug: $1.1, context: $0 as! AccountContext)) }
    AppActions.register(.peerInfoNavigateToChat) { navigateToChat(navigation: $1.0, context: $0 as! AccountContext, chatLocation: $1.1, mode: $1.2, focusTarget: $1.3, chatLocationContextHolder: $1.4, additional: true, analyticsContext: $1.5) }
}

private func installGroupCallScreenAppActions() {
    AppActions.register(.groupCallPushPeerInfo, AppActionHandlers.pushPeerInfo)
    AppActions.register(.groupCallIsExternalChatOpen) { context, _ in isExternalChatOpen(context.concrete) }
    AppActions.register(.groupCallShowReactionsWindow) { context, input in
        ReactionsWindowController(context.concrete, peerId: input.0, selectedItems: [], react: input.1, onClose: input.2, presentation: input.3, name: input.4, moveTop: true, parentWindow: input.5).show(input.6)
    }
    AppActions.register(.groupCallMessageLink) { context, input in
        entityLinkValue(input.1, input.0, at: input.2, context: context, openInfo: { _, _, _, _ in })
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
    AppActions.register(.phoneCallSelectModalPeers) { LoomPeerPicker.present(window: $1.0, context: $0.concrete, title: $1.1, selectedPeerIds: $1.2) }
    AppActions.register(.phoneCallSelectNewCallPeers) { LoomPeerPicker.present(window: $1.0, context: $0.concrete, title: "", source: .contacts(topAction: PeerPickerTopAction(title: $1.2, color: theme.colors.accent, icon: theme.icons[.group_invite_via_link], callback: $1.3)), limit: $1.1, purpose: "newCall") }
}

private func installDataUsageAppActions() {
    AppActions.register(.dataUsageShowQuickLookPreview) { QuickLookPreview.current.show(context: $0 as! AccountContext, with: $1.0, stableId: $1.1, $1.2) }
    AppActions.register(.dataUsageOpenForum) { ForumUI.open($1.0, addition: $1.1, context: $0 as! AccountContext, threadId: $1.2) }
    registerForAccount(.dataUsageOpenMessage) { openChatWithLockdown($0, peerId: $1.peerId, focusTarget: .init(messageId: $1)) }
    AppActions.register(.dataUsageShowChatGallery) { showChatGallery(context: $0, message: $1.0, $1.1, nil, type: .alone, chatMode: nil, chatLocation: nil) }
    AppActions.register(.dataUsageClearWidgetStorage) { HTMLWidgetStorage.shared.removeAll(basePath: $0.account.basePath, peerId: $1) }
}

private func makeAvatarPickerInteractions(_ context: AccountContext, selectForeground: @escaping (TelegramMediaFile) -> Void, showPremium: @escaping (TelegramMediaFile, NSView) -> Void) -> EntertainmentInteractions {
    let interactions = EntertainmentInteractions(.stickers, peerId: context.peerId)
    interactions.sendSticker = { file, _, _, _ in selectForeground(file) }
    interactions.sendGIF = { file, _, _ in selectForeground(file) }
    interactions.sendAnimatedEmoji = { item, _, _, _, _ in selectForeground(item.file._parse()) }
    interactions.showStickerPremium = showPremium
    return interactions
}

private func installAvatarEditorAppActions() {
    AppActions.register(.avatarEditorMakeStickerPremiumPreview) { context, _ in StickerPremiumPreview(account: context.account) }
    registerForConcreteAccount(.avatarEditorMakeStickerPicker) { context, input in
        let chat = StickersPanelChat()
        chat.update(interactions: makeAvatarPickerInteractions(context, selectForeground: input.0, showPremium: input.1), chatInteraction: ChatInteraction(chatLocation: .peer(context.peerId), context: context))
        return StickersPanelController(context, mode: .selectAvatar, chat: chat)
    }
    registerForConcreteAccount(.avatarEditorMakeEmojiPicker) { context, input in
        let panel = EmojiesPanel()
        panel.update(with: makeAvatarPickerInteractions(context, selectForeground: input.0, showPremium: input.1), chatInteraction: ChatInteraction(chatLocation: .peer(context.peerId), context: context))
        return EmojiesController(context, mode: .selectAvatar, panel: panel)
    }
}

private func businessFilterCategory(_ category: BusinessChatCategory) -> ChatListFilterPeerCategories {
    switch category {
    case .existingChats: return .existingChats
    case .newChats: return .newChats
    case .contacts: return .contacts
    case .nonContacts: return .nonContacts
    }
}

private func installBusinessAppActions() {
    registerForAccount(.businessOpenCustomChat) { $0.bindings.rootNavigation().push(ChatController.makePage(context: $0, chatLocation: .peer($0.peerId), mode: $1.0, initialAction: $1.1)) }
    registerForAccount(.businessSelectChats) { context, request in
        let items = request.categories.map { ShareAdditionItem(peer: TelegramFilterCategory(category: businessFilterCategory($0)), status: "") }
        let additionTopItems = items.isEmpty ? nil : ShareAdditionItems(items: items, topSeparator: request.categoriesTopSeparator, bottomSeparator: request.categoriesBottomSeparator)
        LoomScreens.present("share.modal", context: context, native: ["share": BusinessSelectChatsCallbackObject(context, defaultSelectedIds: request.selected, contacts: request.contacts, additionTopItems: additionTopItems, limit: request.limit, limitReachedText: request.limitReachedText, callback: request.callback, excludePeerIds: request.excludePeerIds)])
    }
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
        openChat: { openChatWithLockdown(context, peerId: $0) },
        openGift: { LoomScreens.present("stars.gift.nft", context: context, native: ["gift": StarGift.unique($0), "source": StarGiftNftSource.previewWear(.init(context.myPeer!), $0)]) },
        openGiftListing: { LoomScreens.present("stars.gift.nft", context: context, native: ["gift": StarGift.unique($0), "source": StarGiftNftSource.quickLook(nil, $0)]) },
        prepareOnrampNavigation: { url in
            let link = inApp(for: url.nsstring, context: context, openInfo: { peerId, _, messageId, initialAction in
                openChatWithLockdown(context, peerId: peerId, focusTarget: .init(messageId: messageId), initialAction: initialAction)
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
            syncPasscodeCredential: syncPasscodeCredential(code:rootPath:)
        ))
    }
    AppActions.register(.walletAppPasslock) { _, _ in (Platform.current.application.delegate as? AppDelegate)?.passlock ?? .single(false) }
    AppActions.register(.walletOpenTonEarnings) { context, _ in LoomScreens.present("stars.list", context: context, native: ["currency": CurrencyAmount.Currency.ton, "source": Star_ListScreenSource.account]) }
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
        guard let emojis = EmojiesController(context, panel: panel, presentation: presentation) else { return nil }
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
        guard let window = input.2 as? Window else { return }
        LoomScreens.present("share.modal", context: context, native: ["share": LoomShareObject(context, path: input.0, link: input.1)], window: window)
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
            LoomScreens.present("stars.list", context: context, native: ["source": Star_ListScreenSource.buy(suffix: nil, amount: price), "analyticsContext": analyticsContext])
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
