import InAppSettings
import FeatureNavigation
import ChatCore
import AppAnalytics
import LockdownDialogs
import FoundationUtils
import TelegramCore
import SwiftSignalKit
import TelegramContext
import LoomCore
import LoomUI
import InputDataUI

final class ChatInputNewsChannelActions {
    var news = LoomRecord()
    private var mode: LoomRecord {
        guard case let .record(mode)? = news["mode"] else { return [:] }
        return mode
    }

    struct ActionContext {
        let context: any AccountContextProtocol
        let data: ChatState.NewsChannelData
        let analyticsContext: AnalyticsContext
        let isCurrent: () -> Bool
    }

    private(set) var data: ChatState.NewsChannelData?
    private(set) weak var chatInteraction: ChatInteraction?
    private(set) var isAddingToNews = false, joining = false
    private var waitingForNews = false
    private(set) var menuPending = false {
        didSet { if menuPending != oldValue { onChange?() } }
    }
    private(set) var isArchived: Bool = false
    private var generation: UInt64 = 0
    private let newsDisposable = MetaDisposable(), groupDisposable = MetaDisposable()
    private let actionDisposable = MetaDisposable(), menuActionDisposable = MetaDisposable()
    var onChange: (() -> Void)?

    private var requests: [MetaDisposable] { [menuActionDisposable, newsDisposable, actionDisposable, groupDisposable] }
    deinit { requests.forEach { $0.dispose() } }

    func bind(data: ChatState.NewsChannelData, chatInteraction: ChatInteraction) {
        let changed = self.chatInteraction !== chatInteraction || self.data?.peerId != data.peerId
        if changed {
            generation &+= 1
            menuPending = false
            requests.forEach { $0.set(nil) }
            news = [:]
            isAddingToNews = false
            joining = false
            waitingForNews = false
            isArchived = false
        }
        self.data = data
        self.chatInteraction = chatInteraction
        if data.isInNews || data.isMember { isAddingToNews = false }
        if data.isMember { joining = false }
        if changed {
            let generation = self.generation
            groupDisposable.set((chatInteraction.context.engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.ChatListGroup(id: data.peerId)) |> deliverOnMainQueue).start(next: { [weak self] group in
                let archived = group == .archive
                guard let self, self.generation == generation, self.isArchived != archived else { return }
                self.isArchived = archived
                self.onChange?()
            }))
        }
    }

    private func capture() -> ActionContext? {
        guard let data, let chatInteraction else { return nil }
        let generation = self.generation, location = chatInteraction.chatLocation
        let analyticsContext = chatInteraction.captureAnalyticsContext(sourcePeerId: data.peerId)
        return ActionContext(context: chatInteraction.context, data: data, analyticsContext: analyticsContext, isCurrent: { [weak self, weak chatInteraction] in
            guard let self, let chatInteraction else { return false }
            return self.generation == generation && self.chatInteraction === chatInteraction && self.data?.peerId == data.peerId && chatInteraction.chatLocation == location
        })
    }

    var menuState: Value {
        guard !joining, !menuPending, mode["kind"] == "news" || mode["kind"] == "chats" else { return .null }
        var menu = mode
        menu["archived"] = .bool(isArchived)
        return .record(menu)
    }

    func showMenu(_ screen: ChatInputPartScreen) {
        guard case let .record(data) = menuState, let origin = capture(), let view = screen.menuView,
              let event = screen.pressEvent(rect: screen.partRegion?.rect ?? view.bounds) else { return }
        let selected = menuState
        let archived = isArchived
        var consumed = false
        var presentation: AnalyticsPresentation?
        var options = LoomMenuHost.Options(betterInside: true)
        options.onShow = { presentation = origin.analyticsContext.beginPresentation() }
        options.onClose = { presentation?.end(); presentation = nil }
        LoomMenuHost.show("chat.input.news.menu", bundle: ChatInputPanelBundle.bundle, data: data.dictionary, event: event, for: view, account: origin.context, options: options) {
            [weak self, weak context = origin.context, isCurrent = origin.isCurrent, analytics = origin.analyticsContext, news = origin.data] id in
            guard !consumed, let self, let context, isCurrent(), self.menuState == selected else { return }
            let origin = ActionContext(context: context, data: news, analyticsContext: analytics, isCurrent: isCurrent)
            consumed = true
            let delayClose = Signal<Void, NoError>.single(()) |> delay(0.2, queue: Queue.mainQueue())
            self.menuActionDisposable.set(origin.analyticsContext.preservingPresentation(delayClose).start(next: { [weak self] in
                guard let self, origin.isCurrent(), self.menuState == selected else { return }
                let presentation = origin.analyticsContext.beginPresentation()
                defer { presentation.end() }
                switch (self.mode["kind"]?.asString, id) {
                case ("news", "join"): self.join(origin, forNews: false)
                case ("news", "remove"): self.removeFromNews(origin)
                case ("chats", "mute"):
                    self.actionDisposable.set(origin.analyticsContext.preservingPresentation(origin.context.engine.peers.togglePeerMuted(peerId: origin.data.peerId, threadId: nil)).start())
                case ("chats", "archive"):
                    self.actionDisposable.set(origin.analyticsContext.preservingPresentation(origin.context.engine.peers.updatePeersGroupIdInteractively(peerIds: [origin.data.peerId], groupId: archived ? .root : .archive)).start())
                case ("chats", "leave"): self.removeFromChats(origin)
                default: break
                }
            }))
        }
    }

    private func presentJoinError(_ error: JoinChannelError, origin: ActionContext) {
        guard origin.isCurrent() else { return }
        let context = origin.context
        switch error {
        case .tooMuchJoined:
            FeatureNavigationAppActions.showInactiveChannelsObserved(context, .join, analyticsContext: origin.analyticsContext)
        case .inviteRequestSent: LoomAppUI.toast(L.chat.sendJoinRequestInfo, title: L.chat.sendJoinRequestTitle, for: context.window)
        default: LoomAppUI.toast(L.unscoped.unknownError, for: context.window)
        }
    }

    func addToNews() {
        guard !joining, !menuPending, let origin = capture() else { return }
        let presentation = origin.analyticsContext.beginPresentation()
        defer { presentation.end() }
        if mode["kind"] == "offer" { join(origin, forNews: false) }
        else if mode["kind"] == "add", !isAddingToNews { join(origin, forNews: true) }
    }

    private func join(_ origin: ActionContext, forNews: Bool) {
        if let chatInteraction, chatInteraction.hiddenChatsFloor != nil { return chatInteraction.joinChannel() }
        if !forNews, waitingForNews { joining = true; onChange?(); return }
        let context = origin.context, peerId = origin.data.peerId
        let request = MetaDisposable()
        (forNews ? newsDisposable : actionDisposable).set(request)
        func pending(_ actions: ChatInputNewsChannelActions, _ value: Bool) {
            if !value || !forNews { actions.joining = value }
            if forNews {
                actions.isAddingToNews = value
                actions.waitingForNews = value
                actions.onChange?()
            } else { actions.menuPending = value }
        }
        pending(self, true)
        guard origin.isCurrent() else { request.dispose(); return }
        var received = false
        let signal = context.engine.peers.joinChannel(peerId: peerId, hash: nil, forNews: forNews) |> take(1) |> deliverOnMainQueue
        request.set(origin.analyticsContext.preservingPresentation(signal).start(next: { [weak self] result in
            guard let self, origin.isCurrent() else { return }
            received = true
            switch result {
            case .joined:
                if forNews {
                    self.waitingForNews = false
                    if self.joining { self.join(origin, forNews: false); return }
                } else {
                    _ = origin.analyticsContext.preservingPresentation(context.engine.peers.updatePeerMuteSetting(peerId: peerId, threadId: nil, muteInterval: PeerMuteRules.Change.forever.muteInterval)).start()
                }
                let title = origin.data.title
                LoomAppUI.toast(forNews ? L.chat.inputStateContainersAddedToNewsConfirmation(title) : L.chat.inputStateContainersAddedToChatsConfirmation(title), for: context.window)
            case let .webView(webView):
                if forNews { pending(self, false) }
                guard origin.isCurrent() else { return }
                ChatNavigationHooks.shared.openJoinChatBotWebViewObserved(context, webView.botPeer.id, webView.url, webView.queryId, peerId, analyticsContext: origin.analyticsContext)
            }
        }, error: { [weak self] error in
            guard let self, origin.isCurrent() else { return }
            pending(self, false)
            self.presentJoinError(error, origin: origin)
        }, completed: { [weak self] in
            guard let self, origin.isCurrent(), !forNews || !received else { return }
            pending(self, false)
        }))
    }

    private func removeFromNews(_ origin: ActionContext) {
        guard !origin.data.isMember else { return }
        let context = origin.context
        confirmLockdownDestructiveAction(for: context.window, scope: .extended, title: L.confirm.delete, information: origin.data.title, action: L.confirm.delete) { [weak self] confirmed in
            guard confirmed, origin.isCurrent() else { return }
            self?.actionDisposable.set(origin.analyticsContext.preservingPresentation(context.engine.peers.removePeerChat(peerId: origin.data.peerId, reportChatSpam: false)).start())
            LoomAppUI.toast(L.chat.inputStateContainersRemovedFromNewsConfirmation(origin.data.title), for: context.window)
        }
    }

    private func removeFromChats(_ origin: ActionContext) {
        let context = origin.context
        let title = origin.data.title
        let request = MetaDisposable()
        actionDisposable.set(request)
        let signal = confirmLockdownDestructiveActionSignal(for: context.window, scope: .extended, title: L.confirm.delete, information: title, action: L.confirm.delete)
            |> deliverOnMainQueue
            |> mapToSignal { [weak self] confirmed -> Signal<Bool, NoError> in
                guard confirmed, origin.isCurrent() else { return .single(false) }
                self?.menuPending = true
                return context.engine.peers.removePeerChat(peerId: origin.data.peerId, reportChatSpam: false) |> deliverOnMainQueue
                    |> map { _ in true }
            }
        guard origin.isCurrent() else { request.dispose(); return }
        request.set(origin.analyticsContext.preservingPresentation(signal).start(next: { removed in
            guard removed, origin.isCurrent() else { return }
            LoomAppUI.toast(L.chat.inputStateContainersRemovedFromChatsConfirmation(title), for: context.window)
        }, completed: { [weak self] in
            if origin.isCurrent() { self?.menuPending = false }
        }))
    }
}
