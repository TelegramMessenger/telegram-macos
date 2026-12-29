import FeatureNavigation
import Foundation
import AppAnalytics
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
    func restricting(messages: [EngineRawMessage]) -> AnalyticsContext {
        messages.reduce(self) { current, message in
            let origin = message.containsSecretMedia ? Analytics.shared.unresolvedContext() : current
            return origin.restricting(peerId: message.id.peerId)
        }
    }

    func withChatPresentation<T>(_ body: () -> T) -> T {
        withPresentation(body)
    }

    func presenting() -> (AnalyticsContext, AnalyticsPresentation) { (self, beginPresentation()) }
}

public func withChatPresentation<T>(_ context: any AccountContextProtocol, _ peerId: EnginePeer.Id, inherited: AnalyticsContext, _ body: (AnalyticsContext) -> T) -> T {
    let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: inherited)
    return origin.withChatPresentation { body(origin) }
}

public extension AccountContextProtocol {
    var entertainmentPanel: (any ChatEntertainmentPanel)? { (bindings.entertainment() as? LoomScreenController)?.host() }

    func beginPresentation(inheriting inherited: AnalyticsContext) -> (AnalyticsContext, AnalyticsPresentation) {
        Analytics.shared.captureContext(engine: engine, peerId: peerId, inherited: inherited).presenting()
    }
}

public enum ChatNavigationHooks {
    public static var widgetWalletAvailable: (any AccountContextProtocol) -> Bool = { _ in false }
    public static func pushGroupsInCommonObserved(_ context: any AccountContextProtocol, _ peerId: EnginePeer.Id, analyticsContext: AnalyticsContext) {
        withChatPresentation(context, peerId, inherited: analyticsContext) {
            LoomScreens.open("profile.groupsincommon", context: context, state: ["peerId": .string(String(peerId.toInt64())), "standalone": true], native: ["analyticsContext": $0], presentation: .push)
        }
    }
    public static func pushMessageStatsObserved(_ context: any AccountContextProtocol, _ message: EngineRawMessage, analyticsContext: AnalyticsContext) {
        withChatPresentation(context, message.id.peerId, inherited: message.containsSecretMedia ? Analytics.shared.unresolvedContext() : analyticsContext) {
            let id = message.id, peerId = id.peerId.toInt64()
            LoomScreens.open("statistics.message", context: context, state: ["peerId": .string(String(peerId)), "postId": .string("message:\(peerId):\(id.namespace):\(id.id)")], native: ["analyticsContext": $0], presentation: .push)
        }
    }
    public static func savedTagReaction(_ reaction: MessageReaction.Reaction) -> Value {
        switch reaction {
        case let .builtin(emoji): return .record(["builtin": .string(emoji)])
        case let .custom(id): return .record(["custom": .int(Int(id))])
        case .stars: return .record(["stars": .bool(true)])
        }
    }

    public static func showEditTagLabelObserved(_ context: any AccountContextProtocol, _ reaction: MessageReaction.Reaction, _ label: String?, analyticsContext: AnalyticsContext, entry: AnalyticsEvents.ChatSavedTagEditSelectEntry? = nil, present: ((LoomScreenModal) -> Void)? = nil) {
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

    public static func showUserTagInfoObserved(_ context: any AccountContextProtocol, _ tag: String, _ authorName: String, _ groupName: String, _ badgeType: AdminBadgeType, analyticsContext: AnalyticsContext) {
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

    public static var reportSponsoredAd: (any AccountContextProtocol, Data, @escaping () -> Void) -> Void = { _, _, _ in }
    public static var openVoiceChat: (any AccountContextProtocol, EnginePeer.Id, CachedChannelData.ActiveCall?, EnginePeer.Id?) -> Void = { _, _, _, _ in }
    public static var startPhoneCall: (any AccountContextProtocol, EnginePeer.Id, Bool) -> Disposable = { _, _, _ in EmptyDisposable }
    public static var requestConferenceCall: (any AccountContextProtocol, GroupCallInfo, InternalGroupCallReference) -> Signal<Void, NoError> = { _, _, _ in .complete() }
    public static var selectGroupCallJoiner: (any AccountContextProtocol, EnginePeer.Id, @escaping (EnginePeer.Id, Date?, Bool) -> Void) -> Void = { _, _, _ in }
    public static var openPhotoEditor: (any AccountContextProtocol, TelegramMediaImage) -> Void = { _, _ in }
    public static var editImage: (any AccountContextProtocol, URL, OpaqueEditedImageData?, AnalyticsContext, @escaping () -> Void, @escaping () -> Void) -> Signal<(URL, OpaqueEditedImageData?), NoError> = { _, _, _, _, _, _ in .never() }

    public static func editImageObserved(_ context: any AccountContextProtocol, _ url: URL, _ data: OpaqueEditedImageData?, analyticsContext: AnalyticsContext, cancelled: @escaping () -> Void = {}, dismissed: @escaping () -> Void = {}) -> Signal<(URL, OpaqueEditedImageData?), NoError> {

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

    public static var setPeerPhoto: (any AccountContextProtocol, EnginePeer.Id) -> Void = { _, _ in }
    public static var openBrowserTab: (any AccountContextProtocol, ChatBrowserTab, AnalyticsContext?) -> Void = { _, _, _ in }

    public static func openBrowserTabObserved(_ context: any AccountContextProtocol, _ tab: ChatBrowserTab, analyticsContext: AnalyticsContext) {
        let presentation = analyticsContext.beginPresentation()
        defer { presentation.end() }
        openBrowserTab(context, tab, analyticsContext)
    }

    public static var openJoinChatBotWebView: (any AccountContextProtocol, EnginePeer.Id, String?, Int64, EnginePeer.Id?, AnalyticsContext) -> Void = { _, _, _, _, _, _ in }

    public static func openJoinChatBotWebViewObserved(_ context: any AccountContextProtocol, _ botId: EnginePeer.Id, _ url: String?, _ queryId: Int64, _ joinedPeerId: EnginePeer.Id?, analyticsContext: AnalyticsContext) {
        let inherited = joinedPeerId == nil ? Analytics.shared.unresolvedContext() : analyticsContext
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: joinedPeerId ?? botId, inherited: inherited).restricting(peerId: botId)
        origin.withChatPresentation { openJoinChatBotWebView(context, botId, url, queryId, joinedPeerId, origin) }
    }
}

public func showDateSelector(context: any AccountContextProtocol, defaultDate: Date? = nil, repeatPeriod: Int32? = nil, mode: DateSelectorRequest, analyticsContext: AnalyticsContext? = nil, selectedAt: @escaping (Date, Int32?) -> Void) {
    let origin = analyticsContext ?? Analytics.shared.unresolvedContext()
    presentDateSelector(context: context, window: context.window, defaultDate: defaultDate, repeatPeriod: repeatPeriod, request: mode, analyticsContext: origin, selectedAt: { date, period in
        origin.withChatPresentation { selectedAt(date, period) }
    })
}
