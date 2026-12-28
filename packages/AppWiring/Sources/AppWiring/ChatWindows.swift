import ChatHistoryModel
import ChatListUI
import ChatModeTypes
import ChatUI
import EntertainmentUI
import FeatureNavigation
import Foundation
import GroupCallScreenUI
import HiddenChats
import InputDataUI
import LockdownDialogs
import LoomUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils

public extension AccountContextProtocol {
    var isUnavailable: Signal<Bool, NoError> {
        let id = account.id, isOpen = sharedContext.activeAccounts |> map { _, accounts, _ in accounts.contains { $0.0 == id } }
        return combineLatest(isOpen, engine.accountData.simBindState())
            |> map { isOpen, state in !isOpen || state?.restricted == true } |> filter { $0 } |> take(1)
    }
}

public final class ChatWindow<Context: AppAccountContext>: WindowPanes {
    public let context: Context
    public let navigation: LoomNavigationHost
    public let split: LoomSplit
    public let subscriptions = DisposableSet()
    fileprivate weak var sidebarOwner: LoomScreenHost?
    fileprivate lazy var entertainment = EntertainmentPanel.screen(context: context)

    fileprivate init(_ context: Context, page: LoomScreenHost) {
        self.context = context
        navigation = LoomNavigationHost(LoomScreenHost.self, page, context.window.native())
        navigation.alwaysAnimate = true
        navigation._frameRect = context.window.contentHost?.bounds ?? CGRect(origin: .zero, size: context.window.frame.size)
        split = LoomSplit(frame: navigation._frameRect)
        split.canChangeState = false
    }

    deinit { subscriptions.dispose() }

    public var offersEmoji: Bool { false }
    public var showsEmoji: Bool { false }
    public func focusEmoji(_: Bool, animated _: Bool) {}

    public func setTopics(owner: LoomScreenHost, page: LoomScreenHost?, open: Bool) {
        guard navigation.controller === owner || sidebarOwner === owner else { return }
        sidebarOwner = page == nil ? nil : owner
        let selected = navigation.controller === owner && open ? page : nil
        split.setTrailing(pane: selected, width: selected == nil ? 0 : EntertainmentSidebarPane.paneWidth, minimumLeadingWidth: selected == nil ? 0 : 380, animated: true, overlayWhenNarrow: true, owner: owner)
    }
}

public final class ChatWindows<Shared: AppShared & SharedAccountContextProtocol, Context: AppContext<Shared> & AppAccountContext> {
    private let content: (_ parent: Context, _ size: CGSize, _ minimum: CGSize) -> Context?, show: (ChatWindow<Context>) -> Void, account: (AccountRecordId) -> Context?
    private struct Key: Hashable { let peerId: PeerId, accountId: AccountRecordId }

    private var windows: [Key: ChatWindow<Context>] = [:]
    var page: (Context, PeerId) -> LoomScreenController = { LoomScreens.controller("chat.screen", context: $0, state: ["peerId": .int(Int($1.toInt64()))]) as! LoomScreenController }

    public init(open: @escaping (_ parent: Context, _ size: CGSize, _ minimum: CGSize) -> Context?, show: @escaping (ChatWindow<Context>) -> Void, account: @escaping (AccountRecordId) -> Context?) {
        (content, self.show, self.account) = (open, show, account)
    }

    public func register() {
        AppActions.register(.chatListOpenPeerInNewWindow) { [weak self] context, peerId in
            confirmLockdownChat(context: context, peerId: peerId) { self?.open(peerId, from: context as! Context) }
        }
        AppActions.register(.featureExternalContext) { [weak self] in self?.context(peerId: $1, accountId: $0.account.id) }
        AppActions.register(.groupCallIsExternalChatOpen) { [weak self] context, _ in self?.isOpen(context) == true }
    }

    public var contexts: [Context] { windows.values.map(\.context) }
    public func context(peerId: PeerId, accountId: AccountRecordId) -> Context? { windows[Key(peerId: peerId, accountId: accountId)]?.context }
    public func isOpen(_ context: any AccountContextProtocol) -> Bool { windows.values.contains { $0.context === context } }
    public func close(peerIds: Set<PeerId>, accountId: AccountRecordId) {
        for (key, chat) in windows where key.accountId == accountId {
            if peerIds.contains(key.peerId) {
                close(key)
            } else if chat.navigation.controller !== chat.navigation.empty {
                LoomPopovers.closeAll(in: chat.context.window)
                LoomModals.closeAll(in: chat.context.window)
                chat.navigation.gotoEmpty(false)
            }
        }
    }

    public func open(_ peerId: PeerId, from parent: Context) {
        let key = Key(peerId: peerId, accountId: parent.account.id)
        guard !bringToFront(key) else { return }
        confirmLockdownChatNavigation(context: parent, peerId: peerId) { [weak self] in
            if let self, !bringToFront(key) { make(key, from: parent) }
        }
    }

    private func bringToFront(_ key: Key) -> Bool {
        guard let chat = windows[key] else { return false }
        chat.context.window.makeKeyAndOrderFront(nil)
        if let shown = chat.navigation.stack.compactMap(ChatController<Context>.binding).last, shown.chatLocation.peerId != key.peerId, !LoomModals.controllers(in: chat.context.window).contains(where: { $0.modal?.isClosing == false }) { chat.context.openChat(.peer(key.peerId)) }
        return true
    }

    private func make(_ key: Key, from parent: Context) {
        guard let context = content(parent, CGSize(width: 500, height: 600), CGSize(width: 400, height: 550)) else { return }
        let window = context.window, page = page(context, key.peerId), chat = ChatWindow(context, page: page)
        let shown = context.globalPeerHandler.get() |> map { $0?.peerId ?? key.peerId } |> distinctUntilChanged |> mapToSignal { [engine = context.engine, own = context.peerId] id in
            engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.MainPeer(id: id), TelegramEngine.EngineData.Item.Peer.Peer(id: own)) |> map { ($0.0, $0.1, id == own) }
        }
        let hidden = HiddenChatsContext.context(for: context.account).visibility
        chat.subscriptions.add(combineLatest(queue: .mainQueue(), shown, context.sharedContext.isPasscodeLocked, hidden).start(next: { [weak window] shown, isLocked, hidden in
            window?.setTitle(chatWindowTitle(chat: shown.0, account: shown.1, isSavedMessages: shown.2, isLocked: isLocked || shown.0.map { hidden.conceals($0.id) } == true))
        }))
        bind(chat, key)
        windows[key] = chat
        show(chat)
        chat.split.add(pane: chat.navigation, proportion: LoomSplitProportion(min: chat.split.bounds.width, max: .greatestFiniteMagnitude))
        chat.split.needsLayout = true
        chat.split.layoutSubtreeIfNeeded()
        chat.subscriptions.add(page.ready.get().start(next: { [weak window] _ in window?.makeKeyAndOrderFront(nil) }))
        window.closeInterceptor = { [weak self] in
            guard let chat = self?.windows[key], !chat.context.sharedContext.lockState.isLocked else { self?.close(key); return true }
            let boxes = LoomModals.controllers(in: chat.context.window)
            if let top = boxes.last, let draft = boxes.first(where: { ($0 as? LoomScreenModal)?.screen.meta["holdsInput"]?.isTruthy == true }) {
                top.close()
                if top !== draft || top.modal?.isClosing == false { return true }
            }
            chat.navigation.replacing(under: boxes) { self?.close(key) }
            return true
        }
        window.set(shortcut: "global_search", with: chat.navigation) { event in
            guard let main = AppLinks.shared.current?.window, main.perform(shortcut: "global_search", event: event) == .invoked else { return .rejected }
            main.deminiaturize(nil)
            return .invoked
        }
        chat.subscriptions.add((context.isUnavailable |> deliverOnMainQueue).start(next: { [weak self] _ in self?.close(key) }))
        let removals = PendingChatRemovals.get(context), leave = { [weak self, weak chat] (removed: Set<PeerId>, isFinal: Bool) in
            guard let chat, removed.contains(chat.navigation.stack.compactMap(ChatController<Context>.binding).last?.chatLocation.peerId ?? key.peerId),
                  isFinal || !LoomModals.controllers(in: chat.context.window).contains(where: { $0.holdsInput }) else { return }
            if (chat.navigation.controller as? LoomScreenController)?.asksBeforeLeaving(isReplaced: false, then: { self?.close(key) }) != true { self?.close(key) }
        }
        chat.subscriptions.add((removals.hiddenPeerIds |> deliverOnMainQueue).start(next: { leave($0, false) }))
        chat.subscriptions.add((removals.committed.signal() |> deliverOnMainQueue).start(next: { leave([$0], true) }))
        let root = parent.bindings.rootNavigation()
        if windows[key] === chat, let top = root.stack.last, ChatController<Context>.binding(top)?.chatLocation.peerId == key.peerId { root.removeImmediately(top) }
    }

    private func bind(_ chat: ChatWindow<Context>, _ key: Key) {
        let pendingSearch = MetaDisposable()
        chat.subscriptions.add(pendingSearch)
        let inMainWindow = { [weak chat, account] (action: @escaping (any AppAccountContext) -> KeyHandlerResult) -> KeyHandlerResult in
            guard let chat, !chat.context.sharedContext.lockState.isLocked else { return .rejected }
            func open(_ main: any AppAccountContext) -> KeyHandlerResult {
                guard !main.sharedContext.lockState.isLocked else { return .rejected }
                Platform.current.application.activate(ignoringOtherApps: true)
                main.window.makeKeyAndOrderFront(nil)
                return action(main)
            }
            pendingSearch.set(nil)
            if let main = account(key.accountId) { return open(main) }
            let shared = chat.context.sharedContext
            pendingSearch.set((shared.mainWindowOpened.signal() |> filter { $0.account.id == key.accountId } |> take(1)).start(next: { _ = open($0) }))
            shared.switchToAccount(id: key.accountId, action: nil)
            return .invoked
        }
        chat.context.window.set(shortcut: "quick_search", with: chat.navigation) { [weak chat] event in
            guard let chat, !LoomModals.has(in: chat.context.window) else { return .rejected }
            return inMainWindow { $0.window.perform(shortcut: "quick_search", event: event) }
        }
        chat.context.bindings = AccountContextBindings(rootNavigation: { [weak navigation = chat.navigation] in navigation ?? LoomNavigationHost(LoomScreenHost(), nil) },
                                                       mainController: { [account] in account(key.accountId)?.bindings.mainController() ?? LoomScreenHost() },
                                                       globalSearch: { query, peer, cached in
                                                           _ = inMainWindow {
                                                               $0.bindings.globalSearch(query, peer, cached)
                                                               return .invoked
                                                           }
                                                       },
                                                       entertainment: { [weak chat, weak context = chat.context] in
                                                           guard let context else { fatalError("Account context no longer exists") }
                                                           return chat?.entertainment ?? EntertainmentPanel.screen(context: context, size: .zero)
                                                       }, switchSplitLayout: { _ in }, needFullsize: {})
        chat.context.bindings.panes = chat
    }

    private func close(_ key: Key) {
        guard let chat = windows.removeValue(forKey: key) else { return }
        chat.subscriptions.dispose()
        let window = chat.context.window
        window.closeInterceptor = nil
        window.removeAllHandlers(for: chat.navigation)
        window.orderOut(nil)
        chat.split.view.removeFromSuperview()
    }
}

public func mainWindowTitle(_ context: any AppAccountContext) -> Signal<String, NoError> {
    let shared = context.sharedContext, engine = context.engine
    let chat = context.globalPeerHandler.get() |> map { $0?.peerId } |> distinctUntilChanged |> mapToSignal { id in
        id.map { engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.MainPeer(id: $0)) } ?? .single(nil)
    }
    let account = combineLatest(engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: context.peerId)), shared.activeAccounts) |> map { $1.accounts.count > 1 ? $0 : nil }
    let hidden = HiddenChatsContext.context(for: context.account).visibility
    return combineLatest(queue: .mainQueue(), chat, account, shared.isPasscodeLocked, hidden) |> map { [own = context.peerId] chat, account, isLocked, hidden in
        guard let chat, !isLocked, !hidden.conceals(chat.id) else { return appName }
        return chatWindowTitle(chat: chat, account: account, isSavedMessages: chat.id == own, isLocked: false)
    } |> distinctUntilChanged
}

private extension HiddenChatsVisibility {
    func conceals(_ id: PeerId) -> Bool { isPrivate || hiddenPeerIds.contains(id) }
}

func chatWindowTitle(chat: EnginePeer?, account: EnginePeer?, isSavedMessages: Bool, isLocked: Bool) -> String {
    let title = isLocked ? appName : isSavedMessages ? L.peer.savedMessages : chat?._asPeer().displayTitle ?? appName
    return account.map { title + " @ " + $0._asPeer().compactDisplayTitle } ?? title
}
