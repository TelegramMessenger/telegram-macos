import FeatureNavigation
import Foundation
import AppAnalytics
import Postbox
import SwiftSignalKit
import LoomUI; import PlatformServices
import TelegramCore
import TelegramContext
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

public enum ChatBrowserTab {
    case webapp(bot: EnginePeer, peerId: PeerId, buttonText: String, url: String?, payload: String?, threadId: Int64?, replyTo: MessageId?, fromMenu: Bool)
    case simple(bot: EnginePeer, url: String?, buttonText: String, source: RequestSimpleWebViewSource)
    case straight(bot: EnginePeer, peerId: PeerId, title: String, result: RequestWebViewResult)
    case instantView(url: String, webPage: TelegramMediaWebpage, anchor: String?)
    case game(url: String, peerId: PeerId, messageId: MessageId)
}

public struct ChatNavigationHooks {
    public var widgetWalletAvailable: (any AccountContextProtocol) -> Bool = { _ in false }
    public func pushGroupsInCommonObserved(_ context: any AccountContextProtocol, _ peerId: PeerId, analyticsContext: AnalyticsContext) {
        withChatPresentation(context, peerId, inherited: analyticsContext) {
            LoomScreens.open("profile.groupsincommon", context: context, state: ["peerId": .string(String(peerId.toInt64())), "standalone": true], native: ["analyticsContext": $0], presentation: .push)
        }
    }
    public func pushMessageStatsObserved(_ context: any AccountContextProtocol, _ message: Message, analyticsContext: AnalyticsContext) {
        withChatPresentation(context, message.id.peerId, inherited: message.containsSecretMedia ? Analytics.shared.unresolvedContext() : analyticsContext) {
            let id = message.id, peerId = id.peerId.toInt64()
            LoomScreens.open("statistics.message", context: context, state: ["peerId": .string(String(peerId)), "postId": .string("message:\(peerId):\(id.namespace):\(id.id)")], native: ["analyticsContext": $0], presentation: .push)
        }
    }
    public var showChatExport: (any AccountContextProtocol, Peer) -> Void = { _, _ in }
    public var showPaymentsReceipt: (any AccountContextProtocol, MessageId, TelegramMediaInvoice, AnalyticsContext?) -> Void = { _, _, _, _ in }

    public func showPaymentsReceiptObserved(_ context: any AccountContextProtocol, _ messageId: MessageId, _ invoice: TelegramMediaInvoice, analyticsContext: AnalyticsContext) {
        withChatPresentation(context, messageId.peerId, inherited: analyticsContext) { showPaymentsReceipt(context, messageId, invoice, $0) }
    }

    public var applyExternalProxy: (ProxyServerSettings, AccountManager<TelegramAccountManagerTypes>) -> Void = { _, _ in }
    public static func savedTagReaction(_ reaction: MessageReaction.Reaction) -> Value {
        switch reaction {
        case let .builtin(emoji): return .record(["builtin": .string(emoji)])
        case let .custom(id): return .record(["custom": .int(Int(id))])
        case .stars: return .record(["stars": .bool(true)])
        }
    }

    public func showEditTagLabelObserved(_ context: any AccountContextProtocol, _ reaction: MessageReaction.Reaction, _ label: String?, analyticsContext: AnalyticsContext, entry: AnalyticsEvents.ChatSavedTagEditSelectEntry? = nil, present: ((LoomScreenModal) -> Void)? = nil) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
        if let entry {
            Analytics.shared.send(AnalyticsEvents.chatSavedTagEditSelect(entry: entry), scope: origin.scope)
        }
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        if let modal = LoomScreens.modal("chat.savedtagname", context: context, state: ["reaction": Self.savedTagReaction(reaction), "label": .string(label ?? "")]) {
            modal.screen.analyticsContext = origin
            modal.analyticsContext = origin
            if let present { present(modal) } else { LoomScreens.present(modal, for: context.window) }
        }
    }

    public func showUserTagInfoObserved(_ context: any AccountContextProtocol, _ tag: String, _ authorName: String, _ groupName: String, _ badgeType: AdminBadgeType, analyticsContext: AnalyticsContext) {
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
            LoomScreens.present(modal, for: context.window)
        }
    }

    public var reportSponsoredAd: (any AccountContextProtocol, Data, @escaping () -> Void) -> Void = { _, _, _ in }
    public var startPhoneCall: (any AccountContextProtocol, PeerId, Bool) -> Disposable = { _, _, _ in EmptyDisposable }
    public var requestConferenceCall: (any AccountContextProtocol, GroupCallInfo, InternalGroupCallReference) -> Signal<Void, NoError> = { _, _, _ in .complete() }
    public var selectGroupCallJoiner: (any AccountContextProtocol, PeerId, @escaping (PeerId, Date?, Bool) -> Void) -> Void = { _, _, _ in }
    public var showNewTodo: (ChatInteraction, ChatTodoSource, (() -> ModalMorphRegion?)?) -> Void = { _, _, _ in }
    public var showNewPoll: (ChatInteraction, ChatPollSource, (() -> ModalMorphRegion?)?) -> Void = { _, _, _ in }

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
    public var openBrowserTab: (any AccountContextProtocol, ChatBrowserTab, AnalyticsContext?) -> Void = { _, _, _ in }
    public var installAttachMenuBot: (any AccountContextProtocol, Peer, AnalyticsContext, @escaping (Bool) -> Void) -> Void = { _, _, _, _ in }

    public func openBrowserTabObserved(_ context: any AccountContextProtocol, _ tab: ChatBrowserTab, analyticsContext: AnalyticsContext) {
        let presentation = analyticsContext.beginPresentation()
        defer { presentation.end() }
        openBrowserTab(context, tab, analyticsContext)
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

    public init() {}

    private static var storage = ChatNavigationHooks()
    public static var shared: ChatNavigationHooks {
        return storage
    }
    public static func install(_ hooks: ChatNavigationHooks) {
        storage = hooks
    }
}

public func showDateSelector(context: any AccountContextProtocol, defaultDate: Date? = nil, repeatPeriod: Int32? = nil, mode: DateSelectorRequest, analyticsContext: AnalyticsContext? = nil, selectedAt: @escaping (Date, Int32?) -> Void) {
    let origin = analyticsContext ?? Analytics.shared.unresolvedContext()
    AppActions.perform(.featureSelectDate, context, (context.window, defaultDate, repeatPeriod, mode, origin, { date, period in
        origin.withChatPresentation { selectedAt(date, period) }
    }, nil, nil))
}
