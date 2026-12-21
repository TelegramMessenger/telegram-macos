import Foundation
import WidgetSandbox
import AppAnalytics
import Postbox
import SwiftSignalKit
import LoomAppKit
import TelegramCore
import TelegramContext
import TelegramCallsCore
import ChatModeTypes
import ChatHistoryModel
import ThemeSettings
import InstantPageRendering
import InputDataUI
import LoomCore

public extension AnalyticsContext {
    func restricting(messages: [Message]) -> AnalyticsContext {
        messages.reduce(self) { current, message in
            let origin = message.containsSecretMedia ? Analytics.shared.unresolvedContext() : current
            return origin.restricting(peerId: message.id.peerId)
        }
    }

    func withChatPresentation<T>(_ body: () -> T) -> T {
        let presentation = beginPresentation()
        defer { presentation.end() }
        return body()
    }
}

public func withChatPresentation<T>(_ context: any AccountContextProtocol, _ peerId: PeerId, inherited: AnalyticsContext, _ body: (AnalyticsContext) -> T) -> T {
    let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: inherited)
    return origin.withChatPresentation { body(origin) }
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
    case dateAction(title: String, doneTitleKey: String, action: Action)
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
    case setup(isQuiz: Bool?)
    case addOption(messageId: MessageId, existingOptions: [String])
}

public enum ChatGroupCallJoinResult {
    case success(any GroupCallContextProtocol)
    case fail
    case samePeer(any GroupCallContextProtocol)
}

public struct ChatOnchainGiftOfferActions {
    public let originalMessageId: MessageId?

    public init(originalMessageId: MessageId?, accept _: (() -> Void)?, decline _: (() -> Void)?, cancel _: (() -> Void)?) {
        self.originalMessageId = originalMessageId
    }
}

public struct ChatNavigationHooks {
    public var showPremiumGift: (any AccountContextProtocol, PeerId, PeerId, Int32, String?, Bool) -> Void = { _, _, _, _, _, _ in }
    public var showStarsAccount: (any AccountContextProtocol) -> Void = { _ in }
    public var openMarkdownDocument: (any AccountContextProtocol, FileMediaReference) -> Disposable? = { _, _ in nil }
    public var showGiftTransaction: (any AccountContextProtocol, EnginePeer?, StarsContext.State.Transaction, ChatGiftTransactionPurpose, StarGiftReference?) -> Void = { _, _, _, _, _ in }
    public var showCollectibleGift: (any AccountContextProtocol, StarGift.UniqueGift, StarsContext.State.Transaction?, ChatGiftTransactionPurpose?, Bool, (() -> ModalMorphRegion?)?) -> Void = { _, _, _, _, _, _ in }

    public var onchainGiftOfferActions: (any AccountContextProtocol, Message) -> ChatOnchainGiftOfferActions? = { _, _ in nil }
    public var onchainGiftOfferDetails: (StarGiftOnchainOffer, Int32) -> String = { _, _ in "" }

    public var widgetWalletAvailable: (any AccountContextProtocol) -> Bool = { _ in false }
    public var openWidgetWallet: (any AccountContextProtocol, Message, WalletCall, @escaping (Result<WidgetRequestAnswer, WidgetRequestFailure>) -> Void) -> Void = { _, _, _, complete in complete(.failure(.notAllowed)) }
    public var showCalendar: (ChatInteraction, Date, () -> Void, @escaping (Date) -> Void) -> Bool = { _, _, _, _ in false }
    public var showDateSelector: (any AccountContextProtocol, Date?, Int32?, ChatDateSelectorMode, @escaping (Date, Int32?) -> Void, String?, AnalyticsContext) -> Void = { _, _, _, _, _, _, _ in }
    public var pushGroupsInCommon: (any AccountContextProtocol, PeerId, AnalyticsContext) -> Void = { _, _, _ in }
    public func pushGroupsInCommonObserved(_ context: any AccountContextProtocol, _ peerId: PeerId, analyticsContext: AnalyticsContext) {
        withChatPresentation(context, peerId, inherited: analyticsContext) { pushGroupsInCommon(context, peerId, $0) }
    }
    public var pushMessageStats: (any AccountContextProtocol, MessageId, AnalyticsContext) -> Void = { _, _, _ in }
    public func pushMessageStatsObserved(_ context: any AccountContextProtocol, _ message: Message, analyticsContext: AnalyticsContext) {
        withChatPresentation(context, message.id.peerId, inherited: message.containsSecretMedia ? Analytics.shared.unresolvedContext() : analyticsContext) { pushMessageStats(context, message.id, $0) }
    }
    public var chatExportMenuTitle: () -> String = { "" }
    public var showChatExport: (any AccountContextProtocol, Peer) -> Void = { _, _ in }
    public var canExportChat: (Peer, CachedPeerData?) -> Bool = { _, _ in false }
    public var showPaymentsReceipt: (any AccountContextProtocol, MessageId, TelegramMediaInvoice, Window, AnalyticsContext?) -> Void = { _, _, _, _, _ in }

    public func showPaymentsReceiptObserved(_ context: any AccountContextProtocol, _ messageId: MessageId, _ invoice: TelegramMediaInvoice, _ window: Window, analyticsContext: AnalyticsContext) {
        withChatPresentation(context, messageId.peerId, inherited: analyticsContext) { showPaymentsReceipt(context, messageId, invoice, window, $0) }
    }

    public var applyExternalProxy: (ProxyServerSettings, AccountManager<TelegramAccountManagerTypes>) -> Void = { _, _ in }
    public var showWallpaperPreview: (any AccountContextProtocol, Wallpaper, MessageId, @escaping () -> Void, Window) -> Void = { _, _, _, _, _ in }
    public var showChatWallpaperSelector: (any AccountContextProtocol, Wallpaper, Peer, @escaping () -> Void, Window) -> Void = { _, _, _, _, _ in }
    public static func savedTagReaction(_ reaction: MessageReaction.Reaction) -> Value {
        switch reaction {
        case let .builtin(emoji): return .record(["builtin": .string(emoji)])
        case let .custom(id): return .record(["custom": .int(Int(id))])
        case .stars: return .record(["stars": .bool(true)])
        }
    }

    public func showEditTagLabelObserved(_ context: any AccountContextProtocol, _ reaction: MessageReaction.Reaction, _ label: String?, _ window: Window, analyticsContext: AnalyticsContext, entry: AnalyticsEvents.ChatSavedTagEditSelectEntry? = nil) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
        if let entry {
            Analytics.shared.send(AnalyticsEvents.chatSavedTagEditSelect(entry: entry), scope: origin.scope)
        }
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        if let modal = LoomScreens.modal("chat.savedtagname", context: context, state: ["reaction": Self.savedTagReaction(reaction), "label": .string(label ?? "")]) {
            modal.screen.analyticsContext = origin
            modal.analyticsContext = origin
            LoomScreens.present(modal, for: window)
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
        if let modal = LoomScreens.modal("chat.member_tag_info", context: context, state: state) {
            modal.screen.analyticsContext = origin
            modal.analyticsContext = origin
            LoomScreens.present(modal, for: window)
        }
    }

    public var reportSponsoredAd: (any AccountContextProtocol, Data, @escaping () -> Void, Window) -> Void = { _, _, _, _ in }
    public var selectChannelOwner: (any AccountContextProtocol, Peer, String, String) -> Signal<(PeerId, ChannelParticipant?)?, NoError> = { _, _, _, _ in .single(nil) }
    public var selectSpecificPeer: (any AccountContextProtocol, ReplyMarkupButtonRequestPeerType, MessageId, Int32, Int32) -> Void = { _, _, _, _, _ in }
    public var showChatGalleryWithContext: ((any AccountContextProtocol, Message, ChatLoomHistoryModel?, ChatMediaLayoutParameters?, ChatGalleryAppearType, Bool, ChatMode?, ChatLocation?, Atomic<ChatLocationContextHolder?>, CachedPeerData?, AnalyticsContext) -> Void)?
    public var showPhotosGallery: (any AccountContextProtocol, PeerId, AnyHashable, LoomScreenController) -> Void = { _, _, _, _ in }
    public var showInstantViewGallery: (any AccountContextProtocol, [InstantPageMedia], Int, AnyHashable?, Message?, ChatLoomHistoryModel?, ChatMediaLayoutParameters?) -> Void = { _, _, _, _, _, _, _ in }
    public var showGalleryMedia: (any AccountContextProtocol, [Media], Message, Int, AnyHashable?, ChatLoomHistoryModel?, ChatMediaLayoutParameters?) -> Void = { _, _, _, _, _, _, _ in }
    public var roundToStandardQuality: (Int) -> Int = { $0 }
    public var startPhoneCall: (any AccountContextProtocol, PeerId, Bool) -> Disposable = { _, _, _ in EmptyDisposable }
    public var requestConferenceCall: (any AccountContextProtocol, GroupCallInfo, InternalGroupCallReference) -> Signal<ChatGroupCallJoinResult, NoError> = { _, _, _ in .single(.fail) }
    public var showJoinVoiceChatAlert: (any AccountContextProtocol, GroupCallPanelData, Peer, @escaping () -> Void, Window) -> Void = { _, _, _, _, _ in }
    public var selectGroupCallJoiner: (any AccountContextProtocol, PeerId, @escaping (PeerId, Date?, Bool) -> Void) -> Void = { _, _, _ in }
    public var applyGroupCallResult: (any SharedAccountContextProtocol, any GroupCallContextProtocol) -> Void = { _, _ in }
    public var showNewTodo: (ChatInteraction, ChatTodoSource, Window, (() -> ModalMorphRegion?)?) -> Void = { _, _, _, _ in }
    public var showNewPoll: (ChatInteraction, ChatPollSource, Window, (() -> ModalMorphRegion?)?) -> Void = { _, _, _, _ in }
    public var showPollResult: (any AccountContextProtocol, Message, Data?, Window) -> Void = { _, _, _, _ in }
    public var showLocationPicker: (ChatInteraction, Window, (() -> ModalMorphRegion?)?) -> Void = { _, _, _ in }
    public var showLocationSelector: (ChatInteraction, @escaping (TelegramMediaMap) -> Void, Window, AnalyticsContext) -> Void = { _, _, _, _ in }

    public func showLocationSelectorObserved(_ interaction: ChatInteraction, _ select: @escaping (TelegramMediaMap) -> Void, _ window: Window, analyticsContext: AnalyticsContext) {
        let context = interaction.interactionContext
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        let selected: (TelegramMediaMap) -> Void = { map in
            withChatPresentation(context, context.peerId, inherited: origin) { _ in select(map) }
        }
        showLocationSelector(interaction, selected, window, origin)
    }
    public var openPhotoEditor: (any AccountContextProtocol, TelegramMediaImage) -> Void = { _, _ in }
    public var editImage: (any AccountContextProtocol, URL, OpaqueEditedImageData?, AnalyticsContext, @escaping () -> Void, @escaping () -> Void) -> Signal<(URL, OpaqueEditedImageData?), NoError> = { _, _, _, _, _, _ in .never() }

    public func editImageObserved(_ context: any AccountContextProtocol, _ url: URL, _ data: OpaqueEditedImageData?, analyticsContext: AnalyticsContext, cancelled: @escaping () -> Void = {}, dismissed: @escaping () -> Void = {}) -> Signal<(URL, OpaqueEditedImageData?), NoError> {

        let presentation = analyticsContext.beginPresentation()
        defer { presentation.end() }
        let resolved = Atomic(value: false)
        let finish: (Bool) -> Void = { wasCancelled in
            guard !resolved.swap(true) else { return }
            let delivery = analyticsContext.beginPresentation()
            defer { delivery.end() }
            if wasCancelled { cancelled() } else { dismissed() }
        }
        let result = editImage(context, url, data, analyticsContext, { finish(true) }, { finish(false) })
        return analyticsContext.preservingPresentation(result |> map { value in
            _ = resolved.swap(true)
            return value
        } |> afterCompleted {
            finish(false)
        })
    }

    public var setPeerPhoto: (any AccountContextProtocol, PeerId) -> Void = { _, _ in }
    public var openBrowserTab: (any AccountContextProtocol, ChatBrowserTab) -> Void = { _, _ in }
    public var installAttachMenuBot: (any AccountContextProtocol, Peer, AnalyticsContext, @escaping (Bool) -> Void) -> Void = { _, _, _, _ in }
    public var openBrowserTabWithContext: ((any AccountContextProtocol, ChatBrowserTab, AnalyticsContext) -> Void)?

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
            origin.withChatPresentation { completion(value) }
        }
        installAttachMenuBot(context, peer, origin, callback)
    }

    public var openJoinChatBotWebView: (any AccountContextProtocol, PeerId, String?, Int64, PeerId?, AnalyticsContext) -> Void = { _, _, _, _, _, _ in }

    public func openJoinChatBotWebViewObserved(_ context: any AccountContextProtocol, _ botId: PeerId, _ url: String?, _ queryId: Int64, _ joinedPeerId: PeerId?, analyticsContext: AnalyticsContext) {
        let inherited = joinedPeerId == nil ? Analytics.shared.unresolvedContext() : analyticsContext
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: joinedPeerId ?? botId, inherited: inherited).restricting(peerId: botId)
        origin.withChatPresentation { openJoinChatBotWebView(context, botId, url, queryId, joinedPeerId, origin) }
    }

    #if DEBUG
    public var showFirstGramsModal: (any AccountContextProtocol, Window) -> Void = { _, _ in }
    #endif

    public init() {}

    private static var storage = ChatNavigationHooks()
    public static var shared: ChatNavigationHooks {
        return storage
    }
    public static func install(_ hooks: ChatNavigationHooks) {
        storage = hooks
    }
}

public func showDateSelector(context: any AccountContextProtocol, defaultDate: Date? = nil, repeatPeriod: Int32? = nil, mode: ChatDateSelectorMode, analyticsContext: AnalyticsContext? = nil, selectedAt: @escaping (Date, Int32?) -> Void, infoText: String? = nil) {
    let analyticsContext = analyticsContext ?? Analytics.shared.unresolvedContext()
    let construction = analyticsContext.beginPresentation()
    defer { construction.end() }
    let selectorMode: ChatDateSelectorMode
    if case let .dateAction(title, doneTitleKey, action) = mode {
        selectorMode = .dateAction(title: title, doneTitleKey: doneTitleKey, action: .init(string: action.string, callback: {
            analyticsContext.withChatPresentation { action.callback() }
        }))
    } else {
        selectorMode = mode
    }
    ChatNavigationHooks.shared.showDateSelector(context, defaultDate, repeatPeriod, selectorMode, { date, repeatPeriod in
        analyticsContext.withChatPresentation { selectedAt(date, repeatPeriod) }
    }, infoText, analyticsContext)
}
