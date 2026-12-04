import WidgetSandbox
import AppAnalytics
import AlertsUI
import Cocoa
import ColorPalette
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramCore
import TelegramContext
import TelegramCallsCore
import ChatModeTypes
import ChatHistoryModel
import ThemeSettings
import InstantPageUI
import HiddenChats
import InputDataUI
import LoomCore

public protocol ChatMediaEditControl: NSView {
}

public enum ChatDateSelectorMode {
    public struct Action {
        public var string: String
        public var callback: () -> Void
        public init(string: String, callback: @escaping () -> Void) {
            self.string = string
            self.callback = callback
        }
    }
    case schedule(PeerId)
    case date(title: String, doneTitle: String)
    case dateAction(title: String, done: (Date) -> String, action: Action)
}

public enum ChatGalleryAppearType: Equatable {
    case alone
    case history
    case profile(PeerId)
    case secret
    case recentDownloaded
    case messages([Message])
}

public enum ChatBrowserTab {
    case webapp(bot: EnginePeer, peerId: PeerId, buttonText: String, url: String?, payload: String?, threadId: Int64?, replyTo: MessageId?, fromMenu: Bool)
    case simple(bot: EnginePeer, url: String?, buttonText: String, source: RequestSimpleWebViewSource)
    case straight(bot: EnginePeer, peerId: PeerId, title: String, result: RequestWebViewResult)
    case instantView(url: String, webPage: TelegramMediaWebpage, anchor: String?)
    case game(url: String, peerId: PeerId, messageId: MessageId)
}

public enum ChatTodoSource {
    case create
    case edit(Message, taskId: Int32?)
    case addOption(Message)
}

public enum ChatPollSource {
    case new
    case addOption(messageId: MessageId, existingOptions: [String])
}

public enum ChatGroupCallJoinResult {
    case success(any GroupCallContextProtocol)
    case fail
    case samePeer(any GroupCallContextProtocol)
}

public struct ChatOnchainGiftOfferActions {
    public let originalMessageId: MessageId?
    public let accept: (() -> Void)?
    public let decline: (() -> Void)?
    public let cancel: (() -> Void)?

    public init(originalMessageId: MessageId?, accept: (() -> Void)?, decline: (() -> Void)?, cancel: (() -> Void)?) {
        self.originalMessageId = originalMessageId
        self.accept = accept
        self.decline = decline
        self.cancel = cancel
    }
}

public struct ChatNavigationHooks {
    public var showBusinessIntroPremium: (any AccountContextProtocol) -> Void = { _ in }
    public var showPremiumGift: (any AccountContextProtocol, PeerId, PeerId, Int32, String?, Bool, (() -> NSView?)?) -> Void = { _, _, _, _, _, _, _ in }
    public var showStarsAccount: (any AccountContextProtocol) -> Void = { _ in }
    public var openMarkdownDocument: (any AccountContextProtocol, FileMediaReference) -> Disposable? = { _, _ in nil }
    public var showGiftTransaction: (any AccountContextProtocol, EnginePeer?, StarsContext.State.Transaction, ChatGiftTransactionPurpose, StarGiftReference?, (() -> NSView?)?) -> Void = { _, _, _, _, _, _ in }
    public var showCollectibleGift: (any AccountContextProtocol, StarGift.UniqueGift, StarsContext.State.Transaction?, ChatGiftTransactionPurpose?, Bool, (() -> NSView?)?) -> Void = { _, _, _, _, _, _ in }

    public var giftPurchaseOfferConfirmationDetails: (any AccountContextProtocol, StarGift.UniqueGift, EnginePeer) -> (header: ModalAlertData.Header, footer: ModalAlertData.Footer)? = { _, _, _ in nil }
    public var allowsGiftOfferCurrency: (CurrencyAmount.Currency) -> Bool = { _ in true }
    public var onchainGiftOfferActions: (any AccountContextProtocol, Message) -> ChatOnchainGiftOfferActions? = { _, _ in nil }
    public var onchainGiftOfferDetails: (StarGiftOnchainOffer, Int32) -> String = { _, _ in "" }
    public var onchainGiftOfferFiatEstimate: (Int64, any AccountContextProtocol) -> String? = { _, _ in nil }

    public var widgetWalletAvailable: (any AccountContextProtocol) -> Bool = { _ in false }
    public var openWidgetWallet: (any AccountContextProtocol, Message, WalletCall, @escaping (Result<WidgetRequestAnswer, WidgetRequestFailure>) -> Void) -> Void = { _, _, _, complete in complete(.failure(.notAllowed)) }
    public var openProfileWidgetWallet: (any AccountContextProtocol, TelegramUser, WalletCall, @escaping (Result<WidgetRequestAnswer, WidgetRequestFailure>) -> Void) -> Void = { _, _, _, complete in complete(.failure(.notAllowed)) }
    public var makeCalendarModal: (any AccountContextProtocol, PeerId, Int64?, Date, @escaping (Date) -> Void) -> ModalViewController? = { _, _, _, _, _ in nil }
    public var makeDateSelector: (any AccountContextProtocol, Date?, Int32?, ChatDateSelectorMode, @escaping (Date, Int32?) -> Void, String?) -> ModalViewController? = { _, _, _, _, _, _ in nil }
    public var pushGroupsInCommon: (any AccountContextProtocol, PeerId) -> Void = { _, _ in }
    public var pushGroupsInCommonWithContext: ((any AccountContextProtocol, PeerId, AnalyticsContext) -> Void)?
    public func pushGroupsInCommonObserved(_ context: any AccountContextProtocol, _ peerId: PeerId, analyticsContext: AnalyticsContext) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        if let pushGroupsInCommonWithContext {
            pushGroupsInCommonWithContext(context, peerId, origin)
        } else {
            pushGroupsInCommon(context, peerId)
        }
    }
    public var showInactiveChannelsOnJoin: (any AccountContextProtocol) -> Void = { _ in }
    public var showInactiveChannelsOnJoinWithContext: ((any AccountContextProtocol, AnalyticsContext) -> Void)?

    public func showInactiveChannelsOnJoinObserved(_ context: any AccountContextProtocol, analyticsContext: AnalyticsContext) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        if let showInactiveChannelsOnJoinWithContext {
            showInactiveChannelsOnJoinWithContext(context, origin)
        } else {
            showInactiveChannelsOnJoin(context)
        }
    }

    public var pushMessageStats: (any AccountContextProtocol, MessageId) -> Void = { _, _ in }
    public var pushMessageStatsWithContext: ((any AccountContextProtocol, MessageId, AnalyticsContext) -> Void)?
    public func pushMessageStatsObserved(_ context: any AccountContextProtocol, _ message: Message, analyticsContext: AnalyticsContext) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: message.id.peerId, inherited: message.containsSecretMedia ? Analytics.shared.unresolvedContext() : analyticsContext)
        let lifetime = origin.beginPresentation()
        defer { lifetime.end() }
        if let pushMessageStatsWithContext {
            pushMessageStatsWithContext(context, message.id, origin)
        } else {
            pushMessageStats(context, message.id)
        }
    }
    public var chatExportMenuTitle: () -> String = { "" }
    public var showChatExport: (any AccountContextProtocol, Peer) -> Void = { _, _ in }
    public var canExportChat: (Peer, CachedPeerData?) -> Bool = { _, _ in false }
    public var showPaymentsReceipt: (any AccountContextProtocol, MessageId, TelegramMediaInvoice, Window) -> Void = { _, _, _, _ in }
    public var showPaymentsCheckout: (any AccountContextProtocol, MessageId, TelegramMediaInvoice, Window) -> Void = { _, _, _, _ in }
    public var showPaymentsReceiptWithContext: ((any AccountContextProtocol, MessageId, TelegramMediaInvoice, Window, AnalyticsContext) -> Void)?
    public var showPaymentsCheckoutWithContext: ((any AccountContextProtocol, MessageId, TelegramMediaInvoice, Window, AnalyticsContext) -> Void)?

    public func showPaymentsReceiptObserved(_ context: any AccountContextProtocol, _ messageId: MessageId, _ invoice: TelegramMediaInvoice, _ window: Window, analyticsContext: AnalyticsContext) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: messageId.peerId, inherited: analyticsContext)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        if let showPaymentsReceiptWithContext {
            showPaymentsReceiptWithContext(context, messageId, invoice, window, origin)
        } else {
            showPaymentsReceipt(context, messageId, invoice, window)
        }
    }

    public func showPaymentsCheckoutObserved(_ context: any AccountContextProtocol, _ messageId: MessageId, _ invoice: TelegramMediaInvoice, _ window: Window, analyticsContext: AnalyticsContext) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: messageId.peerId, inherited: analyticsContext)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        if let showPaymentsCheckoutWithContext {
            showPaymentsCheckoutWithContext(context, messageId, invoice, window, origin)
        } else {
            showPaymentsCheckout(context, messageId, invoice, window)
        }
    }

    public var applyExternalProxy: (ProxyServerSettings, AccountManager<TelegramAccountManagerTypes>) -> Void = { _, _ in }
    public var showWallpaperPreview: (any AccountContextProtocol, Wallpaper, MessageId, @escaping () -> Void, Window) -> Void = { _, _, _, _, _ in }
    public var showChatWallpaperSelector: (any AccountContextProtocol, Wallpaper, Peer, @escaping () -> Void, Window) -> Void = { _, _, _, _, _ in }
    public var pushBusinessQuickReplies: (any AccountContextProtocol) -> Void = { _ in }
    public var pushBusinessChatbot: (any AccountContextProtocol) -> Void = { _ in }
    public func showEditTagLabelObserved(_ context: any AccountContextProtocol, _ reaction: MessageReaction.Reaction, _ label: String?, _ window: Window, analyticsContext: AnalyticsContext, entry: AnalyticsEvents.ChatSavedTagEditSelectEntry? = nil) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
        if let entry {
            Analytics.shared.send(AnalyticsEvents.chatSavedTagEditSelect(entry: entry), scope: origin.scope)
        }
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        let reactionValue: Value
        switch reaction {
        case let .builtin(emoji):
            reactionValue = .record(["builtin": .string(emoji)])
        case let .custom(fileId):
            reactionValue = .record(["custom": .int(Int(fileId))])
        case .stars:
            reactionValue = .record(["stars": .bool(true)])
        }
        if let modal = LoomScreens.modal("chat.savedtagname", context: context, state: ["reaction": reactionValue, "label": .string(label ?? "")]) as? LoomModalController {
            modal.screen.analyticsContext = origin
            modal.analyticsContext = origin
            showModal(with: modal, for: window)
        }
    }

    public func showUserTagInfoObserved(_ context: any AccountContextProtocol, _ tag: String, _ authorName: String, _ groupName: String, _ badgeType: AdminBadgeType, _ window: Window, analyticsContext: AnalyticsContext) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        let badge = badgeType == .owner ? "owner" : badgeType == .admin ? "admin" : "member"
        let state: [String: Value] = [
            "tag": .string(tag),
            "authorName": .string(authorName),
            "groupName": .string(groupName),
            "badge": .string(badge),
            "canEditRank": .bool(false),
        ]
        if let modal = LoomScreens.modal("chat.member_tag_info", context: context, state: state) as? LoomModalController {
            modal.screen.analyticsContext = origin
            modal.analyticsContext = origin
            showModal(with: modal, for: window)
        }
    }

    public var reportSponsoredAd: (any AccountContextProtocol, Data, @escaping () -> Void, Window) -> Void = { _, _, _, _ in }
    public var reportMessages: (any AccountContextProtocol, [MessageId], String) -> Void = { _, _, _ in }
    public var selectChannelOwner: (any AccountContextProtocol, Peer, String, String) -> Signal<(PeerId, ChannelParticipant?)?, NoError> = { _, _, _, _ in .single(nil) }
    public var selectRichTextButtonUser: (any AccountContextProtocol, String) -> Signal<Peer?, NoError> = { _, _ in .single(nil) }
    public var selectSpecificPeer: (any AccountContextProtocol, ReplyMarkupButtonRequestPeerType, MessageId, Int32, Int32) -> Void = { _, _, _, _, _ in }
    public var makeSelectColorController: (any AccountContextProtocol, Peer) -> ViewController? = { _, _ in nil }
    public var generateChatThemeThumb: (ColorPalette, Bool, TableBackgroundMode) -> Signal<CGImage, NoError> = { _, _, _ in .complete() }
    public var showChatGallery: (any AccountContextProtocol, Message, InteractionContentViewProtocol?, ChatMediaLayoutParameters?, ChatGalleryAppearType, Bool, ChatMode?, ChatLocation?, Atomic<ChatLocationContextHolder?>, CachedPeerData?) -> Void = { _, _, _, _, _, _, _, _, _, _ in }
    public var showChatGalleryWithContext: ((any AccountContextProtocol, Message, InteractionContentViewProtocol?, ChatMediaLayoutParameters?, ChatGalleryAppearType, Bool, ChatMode?, ChatLocation?, Atomic<ChatLocationContextHolder?>, CachedPeerData?, AnalyticsContext) -> Void)?
    public var showPhotosGallery: (any AccountContextProtocol, PeerId, AnyHashable, InteractionContentViewProtocol?, ChatMediaLayoutParameters?) -> Void = { _, _, _, _, _ in }
    public var showInstantViewGallery: (any AccountContextProtocol, [InstantPageMedia], Int, AnyHashable?, Message?, InteractionContentViewProtocol?, ChatMediaLayoutParameters?) -> Void = { _, _, _, _, _, _, _ in }
    public var showGalleryMedia: (any AccountContextProtocol, [Media], Message, Int, AnyHashable?, InteractionContentViewProtocol?, ChatMediaLayoutParameters?) -> Void = { _, _, _, _, _, _, _ in }
    public var roundToStandardQuality: (Int) -> Int = { $0 }
    public var startPhoneCall: (any AccountContextProtocol, PeerId, Bool) -> Disposable = { _, _, _ in EmptyDisposable }
    public var requestConferenceCall: (any AccountContextProtocol, GroupCallInfo, InternalGroupCallReference) -> Signal<ChatGroupCallJoinResult, NoError> = { _, _, _ in .single(.fail) }
    public var showJoinVoiceChatAlert: (any AccountContextProtocol, GroupCallPanelData, Peer, @escaping () -> Void, Window) -> Void = { _, _, _, _, _ in }
    public var selectGroupCallJoiner: (any AccountContextProtocol, PeerId, @escaping (PeerId, Date?, Bool) -> Void) -> Void = { _, _, _ in }
    public var applyGroupCallResult: (any SharedAccountContextProtocol, any GroupCallContextProtocol) -> Void = { _, _ in }
    public var showNewTodo: (ChatInteraction, ChatTodoSource, Window, (() -> NSView?)?) -> Void = { _, _, _, _ in }
    public var showNewPoll: (ChatInteraction, ChatPollSource, Window, (() -> NSView?)?) -> Void = { _, _, _, _ in }
    public var showPollResult: (any AccountContextProtocol, Message, Data?, Window) -> Void = { _, _, _, _ in }
    public var showLocationPicker: (ChatInteraction, Window, (() -> NSView?)?) -> Void = { _, _, _ in }
    public var showLocationSelector: (ChatInteraction, @escaping (TelegramMediaMap) -> Void, Window) -> Void = { _, _, _ in }
    public var showLocationSelectorWithContext: ((ChatInteraction, @escaping (TelegramMediaMap) -> Void, Window, AnalyticsContext) -> Void)?

    public func showLocationSelectorObserved(_ interaction: ChatInteraction, _ select: @escaping (TelegramMediaMap) -> Void, _ window: Window, analyticsContext: AnalyticsContext) {
        let context = interaction.interactionContext
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        let selected: (TelegramMediaMap) -> Void = { map in
            let current = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: origin)
            let presentation = current.beginPresentation()
            defer { presentation.end() }
            select(map)
        }
        if let showLocationSelectorWithContext {
            showLocationSelectorWithContext(interaction, selected, window, origin)
        } else {
            origin.scope?.exclude()
            let presentation = Analytics.shared.unresolvedContext().beginPresentation()
            defer { presentation.end() }
            showLocationSelector(interaction, selected, window)
        }
    }
    public var openPhotoEditor: (any AccountContextProtocol, TelegramMediaImage) -> Void = { _, _ in }
    public var editImage: (any AccountContextProtocol, URL, OpaqueEditedImageData?) -> Signal<(URL, OpaqueEditedImageData?), NoError> = { _, _, _ in .never() }
    public var editImageWithContext: ((any AccountContextProtocol, URL, OpaqueEditedImageData?, AnalyticsContext) -> Signal<(URL, OpaqueEditedImageData?), NoError>)?
    public var editImageWithEvents: ((any AccountContextProtocol, URL, OpaqueEditedImageData?, AnalyticsContext, @escaping () -> Void, @escaping () -> Void) -> Signal<(URL, OpaqueEditedImageData?), NoError>)?

    public func editImageObserved(_ context: any AccountContextProtocol, _ url: URL, _ data: OpaqueEditedImageData?, analyticsContext: AnalyticsContext) -> Signal<(URL, OpaqueEditedImageData?), NoError> {
        return editImageObserved(context, url, data, analyticsContext: analyticsContext, cancelled: {}, dismissed: {})
    }

    public func editImageObserved(_ context: any AccountContextProtocol, _ url: URL, _ data: OpaqueEditedImageData?, analyticsContext: AnalyticsContext, cancelled: @escaping () -> Void, dismissed: @escaping () -> Void) -> Signal<(URL, OpaqueEditedImageData?), NoError> {
        let presentation = analyticsContext.beginPresentation()
        defer { presentation.end() }
        let resolved = Atomic(value: false)
        let finish: (Bool) -> Void = { wasCancelled in
            guard !resolved.swap(true) else { return }
            let delivery = analyticsContext.beginPresentation()
            defer { delivery.end() }
            if wasCancelled { cancelled() } else { dismissed() }
        }
        let result = editImageWithEvents?(context, url, data, analyticsContext, { finish(true) }, { finish(false) }) ?? editImageWithContext?(context, url, data, analyticsContext) ?? editImage(context, url, data)
        return analyticsContext.preservingPresentation(result |> map { value in
            _ = resolved.swap(true)
            return value
        } |> afterCompleted {
            finish(false)
        })
    }

    public var setPeerPhoto: (any AccountContextProtocol, PeerId) -> Void = { _, _ in }
    public var openBrowserTab: (any AccountContextProtocol, ChatBrowserTab) -> Void = { _, _ in }
    public var installAttachMenuBot: (any AccountContextProtocol, Peer, @escaping (Bool) -> Void) -> Void = { _, _, _ in }
    public var openBrowserTabWithContext: ((any AccountContextProtocol, ChatBrowserTab, AnalyticsContext) -> Void)?
    public var installAttachMenuBotWithContext: ((any AccountContextProtocol, Peer, AnalyticsContext, @escaping (Bool) -> Void) -> Void)?

    public func openBrowserTabObserved(_ context: any AccountContextProtocol, _ tab: ChatBrowserTab, analyticsContext: AnalyticsContext) {
        let presentation = analyticsContext.beginPresentation()
        defer { presentation.end() }
        if let openBrowserTabWithContext {
            openBrowserTabWithContext(context, tab, analyticsContext)
        } else {
            openBrowserTab(context, tab)
        }
    }

    public func installAttachMenuBotObserved(_ context: any AccountContextProtocol, _ peer: Peer, analyticsContext: AnalyticsContext, completion: @escaping (Bool) -> Void) {
        let origin = analyticsContext.restricting(peerId: peer.id)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        let resolved = Atomic(value: false)
        let callback: (Bool) -> Void = { value in
            guard !resolved.swap(true) else { return }
            let delivery = origin.beginPresentation()
            defer { delivery.end() }
            completion(value)
        }
        if let installAttachMenuBotWithContext {
            installAttachMenuBotWithContext(context, peer, origin, callback)
        } else {
            installAttachMenuBot(context, peer, callback)
        }
    }

    public var openJoinChatBotWebView: (any AccountContextProtocol, PeerId, String?, Int64, PeerId?) -> Void = { _, _, _, _, _ in }
    public var openJoinChatBotWebViewWithContext: ((any AccountContextProtocol, PeerId, String?, Int64, PeerId?, AnalyticsContext) -> Void)?

    public func openJoinChatBotWebViewObserved(_ context: any AccountContextProtocol, _ botId: PeerId, _ url: String?, _ queryId: Int64, _ joinedPeerId: PeerId?, analyticsContext: AnalyticsContext) {
        let inherited = joinedPeerId == nil ? Analytics.shared.unresolvedContext() : analyticsContext
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: joinedPeerId ?? botId, inherited: inherited).restricting(peerId: botId)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        if let openJoinChatBotWebViewWithContext {
            openJoinChatBotWebViewWithContext(context, botId, url, queryId, joinedPeerId, origin)
        } else {
            openJoinChatBotWebView(context, botId, url, queryId, joinedPeerId)
        }
    }

    #if DEBUG
    public var showFirstGramsModal: (any AccountContextProtocol, Window) -> Void = { _, _ in }
    #endif

    public init() {}

    private static var storage = ChatNavigationHooks()
    public private(set) static var isInstalled = false
    public static var shared: ChatNavigationHooks {
        return storage
    }
    public static func install(_ hooks: ChatNavigationHooks) {
        storage = hooks
        isInstalled = true
    }
}

func showChatGallery(context: any AccountContextProtocol, message: Message, _ delegate: InteractionContentViewProtocol? = nil, _ contentInteractions: ChatMediaLayoutParameters? = nil, type: ChatGalleryAppearType = .history, reversed: Bool = false, chatMode: ChatMode?, chatLocation: ChatLocation?, contextHolder: Atomic<ChatLocationContextHolder?> = Atomic(value: nil), cachedPeerData: CachedPeerData? = nil, analyticsContext: AnalyticsContext? = nil) {
    var type = type
    if case .history = type, HiddenChatsContext.context(for: context.account).current.opensWithoutHistory(message.id.peerId) {
        type = .alone
    }
    var origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext()).restricting(peerId: message.id.peerId)
    if let peerId = chatLocation?.peerId { origin = origin.restricting(peerId: peerId) }
    var messages = [message]
    switch type {
    case let .messages(group): messages += group
    case let .profile(peerId): origin = origin.restricting(peerId: peerId)
    case .secret: origin = Analytics.shared.unresolvedContext()
    default: break
    }
    for message in messages {
        if message.containsSecretMedia { origin = Analytics.shared.unresolvedContext() }
        origin = origin.restricting(peerId: message.id.peerId)
    }
    let presentation = origin.beginPresentation()
    defer { presentation.end() }
    if let show = ChatNavigationHooks.shared.showChatGalleryWithContext {
        show(context, message, delegate, contentInteractions, type, reversed, chatMode, chatLocation, contextHolder, cachedPeerData, origin)
    } else {
        ChatNavigationHooks.shared.showChatGallery(context, message, delegate, contentInteractions, type, reversed, chatMode, chatLocation, contextHolder, cachedPeerData)
    }
}

func showPhotosGallery(context: any AccountContextProtocol, peerId: PeerId, firstStableId: AnyHashable, _ delegate: InteractionContentViewProtocol? = nil, _ contentInteractions: ChatMediaLayoutParameters? = nil) {
    ChatNavigationHooks.shared.showPhotosGallery(context, peerId, firstStableId, delegate, contentInteractions)
}

func showInstantViewGallery(context: any AccountContextProtocol, medias: [InstantPageMedia], firstIndex: Int, firstStableId: AnyHashable? = nil, parent: Message? = nil, _ delegate: InteractionContentViewProtocol? = nil, _ contentInteractions: ChatMediaLayoutParameters? = nil) {
    ChatNavigationHooks.shared.showInstantViewGallery(context, medias, firstIndex, firstStableId, parent, delegate, contentInteractions)
}

func showGalleryMedia(context: any AccountContextProtocol, medias: [Media], parent: Message, firstIndex: Int, firstStableId: AnyHashable? = nil, _ delegate: InteractionContentViewProtocol? = nil, _ contentInteractions: ChatMediaLayoutParameters? = nil) {
    ChatNavigationHooks.shared.showGalleryMedia(context, medias, parent, firstIndex, firstStableId, delegate, contentInteractions)
}

func chatDateSelector(context: any AccountContextProtocol, defaultDate: Date? = nil, repeatPeriod: Int32? = nil, mode: ChatDateSelectorMode, analyticsContext: AnalyticsContext? = nil, selectedAt: @escaping (Date, Int32?) -> Void, infoText: String? = nil) -> ModalViewController? {
    let analyticsContext = analyticsContext ?? Analytics.shared.unresolvedContext()
    let construction = analyticsContext.beginPresentation()
    defer { construction.end() }
    let selectorMode: ChatDateSelectorMode
    if case let .dateAction(title, done, action) = mode {
        selectorMode = .dateAction(title: title, done: done, action: .init(string: action.string, callback: {
            let presentation = analyticsContext.beginPresentation()
            defer { presentation.end() }
            action.callback()
        }))
    } else {
        selectorMode = mode
    }
    let controller = ChatNavigationHooks.shared.makeDateSelector(context, defaultDate, repeatPeriod, selectorMode, { date, repeatPeriod in
        let presentation = analyticsContext.beginPresentation()
        defer { presentation.end() }
        selectedAt(date, repeatPeriod)
    }, infoText)
    controller?.analyticsContext = analyticsContext
    return controller
}

func showDateSelector(_ controller: ModalViewController?, for window: Window) {
    guard let controller else { return }
    showModal(with: controller, for: window)
}

func generateChatThemeThumb(palette: ColorPalette, bubbled: Bool, backgroundMode: TableBackgroundMode) -> Signal<CGImage, NoError> {
    return ChatNavigationHooks.shared.generateChatThemeThumb(palette, bubbled, backgroundMode)
}
