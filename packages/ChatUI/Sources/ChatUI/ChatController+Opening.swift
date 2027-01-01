import AppAnalytics
import ChatHistoryModel
import ChatModeTypes
import FeatureNavigation
import HiddenChats
import InputDataUI
import class LoomCore.LoomTypingHold
import LockdownDialogs
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils

extension ChatController {
    static func open(_ chat: ChatOpening, in context: Context) {
        guard !reuse(chat) else { return }
        func show<C: AccountContextProtocol>(_ context: C) { ChatController<C>.navigate(chat, in: context) }
        let owner: any AccountContextProtocol = (AppActions.perform(.featureExternalContext, context, chat.location.peerId) ?? nil) ?? context
        if owner !== context, LoomModals.holds(owner.window) { chat.onBusy?(); return owner.window.makeKeyAndOrderFront(nil) }
        show(owner)
    }

    private static func holdTyping() -> LoomTypingHold {
        LoomTypingHold().end(opened: false)
        return LoomTypingHold()
    }

    static func push(_ chat: ChatOpening, in context: Context, beforePush: (() -> Void)?) {
        guard !reuse(chat) else { return }
        let peerId = chat.location.peerId
        LoomScreenSource.prioritizeOpening("chat.screen", "chat.history.list.drawn", "chat.history.metrics", "chat.history.separator.layout")
        ChatHistoryTrace.mark("Loom chat access")
        confirmLockdownChatNavigation(context: context, peerId: peerId) {
            ChatHistoryTrace.mark("Loom chat allowed")
            beforePush?()
            let presentation = chat.analyticsContext?.beginPresentation()
            defer { presentation?.end() }
            let page = LoomScreens.controller("chat.screen", context: context, state: ["peerId": .int(Int(peerId.toInt64())), "additional": .bool(chat.additional)], native: ["focus": chat.focus as Any, "action": chat.action as Any]) as! LoomScreenController
            if let analyticsContext = chat.analyticsContext { binding(page)?.inheritAnalyticsContext(analyticsContext) }
            binding(page)?.typingHold = holdTyping()
            (chat.navigation ?? context.bindings.rootNavigation()).push(page)
        }
    }

    static func openComments(_ post: EngineMessage.Id, while canPresent: (() -> Bool)?, in context: Context) {
        let page = fetchAndPreloadReplyThreadInfo(context: context, messageId: post, preload: false) |> take(1) |> deliverOnMainQueue
        |> mapToSignal { threadPage($0, origin: post, in: context) |> deliverOnMainQueue }
        _ = withLoomSpinner(page, progress: LoomSpinnerBinding.current, window: context.window).saying(.post, in: context.window, while: canPresent).start(next: { page in
            guard canPresent?() != false else { return }
            binding(page)?.applyHiddenChatsCommentsFloor()
            let navigation = context.bindings.rootNavigation()
            if let canPresent { navigation.push(page, true, while: canPresent) } else { navigation.push(page) }
        })
    }

    static func threadPage(_ thread: ThreadInfo, origin: EngineMessage.Id, focus: ChatFocusTarget? = nil, in context: Context) -> Signal<LoomScreenController, FetchChannelReplyThreadMessageError> {
        let mode: ReplyThreadMode = thread.message.isChannelPost ? .comments(origin: origin) : .replies(origin: origin)
        let page = LoomScreens.controller("chat.screen", context: context, native: ["location": ChatLocation.thread(thread.message), "mode": ChatMode.thread(mode: mode), "focus": focus as Any, "holder": thread.contextHolder as Any]) as! LoomScreenController
        guard focus == nil, thread.message.isChannelPost, !thread.message.isNotAvailable, let opening = binding(page)?.preloadOpeningComments() else { return .single(page) }
        return opening |> map { _ in page } |> castError(FetchChannelReplyThreadMessageError.self)
    }

    private static func reuse(_ chat: ChatOpening) -> Bool {
        switch chat.reuse {
        case let .focus(scroll):
            guard let current = binding(chat.navigation?.controller), current.chatInteraction.peerId == chat.location.peerId else { return false }
            if let focus = chat.focus { current.chatInteraction.focusMessageId(nil, focus, scroll) }
        case .back:
            guard let current = binding(chat.navigation?.stack.first { binding($0) != nil }), current.chatInteraction.peerId == chat.location.peerId else { return false }
            if let analyticsContext = chat.analyticsContext { current.inheritAnalyticsContext(analyticsContext) }
            chat.navigation?.back()
            if let action = chat.action { current.chatInteraction.invokeInitialAction(action: action) }
        case nil:
            return false
        }
        return true
    }

    private static func navigate(_ chat: ChatOpening, in context: Context) {
        let location = chat.location
        let analyticsContext = chat.analyticsContext.map { Analytics.shared.captureContext(engine: context.engine, peerId: location.peerId, inherited: $0) }
        let presentation = analyticsContext?.beginPresentation()
        defer { presentation?.end() }
        let navigation = context.isExternal ? context.bindings.rootNavigation() : chat.navigation
        context.window.makeKeyAndOrderFront(nil)
        let visit = NewsRecommendationVisit(attribution: chat.news.recommendation, translation: chat.news.translation)
        var hold: LoomTypingHold? = holdTyping()
        let read = Atomic(value: false), replaces = binding(navigation?.controller)?.chatLocation != location
        let opening = replaces && chat.mode == .history && location.threadId == nil && chat.focus == nil && chat.action == nil && !HiddenChatsContext.context(for: context.account).current.opensWithoutHistory(location.peerId)
            ? readOpeningHistory(location, .peer(peerId: location.peerId, threadId: nil), mode: .history, read: read, in: context) : nil
        let present = { [weak navigation] (view: EngineRawPeerView) in
            let delivery = analyticsContext?.beginPresentation()
            defer { delivery?.end() }
            guard let navigation, chat.canPresent?() != false else { return chat.cancelled() }
            if visit == nil, let current = binding(navigation.controller), current.newsRecommendationVisit == nil, chat.additional || context.isExternal, current.mode == chat.mode, chat.mode == .history || chat.mode.threadMode != nil,
               current.chatLocation.peerId == location.peerId, current.chatLocation.threadId == location.threadId {
                if let analyticsContext { current.inheritAnalyticsContext(analyticsContext) }
                if let focus = chat.focus { current.chatInteraction.focusMessageId(nil, focus, .CenterEmpty) } else { current.scrollup(force: true) }
                current.chatInteraction.invokeInitialAction(action: chat.action)
                current.endOpening(hold, acts: chat.action != nil)
                return chat.opened(navigation.controller)
            }
            ChatHistoryTrace.mark("Loom chat allowed")
            let page = child(analyticsContext) {
                LoomScreens.controller("chat.screen", context: context, state: ["additional": .bool(chat.additional)], native: ["location": location, "mode": chat.mode, "focus": chat.focus as Any, "action": chat.action as Any, "holder": chat.holder as Any]) as! LoomScreenController
            }
            guard let controller = binding(page) else { return chat.cancelled() }
            if chat.mode == .history, case .peer = location { controller.mutateState { $0.header.peer = view } }
            if controller.canReadOpeningHistory(location), let opening { (controller.openingView, controller.openingRead) = (opening |> deliverOn(controller.queue), read) }
            controller.newsRecommendationVisit = visit
            controller.typingHold = hold ?? holdTyping()
            hold = nil
            if let present = chat.present { present(navigation, page) }
            else { navigation.push(page, chat.animated, style: chat.style, while: chat.canPresent ?? { true }) }
            chat.opened(page)
        }
        LoomScreenSource.prioritizeOpening("chat.screen", "chat.history.list.drawn", "chat.history.metrics", "chat.history.separator.layout")
        ChatHistoryTrace.mark("Loom chat access")
        var peer = context.engine.peers.peerView(id: location.peerId) |> take(1) |> deliverOnMainQueue
        if let analyticsContext { peer = analyticsContext.preservingPresentation(peer) }
        _ = peer.start(next: { view in
            defer { hold?.end(opened: false); hold = nil }
            guard chat.canPresent?() != false, let peer = view.peers[location.peerId] else { return chat.cancelled() }
            if peer.isCommunity {
                guard let page = LoomScreens.controller("chatlist.community", context: context, state: ["communityId": .string(String(peer.id.toInt64()))]) as? LoomScreenHost else { return chat.cancelled() }
                return context.mainNavigation.push(child(analyticsContext) { page }, !chat.instant)
            }
            let open = { present(view) }
            let openIfAllowed = {
                if binding(navigation?.controller)?.chatLocation.peerId == location.peerId { return open() }
                confirmLockdownChat(context: context, peerId: location.peerId, cancelled: chat.cancelled, open: open)
            }
            guard peer.hasSensitiveContent(platform: "ios", contentSettings: context.contentSettings), !context.contentConfig.sensitiveContentEnabled else { return openIfAllowed() }
            let adjustable = context.contentConfig.canAdjustSensitiveContent
            if adjustable, context.appConfiguration.getBoolValue("need_age_video_verification", orElse: false) {
                chat.cancelled()
                guard let modal = LoomScreens.modal("account.verifyage", context: context, state: ["country": .string(context.appConfiguration.getStringValue("verify_age_country", orElse: ""))]) else { return }
                LoomScreens.present(child(analyticsContext) { modal }, for: context.window)
                return
            }
            let consent = analyticsContext?.beginPresentation()
            LoomAppUI.ask(L.chat.sensitiveContentConfirm, title: L.chat.sensitiveContent, ok: L.chat.sensitiveContentConfirmOk, option: adjustable ? L.chat.sensitiveContentConfirmThird : nil, for: context.window) { answer in
                defer { DispatchQueue.main.async { consent?.end() } }
                guard answer.ok else { return chat.cancelled() }
                if answer.checked {
                    _ = context.engine.accountData.updateSensitiveContentEnabled(true).start()
                }
                openIfAllowed()
            }
        })
    }

    private static func child<T: LoomPresentable>(_ analyticsContext: AnalyticsContext?, create: () -> T) -> T {
        let presentation = analyticsContext?.beginPresentation()
        let page = create()
        guard let analyticsContext else { return page }
        if let chat = binding(page as? LoomScreenHost) {
            chat.inheritAnalyticsContext(analyticsContext)
            presentation?.end()
        } else {
            page.adoptAnalyticsPresentation(analyticsContext, presentation: presentation)
        }
        return page
    }
}
