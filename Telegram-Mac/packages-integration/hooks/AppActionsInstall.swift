import Cocoa
import TelegramMedia
import AppAnalytics
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramCore
import TelegramContext
import HiddenChats
import HiddenSpaceUI
import SettingsUI
import SessionsUI
import PremiumUI
import StickerSettingsUI
import DataUsageUI
import PasskeysUI
import BusinessUI
import AddTonBalanceUI
import VerifyAgeUI
import GigagroupUI
import ForumSettingsUI
import ChannelAdminUI
import ChannelSettingsUI
import ChatExportUI
import CommunityUI
import InviteLinksUI
import PollResultsUI
import GroupCallScreenUI
import CallsUI
import SelectCountryUI
import StarsUI
import ReportUI
import PaymentsUI
import PeerInfoUI
import PreviewSenderUI
import MonetizationUI
import ChatListUI
import ChatUI
import AIAssistantUI
import ComposeUI
import GalleryUI
import InputDataUI
import AudioPlayerUI
import AuthUI
import ChangePhoneNumberUI
import InstantPageUI
import NewsUI
import StoriesUI
import WidgetUI
import EditTagLabelUI
import EntertainmentUI
import PeerModerationUI
import WebAppUI
import StatisticsUI
import AffiliateUI
import InactiveChannelsUI
import LocationUI
import AlertsUI
import ProxyUI
import PasscodeUI
import PrivateCallScreen
import ImageCanvasUI
import ModelPreviewUI
import WalletUI
import SelectColorUI
import GroupsInCommonUI
import PassportUI
import TranslateUI
import PhoneNumberUtils
import QrStudioUI
import ChatModeTypes
import AvatarEditorUI
import BoostUI
import SelectPeersUI
import ShareUI
import HTMLBubbles
import QuickSwitcher
import WallpaperUI
import TelegramMediaPlayer
import TelegramTheme
import TelegramUtils
import ChatHistoryModel
import ObjectiveC
import CoreMedia
import PeerMediaUI
import LockdownMode
import TelegramMediaUtils
import DateSelectorUI
import ColorPalette
import WalletContext
import FolderSharingUI
import SidebarUI
import CalendarUI
import TelegramCallsCore
import AboutFeatureUI
import AvatarUI
import InputView
import LocalAnimations
import TelegramLinks

func installLoomScreens() {
    SettingsLoomScreens.register()
    SessionsLoomScreens.register()
    PremiumLoomScreens.register()
    StickerSettingsLoomScreens.register()
    DataUsageLoomScreens.register()
    PasskeysLoomScreens.register()
    BusinessLoomScreens.register()
    AddTonBalanceLoomScreens.register()
    VerifyAgeLoomScreens.register()
    GigagroupLoomScreens.register()
    ForumSettingsLoomScreens.register()
    ChannelAdminLoomScreens.register()
    ChannelSettingsLoomScreens.register()
    ChatExportLoomScreens.register()
    CommunityLoomScreens.register()
    InviteLinksLoomScreens.register()
    PollResultsLoomScreens.register()
    GroupCallScreenLoomScreens.register()
    CallsLoomScreens.register()
    SelectCountryLoomScreens.register()
    StarsLoomScreens.register()
    ReportLoomScreens.register()
    PaymentsLoomScreens.register()
    PeerInfoLoomScreens.register()
    PreviewSenderLoomScreens.register()
    MonetizationLoomScreens.register()
    ChatListLoomScreens.register()
    ChatLoomScreens.register()
    AIAssistantLoomScreens.register()
    ComposeLoomScreens.register()
    GalleryLoomScreens.register()
    InputDataLoomScreens.register()
    AudioPlayerLoomScreens.register()
    AuthLoomScreens.register()
    ChangePhoneNumberLoomScreens.register()
    InstantPageLoomScreens.register()
    StoriesLoomScreens.register()
    WidgetLoomScreens.register()
    EditTagLabelLoomScreens.register()
    EntertainmentLoomScreens.register()
    PeerModerationLoomScreens.register()
    WebAppLoomScreens.register()
    StatisticsLoomScreens.register()
    AffiliateLoomScreens.register()
    InactiveChannelsLoomScreens.register()
    LocationLoomScreens.register()
    AlertsLoomScreens.register()
    ProxyLoomScreens.register()
    PasscodeLoomScreens.register()
    PrivateCallScreenLoomScreens.register()
    ImageCanvasLoomScreens.register()
    ModelPreviewLoomScreens.register()
    WalletLoomScreens.register()
    SelectColorLoomScreens.register()
}

func installAppActions() {
    AppActions.register(.hiddenChatsOpen) { context, _ in
        if let controller = HiddenChatsPhraseController(context: context) {
            context.bindings.rootNavigation().push(controller)
        }
    }
    AppActions.register(.hiddenChatsLeave) { _, _ in
        HiddenChatsCoordinator.shared.leaveAll(animated: true)
    }
    AppActions.register(.hiddenChatsIsPrivate) { context, _ in
        HiddenChatsContext.context(for: context.account).visibility |> map { $0.isPrivate } |> distinctUntilChanged
    }
    AppActions.register(.blockedPeersOpenPeerInfo) { context, input in
        PeerInfoController.push(navigation: input.0, context: context as! AccountContext, peerId: input.1)
    }
    AppActions.register(.developerUpdateGraphicContext) { _, _ in
        appDelegate?.updateGraphicContext()
    }
    AppActions.register(.notificationAuthorizationStatus) { context, _ in
        UNUserNotifications.recurrentAuthorizationStatus(context as! AccountContext) |> map { NotificationAuthorizationStatus(rawValue: $0.rawValue) ?? .notDetermined }
    }
    AppActions.register(.passkeysOpenAppealLink) { context, url in
        guard let context = context as? AccountContext else {
            return
        }
        let link = inApp(for: url.nsstring, context: context, openInfo: { peerId, _, _, action in
            confirmLockdownChatNavigation(context: context, peerId: peerId) {
                context.bindings.rootNavigation().push(ChatController(context: context, chatLocation: .peer(peerId), initialAction: action))
            }
        })
        execute(inapp: link)
    }
    AppActions.register(.channelSettingsEnableBetaFeatures) { _, _ in
        enableBetaFeatures
    }
    AppActions.register(.inviteLinksShareLink) { context, input in
        if let modal = ShareModalController(ShareLinkObject(context as! AccountContext, link: input.0)) {
            showModal(with: modal, for: input.1)
        }
    }
    AppActions.register(.inviteLinksOpenPeerInfo) { context, peerId in
        let context = context as! AccountContext
        PeerInfoController.push(navigation: context.bindings.rootNavigation(), context: context, peerId: peerId)
    }
    AppActions.register(.inviteLinksShareQrImage) { context, input in
        if let modal = ShareModalController(QrStudioShareObject(context as! AccountContext, path: input.0, link: input.1)) {
            showModal(with: modal, for: input.2)
        }
    }
    AppActions.register(.affiliateOpenPeerInfo) { context, peerId in
        guard let context = context as? AccountContext else {
            return
        }
        PeerInfoController.push(navigation: context.bindings.rootNavigation(), context: context, peerId: peerId)
    }
    AppActions.register(.groupsInCommonOpenChat) { context, input in
        guard let context = context as? AccountContext else {
            return
        }
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: input.0, inherited: input.1)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        confirmLockdownChatNavigation(context: context, peerId: input.0) {
            let presentation = origin.beginPresentation()
            defer { presentation.end() }
            let controller = ChatAdditionController(context: context, chatLocation: .peer(input.0))
            controller.inheritAnalyticsContext(origin)
            context.bindings.rootNavigation().push(controller)
        }
    }
    AppActions.register(.peerModerationPushPeerInfo) { context, input in
        PeerInfoController.push(navigation: input.0, context: context as! AccountContext, peerId: input.1)
    }
    AppActions.register(.peerModerationMakePeerInfoController) { context, peer in
        PeerInfoController(context: context as! AccountContext, peer: peer)
    }
    AppActions.register(.passportShowDocumentsGallery) { context, input in
        guard let context = context as? AccountContext else {
            return
        }
        showSecureIdDocumentsGallery(context: context, medias: input.0, firstIndex: input.1, input.2)
    }
    AppActions.register(.widgetDownloadAndApplyCloudTheme) { context, input in
        downloadAndApplyCloudTheme(context: context as! AccountContext, theme: input.0, palette: input.1, install: input.2)
    }
    AppActions.register(.widgetShowStickerPackPreview) { context, input in
        guard let context = context as? AccountContext else {
            return
        }
        if let preview = StickerPackPreviewModalController(context, peerId: nil, references: [.stickers(.name(input.0))], onAdd: input.1) {
            showModal(with: preview, for: context.window)
        }
    }
    AppActions.register(.widgetOpenAppearance) { context, _ in
        if let controller = AppAppearanceViewController(context: context) {
            context.bindings.rootNavigation().push(controller)
        }
    }
    AppActions.register(.widgetThemeAppearanceThumb) { context, input in
        themeAppearanceThumbAndData(context: context, bubbled: input.0, parent: input.1, source: input.2, thumbSource: .widget) |> map { $0.0 }
    }
    AppActions.register(.composeNavigateToChat) { context, input in
        navigateToChat(navigation: input.0, context: context as! AccountContext, chatLocation: input.1)
    }
    AppActions.register(.composeMakeChannelVisibilityController) { context, input in
        guard let setup = ChannelVisibilityController(context: context, peerId: input.0, isChannel: input.1, isNew: input.2) else { return nil }
        return (controller: setup.controller, completion: setup.onComplete)
    }
    AppActions.register(.composeMakeChatController) { context, peerId in
        ChatController(context: context as! AccountContext, chatLocation: .peer(peerId))
    }
    AppActions.register(.composeCropSquareCirclePhoto) { context, input in
        loadEditImageModalController(input.0, context: context, settings: .disableSizes(dimensions: .square, circle: true), onResult: { url, _ in
            input.1(url)
        }, onClose: input.2, completion: input.3)
    }
    installTranslateAppActions()
    installCommunityAppActions()
    installStatisticsAppActions()
    installLocationAppActions()
    installChatExportAppActions()
    installPhoneNumberUtilsAppActions()
    installQrStudioAppActions()
    installMonetizationAppActions()
    installImageCanvasAppActions()
    installPreviewSenderAppActions()
    installWalletAppActions()
    installPaymentsAppActions()
    installBusinessAppActions()
    installStickerSettingsAppActions()
    installAvatarEditorAppActions()
    installBoostAppActions()
    installAuthAppActions()
    installPollResultsAppActions()
    installSelectPeersAppActions()
    installShareAppActions()
    installChannelAdminAppActions()
    installDataUsageAppActions()
    installQuickSwitcherAppActions()
    installWallpaperAppActions()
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
    AppActions.register(.featureShowPremiumBoarding) { context, input in
        let (window, source, openFeatures, presentation, analyticsContext) = input
        if let analyticsContext {
            prem(with: PremiumBoardingController(context: context, source: (source ?? .settings).logSource, openFeatures: openFeatures, presentation: presentation ?? theme, analyticsContext: analyticsContext), for: window)
        } else {
            prem(with: PremiumBoardingController(context: context, source: (source ?? .settings).logSource, openFeatures: openFeatures, presentation: presentation ?? theme), for: window)
        }
    }
    AppActions.register(.featureShowProfilePremiumBoarding) { context, peerId in
        if let controller = PremiumBoardingController(context: context, source: .profile(peerId)) as? ModalViewController {
            showModal(with: controller, for: context.window)
        }
    }
    AppActions.register(.featureShowSavedTagsPremiumBoarding) { context, input in
        prem(with: PremiumBoardingController(context: context, source: .saved_tags, openFeatures: true, analyticsContext: input.0), for: context.window, morphSource: input.1)
    }
    AppActions.register(.inactiveChannelsOpenPremium) { context, origin in
        prem(with: PremiumBoardingController(context: context, source: .double_limits(.channels), analyticsContext: origin), for: context.window)
    }
    AppActions.register(.stickerSettingsOpenInfiniteReactionsPremium) { context, _ in
        prem(with: PremiumBoardingController(context: context, source: .infinite_reactions), for: context.window)
    }
    AppActions.register(.channelVisibilityOpenPublicLinkPremium) { context, _ in
        prem(with: PremiumBoardingController(context: context, source: PremiumLimitController.LimitType.publicLink.eventSource, analyticsContext: nil), for: context.window)
    }
    AppActions.register(.composeOpenPremiumLimits) { context, _ in
        prem(with: PremiumBoardingController(context: context, source: .double_limits(.channels)), for: context.window)
    }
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
                let controller = ChatAdditionController(context: context.concrete, chatLocation: .peer(peerId), focusTarget: .init(messageId: messageId), initialAction: initialAction)
                controller.inheritAnalyticsContext(destination)
                context.bindings.rootNavigation().push(controller)
            } else {
                PeerInfoController.push(navigation: context.bindings.rootNavigation(), context: context.concrete, peerId: peerId, analyticsContext: destination)
            }
            context.window.makeKeyAndOrderFront(nil)
        }, confirm: false)
        ChatHistoryLink.execute(inapp: parsed, analyticsContext: current)
        if case .external = parsed.chatHistoryInAppLink {
            return false
        }
        return true
    }
    AppActions.register(.verifyAgeOpenBotMainApp) { context, peer in
        BrowserStateContext.get(context).open(tab: .mainapp(bot: peer, source: .generic))
    }
    AppActions.register(.featureShowPremiumLimit) { context, input in
        let (kind, analyticsContext) = input
        if let analyticsContext {
            let presentation = analyticsContext.beginPresentation()
            if context.isPremium {
                withExtendedLifetime(presentation) {
                    showPremiumLimit(context: context, type: kind.limitType)
                }
            } else if let controller = LoomScreens.modal("premium.limit", context: context, native: ["type": kind.limitType, "analyticsContext": analyticsContext]) {
                controller.analyticsContext = analyticsContext
                let onDeinit = controller.onDeinit
                controller.onDeinit = {
                    onDeinit?()
                    presentation.end()
                }
                showModal(with: controller, for: context.window)
            } else {
                presentation.end()
            }
        } else {
            showPremiumLimit(context: context, type: kind.limitType)
        }
    }
    AppActions.register(.featureShowStarsPurchase) { context, input in
        let (window, currency, suffix, amount, analyticsContext) = input
        if let analyticsContext {
            let presentation = analyticsContext.beginPresentation()
            guard let controller = Star_ListScreen(context: context, currency: currency, source: .buy(suffix: suffix, amount: amount), analyticsContext: analyticsContext) else {
                presentation.end()
                return
            }
            controller.analyticsContext = analyticsContext
            controller.screen.analyticsContext = analyticsContext
            let onDeinit = controller.onDeinit
            controller.onDeinit = {
                onDeinit?()
                presentation.end()
            }
            showModal(with: controller, for: window)
        } else if let controller = Star_ListScreen(context: context, currency: currency, source: .buy(suffix: suffix, amount: amount)) {
            showModal(with: controller, for: window)
        }
    }
    AppActions.register(.featureShowStarsPurchaseForStoryReply) { context, input in
        let (window, amount, analyticsContext, completed) = input
        let presentation = analyticsContext.beginPresentation()
        var purchased = false
        guard let controller = Star_ListScreen(context: context, currency: .stars, source: .buy(suffix: nil, amount: amount), analyticsContext: analyticsContext, onPurchased: {
            guard !purchased else { return }
            purchased = true
            completed(true)
        }) else {
            completed(false)
            presentation.end()
            return
        }
        controller.analyticsContext = analyticsContext
        controller.screen.analyticsContext = analyticsContext
        let onDeinit = controller.onDeinit
        controller.onDeinit = {
            onDeinit?()
            if !purchased { completed(false) }
            presentation.end()
        }
        showModal(with: controller, for: window)
    }
    AppActions.register(.featureSelectDate) { context, input in
        let (window, defaultDate, repeatPeriod, request, analyticsContext, selectedAt, cancelled, dismissed) = input
        if let analyticsContext {
            let presentation = analyticsContext.beginPresentation()
            guard let controller = makeFeatureDateSelector(context: context, defaultDate: defaultDate, repeatPeriod: repeatPeriod, request: request, selectedAt: selectedAt, cancelled: cancelled ?? {}, dismissed: dismissed ?? {}) else {
                presentation.end()
                return
            }
            controller.analyticsContext = analyticsContext
            let onDeinit = controller.onDeinit
            controller.onDeinit = {
                onDeinit?()
                presentation.end()
            }
            showModal(with: controller, for: window)
        } else {
            guard let controller = makeFeatureDateSelector(context: context, defaultDate: defaultDate, repeatPeriod: repeatPeriod, request: request, selectedAt: selectedAt) else { return }
            showModal(with: controller, for: window)
        }
    }
    AppActions.register(.featureSelectTimeRange) { context, input in
        if let controller = TimeRangeSelectorController(context: context, from: input.1, to: input.2, title: input.3, ok: input.4, fromString: input.5, toString: input.6, updatedValue: input.7) {
            showModal(with: controller, for: input.0)
        }
    }
    AppActions.register(.featureShowInactiveChannels) { context, input in
        let source: InactiveSource
        switch input.0 {
        case .join: source = .join
        case .create: source = .create
        case .upgrade: source = .upgrade
        }
        if let analyticsContext = input.1 {
            showInactiveChannels(context: context, source: source, analyticsContext: analyticsContext)
        } else {
            showInactiveChannels(context: context, source: source)
        }
    }
    AppActions.register(.featureReportContent) { context, input in
        reportComplicated(context: context, subject: input.0, title: input.1)
    }
    AppActions.register(.featureShowSponsoredReport) { context, input in
        let (window, title, info, header, page, report) = input
        showComplicatedReport(context: context, title: title, info: info, header: header, data: complicatedReport(page), report: { item in
            return report(.init(text: item.string, id: item.id)) |> map { $0.map(complicatedReport) }
        }, window: window)
    }
    AppActions.register(.featureOpenStoryStats) { context, input in
        let (item, peer, analyticsContext) = input
        let controller: ViewController?
        if let analyticsContext {
            controller = MessageStatsController(context, subject: .story(item, peer), analyticsContext: analyticsContext)
        } else {
            controller = MessageStatsController(context, subject: .story(item, peer))
        }
        if let controller {
            context.bindings.rootNavigation().push(controller)
        }
    }
    AppActions.register(.featureShowBoostInfo) { context, input in
        let (window, peer, boosts, myStatus, source, presentation) = input
        let boostSource: BoostChannelSource
        switch source {
        case .story: boostSource = .story
        case .reactions: boostSource = .reactions
        }
        if let controller = BoostChannelModalController(context: context, peer: peer, boosts: boosts, myStatus: myStatus, infoOnly: true, source: boostSource, presentation: presentation ?? theme) {
            showModal(with: controller, for: window)
        }
    }
    AppActions.register(.featureMakeCalendarController) { context, input in
        calendarPickerController(context: context, current: input.0, options: .init(modalHeight: input.3, lowYear: input.1, canBeNoYear: input.2), select: input.4)
    }
    AppActions.register(.dateSelectorMakeCalendarPicker) { context, input in
        calendarPickerController(context: context, current: input.0, options: .init(onlyFuture: input.1, limitedBy: input.2), select: input.3)
    }
    AppActions.register(.featureMakePaymentsCheckoutController) { context, input in
        let (source, invoice, analyticsContext, completion) = input
        let mapped: ((PaymentCheckoutCompletionStatus) -> Void)? = completion.map { completion in
            return { status in
                switch status {
                case .paid: completion(.paid)
                case .cancelled: completion(.cancelled)
                case .failed: completion(.failed)
                }
            }
        }
        if let analyticsContext {
            return PaymentsCheckoutController(context: context, source: source, invoice: invoice, analyticsContext: analyticsContext, completion: mapped)
        }
        return PaymentsCheckoutController(context: context, source: source, invoice: invoice, completion: mapped)
    }
    AppActions.register(.featureOpenInstantView) { context, input in
        BrowserStateContext.get(context).open(tab: .instantView(url: input.0, webPage: input.1, anchor: nil))
    }
    AppActions.register(.featureMakeLocationPreviewController) { context, address in
        LocationModalPreview(context, address: address)
    }
    AppActions.register(.featureShowFullExportModal) { context, _ in
        showFullExportModal(context: context)
    }
    AppActions.register(.featureOpenJoinChatBotWebView) { context, input in
        let (botId, url, queryId, joinedPeerId, analyticsContext) = input
        if let analyticsContext {
            openJoinChatBotWebView(context: context, botId: botId, url: url, queryId: queryId, joinedPeerId: joinedPeerId, analyticsContext: analyticsContext)
        } else {
            openJoinChatBotWebView(context: context, botId: botId, url: url, queryId: queryId, joinedPeerId: joinedPeerId)
        }
    }
    AppActions.register(.featureMakeGroupCallAvatarMenuItem) { context, peer in
        GroupCallAvatarMenuItem(peer, context: context)
    }
    AppActions.register(.featureCreateSupergroup) { context, defaultText in
        createSupergroup(with: context as! AccountContext, defaultText: defaultText)
    }
    AppActions.register(.featureShareLink) { context, input in
        if let modal = ShareModalController(ShareLinkObject(context, link: input.1)) {
            showModal(with: modal, for: input.0)
        }
    }
    AppActions.register(.featureUpdateAccountBirthday) { context, date in
        editAccountUpdateBirthday(date, context: context)
    }
}

private func installChatListAppActions() {
    AppActions.register(.chatListPushPeerInfo) { context, input in
        PeerInfoController.push(navigation: input.0, context: context.concrete, peerId: input.1)
    }
    AppActions.register(.chatListMakeFilterController) { context, filter in
        ChatListFilterController(context: context.concrete, filter: filter)
    }
    AppActions.register(.chatListMakeFiltersListController) { context, _ in
        ChatListFiltersListController(context: context.concrete)
    }
    AppActions.register(.chatListFilterContextMenuItems) { context, input in
        filterContextMenuItems(input.0, unreadCount: input.1, includeAllMuted: input.2, context: context.concrete)
    }
    AppActions.register(.chatListComposeCreateGroup) { context, _ in
        context.concrete.composeCreateGroup()
    }
    AppActions.register(.chatListComposeCreateSecretChat) { context, _ in
        context.concrete.composeCreateSecretChat()
    }
    AppActions.register(.chatListComposeCreateChannel) { context, _ in
        context.concrete.composeCreateChannel()
    }
    AppActions.register(.chatListNavigateToChat) { context, input in
        navigateToChat(navigation: input.0, context: context.concrete, chatLocation: input.1, focusTarget: input.2, initialAction: input.3, additional: input.4, animated: input.5, navigationStyle: input.6, instantSelection: input.7)
    }
    AppActions.register(.chatListMakeChatController) { context, input in
        ChatController(context: context.concrete, chatLocation: input.0, initialAction: input.1)
    }
    AppActions.register(.chatListMakeChatControllerWithMode) { context, input in
        ChatController(context: context.concrete, chatLocation: input.0, mode: input.1, chatLocationContextHolder: input.2)
    }
    AppActions.register(.chatListMakeChatAdditionController) { context, chatLocation in
        ChatAdditionController(context: context.concrete, chatLocation: chatLocation)
    }
    AppActions.register(.chatListMakeChatAdditionControllerWithFocus) { context, input in
        ChatAdditionController(context: context.concrete, chatLocation: input.0, focusTarget: input.1, initialAction: input.2)
    }
    AppActions.register(.chatListMakeChatAdditionControllerWithMode) { context, input in
        ChatAdditionController(context: context.concrete, chatLocation: input.0, mode: input.1)
    }
    AppActions.register(.chatListMakeSharedFolderClosureController) { context, content in
        switch content {
        case let .joinChats(updates, linkContent, filter):
            return SharedFolderClosureController(context: context.concrete, content: .joinChats(updates: updates, content: linkContent, filter: filter))
        }
    }
    AppActions.register(.chatListOpenPrivacySettings) { context, _ in
        execute(inapp: .settings(link: "tg://settings/privacy", context: context.concrete, section: .privacy(nil)))
    }
    AppActions.register(.chatListUpdateGlobalPeer) { context, _ in
        context.concrete.updateGlobalPeer()
    }
    AppActions.register(.chatListCollapseOrExpandArchive) { context, _ in
        context.concrete.bindings.mainViewController.chatList.collapseOrExpandArchive()
    }
    AppActions.register(.chatListToggleHideArchive) { context, _ in
        context.concrete.bindings.mainViewController.chatList.toggleHideArchive()
    }
    AppActions.register(.chatListSetAnimateGroupNextTransition) { context, groupId in
        context.concrete.bindings.mainViewController.chatList.setAnimateGroupNextTransition(groupId)
    }
    AppActions.register(.chatListHidePromoItem) { context, peerId in
        context.concrete.bindings.mainViewController.chatList.hidePromoItem(peerId)
    }
    AppActions.register(.chatListOpenPeerInNewWindow) { context, peerId in
        let context = context.concrete
        confirmLockdownChat(context: context, peerId: peerId) {
            context.sharedContext.openPeerInNewWindow(peerId: peerId, parent: context)
        }
    }
    AppActions.register(.chatListInApp) { context, input in
        mapChatListInAppLink(inApp(for: input.0 as NSString, context: context.concrete, peerId: input.1, openInfo: input.2, hashtag: nil, command: nil, applyProxy: nil, confirm: false))
    }
    AppActions.register(.chatListMakeForwardMessagesModal) { context, messages in
        ShareModalController(ForwardMessagesObject(context.concrete, messages: messages))
    }
    AppActions.register(.chatListMakeTabBadgeNode) { context, _ in
        GlobalBadgeNode(context.account, sharedContext: context.concrete.sharedContext, dockTile: true, view: View(), removeWhenSidebar: true)
    }
    AppActions.register(.chatListMakeTabAllBadgeNode) { context, _ in
        GlobalBadgeNode(context.account, sharedContext: context.concrete.sharedContext, collectAllAccounts: true, view: View())
    }
    AppActions.register(.chatListMakeSearchAdAboutController) { context, _ in
        SearchAdAboutController(context: context)
    }
    AppActions.register(.chatListNavigateToChatWithCallback) { context, input in
        let (navigation, chatLocation, mode, focusTarget, initialAction, holder, additional, style, analyticsContext, callback) = input
        if let analyticsContext {
            navigateToChat(navigation: navigation, context: context.concrete, chatLocation: chatLocation, mode: mode, focusTarget: focusTarget, initialAction: initialAction, chatLocationContextHolder: holder, additional: additional, navigationStyle: style, callback: callback, analyticsContext: analyticsContext)
        } else {
            navigateToChat(navigation: navigation, context: context.concrete, chatLocation: chatLocation, mode: mode, focusTarget: focusTarget, initialAction: initialAction, chatLocationContextHolder: holder, additional: additional, navigationStyle: style, callback: callback)
        }
    }
    AppActions.register(.chatListMainEffectiveNavigation) { context, _ in
        context.concrete.bindings.mainViewController.effectiveNavigation
    }
    AppActions.register(.chatListMakeChatListController) { context, input in
        ChatListController(context.concrete, modal: input.0, mode: input.1)
    }
    AppActions.register(.chatListMakeCreateForumTopicController) { context, peerId in
        ForumTopicInfoController(context: context.concrete, purpose: .create, peerId: peerId)
    }
    AppActions.register(.chatListMakeEditForumTopicController) { context, input in
        ForumTopicInfoController(context: context.concrete, purpose: .edit(input.1, input.2), peerId: input.0)
    }
    AppActions.register(.chatListFormatPhoneNumber) { context, number in
        formatPhoneNumber(context: context.concrete, number: number)
    }
    AppActions.register(.chatListCrashReportCard) { context, _ in
        makeChatListCrashReportCard(context)
    }
    AppActions.register(.chatListOpenDemoAccount) { context, id in
        context.concrete.sharedContext.openAccount(id: id)
    }
}

private func installStarsAppActions() {
    AppActions.register(.starsOpenChat) { context, input in
        guard let context = context as? AccountContext else { return }
        confirmLockdownChatNavigation(context: context, peerId: input.0) {
            context.bindings.rootNavigation().push(ChatAdditionController(context: context, chatLocation: .peer(input.0), initialAction: input.1))
        }
    }
    AppActions.register(.starsOpenChatAt) { context, messageId in
        guard let context = context as? AccountContext else { return }
        confirmLockdownChatNavigation(context: context, peerId: messageId.peerId) {
            context.bindings.rootNavigation().push(ChatAdditionController(context: context, chatLocation: .peer(messageId.peerId), focusTarget: .init(messageId: messageId)))
        }
    }
    AppActions.register(.starsOpenChatIfNotCurrent) { context, peerId in
        guard let context = context as? AccountContext else { return }
        let controller = context.bindings.rootNavigation().controller as? ChatController
        if controller?.chatLocation.peerId != peerId {
            confirmLockdownChatNavigation(context: context, peerId: peerId) {
                context.bindings.rootNavigation().push(ChatAdditionController(context: context, chatLocation: .peer(peerId)))
            }
        }
    }
    AppActions.register(.starsWearGiftBoostLevel) { context, _ in
        guard let context = context as? AccountContext else { return 0 }
        return BoostSubject.wearGift.requiredLevel(context: context, group: false, configuration: .with(appConfiguration: context.appConfiguration))
    }
    AppActions.register(.starsOpenBoostForWear) { context, input in
        guard let context = context as? AccountContext, let stats = input.1 else { return }
        if let controller = BoostChannelModalController(context: context, peer: input.0, boosts: stats, myStatus: input.2, infoOnly: false, source: .wearStatus, presentation: theme) {
            showModal(with: controller, for: input.3)
        }
    }
    AppActions.register(.starsOpenInviteHash) { context, input in
        guard let context = context as? AccountContext else { return }
        execute(inapp: .joinchat(link: "", input.0, context: context, callback: { peerId, _, _, _ in
            input.1(peerId)
        }))
    }
    AppActions.register(.starsShowEmojiPicker) { context, input in
        guard let context = context as? AccountContext else { return }
        let panel = EmojiesPanel()
        guard let emojis = EmojiesController(context, panel: panel, ignorePremium: true) else { return }
        emojis.analyticsScreen = .appEmojiPicker
        let interactions = EntertainmentInteractions(.emoji, peerId: context.peerId)
        panel.update(with: interactions, chatInteraction: ChatInteraction(chatLocation: .peer(context.peerId), context: context))
        interactions.sendAnimatedEmoji = { sticker, _, _, _, _ in
            let file = sticker.file._parse()
            input.1(file, file.customEmojiText ?? file.stickerText ?? clown)
        }
        interactions.sendEmoji = { string, _ in
            input.2(string)
        }
        showPopover(for: input.0, with: emojis)
    }
    AppActions.register(.starsOpenPeerInfo) { context, peerId in
        guard let context = context as? AccountContext else { return }
        PeerInfoController.push(navigation: context.bindings.rootNavigation(), context: context, peerId: peerId)
    }
    AppActions.register(.starsOpenGiftsProfile) { context, input in
        guard let context = context as? AccountContext else { return }
        PeerInfoController.push(navigation: context.bindings.rootNavigation(), context: context, peerId: input.0, mediaMode: .gifts, shake: false, starGiftsProfile: input.1)
    }
    AppActions.register(.starsApplyMessageEntities) { context, input in
        guard let context = context as? AccountContext else { return NSAttributedString() }
        let (entities, text, fontSize, openInfo, textColor, isDark, bubbled) = input
        if let textColor = textColor {
            return ChatMessageEntities.applyMessageEntities(with: [TextEntitiesMessageAttribute(entities: entities)], for: text, message: nil, context: context, fontSize: fontSize, openInfo: openInfo, textColor: textColor, isDark: isDark, bubbled: bubbled)
        }
        return ChatMessageEntities.applyMessageEntities(with: [TextEntitiesMessageAttribute(entities: entities)], for: text, message: nil, context: context, fontSize: fontSize, openInfo: openInfo, isDark: isDark, bubbled: bubbled)
    }
    AppActions.register(.starsApplyGiftMessagePreviewEntities) { context, input in
        return ChatMessageEntities.applyMessageEntities(with: [TextEntitiesMessageAttribute(entities: input.0)], for: input.1, message: nil, context: context, fontSize: theme.fontSize, openInfo: { _, _, _, _ in }, textColor: .white, linkColor: .white, isDark: theme.colors.isDark, bubbled: true)
    }
    AppActions.register(.starsShareLink) { context, input in
        guard let context = context as? AccountContext else { return }
        if let modal = ShareModalController(ShareLinkObject(context, link: input.0)) {
            showModal(with: modal, for: input.1)
        }
    }
    AppActions.register(.starsOpenLink) { context, input in
        guard let context = context as? AccountContext else { return }
        execute(inapp: inApp(for: input.0.nsstring, context: context, openInfo: input.1))
    }
    AppActions.register(.starsOpenMiniApp) { context, peer in
        guard let context = context as? AccountContext else { return }
        BrowserStateContext.get(context).open(tab: .mainapp(bot: peer, source: .generic))
    }
    AppActions.register(.starsMakeAvatarMenuItem) { context, peer in
        guard let context = context as? AccountContext else { return nil }
        return GroupCallAvatarMenuItem(peer, context: context)
    }
    AppActions.register(.starsGiftTransferBlockchainOption) { context, input in
        guard let context = context as? AccountContext else { return nil }
        return makeGiftTransferBlockchainOption(context: context, window: input.0, gift: input.1, reference: input.2, profileGiftsContext: input.3, analyticsContext: input.4)
    }
    AppActions.register(.starsCanManageOnchainGift) { context, gift in
        guard #available(macOS 10.15, *), let context = context as? AccountContext else { return false }
        return canManageOnchainGift(context: context, gift: gift, walletAddress: giftWalletAddress(context))
    }
    AppActions.register(.starsCanMakeOnchainGiftOffer) { context, gift in
        guard #available(macOS 10.15, *), let context = context as? AccountContext else { return false }
        return canMakeStarGiftOnchainOffer(context: context, gift: gift)
    }
    AppActions.register(.starsMarketplaceGramBalance) { context, _ in
        guard #available(macOS 10.15, *), let context = context as? AccountContext,
              WalletConfiguration.with(appConfiguration: context.appConfiguration).isAvailable else {
            return nil
        }
        return deferred {
            let revenue = context.engine.payments.peerStarsRevenueContext(peerId: context.peerId, ton: true)
            let earnings = revenue.state |> map { state -> Int64 in
                guard let balance = state.stats?.balances.availableBalance, balance.currency == .ton else {
                    return 0
                }
                return max(0, balance.amount.value)
            }
            let walletBalance: Signal<Int64, NoError>
            if let wallet = context.walletContext {
                walletBalance = Signal { subscriber in
                    let refresh = wallet.refreshBalance()
                    let state = wallet.state.start(next: { subscriber.putNext(max(0, $0.balance.currentValue ?? 0)) })
                    return ActionDisposable {
                        state.dispose()
                        refresh.dispose()
                    }
                }
            } else {
                walletBalance = .single(0)
            }
            return combineLatest(walletBalance, earnings)
            |> map { walletBalance, earnings -> Int64 in
                withExtendedLifetime(revenue) {
                    let (total, overflow) = walletBalance.addingReportingOverflow(earnings)
                    return overflow ? Int64.max : total
                }
            }
            |> distinctUntilChanged
        }
    }
    AppActions.register(.starsOpenMarketplaceWallet) { context, window in
        guard #available(macOS 10.15, *), let context = context as? AccountContext else { return }
        if context.walletContext != nil {
            showWallet(context: context, for: window)
        } else if let controller = Star_ListScreen(context: context, currency: .ton, source: .account) {
            showModal(with: controller, for: window)
        }
    }
    AppActions.register(.starsOnchainGiftOfferBalance) { context, _ in
        guard #available(macOS 10.15, *), let context = context as? AccountContext, let wallet = context.walletContext else { return .single(nil) }
        return Signal { subscriber in
            let refresh = wallet.refreshBalance()
            let state = wallet.state.start(next: { subscriber.putNext($0.balance.currentValue) })
            return ActionDisposable {
                state.dispose()
                refresh.dispose()
            }
        }
    }
    AppActions.register(.starsDepositForOnchainGiftOffer) { context, input in
        guard #available(macOS 10.15, *), let context = context as? AccountContext else { return }
        depositForOnchainGiftOffer(context: context, window: input.0, required: input.1)
    }
    AppActions.register(.starsSendOnchainGiftOffer) { context, input in
        guard #available(macOS 10.15, *), let context = context as? AccountContext else {
            input.4?.finishPreparation()
            return
        }
        sendStarGiftOnchainOffer(context: context, window: input.0, gift: input.1, amount: input.2, duration: input.3, fundingForm: input.4)
    }
    if #available(macOS 10.15, *) {
        AppActions.register(.starsResolveOnchainGiftOffer) { context, input in
            guard let context = context as? AccountContext else { return }
            resolveStarGiftOnchainOffer(context: context, messageId: input.0, decision: input.1)
        }
    }
    AppActions.register(.starsPerformOnchainGiftAction) { context, input in
        guard #available(macOS 10.15, *), let context = context as? AccountContext else { return }
        performOnchainGiftWalletAction(context: context, window: input.0, gift: input.1, action: input.2, submitted: input.3, failed: input.4)
    }
    AppActions.register(.starsGiftMoveToGiftsAction) { context, input in
        guard let context = context as? AccountContext else { return nil }
        if #available(macOS 10.15, *), case let .address(address) = input.1.owner, let walletContext = context.walletContext, WalletContext.isSelfTransfer(recipient: address, walletAddress: giftWalletAddress(context)) {
            return {
                walletMoveGiftToProfile(context: context, walletContext: walletContext, gift: input.1, window: input.0)
            }
        }
        return nil
    }
    AppActions.register(.starsSelectContact) { context, input in
        guard let context = context as? AccountContext else { return .single([]) }
        return selectModalPeers(window: input.0, context: context, title: input.1, behavior: SelectContactsBehavior(limit: 1), confirmation: input.2)
    }
    AppActions.register(.starsOpenStarMonetization) { context, input in
        guard let context = context as? AccountContext,
              let controller = FragmentStarMonetizationController(context: context, peerId: input.0, revenueContext: input.1) else { return }
        context.bindings.rootNavigation().push(controller)
    }
    AppActions.register(.starsShowGalleryMedia) { context, input in
        guard let context = context as? AccountContext else { return }
        showGalleryMedia(context: context, medias: input.0, parent: input.1, firstIndex: 0, firstStableId: ChatHistoryEntryId.mediaId(0, input.1), input.2, nil)
    }
    AppActions.register(.starsUpdateBirthday) { context, date in
        editAccountUpdateBirthday(date, context: context)
    }
    AppActions.register(.starsOpenAffiliatePeer) { context, input in
        if let controller = Affiliate_PeerController(context: context, peerId: input.0, onlyDemo: input.1) {
            context.bindings.rootNavigation().push(controller)
        }
    }
}

private func installEntertainmentAppActions() {
    AppActions.register(.entertainmentShareLink) { context, input in
        if let modal = ShareModalController(ShareLinkObject(context, link: input.0), analyticsContext: input.1) {
            showModal(with: modal, for: context.window)
        }
    }
    AppActions.register(.entertainmentMakeChatInteraction) { context, peerId in
        ChatInteraction(chatLocation: .peer(peerId), context: context)
    }
    AppActions.register(.entertainmentCurrentChatInteraction) { context, _ in
        (context.bindings.rootNavigation().controller as? ChatInterfaceController)?.chatInteraction
    }
    AppActions.register(.entertainmentInputSource) { context, _ in
        (context as! AccountContext).sharedContext.inputSource
    }
    AppActions.register(.entertainmentMakeStickerPackPreview) { context, input in
        AppActions.perform(.chatInputMakeStickerPackPreview, context, (input.0, input.1.map { source in
            switch source {
            case let .stickers(reference):
                return .stickers(reference)
            case let .emoji(reference):
                return .emoji(reference)
            }
        })) ?? nil
    }
    AppActions.register(.entertainmentMakeStickerImage) { context, input in
        presentStickerImageEditor(context: context, window: input.0, analyticsContext: input.1, journey: input.2, doneMenu: input.3, completion: input.4)
    }
    AppActions.register(.entertainmentOpenStickersBot) { context, analyticsContext in
        guard let context = context as? AccountContext else { return }
        if let analyticsContext {
            execute(inapp: inApp(for: (context.meUrlPrefix + "stickers").nsstring, context: context, openInfo: { peerId, _, _, _ in
                let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext)
                let presentation = origin.beginPresentation()
                defer { presentation.end() }
                confirmLockdownChatNavigation(context: context, peerId: peerId) {
                    let presentation = origin.beginPresentation()
                    defer { presentation.end() }
                    let controller = ChatAdditionController(context: context, chatLocation: .peer(peerId))
                    controller.inheritAnalyticsContext(origin)
                    context.bindings.rootNavigation().push(controller)
                }
            }), analyticsContext: analyticsContext)
        } else {
            execute(inapp: inApp(for: (context.meUrlPrefix + "stickers").nsstring, context: context, openInfo: { peerId, _, _, _ in
                confirmLockdownChatNavigation(context: context, peerId: peerId) {
                    context.bindings.rootNavigation().push(ChatAdditionController(context: context, chatLocation: .peer(peerId)))
                }
            }))
        }
    }
}

private func installStoriesAppActions() {
    AppActions.register(.storiesNavigateToChat) { context, input in
        navigateToChat(navigation: input.0, context: context as! AccountContext, chatLocation: input.1)
    }
    AppActions.register(.storiesPushPeerInfo) { context, input in
        PeerInfoController.push(navigation: input.0, context: context as! AccountContext, peerId: input.1)
    }
    AppActions.register(.storiesPushMyStories) { context, _ in
        pushPeerMediaLoomMyStories(context: context as! AccountContext)
    }
    AppActions.register(.storiesShowListStory) { context, input in
        if let analyticsContext = input.3 {
            StoryModalController.ShowListStory(context: context as! AccountContext, listContext: input.0, peerId: input.1, initialId: input.2, analyticsContext: analyticsContext)
        } else {
            StoryModalController.ShowListStory(context: context as! AccountContext, listContext: input.0, peerId: input.1, initialId: input.2)
        }
    }
    AppActions.register(.storiesMakeStoryCanvas) { context, input in
        makeStoryCanvasController(context: context, image: input.0, setup: input.1, previous: input.2, apply: input.3, cancel: input.4)
    }
    AppActions.register(.storiesCropStoryPhoto) { context, input in
        let (window, url, completion) = input
        var completed = false
        let finish: (URL?) -> Void = { result in
            guard !completed else { return }
            completed = true
            completion(result)
        }
        loadEditImageModalController(url, context: context, settings: .disableSizes(dimensions: .x9_16, circle: false), canCutOut: true, allowsAnimation: true, onResult: { editedURL, _ in
            finish(editedURL == url ? nil : editedURL)
        }, onClose: {
            finish(nil)
        }) { editor in
            guard let editor else {
                finish(nil)
                alert(for: window, info: L.unscoped.unknownError)
                return
            }
            showModal(with: editor, for: window)
        }
    }
    AppActions.register(.storiesShowShareLink) { context, input in
        if let modal = ShareModalController(ShareLinkObject(context, link: input.0)) {
            showModal(with: modal, for: input.1)
        }
    }
    AppActions.register(.storiesPushPeerInfoIfNeeded) { context, peerId in
        let controller = context.bindings.rootNavigation().controller as? PeerInfoController
        if controller?.peerId != peerId {
            PeerInfoController.push(navigation: context.bindings.rootNavigation(), context: context as! AccountContext, peerId: peerId)
        }
    }
    AppActions.register(.storiesShowShareStory) { context, input in
        let (media, hasLink, storyId, repostAction, presentation) = input
        let additionTopItems: ShareAdditionItems = .init(items: [.init(peer: TelegramStoryRepostPeerObject(), status: L.story.repostToMy)], topSeparator: "", bottomSeparator: "", selectable: false)
        if let modal = ShareModalController(ShareStoryObject(context, media: media, hasLink: hasLink, storyId: storyId, additionTopItems: additionTopItems, repostAction: {
            repostAction()
        }), presentation: presentation) {
            showModal(with: modal, for: context.window)
        }
    }
    AppActions.register(.storiesMakeInAppLink) { context, input in
        inApp(for: input.0, context: context as? AccountContext, openInfo: input.1)
    }
    AppActions.register(.storiesBlockedPeersContext) { context, _ in
        (context as! AccountContext).storiesBlockedPeersContext
    }
}

private func installBrowserAppActions() {
    AppActions.register(.browserClassifyLink) { context, url in
        guard let context = context as? AccountContext else { return .other }
        if #available(macOS 10.15, *), WalletContext.isTonConnectUrl(normalizedTelegramLinkQuery(url)) {
            return .tonConnect
        }
        let link = inApp(for: url.nsstring, context: context)
        switch link {
        case .external:
            return .external
        case .shareUrl:
            return .shareUrl
        case let .tonsite(link, _):
            return .tonsite(link)
        case .instantView:
            return .instantView
        default:
            return .other
        }
    }
    AppActions.register(.browserOpenLink) { context, input in
        guard let context = context as? AccountContext else { return }
        let (url, window, confirm, navigatedAway) = input
        let link = inApp(for: url.nsstring, context: context, openInfo: { peerId, toChat, messageId, initialAction in
            if context.isExternal {
                var isOpen = false
                appDelegate?.enumerateExternalChatContexts { external in
                    if external === context {
                        isOpen = true
                    }
                }
                guard isOpen else { return }
            }
            if toChat || initialAction != nil {
                navigateToChat(navigation: context.bindings.rootNavigation(), context: context, chatLocation: .peer(peerId), focusTarget: .init(messageId: messageId), initialAction: initialAction, additional: true, callback: { controller in
                    controller.window?.makeKeyAndOrderFront(nil)
                })
            } else {
                PeerInfoController.push(navigation: context.bindings.rootNavigation(), context: context, peerId: peerId)
                context.window.makeKeyAndOrderFront(nil)
            }
            navigatedAway()
        }, hashtag: nil, command: nil, applyProxy: { proxy in
            context.window.makeKeyAndOrderFront(nil)
            applyExternalProxy(proxy, accountManager: context.sharedContext.accountManager)
        }, confirm: confirm)
        execute(inapp: link, window: window)
    }
    AppActions.register(.browserResolveInstantView) { context, url in
        guard let context = context as? AccountContext else { return .single(nil) }
        return resolveInstantViewUrl(account: context.account, url: url) |> map { result in
            switch result {
            case let .instantView(_, webPage, _):
                return webPage
            default:
                return nil
            }
        }
    }
    AppActions.register(.browserShareInlineQuery) { context, input in
        guard let context = context as? AccountContext else { return }
        let (inputQuery, chatTypes, peerId, completed) = input
        let action: ChatInitialAction = .inputText(text: .init(inputText: inputQuery), behavior: .automatic)
        if let chatTypes = chatTypes {
            if let controller = ShareModalController(SharefilterCallbackObject(context, limits: chatTypes, callback: { peerId, threadId in
                if let threadId = threadId {
                    _ = (ForumUI.openTopic(threadId, peerId: peerId, context: context, animated: true, addition: true, initialAction: action) |> take(1)).start()
                } else {
                    navigateToChat(navigation: context.bindings.rootNavigation(), context: context, chatLocation: .peer(peerId), initialAction: action, additional: true)
                }
                return .complete()
            })) {
                showModal(with: controller, for: context.window)
            }
        } else if let peerId = peerId {
            navigateToChat(navigation: context.bindings.rootNavigation(), context: context, chatLocation: .peer(peerId), initialAction: action, additional: true)
        }
        completed()
    }
    AppActions.register(.browserShareLink) { context, input in
        guard let context = context as? AccountContext else { return }
        if let modal = ShareModalController(ShareLinkObject(context, link: input.0)) {
            showModal(with: modal, for: input.1)
        }
    }
    AppActions.register(.browserShareViaCallback) { context, input in
        guard let context = context as? AccountContext else { return }
        if let modal = ShareModalController(ShareCallbackObject(context, callback: { peerIds in
            input.1(peerIds)
            return .complete()
        })) {
            showModal(with: modal, for: input.0)
        }
    }
    AppActions.register(.browserOpenPeerInfo) { context, peerId in
        guard let context = context as? AccountContext else { return }
        PeerInfoController.push(navigation: context.bindings.rootNavigation(), context: context, peerId: peerId)
    }
    AppActions.register(.browserOpenChat) { context, input in
        guard let context = context as? AccountContext else { return }
        navigateToChat(navigation: context.bindings.rootNavigation(), context: context, chatLocation: .peer(input.0), analyticsContext: input.1)
    }
    AppActions.register(.browserOpenPremiumBoarding) { context, window in
        guard let context = context as? AccountContext else { return }
        prem(with: PremiumBoardingController(context: context), for: window)
    }
    AppActions.register(.browserOpenInvoice) { context, input in
        presentBrowserInvoice(context: context, invoice: input.0, slug: input.1, window: input.2, analyticsContext: input.3, completion: input.4)
    }
    AppActions.register(.browserShowLoginWidget) { context, input in
        guard let context = context as? AccountContext else { return }
        let (domain, bot, clientData, flags, matchCodes, userIdHint, oauthUrl, inAppOrigin, completion) = input
        let widgetData = LoginWidgetData(
            domain: domain,
            bot: EnginePeer(bot),
            clientData: clientData,
            flags: flags,
            subject: .url(url: oauthUrl, inAppOrigin: inAppOrigin),
            matchCodes: matchCodes,
            userIdHint: userIdHint
        )
        showLoginWidgetConfirmation(context: context, sharedContext: context.sharedContext, data: widgetData) { result in
            switch result {
            case let .accepted(url):
                completion(.accepted(url: url))
            case .cancelled:
                completion(.cancelled)
            case .failed:
                completion(.failed)
            }
        }
    }
    AppActions.register(.browserMakeRecommendedAppItem) { context, input in
        guard let context = context as? AccountContext else { return nil }
        return ReactionPeerMenu(title: input.0.displayTitle, handler: input.2, peer: input.0, context: context, reaction: nil, afterNameBadge: input.1)
    }
    AppActions.register(.browserMakeInstantViewPage) { context, input in
        InstantViewInBrowser(webPage: input.0, context: context, url: input.1, anchor: input.2, browser: input.3)
    }
    AppActions.register(.browserShowSavedToDownloads) { context, input in
        guard let context = context as? AccountContext else { return }
        _ = showSaveModal(for: input.0, context: context, animation: LocalAnimatedSticker.success_saved, shouldBlur: false, text: input.1, onReveal: input.2, delay: 3.0).start()
    }
    AppActions.register(.browserUploadStory) { context, input in
        guard let context = context as? AccountContext else { return }
        let (source, botPeer, text, window) = input
        let signal = Sender.generateMedia(for: .init(path: source), account: context.account, isSecretRelated: false, isUniquelyReferencedTemporaryFile: false) |> deliverOnMainQueue
        _ = signal.startStandalone(next: { media, _ in
            if let controller = StoryPrivacyModalController(context: context, presentation: theme, reason: .upload(media, .init(botPeer)), text: text) {
                showModal(with: controller, for: window)
            }
        })
    }
    AppActions.register(.browserSelectPeerForWebView) { context, input in
        guard let context = context as? AccountContext else { return }
        selectSpecificPeerForWebView(context: context, peerType: input.0, botPeerId: input.1, requestId: input.2, buttonId: input.3, maxQuantity: input.4, window: input.5, completion: input.6)
    }
    AppActions.register(.browserMakeShareChatContextResultModal) { context, input in
        let (preparedMessage, analyticsContext, completion) = input
        return ShareModalController(ShareChatContextResult(context.concrete, preparedMessage: preparedMessage), analyticsContext: analyticsContext, resultCompletion: { result in
            switch result {
            case .accepted: completion(.accepted)
            case .partiallyAccepted: completion(.partiallyAccepted)
            case .rejected: completion(.rejected)
            case .draftPrepared, .destinationReady, .sourceUnavailable, .targetUnavailable, .unknown, .dispatched: completion(.unknown)
            case .cancelled: completion(.cancelled)
            }
        })
    }
}

private func presentBrowserInvoice(context: any AccountContextProtocol, invoice: TelegramMediaInvoice, slug: String, window: Window, analyticsContext: AnalyticsContext, completion: @escaping (String) -> Void) {
    let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
    let lifetime = origin.beginPresentation()
    let deliverResult: (String) -> Void = { status in
        let delivery = origin.beginPresentation()
        defer { delivery.end() }
        completion(status)
    }
    let purchase: ModalViewController?
    if invoice.currency == XTR {
        purchase = Star_PurschaseInApp(context: context, invoice: invoice, source: .slug(slug), type: invoice.subscriptionPeriod != nil ? .botSubscription(invoice) : .bot, analyticsContext: origin, completion: { deliverResult($0.rawValue) })
    } else {
        purchase = PaymentsCheckoutController(context: context, source: .slug(slug), invoice: invoice, analyticsContext: origin, completion: { deliverResult($0.rawValue) })
    }
    guard let controller = purchase else {
        deliverResult(StarPurchaseCompletionStatus.failed.rawValue)
        lifetime.end()
        return
    }
    let onDeinit = controller.onDeinit
    controller.onDeinit = {
        onDeinit?()
        lifetime.end()
    }
    showModal(with: controller, for: window)
}

private func installGalleryAppActions() {
    AppActions.register(.galleryOpenAdUrl) { context, input in
        guard let context = context as? AccountContext else { return }
        let link = inApp(for: input.0.nsstring, context: context, peerId: nil, openInfo: input.1, hashtag: nil, command: nil, applyProxy: nil, confirm: false)
        execute(inapp: link)
    }
    AppActions.register(.galleryOpenInfo) { context, input in
        guard let context = context as? AccountContext else { return }
        let (peerId, toChat, messageId, initialAction) = input
        let navigation = context.bindings.rootNavigation()
        if toChat {
            if peerId == (navigation.controller as? ChatController)?.chatInteraction.peerId {
                if let messageId = messageId {
                    (navigation.controller as? ChatController)?.chatInteraction.focusMessageId(nil, .init(messageId: messageId, string: nil), TableScrollState.CenterEmpty)
                }
            } else {
                confirmLockdownChatNavigation(context: context, peerId: peerId) {
                    navigation.push(ChatAdditionController(context: context, chatLocation: .peer(peerId), focusTarget: messageId != nil ? .init(messageId: messageId!) : nil, initialAction: initialAction))
                }
            }
        } else {
            PeerInfoController.push(navigation: navigation, context: context, peerId: peerId)
        }
    }
    AppActions.register(.galleryShowShare) { context, input in
        guard let context = context as? AccountContext else { return }
        let (message, messages, window, analyticsContext) = input
        let journey = AnalyticsShareJourney(context: analyticsContext, entry: messages == nil ? .gallerySelection : .galleryGroup, source: .mediaViewer)
        let object = ShareMessageObject(context, message, messages ?? [])
        if let controller = ShareModalController(object, analyticsContext: analyticsContext, shareJourney: journey) {
            showModal(with: controller, for: window)
        } else {
            journey.discard()
        }
    }
    AppActions.register(.galleryMakeCaption) { context, input in
        let (message, entities, text, close) = input
        guard let context = context as? AccountContext else {
            return NSAttributedString(string: text)
        }
        return ChatMessageEntities.applyMessageEntities(with: [TextEntitiesMessageAttribute(entities: entities)], for: text, message: message, context: context, fontSize: FontSize.text, openInfo: { peerId, toChat, postId, action in
            let navigation = context.bindings.rootNavigation()
            let controller = navigation.controller
            if toChat {
                if peerId == (controller as? ChatController)?.chatInteraction.peerId {
                    if let postId = postId {
                        (controller as? ChatController)?.chatInteraction.focusMessageId(nil, .init(messageId: postId, string: nil), TableScrollState.CenterEmpty)
                    }
                } else {
                    confirmLockdownChatNavigation(context: context, peerId: peerId) {
                        navigation.push(ChatAdditionController(context: context, chatLocation: .peer(peerId), focusTarget: postId != nil ? .init(messageId: postId!) : nil, initialAction: action))
                    }
                }
            } else {
                PeerInfoController.push(navigation: navigation, context: context, peerId: peerId)
            }
            close()
        }, botCommand: { commandText in
            close()
            let input = ChatTextInputState(inputText: commandText)
            guard let interaction = (context.bindings.rootNavigation().controller as? ChatController)?.chatInteraction, interaction.peerId == message.id.peerId else {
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
        }, textColor: NSColor(0xffffff), isDark: true, bubbled: false)
    }
    AppActions.register(.galleryMakeAdMessageText) { context, message in
        guard let context = context as? AccountContext else {
            return NSAttributedString(string: message.text)
        }
        return ChatMessageEntities.applyMessageEntities(with: message.attributes, for: message.text, message: message, context: context, fontSize: 13, openInfo: { _, _, _, _ in }, textColor: .white, linkColor: darkPalette.accent, monospacedPre: .white, monospacedCode: .white, isDark: false, bubbled: false)
    }
    AppActions.register(.galleryShowAdAbout) { context, window in
        if let modal = SearchAdAboutController(context: context) {
            showModal(with: modal, for: window)
        }
    }
    AppActions.register(.galleryShowTranslate) { context, input in
        guard let context = context as? AccountContext else { return }
        if let modal = TranslateModalController(context: context, from: input.0, toLang: input.1, text: input.2, useTextSystemForOriginalCollapse: true) {
            showModal(with: modal, for: input.3)
        }
    }
    AppActions.register(.galleryCanSendHere) { context, message in
        guard let context = context as? AccountContext else { return false }
        let controller = context.bindings.rootNavigation().controller
        if let peer = message.peers[message.id.peerId], peer.canSendMessage(media: message.media.first), controller is ChatController {
            return true
        }
        return false
    }
    AppActions.register(.gallerySendHere) { context, path in
        guard let context = context as? AccountContext else { return }
        guard let controller = context.bindings.rootNavigation().controller as? ChatController else { return }
        if let preview = PreviewSenderController(urls: [.init(fileURLWithPath: path)], chatInteraction: controller.chatInteraction, asMedia: true, attributedString: nil, openEditorOnAppear: true) {
            showModal(with: preview, for: context.window)
        }
    }
    AppActions.register(.galleryOpenSharedMedia) { context, peerId in
        guard let context = context as? AccountContext else { return }
        if let controller = PeerMediaLoomPage(context: context, peerId: peerId, isBot: false) {
            context.bindings.rootNavigation().push(controller)
        }
    }
    AppActions.register(.galleryOpenDownloadSearch) { context, _ in
        guard let context = context as? AccountContext else { return }
        context.bindings.mainViewController.makeDownloadSearch()
    }
    AppActions.register(.galleryOpenRecognizedLink) { context, input in
        guard let context = context as? AccountContext else { return }
        let link = inApp(for: input.0.nsstring, context: context, peerId: nil, openInfo: input.1, confirm: true)
        execute(inapp: link, afterComplete: input.2)
    }
    AppActions.register(.galleryStickerSender) { context, message in
        guard let context = context as? AccountContext else { return nil }
        guard let controller = context.bindings.rootNavigation().controller as? ChatController, controller.chatInteraction.peerId == message.id.peerId else {
            return nil
        }
        let sticker = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 0), partialReference: nil, resource: LocalFileMediaResource(fileId: 0), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/webp", size: nil, attributes: [.Sticker(displayText: "", packReference: nil, maskData: nil)], alternativeRepresentations: [])
        guard let peer = controller.chatInteraction.peer, peer.canSendMessage(controller.chatInteraction.mode.isThreadMode, media: sticker, threadData: controller.chatInteraction.presentation.threadInfo, cachedData: controller.chatInteraction.presentation.cachedData) else {
            return nil
        }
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
    AppActions.register(.callsCoreCachedGroupCallContexts) { context, _ in
        guard let context = context as? AccountContext else {
            preconditionFailure("cachedGroupCallContexts requires a concrete AccountContext")
        }
        return context.cachedGroupCallContexts
    }
}

private func installInputTextViewAppActions() {
    AppActions.register(.inputTextViewShowDateSelector) { context, input in
        guard let context = context as? AccountContext, let controller = DateSelectorModalController(context: context, defaultDate: input.1, mode: .date(title: L.edit.postSuggestionDateTitle, doneTitle: L.modal.done), selectedAt: { date, _ in
            input.2(date)
        }) else { return }
        showModal(with: controller, for: input.0)
    }
    AppActions.register(.inputTextViewShowPremiumBoarding) { context, input in
        guard let context = context as? AccountContext else { return }
        FeatureNavigationAppActions.showPremiumBoardingObserved(context, input.0, .translations, true, nil, analyticsContext: input.1)
    }
    AppActions.register(.inputTextViewShowTranslate) { context, input in
        guard let context = context as? AccountContext else { return }
        let (window, from, draft, analyticsContext, onUse) = input
        if let modal = TranslateModalController(context: context, from: from, toLang: appAppearance.languageCode, text: draft.inputText, entities: draft.messageTextEntities(), draft: draft, onUse: onUse, analyticsContext: analyticsContext) {
            showModal(with: modal, for: window)
        }
    }
    AppActions.register(.inputTextViewMakeInlineAvatarLayer) { context, input in
        InlineAvatarLayer(context: context, frame: input.0, peer: input.1)
    }
    AppActions.register(.inputTextViewMakeEmojiPicker) { context, insert in
        AppActions.perform(.chatInputMakeEmojiPicker, context, ({ sticker, _, _, _, _ in
            let file = sticker.file._parse()
            insert(.makeAnimated(file, text: file.customEmojiText ?? file.stickerText ?? clown))
        }, { string, _ in
            insert(.initialize(string: string))
        })) ?? nil
    }
}

private func installInstantPageAppActions() {
    AppActions.register(.instantPageOpenPeer) { context, input in
        guard let context = context as? AccountContext else { return }
        let (peerId, openChat, messageId, action) = input
        if openChat {
            confirmLockdownChat(context: context, peerId: peerId) {
                context.bindings.rootNavigation().push(ChatController(context: context, chatLocation: .peer(peerId), focusTarget: .init(messageId: messageId), initialAction: action))
            }
        } else {
            PeerInfoController.push(navigation: context.bindings.rootNavigation(), context: context, peerId: peerId)
        }
    }
    AppActions.register(.instantPageOpenUrl) { context, input in
        guard let context = context as? AccountContext else { return }
        let (url, webpageId, progress, openPeer, setDisposable) = input
        setDisposable(nil)
        progress(0.07)
        let result = inApp(for: url.nsstring, context: context, openInfo: { peerId, openChat, messageId, initialAction in
            openPeer(peerId, openChat, messageId, initialAction)
        }, applyProxy: { proxy in
            applyExternalProxy(proxy, accountManager: context.sharedContext.accountManager)
        })
        switch result {
        case let .external(externalUrl, _):
            if let webpageId = webpageId, LockdownMode.effectiveRule(for: .links) == .allow {
                var anchor: String?
                if let anchorRange = externalUrl.range(of: "#") {
                    anchor = String(externalUrl[anchorRange.upperBound...])
                }
                setDisposable((webpagePreviewWithProgress(account: context.account, urls: [externalUrl], webpageId: webpageId) |> deliverOnMainQueue).start(next: { result in
                    switch result {
                    case let .result(webpage):
                        if let webpage = webpage {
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
        default:
            progress(1.0)
            execute(inapp: result)
        }
    }
    AppActions.register(.instantPageShowGallery) { context, input in
        guard let context = context as? AccountContext else { return }
        showInstantViewGallery(context: context, medias: input.0, firstIndex: input.1, input.2 as? InteractionContentViewProtocol)
    }
    AppActions.register(.instantPageShareLink) { context, input in
        guard let context = context as? AccountContext else { return }
        if let modal = ShareModalController(ShareLinkObject(context, link: input.0)) {
            showModal(with: modal, for: input.1)
        }
    }
}

private func installNewsAppActions() {
    AppActions.register(.newsOpenMessage) { context, input in
        guard let context = context as? AccountContext else { return }
        var focusTarget = ChatFocusTarget(messageId: input.0, string: nil)
        focusTarget.cachedAnchor = true
        navigateToChat(navigation: context.bindings.rootNavigation(), context: context, chatLocation: .peer(input.0.peerId), focusTarget: focusTarget, newsRecommendationVisit: input.1.map(NewsRecommendationVisit.init(recommendation:)))
    }
    AppActions.register(.newsOpenPeer) { context, input in
        guard let context = context as? AccountContext else { return }
        navigateToChat(navigation: context.bindings.rootNavigation(), context: context, chatLocation: .peer(input.0), newsRecommendationVisit: input.1.map(NewsRecommendationVisit.init(recommendation:)))
    }
    AppActions.register(.newsMakePostContent) { context, input in
        let (message, column, report, openPeer) = input
        guard !message.text.isEmpty || !message.media.isEmpty || message.attributes.contains(where: { $0 is RichTextMessageAttribute }) else { return nil }
        let presentation = TelegramPresentationTheme(colors: theme.colors, cloudTheme: theme.cloudTheme, search: theme.search, chatList: theme.chatList, tabBar: theme.tabBar, icons: theme.icons, bubbled: false, fontSize: theme.fontSize, wallpaper: theme.wallpaper, emoticonThemes: theme.emoticonThemes, backgroundSize: theme.backgroundSize)
        let interaction = ChatInteraction(chatLocation: .peer(message.id.peerId), context: context, isLogInteraction: true, disableSelectAbility: true)
        interaction.update(animated: false) { value in value.updatedPeer { _ in message.peers[message.id.peerId] }.updatedMainPeer(message.peers[message.id.peerId]) }
        interaction.reportFeedEvent = report
        interaction.openInfo = { peerId, _, target, _ in openPeer(peerId, target) }
        interaction.vote = { id, options, _ in _ = context.engine.messages.requestMessageSelectPollOption(messageId: id, opaqueIdentifiers: options).startStandalone() }
        guard let content = ChatMessagePreview.makeNewsContent(for: message, column: column, interaction: interaction, presentation: presentation) else { return nil }
        let key = "\(message.id)_\(message.stableVersion)_\(message.text.hashValue)_\(message.media.map { $0.id })_\(column)_\(presentation.fontSize)_\(ObjectIdentifier(theme))_\(appAppearance.language.languageCode)"
        return NewsNativePostContent(key: key, size: content.size, textOrigin: content.textOrigin, fontSize: presentation.fontSize, collapsedHeight: content.collapsedHeight, makeView: content.makeView)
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
            if let modal = ShareModalController(share) {
                showModal(with: modal, for: context.window)
            }
        })
    }
    AppActions.register(.newsShareExternally) { _, input in
        NewsExternalShare.show(url: input.0, from: input.1, completed: input.2)
    }
}

private var newsFeedGalleryTransition: NewsFeedGalleryTransition?

private final class NewsFeedGalleryTransition: InteractionContentViewProtocol {
    private let source: (Int) -> NSView?
    private let ids: [AnyHashable]
    init(source: @escaping (Int) -> NSView?, ids: [AnyHashable]) { self.source = source; self.ids = ids }
    func contentInteractionView(for stableId: AnyHashable, animateIn: Bool) -> NSView? {
        guard let index = ids.firstIndex(of: stableId) else { return nil }
        return source(index)
    }
    func interactionControllerDidFinishAnimation(interactive: Bool, for stableId: AnyHashable) {
        if newsFeedGalleryTransition === self { newsFeedGalleryTransition = nil }
    }
    func addAccesoryOnCopiedView(for stableId: AnyHashable, view: NSView) {}
    func videoTimebase(for stableId: AnyHashable) -> CMTimebase? { nil }
    func applyTimebase(for stableId: AnyHashable, timebase: CMTimebase?) {}
}

private var newsExternalShareKey: UInt8 = 0

private final class NewsExternalShare: NSObject, NSSharingServicePickerDelegate, NSSharingServiceDelegate {
    private let picker: NSSharingServicePicker
    private weak var view: NSView?
    private let completed: () -> Void

    private init(url: URL, view: NSView, completed: @escaping () -> Void) {
        self.picker = NSSharingServicePicker(items: [url])
        self.view = view
        self.completed = completed
        super.init()
        self.picker.delegate = self
    }

    static func show(url: URL, from view: NSView, completed: @escaping () -> Void) {
        let share = NewsExternalShare(url: url, view: view, completed: completed)
        objc_setAssociatedObject(view, &newsExternalShareKey, share, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        share.picker.show(relativeTo: view.bounds, of: view, preferredEdge: .maxY)
    }

    func sharingServicePicker(_ sharingServicePicker: NSSharingServicePicker, delegateFor sharingService: NSSharingService) -> (any NSSharingServiceDelegate)? {
        return self
    }

    func sharingServicePicker(_ sharingServicePicker: NSSharingServicePicker, didChoose service: NSSharingService?) {
        if service == nil { self.releaseFromView() }
    }

    func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) {
        self.completed()
        self.releaseFromView()
    }

    func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: Error) {
        self.releaseFromView()
    }

    private func releaseFromView() {
        if let view, objc_getAssociatedObject(view, &newsExternalShareKey) as? NewsExternalShare === self {
            objc_setAssociatedObject(view, &newsExternalShareKey, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        }
    }
}

private func installPremiumAppActions() {
    AppActions.register(.premiumOpenChat) { context, input in
        guard let context = context as? AccountContext else { return }
        let navigation = context.bindings.rootNavigation()
        let chat = navigation.first { $0 is ChatController } as? ChatController
        if let chat, chat.chatInteraction.peerId == input.0 {
            chat.inheritAnalyticsContext(input.2)
            navigation.back()
            if let action = input.1 {
                chat.chatInteraction.invokeInitialAction(action: action)
            }
        } else {
            navigateToChat(navigation: navigation, context: context, chatLocation: .peer(input.0), initialAction: input.1, analyticsContext: input.2)
        }
    }
    AppActions.register(.premiumApplyMessageEntities) { context, input in
        guard let context = context as? AccountContext else {
            return NSAttributedString()
        }
        if let textColor = input.4 {
            return ChatMessageEntities.applyMessageEntities(with: [TextEntitiesMessageAttribute(entities: input.0)], for: input.1, message: nil, context: context, fontSize: input.2, openInfo: input.3, textColor: textColor, isDark: input.5, bubbled: input.6)
        }
        return ChatMessageEntities.applyMessageEntities(with: [TextEntitiesMessageAttribute(entities: input.0)], for: input.1, message: nil, context: context, fontSize: input.2, openInfo: input.3, isDark: input.5, bubbled: input.6)
    }
    AppActions.register(.premiumShowStickerPackPreview) { context, input in
        guard let context = context as? AccountContext else { return }
        if let controller = premiumNavigationChild(analyticsContext: input.1, create: {
            StickerPackPreviewModalController(context, peerId: nil, references: [.emoji(.name(input.0))], analyticsContext: input.1)
        }) {
            showModal(with: controller, for: context.window)
        }
    }
    AppActions.register(.premiumOpenBusinessFeature) { context, input in
        guard let context = context as? AccountContext else { return }
        if let controller = premiumNavigationChild(analyticsContext: input.1, create: {
            makePremiumBusinessController(context: context, value: input.0)
        }) {
            context.bindings.rootNavigation().push(controller)
        }
    }
    AppActions.register(.premiumPreloadVideo) { context, video in
        guard let context = context as? AccountContext else {
            return .complete()
        }
        return preloadVideoPrefix(postbox: context.account.postbox, userLocation: .other, userContentType: .init(file: video), resourceReference: .standalone(resource: video.resource), duration: 3.0)
    }
    AppActions.register(.premiumOpenLink) { context, input in
        guard let context = context as? AccountContext else { return }
        execute(inapp: inApp(for: input.0.nsstring, context: context, openInfo: input.1), analyticsContext: input.2)
    }
}

private func installSettingsAppActions() {
    AppActions.register(.settingsShowApplyAutoremoveToExisting) { context, input in
        guard let context = context as? AccountContext else { return }
        if let modal = ShareModalController(SettingsAutoremoveCallbackObject(context, currentValue: input.0, callback: input.1)) {
            showModal(with: modal, for: context.window)
        }
    }
    AppActions.register(.settingsWithWalletAvailability) { context, completion in
        if #available(macOS 10.15, *) {
            (context as! AccountContext).withWalletAvailability(completion)
        } else {
            completion(false)
        }
    }
    AppActions.register(.settingsHasWallet) { context, _ in
        if #available(macOS 10.15, *) {
            return (context as! AccountContext).walletContext != nil
        }
        return false
    }
    AppActions.register(.settingsShowWallet) { context, input in
        if #available(macOS 10.15, *) {
            showWallet(context: context as! AccountContext, for: input.0, morphSource: input.1)
        }
    }
    AppActions.register(.settingsWalletBalance) { context, _ in
        if #available(macOS 10.15, *) {
            guard let walletContext = (context as! AccountContext).walletContext else {
                return .single(nil)
            }
            return walletContext.state
            |> map { state -> Int64? in
                guard case .wallet = state.phase else {
                    return nil
                }
                return state.balance.currentValue
            }
            |> distinctUntilChanged
        }
        return .single(nil)
    }
    AppActions.register(.settingsShowMultigift) { context, morphSource in
        multigift(context: context as! AccountContext, morphSource: morphSource)
    }
    AppActions.register(.settingsOpenQrStudio) { context, input in
        showQrStudio(context: context, peerId: context.peerId, morphSource: input.0, analyticsContext: input.1)
    }
    AppActions.register(.settingsPrefetchQrStudio) { context, _ in
        prefetchQrStudio(context: context)
    }
    AppActions.register(.settingsShowFeatureIntro) { context, intro in
        let configuration = AboutFeatureConfiguration(
            headerImage: intro.headerImage,
            headerBackgroundColor: intro.headerColor,
            title: intro.title,
            description: intro.text,
            features: intro.rows.map { AboutFeatureConfiguration.Feature(icon: $0.icon, title: $0.title, description: $0.text) },
            footerText: intro.footer,
            buttonTitle: intro.confirmTitle,
            toggle: intro.toggle.map { AboutFeatureConfiguration.Toggle(icon: $0.icon, title: $0.title, description: $0.text, isOn: $0.isOn) },
            cancelTitle: intro.cancelTitle,
            confirmCallback: intro.confirm
        )
        if let controller = AboutFeatureModalController(context: context, configuration: configuration) {
            showModal(with: controller, for: context.window)
        }
    }
    AppActions.register(.settingsShowStarsList) { context, input in
        let context = context as! AccountContext
        switch input.0 {
        case .stars:
            if let controller = Star_ListScreen(context: context, source: .account) {
                showModal(with: controller, for: context.window, morphSource: input.1)
            }
        case .ton:
            if let controller = Star_ListScreen(context: context, currency: .ton, source: .account) {
                showModal(with: controller, for: context.window, morphSource: input.1)
            }
        }
    }
    AppActions.register(.settingsMakePassportController) { context, peer in
        PassportController(context, peer, request: nil, nil)
    }
    AppActions.register(.settingsMakeBusinessChatbotController) { context, _ in
        BusinessChatbotController(context: context)
    }
    AppActions.register(.settingsMakePremiumBoardingController) { context, source in
        PremiumBoardingController(context: context, source: mapSettingsPremiumSource(source))
    }
    AppActions.register(.selectColorMakeBoostInfoController) { context, input in
        BoostChannelModalController(context: context, peer: input.0, boosts: input.1, myStatus: input.2, infoOnly: true, source: mapSelectColorBoostSource(input.3))
    }
    AppActions.register(.settingsShowPremiumBoarding) { context, input in
        prem(with: PremiumBoardingController(context: context, source: mapSettingsPremiumSource(input.0), openFeatures: input.1), for: input.2, morphSource: input.3)
    }
    AppActions.register(.settingsShowPhotosGallery) { context, input in
        showPhotosGallery(context: context, peerId: input.0, firstStableId: input.1, input.2, nil)
    }
    AppActions.register(.settingsOpenWebBot) { context, input in
        openWebBot(input.0, context: context, analyticsContext: input.1)
    }
    AppActions.register(.settingsOpenInstantView) { context, input in
        BrowserStateContext.get(context).open(tab: .instantView(url: input.0, webPage: input.1, anchor: input.2))
    }
    AppActions.register(.settingsCachedInstantPage) { context, url in
        cachedInstantPage(postbox: context.account.postbox, url: url) |> map { cached in
            cached.map { SettingsCachedInstantPage(webPage: $0.webPage, timestamp: $0.timestamp) }
        }
    }
    AppActions.register(.settingsUpdateCachedInstantPage) { context, input in
        updateCachedInstantPage(postbox: context.account.postbox, url: input.0, webPage: input.1)
    }
    AppActions.register(.settingsShareLink) { context, link in
        guard let context = context as? AccountContext else { return }
        if let modal = ShareModalController(ShareLinkObject(context, link: link)) {
            showModal(with: modal, for: context.window)
        }
    }
    AppActions.register(.settingsUpdateBirthday) { context, date in
        guard let context = context as? AccountContext else { return }
        editAccountUpdateBirthday(date, context: context)
    }
    AppActions.register(.settingsOpenPeerInfo) { context, input in
        guard let context = context as? AccountContext else { return }
        PeerInfoController.push(navigation: input.0, context: context, peerId: input.1)
    }
    AppActions.register(.settingsSelectPrivacyPeers) { context, input in
        guard let context = context as? AccountContext else { return .single([]) }
        return selectModalPeers(window: input.0, context: context, title: input.1, limit: 0, behavior: SelectChatsBehavior(settings: [.groups, .contacts, .remote, .bots], premiumBlock: input.2, miniappsBlock: input.3), confirmation: { _ in .single(true) }, selectedPeerIds: input.4)
    }
    AppActions.register(.settingsMakeSelectColorController) { context, peer in
        SelectColorController(context: context as! AccountContext, peer: peer)
    }
    AppActions.register(.settingsDownloadAndApplyCloudTheme) { context, input in
        downloadAndApplyCloudTheme(context: context as! AccountContext, theme: input.0, palette: input.1, install: input.2)
    }
    AppActions.register(.settingsInAppLink) { context, url in
        mapAppearanceInAppLink(inApp(for: url, context: context as? AccountContext))
    }
    AppActions.register(.settingsCloudThemes) { context, _ in
        guard let context = context as? AccountContext else {
            return .single(CloudThemesCachedData(themes: []))
        }
        return context.cloudThemeList |> map { CloudThemesCachedData(themes: $0) }
    }
    AppActions.register(.settingsApplyMessageEntities) { context, input in
        ChatMessageEntities.applyMessageEntities(with: input.0, for: input.1, message: nil, context: context as! AccountContext, fontSize: input.2, openInfo: { _, _, _, _ in }, isDark: input.3, bubbled: input.4)
    }
    AppActions.register(.settingsFormatPhoneNumber) { context, number in
        formatPhoneNumber(context: context as! AccountContext, number: number)
    }
    AppActions.register(.settingsUpdatePrivacy) { context, input in
        guard let context = context as? AccountContext else { return }
        context.updatePrivacy(input.0, kind: input.1)
    }
    AppActions.register(.selectColorPremiumConfiguration) { context, _ in
        PremiumConfiguration.with(appConfiguration: context.appConfiguration)
    }
    AppActions.register(.selectColorMakeEmojisController) { context, input in
        let panel = EmojiesPanel(selectedItems: input.1.map(mapSelectColorEmojiSelectedItem))
        guard let emojis = EmojiesController(context, mode: mapSelectColorEmojisMode(input.0), panel: panel, color: input.2) else {
            return nil
        }
        panel.update(with: input.3 as? EntertainmentInteractions, chatInteraction: ChatInteraction(chatLocation: input.4, context: context as! AccountContext))
        return emojis
    }
    AppActions.register(.settingsMakeChatController) { context, chatLocation in
        ChatController(context: context as! AccountContext, chatLocation: chatLocation)
    }
    AppActions.register(.settingsPushPeerInfo) { context, input in
        guard let context = context as? AccountContext else { return }
        PeerInfoController.push(navigation: input.0, context: context, peerId: input.1, animated: input.2)
    }
    AppActions.register(.settingsOpenAccount) { context, id in
        guard let context = context as? AccountContext else { return }
        context.sharedContext.openAccount(id: id)
    }
    AppActions.register(.settingsAccountUnreadCount) { context, account in
        Signal { subscriber in
            let node = GlobalBadgeNode(account, sharedContext: (context as! AccountContext).sharedContext, getColor: { _ in theme.colors.accent })
            subscriber.putNext(node.unreadCount)
            node.onUpdate = { [weak node] in
                if let node {
                    subscriber.putNext(node.unreadCount)
                }
            }
            return ActionDisposable {
                node.onUpdate = nil
            }
        } |> runOn(.mainQueue())
    }
    AppActions.register(.settingsMakeChatListFiltersListController) { context, _ in
        ChatListFiltersListController(context: context as! AccountContext)
    }
    AppActions.register(.settingsOpenFaq) { context, _ in
        guard let context = context as? AccountContext else { return }
        openFaq(context: context)
    }
    AppActions.register(.settingsShowStories) { context, input in
        guard let context = context as? AccountContext else { return }
        StoryModalController.ShowStories(context: context, isHidden: input.0, initialId: input.1, singlePeer: input.2, analyticsContext: input.3)
    }
    AppActions.register(.settingsMakeBirthdayCalendarController) { context, select in
        calendarPickerController(context: context, options: .init(modalHeight: 310, lowYear: 1900, canBeNoYear: true), select: select) as? ModalViewController
    }
    AppActions.register(.settingsShowPremiumLimit) { context, limit in
        let type: PremiumLimitController.LimitType
        switch limit {
        case let .accounts(count):
            type = .accounts(count)
        case let .caption(length):
            type = .caption(length)
        case let .about(length):
            type = .about(length)
        }
        showPremiumLimit(context: context, type: type)
    }
    let preparedSettingsAvatarVideoImages: (Signal<VideoAvatarGeneratorState, NoError>) -> Signal<(SettingsAvatarVideoState, NSImage?), NoError> = { signal in
        prepareAvatarVideoImages(signal, includeCompleted: true) |> map { state, image in
            let mapped: SettingsAvatarVideoState
            switch state {
            case let .start(thumb):
                mapped = .start(thumb: thumb)
            case let .progress(value):
                mapped = .progress(value)
            case let .complete(thumb, video, keyFrame):
                mapped = .complete(thumb: thumb, video: video, keyFrame: keyFrame)
            case .error:
                mapped = .error
            }
            return (mapped, image)
        }
    }
    AppActions.register(.settingsSelectVideoAvatar) { context, input in
        selectVideoAvatar(context: context, path: input.0, localize: input.1, signal: { signal in
            input.2(preparedSettingsAvatarVideoImages(signal))
        })
    }
    AppActions.register(.settingsShowAvatarConstructor) { context, input in
        if let controller = AvatarConstructorController(context, target: .avatar, videoSignal: { object in
            input.1(SettingsAvatarConstructorSelection { updatePhoto, updateVideo in
                makeAvatarVideo(object, updatePhoto: updatePhoto, updateVideo: { signal in
                    updateVideo(preparedSettingsAvatarVideoImages(signal))
                })
            })
        }) {
            showModal(with: controller, for: input.0)
        }
    }
    AppActions.register(.settingsMakeSquareCircleEditImageModal) { context, input in
        EditImageModalController(input.0, context: context, settings: .disableSizes(dimensions: .square, circle: true), decodedImage: input.1, onResult: { url, _ in
            input.2(url)
        }, onClose: input.3)
    }
    AppActions.register(.settingsLoadSquareCircleEditImageModal) { context, input in
        loadEditImageModalController(input.0, context: context, settings: .disableSizes(dimensions: .square, circle: true), onResult: { url, _ in
            input.1(url)
        }, completion: input.2)
    }
}

private func installPeerInfoAppActions() {
    AppActions.register(.similarPeersOpenChat) { context, input in
        guard let context = context as? AccountContext else { return }
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: input.0, inherited: input.1)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        confirmLockdownChatNavigation(context: context, peerId: input.0) {
            let presentation = origin.beginPresentation()
            defer { presentation.end() }
            let controller = ChatAdditionController(context: context, chatLocation: .peer(input.0))
            controller.inheritAnalyticsContext(origin)
            context.bindings.rootNavigation().push(controller)
        }
    }
    AppActions.register(.peerInfoHasWallet) { context, _ in
        if #available(macOS 10.15, *) {
            return (context as! AccountContext).walletContext != nil
        }
        return false
    }
    AppActions.register(.peerInfoMakeGroupStatsController) { context, input in
        GroupStatsViewController(context, peerId: input.0, analyticsContext: input.1)
    }
    AppActions.register(.peerInfoSendMoney) { context, input in
        if #available(macOS 10.15, *) {
            let context = context as! AccountContext
            guard let walletContext = context.walletContext else { return }
            showWalletSendMoney(context: context, walletContext: walletContext, peer: input.0, analyticsContext: input.1)
        }
    }
    AppActions.register(.peerInfoPreloadPeerCard) { context, card in
        if #available(macOS 10.15, *) {
            preloadWalletPeerCard(context: context as! AccountContext, card: card)
        }
    }
    AppActions.register(.peerInfoShowPeerBalance) { context, input in
        if #available(macOS 10.15, *) {
            let context = context as! AccountContext
            guard let walletContext = context.walletContext else { return }
            showWalletPeerBalance(context: context, walletContext: walletContext, peer: input.0, morphSource: input.1, analyticsContext: input.2)
        }
    }
    AppActions.register(.peerInfoMakeGroupsInCommonController) { context, input in
        let colors = input.1 |> map { theme in
            theme.map { GroupsInCommonColors(text: $0.text, background: $0.background, border: $0.border) }
        }
        return GroupsInCommonViewController(context: context, peerId: input.0, profileColors: colors, analyticsContext: input.2)
    }
    AppActions.register(.peerInfoOpenQrStudio) { context, input in
        showQrStudio(context: context, peerId: input.0, morphSource: input.1, analyticsContext: input.2)
    }
    AppActions.register(.peerInfoPrefetchQrStudio) { context, peer in
        prefetchQrStudio(context: context, peer: peer)
    }
    AppActions.register(.peerInfoShowTranslateModal) { context, input in
        let context = context as! AccountContext
        if let modal = TranslateModalController(context: context, from: input.0, toLang: input.1, text: input.2, useTextSystemForOriginalCollapse: true) {
            showModal(with: modal, for: context.window)
        }
    }
    AppActions.register(.peerInfoMakeChannelVisibilityController) { context, input in
        ChannelVisibilityController(context: context, peerId: input.0, isChannel: input.1, linksManager: input.2)
    }
    AppActions.register(.peerInfoMakeChannelDiscussionSetupController) { context, peer in
        ChannelDiscussionSetupController(context: context, peer: peer) ?? ViewController()
    }
    AppActions.register(.peerInfoMakeWelcomeMessageController) { context, peerId in
        WelcomeMessageController(context: context as! AccountContext, peerId: peerId)
    }
    AppActions.register(.peerInfoMakeGroupReactionsSettingsController) { context, input in
        ReactionsSettingsController(context: context as! AccountContext, peerId: input.0, allowedReactions: input.1, mode: .group) ?? ViewController()
    }
    AppActions.register(.peerInfoShowChannelReactions) { context, input in
        let context = context as! AccountContext
        LoomScreens.open(
            "channel.reactions",
            context: context,
            state: ChannelReactionsLoomLibrary.initialState(
                context: context,
                allowed: input.1,
                maximum: input.3,
                paid: input.4
            ),
            native: [
                "peerId": input.0,
                "availableReactions": input.2,
            ],
            presentation: .modal
        )
    }
    AppActions.register(.peerInfoMakeForumTopicEditController) { context, input in
        ForumTopicInfoController(context: context as! AccountContext, purpose: .edit(input.1, input.2), peerId: input.0)
    }
    AppActions.register(.peerInfoOpenFragment) { context, input in
        let context = context as! AccountContext
        let fragmentSubject: FragmentItemInfoScreenSubject
        switch input.1 {
        case let .username(value):
            fragmentSubject = .username(value)
        case let .phoneNumber(value):
            fragmentSubject = .phoneNumber(value)
        }
        _ = showModalProgress(signal: FragmentItemInitialData(context: context, peerId: input.0, subject: fragmentSubject), for: context.window).startStandalone(next: { data in
            if let data {
                if let controller = FragmentUsernameController(context: context, data: data) {
                    showModal(with: controller, for: context.window)
                }
            } else {
                switch input.1 {
                case let .phoneNumber(value):
                    input.2(formatPhoneNumber(context: context, number: value))
                case let .username(value):
                    input.2("@\(value)")
                }
            }
        })
    }
    AppActions.register(.peerInfoMakeStarMonetizationController) { context, input in
        FragmentStarMonetizationController(context: context, peerId: input.0, revenueContext: input.1)
    }
    AppActions.register(.peerInfoShowChannelParticipant) { context, input in
        if let controller = ChannelParticipantController(context: context, peerId: input.0, participant: input.1, analyticsContext: input.2) {
            showModal(with: controller, for: context.window)
        }
    }
    AppActions.register(.peerInfoMakeSelectColorController) { context, peer in
        SelectColorController(context: context as! AccountContext, peer: peer)
    }
    AppActions.register(.peerInfoPeerColorsLabelIcon) { context, peer in
        generateSettingsMenuPeerColorsLabelIcon(peer: peer, context: context)
    }
    AppActions.register(.peerInfoFreezeAlert) { context, _ in
        (context as! AccountContext).freezeAlert()
    }
    AppActions.register(.peerInfoFormatPhoneNumber) { context, number in
        formatPhoneNumber(context: context as! AccountContext, number: number)
    }
    AppActions.register(.peerInfoResolveUsername) { context, username in
        resolveUsername(username: username, context: context as! AccountContext)
    }
    AppActions.register(.peerInfoPremiumConfiguration) { context, _ in
        PremiumConfiguration.with(appConfiguration: context.appConfiguration)
    }
    AppActions.register(.peerInfoShowDisableSharingModal) { context, input in
        showDisableSharingModal(context: context as! AccountContext, peerId: input.0, toggle: input.1)
    }
    AppActions.register(.peerInfoExecuteNftLink) { context, input in
        execute(inapp: .nft(link: input.0, slug: input.1, context: context as! AccountContext))
    }
    AppActions.register(.peerInfoNavigateToChat) { context, input in
        navigateToChat(navigation: input.0, context: context as! AccountContext, chatLocation: input.1, mode: input.2, focusTarget: input.3, chatLocationContextHolder: input.4, analyticsContext: input.5)
    }
    AppActions.register(.peerInfoApplyExternalProxy) { context, settings in
        applyExternalProxy(settings, accountManager: context.sharedContext.accountManager)
    }
    AppActions.register(.peerInfoShowAffiliatePreview) { context, input in
        if let modal = Affiliate_ProgramPreview(context: context, peerId: context.peerId, program: AffiliateProgram.init(input.0, peer: .init(input.1)), joined: { _ in }) {
            showModal(with: modal, for: context.window)
        }
    }
}

private func installGroupCallScreenAppActions() {
    AppActions.register(.groupCallPushPeerInfo) { context, input in
        PeerInfoController.push(navigation: input.0, context: context.concrete, peerId: input.1)
    }
    AppActions.register(.groupCallIsExternalChatOpen) { context, _ in
        var isOpen = false
        appDelegate?.enumerateExternalChatContexts { external in
            if external === context.concrete {
                isOpen = true
            }
        }
        return isOpen
    }
    AppActions.register(.groupCallShowReactionsWindow) { context, input in
        let w = ReactionsWindowController(context.concrete, peerId: input.0, selectedItems: [], react: input.1, onClose: input.2, presentation: input.3, name: input.4, moveTop: true, parentWindow: input.5)
        w.show(input.6)
    }
    AppActions.register(.groupCallMakeReactionsListView) { context, input in
        ContextAddReactionsListView(frame: input.0, context: context, list: input.1, add: input.2, radiusLayer: nil, revealReactions: input.3, presentation: input.4, hasBubble: false, aboveText: nil, parentWindow: input.5)
    }
    AppActions.register(.groupCallFormatMessageText) { context, input in
        let colors = TelegramThemeHooks.shared.darkAppearance().colors
        return ChatMessageEntities.applyMessageEntities(
            with: [TextEntitiesMessageAttribute(entities: input.1)],
            for: input.0,
            message: nil,
            context: context,
            fontSize: 13,
            openInfo: { _, _, _, _ in },
            textColor: colors.text,
            linkColor: colors.accent,
            isDark: true,
            bubbled: false
        )
    }
    AppActions.register(.groupCallCachedGroupCallContexts) { context, _ in
        context.concrete.cachedGroupCallContexts
    }
}

private func installCallsAppActions() {
    AppActions.register(.callsRequestOrJoinConferenceCall) { context, input in
        requestOrJoinConferenceCall(context: context.concrete, initialInfo: input.0, reference: input.1) |> map { result -> GroupCallJoinResult in
            switch result {
            case let .success(callContext):
                return .success(callContext)
            case .fail:
                return .fail
            case let .samePeer(callContext):
                return .samePeer(callContext)
            }
        }
    }
    AppActions.register(.callsMakeShareLinkModal) { context, input in
        ShareModalController(ShareLinkObject(context.concrete, link: input.0, defaultSelectedIds: input.2), presentation: input.1)
    }
    AppActions.register(.phoneCallSelectModalPeers) { context, input in
        selectModalPeers(window: input.0, context: context.concrete, title: input.1, selectedPeerIds: input.2)
    }
    AppActions.register(.phoneCallRequestOrJoinConferenceCall) { context, input in
        requestOrJoinConferenceCall(context: context.concrete, initialInfo: input.0, reference: input.1) |> map { result -> ConferenceCallJoinResult in
            switch result {
            case let .success(callContext):
                return .success(callContext)
            case .fail:
                return .fail
            case let .samePeer(callContext):
                return .samePeer(callContext)
            }
        }
    }
}

private func installWallpaperAppActions() {
    AppActions.register(.wallpaperShareLink) { context, link in
        guard let context = context as? AccountContext else {
            return
        }
        if let modal = ShareModalController(ShareLinkObject(context, link: link)) {
            showModal(with: modal, for: context.window)
        }
    }
    AppActions.register(.wallpaperPremiumConfiguration) { context, _ in
        PremiumConfiguration.with(appConfiguration: context.appConfiguration)
    }
}

private func mapQuickSwitcherInAppLink(_ link: inAppLink) -> QuickSwitcherInAppLink {
    switch link {
    case let .followResolvedName(link, username, postId, forceProfile, context, action, callback):
        return .followResolvedName(link: link, username: username, postId: postId, forceProfile: forceProfile, context: context, action: action, callback: callback)
    default:
        return .other
    }
}

private func installQuickSwitcherAppActions() {
    AppActions.register(.quickSwitcherNavigateToChat) { context, input in
        navigateToChat(navigation: input.0, context: context as! AccountContext, chatLocation: input.1)
    }
    AppActions.register(.quickSwitcherNavigateToChatWithFocus) { context, input in
        navigateToChat(navigation: input.0, context: context as! AccountContext, chatLocation: input.1, focusTarget: .init(messageId: input.2))
    }
    AppActions.register(.quickSwitcherRecentlyPeerUsed) { context, _ in
        (context as! AccountContext).visibleRecentlyPeerUsed
    }
    AppActions.register(.quickSwitcherOpenForumTopic) { context, input in
        ForumUI.openTopic(input.0, peerId: input.1, context: context as! AccountContext, animated: input.2)
    }
    AppActions.register(.quickSwitcherInAppLink) { context, input in
        mapQuickSwitcherInAppLink(inApp(for: input.0, context: context as? AccountContext, peerId: input.1, openInfo: { _, _, _, _ in }, hashtag: nil, command: nil, applyProxy: nil, confirm: false))
    }
    AppActions.register(.quickSwitcherForumChatListView) { context, peerId in
        chatListViewForLocation(chatListLocation: .forum(peerId: peerId), location: .Initial(100, nil), filter: nil, account: context.account) |> map { QuickSwitcherChatListUpdate(list: $0.list) }
    }
    AppActions.register(.quickSwitcherShowAccountsLimit) { context, count in
        showPremiumLimit(context: context, type: .accounts(count))
    }
    AppActions.register(.quickSwitcherMakeTopicIconFile) { _, input in
        ForumUI.makeIconFile(title: input.0, iconColor: input.1, isGeneral: input.2)
    }
}

private func installDataUsageAppActions() {
    AppActions.register(.dataUsageMakeAddExceptionModal) { context, input in
        ShareModalController(DataUsageAddExceptionCallbackObject(context as! AccountContext, category: input.0, exceptions: input.1, callback: input.2))
    }
    AppActions.register(.dataUsageShowQuickLookPreview) { context, input in
        QuickLookPreview.current.show(context: context as! AccountContext, with: input.0, stableId: input.1, input.2)
    }
    AppActions.register(.dataUsageOpenForum) { context, input in
        ForumUI.open(input.0, addition: input.1, context: context as! AccountContext, threadId: input.2)
    }
    AppActions.register(.dataUsageMakeChatAdditionController) { context, input in
        ChatAdditionController(context: context as! AccountContext, chatLocation: input.0, focusTarget: .init(messageId: input.1))
    }
    AppActions.register(.dataUsageShowChatGallery) { context, input in
        showChatGallery(context: context, message: input.0, input.1, nil, type: .alone, chatMode: nil, chatLocation: nil)
    }
    AppActions.register(.dataUsageClearWidgetStorage) { context, peerId in
        HTMLWidgetStorage.shared.removeAll(basePath: context.account.basePath, peerId: peerId)
    }
}

private func installChannelAdminAppActions() {
    AppActions.register(.channelAdminPushPeerInfo) { context, input in
        PeerInfoController.push(navigation: input.0, context: context as! AccountContext, peerId: input.1)
    }
    AppActions.register(.channelAdminParticipantModerationMenuItems) { context, input in
        channelParticipantModerationMenuItems(context: context, channel: input.0, member: input.1, participant: input.2)
    }
}

private func installShareAppActions() {
    AppActions.register(.shareMakeChatController) { context, input in
        ChatController(context: context.concrete, chatLocation: input.0, initialAction: input.1)
    }
    AppActions.register(.shareMakeChatAdditionController) { context, input in
        ChatAdditionController(context: context.concrete, chatLocation: input.0, initialAction: input.1)
    }
}

private func installSelectPeersAppActions() {
    AppActions.register(.selectPeersMakeCreateBotModalController) { context, input in
        CreateBotModalController(context: context, managerUsername: input.0, botUsername: input.1, botTitle: input.2, openAutomatically: false, viaDeeplink: false, completion: input.3)
    }
    AppActions.register(.selectPeersCreateGroupDirectly) { context, input in
        createGroupDirectly(with: context as! AccountContext, selectedPeers: input.0, requires: input.1, onCreate: input.2)
    }
    AppActions.register(.selectPeersMakeCreateChannelController) { context, input in
        CreateChannelController(context: context as! AccountContext, requires: input.0, onComplete: input.1)
    }
    AppActions.register(.selectPeersNavigateToChat) { context, input in
        navigateToChat(navigation: input.0, context: context as! AccountContext, chatLocation: input.1)
    }
}

private func installPollResultsAppActions() {
    AppActions.register(.pollResultsOpenPeerInfo) { context, peerId in
        guard let context = context as? AccountContext else {
            return
        }
        PeerInfoController.push(navigation: context.bindings.rootNavigation(), context: context, peerId: peerId)
    }
    AppActions.register(.pollResultsMakeStickersPicker) { context, input in
        guard let context = context as? AccountContext, let chatInteraction = input.1 as? ChatInteraction else {
            return nil
        }
        let stickerInteractions = EntertainmentInteractions(.stickers, peerId: input.0)
        let chat = StickersPanelChat()
        chat.update(interactions: stickerInteractions, chatInteraction: chatInteraction)
        let stickersController = StickersPanelController(context, mode: .intro, chat: chat)
        stickerInteractions.sendSticker = { [weak stickersController] file, _, _, _ in
            input.2(file)
            stickersController?.closePopover()
        }
        return stickersController
    }
}

private func installAuthAppActions() {
    AppActions.register(.authMakeChatController) { context, chatLocation in
        ChatController(context: context as! AccountContext, chatLocation: chatLocation)
    }
    AppActions.register(.authMakeAccountMenuItem) { context, input in
        ContextAccountMenuItem(account: input.0, context: context as! AccountContext, showBadge: input.1, handler: input.2)
    }
}

private func installBoostAppActions() {
    AppActions.register(.boostPremiumConfiguration) { context, _ in
        PremiumConfiguration.with(appConfiguration: context.appConfiguration)
    }
    AppActions.register(.boostOpenChat) { context, peerId in
        guard let context = context as? AccountContext else {
            return
        }
        confirmLockdownChatNavigation(context: context, peerId: peerId) {
            context.bindings.rootNavigation().push(ChatAdditionController(context: context, chatLocation: .peer(peerId)))
        }
    }
    AppActions.register(.boostShareLink) { context, input in
        guard let context = context as? AccountContext else {
            return
        }
        if let modal = ShareModalController(ShareLinkObject(context, link: input.0)) {
            showModal(with: modal, for: input.1)
        }
    }
    AppActions.register(.boostOpenPeerInfo) { context, input in
        guard let context = context as? AccountContext else {
            return
        }
        PeerInfoController.push(navigation: input.0, context: context, peerId: input.1)
    }
    AppActions.register(.boostMakeChatAdditionControllerWithFocus) { context, input in
        ChatAdditionController(context: context as! AccountContext, chatLocation: input.0, focusTarget: input.1)
    }
}

extension StickerMediaContentView: @retroactive AvatarStickerPreviewView {
    public func updateSticker(file: TelegramMediaFile, size: NSSize, context: any AccountContextProtocol) {
        self.update(with: file, size: size, context: context as! AccountContext, parent: nil)
    }
}

private func makeAvatarPickerInteractions(_ context: AccountContext, selectForeground: @escaping (TelegramMediaFile) -> Void, showPremium: @escaping (TelegramMediaFile, NSView) -> Void) -> EntertainmentInteractions {
    let interactions = EntertainmentInteractions(.stickers, peerId: context.peerId)
    interactions.sendSticker = { file, _, _, _ in
        selectForeground(file)
    }
    interactions.sendGIF = { file, _, _ in
        selectForeground(file)
    }
    interactions.sendAnimatedEmoji = { item, _, _, _, _ in
        selectForeground(item.file._parse())
    }
    interactions.showStickerPremium = { file, view in
        showPremium(file, view)
    }
    return interactions
}

private func installAvatarEditorAppActions() {
    AppActions.register(.avatarEditorMakeStickerPreviewView) { _, frame in
        StickerMediaContentView(frame: frame)
    }
    AppActions.register(.avatarEditorMakeStickerPicker) { context, input in
        let context = context as! AccountContext
        let chat = StickersPanelChat()
        chat.update(interactions: makeAvatarPickerInteractions(context, selectForeground: input.0, showPremium: input.1), chatInteraction: ChatInteraction(chatLocation: .peer(context.peerId), context: context))
        return StickersPanelController(context, mode: .selectAvatar, chat: chat)
    }
    AppActions.register(.avatarEditorMakeEmojiPicker) { context, input in
        let context = context as! AccountContext
        let panel = EmojiesPanel()
        panel.update(with: makeAvatarPickerInteractions(context, selectForeground: input.0, showPremium: input.1), chatInteraction: ChatInteraction(chatLocation: .peer(context.peerId), context: context))
        return EmojiesController(context, mode: .selectAvatar, panel: panel)
    }
    AppActions.register(.avatarEditorPasteboardUrls) { context, pasteboard in
        InputPasteboardParser.getPasteboardUrls(pasteboard, context: context as! AccountContext)
    }
}

private func mapStickerPackPreviewSource(_ source: StickerSettingsPackPreviewSource) -> StickerPackPreviewSource {
    switch source {
    case let .stickers(reference):
        return .stickers(reference)
    case let .emoji(reference):
        return .emoji(reference)
    }
}

private func installStickerSettingsAppActions() {
    AppActions.register(.stickerSettingsMakeStickerPackPreview) { context, input in
        StickerPackPreviewModalController(context as! AccountContext, peerId: input.0, references: input.1.map(mapStickerPackPreviewSource))
    }
    AppActions.register(.stickerSettingsOpenStickersBot) { context, _ in
        guard let context = context as? AccountContext else {
            return
        }
        let link = inApp(for: "@stickers", context: context, openInfo: { peerId, _, _, _ in
            navigateToChat(navigation: context.bindings.rootNavigation(), context: context, chatLocation: .peer(peerId))
        })
        execute(inapp: link)
    }
}

extension StickerMediaContentView: @retroactive BusinessStickerPreviewView {
    public func updateBusinessSticker(file: TelegramMediaFile, size: NSSize, context: any AccountContextProtocol) {
        guard let context = context as? AccountContext else {
            return
        }
        self.update(with: file, size: size, context: context, parent: nil)
    }
}

private final class AppBusinessStickerPicker: BusinessStickerPicker {
    private let stickers: LoomScreenController?

    init(_ context: AccountContext, picked: @escaping (TelegramMediaFile) -> Void) {
        let interactions = EntertainmentInteractions(.stickers, peerId: context.peerId)
        let chat = StickersPanelChat()
        chat.update(interactions: interactions, chatInteraction: ChatInteraction(chatLocation: .peer(context.peerId), context: context))
        self.stickers = StickersPanelController(context, mode: .intro, chat: chat)
        interactions.sendSticker = { [weak self] sticker, _, _, _ in
            picked(sticker)
            self?.stickers?.closePopover()
        }
    }

    func showStickerPicker(for control: Control) {
        guard let stickers else { return }
        showPopover(for: control, with: stickers, edge: .maxY, static: true)
    }
}

private func businessFilterCategory(_ category: BusinessChatCategory) -> ChatListFilterPeerCategories {
    switch category {
    case .existingChats:
        return .existingChats
    case .newChats:
        return .newChats
    case .contacts:
        return .contacts
    case .nonContacts:
        return .nonContacts
    }
}

private func installBusinessAppActions() {
    AppActions.register(.businessMakeStickerPreviewView) { _, frame in
        StickerMediaContentView(frame: frame)
    }
    AppActions.register(.businessMakeStickerPicker) { context, picked in
        AppBusinessStickerPicker(context as! AccountContext, picked: picked)
    }
    AppActions.register(.businessOpenCustomChat) { context, input in
        guard let context = context as? AccountContext else {
            return
        }
        context.bindings.rootNavigation().push(ChatAdditionController(context: context, chatLocation: .peer(context.peerId), mode: input.0, initialAction: input.1))
    }
    AppActions.register(.businessShareLink) { context, link in
        guard let context = context as? AccountContext else {
            return
        }
        if let modal = ShareModalController(ShareLinkObject(context, link: link)) {
            showModal(with: modal, for: context.window)
        }
    }
    AppActions.register(.businessSelectChats) { context, request in
        guard let context = context as? AccountContext else {
            return
        }
        let items = request.categories.map { ShareAdditionItem(peer: TelegramFilterCategory(category: businessFilterCategory($0)), status: "") }
        let additionTopItems = items.isEmpty ? nil : ShareAdditionItems(items: items, topSeparator: request.categoriesTopSeparator, bottomSeparator: request.categoriesBottomSeparator)
        if let modal = ShareModalController(BusinessSelectChatsCallbackObject(context, defaultSelectedIds: request.selected, contacts: request.contacts, additionTopItems: additionTopItems, limit: request.limit, limitReachedText: request.limitReachedText, callback: request.callback, excludePeerIds: request.excludePeerIds)) {
            showModal(with: modal, for: context.window)
        }
    }
}

private func installPaymentsAppActions() {
    AppActions.register(.paymentsFormatPhoneNumber) { context, number in
        guard let context = context as? AccountContext else {
            return number
        }
        return formatPhoneNumber(context: context, number: number)
    }
}

private func installWalletAppActions() {
    AppActions.register(.walletAppPasslock) { _, _ in
        (NSApp.delegate as? AppDelegate)?.passlock ?? .single(false)
    }
    AppActions.register(.walletOpenTonEarnings) { context, _ in
        if let controller = Star_ListScreen(context: context, currency: .ton, source: .account) {
            showModal(with: controller, for: context.window)
        }
    }
    AppActions.register(.walletOpenGiftVariants) { context, input in
        let section: StarGift_Builder_Section
        switch input.1 {
        case "model": section = .models
        case "backdrop": section = .backdrops
        case "symbol": section = .symbols
        default: return
        }
        if let modal = StarGift_ModelBuilderController(context: context, gift: .unique(input.0), giftId: input.0.giftId, defaultMode: section) {
            showModal(with: modal, for: context.window)
        }
    }
}

private func mapPreviewSenderEmojiSelectedItem(_ item: PreviewSenderEmojiSelectedItem) -> EmojiesSectionRowItem.SelectedItem {
    let source: EmojiesSectionRowItem.SelectedItem.Source
    switch item.source {
    case let .builtin(emoji):
        source = .builtin(emoji)
    case let .custom(fileId):
        source = .custom(fileId)
    }
    let type: EmojiesSectionRowItem.SelectedItem.Selection
    switch item.type {
    case .normal:
        type = .normal
    case .transparent:
        type = .transparent
    }
    return EmojiesSectionRowItem.SelectedItem(source: source, type: type)
}

private func installPreviewSenderAppActions() {
    AppActions.register(.previewSenderMakeEmojies) { context, presentation in
        let panel = EmojiesPanel()
        guard let emojis = EmojiesController(context, panel: panel, presentation: presentation) else { return nil }
        return PreviewSenderEmojies(controller: emojis, update: { peerId, sendEmoji, sendAnimatedEmoji, chatInteraction in
            let interactions = EntertainmentInteractions(.emoji, peerId: peerId)
            interactions.sendEmoji = sendEmoji
            interactions.sendAnimatedEmoji = sendAnimatedEmoji
            panel.update(with: interactions, chatInteraction: chatInteraction)
        })
    }
    AppActions.register(.previewSenderShowMessageEffectsWindow) { context, input in
        let window = ReactionsWindowController(context as! AccountContext, peerId: input.0, selectedItems: input.1.map(mapPreviewSenderEmojiSelectedItem), react: input.2, moveTop: true, mode: .messageEffects)
        window.show(input.3)
    }
}

private func installImageCanvasAppActions() {
    AppActions.register(.imageCanvasMakeStickerPicker) { context, _ in
        guard let context = context as? AccountContext else {
            return nil
        }
        return ImageCanvasStickerPickerImpl(context: context)
    }
}

private func installMonetizationAppActions() {
    AppActions.register(.monetizationFormatPhoneNumber) { context, number in
        guard let context = context as? AccountContext else {
            return number
        }
        return formatPhoneNumber(context: context, number: number)
    }
    AppActions.register(.monetizationAdMenuItems) { _, input in
        chatMenuItems(for: input.0, entry: nil, textLayout: nil, chatInteraction: input.1 as! ChatInteraction, fromAdPromo: true)
    }
    AppActions.register(.monetizationMakeAffiliatePeerController) { context, peerId in
        Affiliate_PeerController(context: context, peerId: peerId)
    }
    AppActions.register(.monetizationMinChannelRestrictAdsLevel) { context, _ in
        PremiumConfiguration.with(appConfiguration: context.appConfiguration).minChannelRestrictAdsLevel
    }
    AppActions.register(.monetizationShowAdBoosts) { context, input in
        if let controller = BoostChannelModalController(context: context, peer: input.0, boosts: input.1, myStatus: input.2, infoOnly: true, source: .noAds(input.3)) {
            showModal(with: controller, for: context.window)
        }
    }
}

private func installQrStudioAppActions() {
    AppActions.register(.qrStudioOpenPremium) { context, _ in
        guard let context = context as? AccountContext else {
            return
        }
        prem(with: PremiumBoardingController(context: context, source: .premium_emoji), for: context.window)
    }
    AppActions.register(.qrStudioOpenGiftShop) { context, _ in
        guard let context = context as? AccountContext else {
            return
        }
        if let gifting = GiftingController(context: context, peerId: context.peerId, isBirthday: false) {
            showModal(with: gifting, for: context.window)
        }
    }
    AppActions.register(.qrStudioShareImage) { context, input in
        guard let context = context as? AccountContext, let window = input.2 as? Window else {
            return
        }
        if let modal = ShareModalController(QrStudioShareObject(context, path: input.0, link: input.1)) {
            showModal(with: modal, for: window)
        }
    }
    AppActions.register(.qrStudioMakeEmojiPicker) { context, input in
        guard let context = context as? AccountContext else {
            return nil
        }
        let panel = EmojiesPanel()
        guard let emojis = EmojiesController(context, mode: .emoji, panel: panel, presentation: input.0, glass: true, staticEmojiFilter: input.1) else {
            return nil
        }
        let interactions = EntertainmentInteractions(.emoji, peerId: context.peerId)
        let chatInteraction = ChatInteraction(chatLocation: .peer(context.peerId), context: context)
        panel.update(with: interactions, chatInteraction: chatInteraction)
        interactions.sendEmoji = { emoji, _ in
            input.2(nil, emoji)
        }
        interactions.sendAnimatedEmoji = { sticker, _, _, _, _ in
            input.2(sticker.file._parse(), nil)
        }
        return QrStudioEmojiPicker(controller: emojis, setSelected: { [weak panel] fileIds, unicode in
            let _ = chatInteraction
            let custom = fileIds.sorted(by: { ($0.value, $0.key) < ($1.value, $1.key) }).map { EmojiesSectionRowItem.SelectedItem(source: .custom($0.key), type: .normal, index: $0.value) }
            let builtin = unicode.sorted(by: { ($0.value, $0.key) < ($1.value, $1.key) }).map { EmojiesSectionRowItem.SelectedItem(source: .builtin($0.key), type: .normal, index: $0.value) }
            panel?.setSelectedItems(custom + builtin)
        })
    }
}

private func installPhoneNumberUtilsAppActions() {
    AppActions.register(.phoneNumberCurrentCountriesConfiguration) { context, _ in
        (context as! AccountContext).currentCountriesConfiguration
    }
}

private func installChatExportAppActions() {
    AppActions.register(.chatExportLoadHistoryPage) { context, input in
        guard let context = context as? AccountContext else {
            return .never()
        }
        let location: ChatHistoryLocation = .Navigation(index: input.1, anchorIndex: input.1, count: input.2, side: .lower)
        return chatHistoryViewForLocation(location, context: context, chatLocation: .peer(input.0), fixedCombinedReadStates: nil, tag: nil, orderStatistics: [.combinedLocation], chatLocationContextHolder: input.3, chatLocationInput: input.4)
        |> mapToSignal { update -> Signal<MessageHistoryView, NoError> in
            guard case let .HistoryView(view, _, _, _) = update else {
                return .never()
            }
            if view.isLoading {
                return .never()
            }
            return .single(view)
        }
    }
    sweepExportStaging()
}

private func installLocationAppActions() {
    AppActions.register(.locationConfirmSend) { _, input in
        let interaction = input.0
        let analyticsContext = input.1
        let invoke = input.2
        let accountContext = interaction.locationContext
        let getAnalyticsContext = {
            Analytics.shared.captureContext(engine: accountContext.engine, peerId: interaction.locationPeerId, inherited: analyticsContext)
        }
        let analyticsPresentation = getAnalyticsContext().beginPresentation()
        defer { analyticsPresentation.end() }
        guard let chatInteraction = interaction as? ChatInteraction else {
            invoke()
            return
        }
        let presentation = chatInteraction.presentation
        let context = chatInteraction.context

        let messagesCount = 1

        guard let payStars = presentation.sendPaidMessageStars, let peer = presentation.peer, let starsState = presentation.starsState else {
            invoke()
            return
        }
        let starsPrice = Int(payStars.value * Int64(messagesCount))
        let amount = L.star.listItemCount(starsPrice)

        let buyMore: () -> Void = {
            let presentation = getAnalyticsContext().beginPresentation()
            defer { presentation.end() }
            if let controller = Star_ListScreen(context: context, source: .buy(suffix: nil, amount: Int64(starsPrice)), analyticsContext: getAnalyticsContext()) {
                showModal(with: controller, for: context.window)
            }
        }

        if !presentation.alwaysPaidMessage {
            let messageCountText = L.chat.payStarsConfirmMessages(messagesCount)
            let confirmationPresentation = getAnalyticsContext().beginPresentation()
            verifyAlert(for: context.window, header: L.chat.payStarsConfirmTitle, information: L.chat.payStarsConfirmText(peer.displayTitle, amount, amount, messageCountText), ok: L.chat.payStarsConfirmPay(messagesCount), option: L.chat.payStarsConfirmCheckbox, optionIsSelected: false, successHandler: { result in
                let presentation = getAnalyticsContext().beginPresentation()
                defer { presentation.end() }
                if starsState.balance.value >= starsPrice {
                    chatInteraction.update({ current in
                        return current
                            .withUpdatedAlwaysPaidMessage(result == .thrid)
                    })
                    if result == .thrid {
                        FastSettings.toggleCofirmPaid(peer.id, price: starsPrice)
                    }
                    invoke()
                } else {
                    buyMore()
                }
            }, onDeinit: { confirmationPresentation.end() })
        } else {
            if starsState.balance.value >= starsPrice {
                invoke()
            } else {
                buyMore()
            }
        }
    }
}

private func installStatisticsAppActions() {
    AppActions.register(.statisticsMakeStarMonetizationController) { context, peerId in
        FragmentStarMonetizationController(context: context, peerId: peerId, revenueContext: nil)
    }
    AppActions.register(.statisticsOpenPeerInfo) { context, input in
        guard let context = context as? AccountContext else { return }
        if let analyticsContext = input.1 {
            PeerInfoController.push(navigation: context.bindings.rootNavigation(), context: context, peerId: input.0, analyticsContext: analyticsContext)
        } else {
            PeerInfoController.push(navigation: context.bindings.rootNavigation(), context: context, peerId: input.0)
        }
    }
    AppActions.register(.statisticsOpenMessage) { context, input in
        guard let context = context as? AccountContext else { return }
        confirmLockdownChatNavigation(context: context, peerId: input.0.peerId) {
            let lifetime = input.1.beginPresentation()
            defer { lifetime.end() }
            let controller = ChatAdditionController(context: context, chatLocation: .peer(input.0.peerId), focusTarget: .init(messageId: input.0))
            controller.inheritAnalyticsContext(input.1)
            context.bindings.rootNavigation().push(controller)
        }
    }
    AppActions.register(.statisticsShowStory) { context, input in
        StoryModalController.ShowSingleStory(context: context as! AccountContext, storyId: .init(peerId: input.0, id: input.1), initialId: nil, analyticsContext: input.2)
    }
    AppActions.register(.statisticsShareLink) { context, link in
        if let modal = ShareModalController(ShareLinkObject(context, link: link)) {
            showModal(with: modal, for: context.window)
        }
    }
    AppActions.register(.statisticsOpenGiftSlug) { context, slug in
        execute(inapp: .gift(link: "", slug: slug, context: context as! AccountContext))
    }
    AppActions.register(.peerMediaHasNonEmptyRichText) { _, text in
        !attributedStringForRichText(text, styleStack: InstantPageTextStyleStack()).string.isEmpty
    }
}

private func installCommunityAppActions() {
    AppActions.register(.communitySelectChatToAdd) { context, input in
        guard let context = context as? AccountContext else {
            return .single([])
        }
        return selectModalPeers(window: context.window, context: context, title: input.0, settings: [.groups, .channels], excludePeerIds: input.1, limit: 1, behavior: SelectCommunityChatsBehavior(excludePeerIds: input.1, limit: 1))
    }
    AppActions.register(.communitySelectAdmin) { context, input in
        guard let context = context as? AccountContext else {
            return .single([])
        }
        let behavior = SelectContactsBehavior(settings: [.contacts, .remote, .excludeBots], excludePeerIds: input.1, limit: 1)
        return selectModalPeers(window: context.window, context: context, title: input.0, limit: 1, behavior: behavior)
    }
    AppActions.register(.communityOpenMainApp) { context, peer in
        guard let context = context as? AccountContext else {
            return
        }
        BrowserStateContext.get(context).open(tab: .mainapp(bot: peer, source: .generic))
    }
    AppActions.register(.communityCropImage) { context, input in
        guard let context = context as? AccountContext else {
            return
        }
        loadEditImageModalController(input.0, context: context, settings: .disableSizes(dimensions: .square, circle: true), onResult: { url, _ in
            input.1(url)
        }, onClose: input.2) { cropController in
            guard let cropController else {
                return
            }
            showModal(with: cropController, for: context.window, animationType: .scaleCenter)
        }
    }
}

private func installTranslateAppActions() {
    AppActions.register(.translateShowAboutCocoonModal) { context, analyticsContext in
        showAboutCocoonModal(context: context as! AccountContext, analyticsContext: analyticsContext)
    }
    AppActions.register(.translateShareLink) { context, input in
        if let modal = ShareModalController(ShareLinkObject(context, link: input.0), analyticsContext: input.1) {
            showModal(with: modal, for: context.window)
        }
    }
    AppActions.register(.translateFollowResolvedName) { context, input in
        execute(inapp: .followResolvedName(link: input.0, username: input.1, postId: nil, forceProfile: true, context: context as! AccountContext, action: nil, callback: { _, _, _, _ in }), analyticsContext: input.2)
    }
    AppActions.register(.translateShowStyleEmojiPicker) { context, input in
        let context = context as! AccountContext
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: input.1)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        let panel = EmojiesPanel()
        guard let emojis = EmojiesController(context, mode: .status, panel: panel, ignorePremium: true, glassSurface: true) else { return }
        emojis.analyticsContext = origin
        emojis.analyticsScreen = .appEmojiPicker
        let interactions = EntertainmentInteractions(.emoji, peerId: context.peerId)
        let chatInteraction = ChatInteraction(chatLocation: .peer(context.peerId), context: context)
        chatInteraction.inheritedAnalyticsContext = origin
        panel.update(with: interactions, chatInteraction: chatInteraction)
        interactions.sendAnimatedEmoji = { sticker, _, _, _, _ in
            let current = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: origin)
            let presentation = current.beginPresentation()
            defer { presentation.end() }
            input.2(sticker.file._parse())
            closeAllPopovers(for: context.window)
        }
        showPopover(for: input.0, with: emojis)
    }
}
