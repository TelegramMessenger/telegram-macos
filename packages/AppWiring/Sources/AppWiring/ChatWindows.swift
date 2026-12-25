import ChatListUI
import EntertainmentUI
import FeatureNavigation
import Foundation
import GroupCallScreenUI
import InputDataUI
import LockdownDialogs
import LoomSignalBridge
import LoomUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils

public extension AccountContextProtocol {
    var isUnavailable: Signal<Bool, NoError> {
        combineLatest(Signal<Bool, NoError>.single(false) |> then(account.loggedOut), engine.accountData.simBindState())
            |> map { loggedOut, state in loggedOut || state?.restricted == true } |> filter { $0 } |> take(1)
    }
}

public final class ChatWindow<Context: AccountContextProtocol> {
    public let context: Context
    public let navigation: LoomNavigationHost
    public let split: LoomSplit
    public let subscriptions = DisposableSet()
    fileprivate weak var sidebarOwner: LoomScreenHost?
    fileprivate lazy var entertainment = makeEntertainment(context)
    private let makeEntertainment: (Context) -> LoomController

    fileprivate init(_ context: Context, page: LoomScreenHost, entertainment: @escaping (Context) -> LoomController) {
        self.context = context
        makeEntertainment = entertainment
        navigation = LoomNavigationHost(LoomScreenHost.self, page, context.window.native())
        navigation.alwaysAnimate = true
        navigation._frameRect = context.window.contentHost?.bounds ?? CGRect(origin: .zero, size: context.window.frame.size)
        split = LoomSplit(frame: navigation._frameRect)
        split.canChangeState = false
    }

    deinit { subscriptions.dispose() }
}

public final class ChatWindows<Shared: SharedAccountContextProtocol, Context: AccountContextCore<Shared> & AccountContextProtocol> {
    private let content: (_ parent: Context, _ size: CGSize, _ minimum: CGSize) -> Context?, show: (ChatWindow<Context>) -> Void, account: (AccountRecordId) -> Context?
    private let peer: (LoomScreenHost) -> PeerId?, entertainment: (Context) -> LoomController, isLocked: () -> Signal<Bool, NoError>
    private struct Key: Hashable {
        let peerId: PeerId, accountId: AccountRecordId
    }

    private var windows: [Key: ChatWindow<Context>] = [:]
    var page: (Context, PeerId) -> LoomScreenController = { LoomScreens.controller("chat.screen", context: $0, state: ["peerId": .int(Int($1.toInt64()))]) as! LoomScreenController }

    public init(open: @escaping (_ parent: Context, _ size: CGSize, _ minimum: CGSize) -> Context?, show: @escaping (ChatWindow<Context>) -> Void, account: @escaping (AccountRecordId) -> Context?,
                peer: @escaping (LoomScreenHost) -> PeerId?, entertainment: @escaping (Context) -> LoomController, isLocked: @escaping () -> Signal<Bool, NoError>) {
        (content, self.show, self.account, self.peer, self.entertainment, self.isLocked) = (open, show, account, peer, entertainment, isLocked)
    }

    public func register() {
        AppActions.register(.chatListOpenPeerInNewWindow) { [weak self] context, peerId in
            confirmLockdownChat(context: context, peerId: peerId) { self?.open(peerId, from: context as! Context) }
        }
        AppActions.register(.featureExternalContext) { [weak self] in self?.context(peerId: $1, accountId: $0.account.id) }
        AppActions.register(.groupCallIsExternalChatOpen) { [weak self] context, _ in self?.isOpen(context) == true }
    }

    public func context(peerId: PeerId, accountId: AccountRecordId) -> Context? { windows[Key(peerId: peerId, accountId: accountId)]?.context }
    public func isOpen(_ context: any AccountContextProtocol) -> Bool { windows.values.contains { $0.context === context } }
    public func enumerate(_ body: (Context) -> Void) { windows.values.forEach { body($0.context) } }
    public func close(peerIds: Set<PeerId>, accountId: AccountRecordId) { peerIds.forEach { close(Key(peerId: $0, accountId: accountId)) } }

    public func open(_ peerId: PeerId, from parent: Context) {
        let key = Key(peerId: peerId, accountId: parent.account.id)
        guard !bringToFront(key) else { return }
        confirmLockdownChatNavigation(context: parent, peerId: peerId) { [weak self] in
            guard let self, !bringToFront(key) else { return }
            make(key, from: parent)
        }
    }

    private func bringToFront(_ key: Key) -> Bool {
        guard let chat = windows[key] else { return false }
        chat.context.window.makeKeyAndOrderFront(nil)
        return true
    }

    private func make(_ key: Key, from parent: Context) {
        guard let context = content(parent, CGSize(width: 500, height: 600), CGSize(width: 400, height: 550)) else { return }
        let window = context.window, page = page(context, key.peerId), chat = ChatWindow(context, page: page, entertainment: entertainment)
        let peers = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.MainPeer(id: key.peerId), TelegramEngine.EngineData.Item.Peer.Peer(id: context.peerId))
        let isSavedMessages = key.peerId == context.peerId
        chat.subscriptions.add(combineLatest(queue: .mainQueue(), peers, isLocked()).start(next: { [weak window] peers, isLocked in
            window?.setTitle(chatWindowTitle(chat: peers.0, account: peers.1, isSavedMessages: isSavedMessages, isLocked: isLocked))
        }))
        bind(chat, key)
        windows[key] = chat
        show(chat)
        chat.split.add(pane: chat.navigation, proportion: LoomSplitProportion(min: chat.split.bounds.width, max: .greatestFiniteMagnitude))
        chat.split.needsLayout = true
        chat.split.layoutSubtreeIfNeeded()
        chat.subscriptions.add(page.ready.get().start(next: { [weak window] _ in window?.makeKeyAndOrderFront(nil) }))
        window.closeInterceptor = { [weak self] in
            self?.close(key)
            return true
        }
        chat.subscriptions.add((context.isUnavailable |> deliverOnMainQueue).start(next: { [weak self] _ in self?.close(key) }))
        let root = parent.bindings.rootNavigation()
        if windows[key] === chat, let top = root.stack.last, peer(top) == key.peerId { root.removeImmediately(top) }
    }

    private func bind(_ chat: ChatWindow<Context>, _ key: Key) {
        let closed = LoomNavigationHost(LoomScreenHost.self, LoomScreenHost(), chat.context.window.native())
        chat.context.bindings = AccountContextBindings(rootNavigation: { [weak navigation = chat.navigation] in navigation ?? closed },
                                                       mainController: { [account] in account(key.accountId)?.bindings.mainController() ?? LoomScreenHost() }, globalSearch: { _, _, _ in },
                                                       entertainment: { [weak chat, weak context = chat.context, entertainment] in
                                                           guard let context else { fatalError("Account context no longer exists") }
                                                           return chat?.entertainment ?? entertainment(context)
                                                       }, switchSplitLayout: { _ in }, needFullsize: {})
    }

    public func setForumSidebar(context: Context, owner: LoomScreenHost, controller: LoomScreenHost?, open: Bool) {
        guard let chat = windows.values.first(where: { $0.context === context }), chat.navigation.controller === owner || chat.sidebarOwner === owner else { return }
        chat.sidebarOwner = controller == nil ? nil : owner
        let selected = chat.navigation.controller === owner && open ? controller : nil
        chat.split.setTrailing(pane: selected, width: selected == nil ? 0 : EntertainmentSidebarPane.paneWidth, minimumLeadingWidth: selected == nil ? 0 : 380, animated: true, overlayWhenNarrow: true, owner: owner)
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

func chatWindowTitle(chat: EnginePeer?, account: EnginePeer?, isSavedMessages: Bool, isLocked: Bool) -> String {
    let title = isLocked ? appName : isSavedMessages ? L.peer.savedMessages : chat?._asPeer().displayTitle ?? appName
    return account.map { title + " @ " + $0._asPeer().compactDisplayTitle } ?? title
}
