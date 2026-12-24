import TelegramCore; import ChatCore; import InputDataUI
import Postbox
import SwiftSignalKit
import LoomAppKit; import FoundationUtils
import LoomUI
import AppKit
import FeatureScreensUI
import LockdownDialogs
import TelegramMedia
import EntertainmentUI
import TelegramContext
import TelegramTheme
import TelegramUtils

extension AccountContext { var window: Window { hostWindow as! Window } }

private func installAccountWindowContent(on window: Window) {
    guard let nativeContent = window.contentView else { return }
    let content = FlippableView(frame: nativeContent.frame)
    content.flip = false
    content.wantsLayer = nativeContent.wantsLayer
    content.autoresizingMask = nativeContent.autoresizingMask
    content.autoresizesSubviews = nativeContent.autoresizesSubviews
    window.contentView = content
}

private func accountWindowUnavailable(_ context: AccountContext) -> Signal<Bool, NoError> {
    combineLatest(Signal<Bool, NoError>.single(false) |> then(context.account.loggedOut), context.engine.accountData.simBindState())
    |> map { loggedOut, state in loggedOut || state?.restricted == true } |> filter { $0 } |> take(1)
}

final class SupportAccountContext {
    
    private final class ExternalChat {
        
        struct Key: Hashable {
            let peerId: PeerId
            let accountId: AccountRecordId
        }
        
        let context: AccountContext
        let navigation: LoomNavigationHost
        let splitView: LoomSplit
        weak var forumSidebarOwner: LoomScreenHost?
        let subscriptions = DisposableSet()
        lazy var entertainment = EntertainmentPanel.screen(context: context)

        init(context: AccountContext, navigation: LoomNavigationHost, splitView: LoomSplit) {
            self.context = context
            self.navigation = navigation
            self.splitView = splitView
        }

        deinit { subscriptions.dispose() }
    }

    private let didUpdate: () -> Void
    
    private let applicationContext: SharedApplicationContext
    
    var accountIds: [AccountRecordId] { contexts.map { $0.context.account.id } }
    
    private final class AccountWindow {
        let application: AuthorizedApplicationContext
        private weak var owner: SupportAccountContext?
        private let subscriptions = DisposableSet()
        private(set) var closed = false

        var context: AccountContext { application.context }

        init(application: AuthorizedApplicationContext, owner: SupportAccountContext) {
            self.application = application
            self.owner = owner
            subscriptions.add(accountWindowUnavailable(context).start(next: { [weak self] _ in
                Queue.mainQueue().async { [weak self] in self?.close() }
            }))
        }

        func close() {
            guard !closed else { return }
            closed = true
            owner?.close(account: context.account)
        }

        func presentWhenReady() {
            subscriptions.add((application.ready |> deliverOnMainQueue).start(next: { [weak self] _ in
                guard let self, !self.closed else { return }
                self.context.window.makeKeyAndOrderFront(self.owner)
            }))
        }

        func dispose() {
            closed = true
            subscriptions.dispose()
        }
    }

    private var contexts: [AccountWindow] = [] { didSet { didUpdate() } }
    private var windows: [Window] = []
    init(applicationContext: SharedApplicationContext, didUpdate: @escaping () -> Void) {
        self.didUpdate = didUpdate
        self.applicationContext = applicationContext
    }
    
    func find(_ id: AccountRecordId) -> AccountContext? {
        contexts.first { $0.context.account.id == id }?.context
    }

    private var externalChats: [ExternalChat.Key : ExternalChat] = [:]
    
    func getExternalContext(peerId: PeerId, accountId: AccountRecordId) -> AccountContext? {
        return self.externalChats[.init(peerId: peerId, accountId: accountId)]?.context
    }
    
    func openChat(peerId: PeerId, parent: AccountContext) {
        let key = ExternalChat.Key(peerId: peerId, accountId: parent.account.id)
        if let external = externalChats[key] {
            external.navigation.window?.makeKeyAndOrderFront(nil)
            return
        }
        confirmLockdownChatNavigation(context: parent, peerId: peerId) { [weak self] in
            self?.openAuthorizedChat(key, parent: parent)
        }
    }

    private func openAuthorizedChat(_ key: ExternalChat.Key, parent: AccountContext) {
        if let external = externalChats[key] {
            external.navigation.window?.makeKeyAndOrderFront(nil)
            return
        }
        let peerId = key.peerId
        let frame = Platform.current.screens.main?.frame ?? NSMakeRect(0, 0, 1920, 1080)
        
        let window = Window(contentRect: NSMakeSize(500, 600).centered(in: frame), styleMask: [.closable, .miniaturizable, .resizable, .titled], backing: .buffered, defer: true)
        window.minSize = NSMakeSize(400, 550)
        window.isReleasedWhenClosed = false
        installAccountWindowContent(on: window)

        let context = AccountContext(sharedContext: parent.sharedContext, window: window, account: parent.account, isSupport: false, isExternal: true, initialData: AccountContextInitialData(isPremium: parent.isPremium, appConfiguration: .init(value: parent.appConfiguration)))
        let chatController = LoomScreens.controller("chat.screen", context: context, state: ["peerId": .int(Int(peerId.toInt64()))]) as! LoomScreenController
        let navigation = LoomNavigationHost(LoomScreenHost.self, chatController, window)
        navigation.alwaysAnimate = true
        navigation._frameRect = window.contentView?.bounds ?? window.bounds
        let splitView = LoomSplit(frame: navigation._frameRect)
        splitView.canChangeState = false
        let external = ExternalChat(context: context, navigation: navigation, splitView: splitView)

        let titlePeers = context.engine.data.subscribe(
            TelegramEngine.EngineData.Item.Peer.MainPeer(id: peerId),
            TelegramEngine.EngineData.Item.Peer.Peer(id: context.peerId)
        )
        let passcodeLocked: Signal<Bool, NoError> = appDelegate?.isPasscodeLocked ?? .single(false)
        let isSavedMessages = peerId == context.peerId
        external.subscriptions.add(combineLatest(queue: .mainQueue(), titlePeers, passcodeLocked).start(next: { [weak window] peers, locked in
            window?.title = externalChatWindowTitle(chat: peers.0, account: peers.1, isSavedMessages: isSavedMessages, passcodeLocked: locked)
        }))

        let closedChatNavigation = LoomNavigationHost(LoomScreenHost.self, LoomScreenHost(), window)
        context.bindings = AccountContextBindings(rootNavigation: { [weak navigation] in
            navigation ?? closedChatNavigation
        }, mainController: {
            appDelegate?.accountContext(for: key.accountId)?.bindings.mainController() ?? LoomScreenHost()
        }, globalSearch: { _, _, _ in }, entertainment: { [weak external, weak context] in
            guard let context else { fatalError("Account context no longer exists") }
            return external?.entertainment ?? EntertainmentPanel.screen(context: context, size: .zero)
        }, switchSplitLayout: { _ in }, needFullsize: {})

        telegramUpdateTheme(theme, window: window, animated: false)
        ChatComponentsHooks.detachedWindowReservedWidth = DetachedWindowControls.reservedWidth(in:)
        let windowControls = DetachedWindowControls.install(on: window, palette: theme.colors)
        let navigationBarEdgeInset: CGFloat = 12
        windowControls.reservedWidthChanged = { [weak navigation] width in
            navigation?.navigationBarLeftPosition = max(0, width - navigationBarEdgeInset)
        }

        externalChats[key] = external
        window.contentView?.addSubview(splitView.view)
        splitView.add(pane: navigation, proportion: LoomSplitProportion(min: splitView.bounds.width, max: .greatestFiniteMagnitude))
        splitView.needsLayout = true
        windowControls.bringToFront()
        splitView.layoutSubtreeIfNeeded()
        external.subscriptions.add((themeSignal |> deliverOnMainQueue).start(next: { [weak windowControls] theme in
            windowControls?.apply(theme.colors)
        }))
        external.subscriptions.add(chatController.ready.get().start(next: { [weak self, weak window] _ in
            window?.makeKeyAndOrderFront(self)
        }))
        
        window.closeInterceptor = { [weak self] in
            self?.close(key)
            return true
        }
        
        let out = accountWindowUnavailable(context) |> deliverOnMainQueue
        external.subscriptions.add(out.start(next: { [weak self] _ in self?.close(key) }))
        guard externalChats[key] === external else { return }
        window.set(shortcut: "lock_passcode", with: navigation, priority: .supreme) { _ -> KeyHandlerResult in
            appDelegate?.sharedApplicationContextValue?.notificationManager.updatePasslock()
            return .invoked
        }

        let root = parent.bindings.rootNavigation()
        if let top = root.stack.last, ChatController.binding(top)?.chatLocation.peerId == peerId {
            root.removeImmediately(top)
        }
    }

    func setForumSidebar(context: AccountContext, owner: LoomScreenHost, controller: LoomScreenHost?, open: Bool) {
        guard let external = externalChats.values.first(where: { $0.context === context }),
              external.navigation.controller === owner || external.forumSidebarOwner === owner else { return }
        external.forumSidebarOwner = controller == nil ? nil : owner
        let selected = external.navigation.controller === owner && open ? controller : nil
        external.splitView.setTrailing(pane: selected, width: selected == nil ? 0 : EntertainmentSidebarPane.paneWidth, minimumLeadingWidth: selected == nil ? 0 : 380, animated: true, overlayWhenNarrow: true, owner: owner)
    }

    func open(account: Account) {
        let folders = chatListFilterPreferences(engine: TelegramEngine(account: account))
        let initialData = account.postbox.transaction { AccountContextInitialData.read($0, peerId: account.peerId) }
        let data = combineLatest(folders, initialData, TelegramEngine(account: account).accountData.simBindState()) |> deliverOnMainQueue |> take(1)
        _ = data.start(next: { [self] folders, initialData, state in
            if state?.restricted == true {
                self.applicationContext.sharedContext.switchToAccount(id: account.id, action: nil)
                return
            }
            if let window = self.find(account.id)?.window {
                window.makeKeyAndOrderFront(nil)
                window.deminiaturize(nil)
                return
            }
            
            let sharedContext = self.applicationContext.sharedContext
            
            let window: Window
            if self.windows.isEmpty {
                window = Window(contentRect: NSMakeRect(0, 0, 400, 400), styleMask: [.closable, .miniaturizable, .resizable, .titled], backing: .buffered, defer: true)
                window.styleMask.insert(.fullSizeContentView)
                if System.liquidGlass, #available(macOS 26, *) {
                    let toolbar = NSToolbar(identifier: "window")
                    toolbar.allowsUserCustomization = false
                    toolbar.allowsDisplayModeCustomization = false
                    window.toolbar = toolbar
                }
                window.toolbar?.showsBaselineSeparator = false
                window.titlebarAppearsTransparent = true
                
                window.titleVisibility = .hidden

                window.isReleasedWhenClosed = false
                installAccountWindowContent(on: window)

                if !System.liquidGlass {
                    window.setTrafficLightsInset(NSPoint(x: 10, y: 6))
                }
            } else {
                window = self.windows.removeFirst()
            }
            
            let context = AccountContext(sharedContext: sharedContext, window: window, account: account, isSupport: true, initialData: initialData)
            let applicationContext = AuthorizedApplicationContext(window: window, context: context, launchSettings: LaunchSettings.defaultSettings, callSession: sharedContext.getCrossAccountCallSession(), groupCallContext: sharedContext.getCrossAccountGroupCall(), inlinePlayerContext: sharedContext.getCrossInlinePlayer(), folders: folders)

            let entry = AccountWindow(application: applicationContext, owner: self)
            if entry.closed {
                entry.dispose()
                self.windows.append(window)
                return
            }

            applicationContext.rootView.frame = window.contentView?.bounds ?? applicationContext.rootView.frame
            window.contentView?.addSubview(applicationContext.rootView, positioned: .below, relativeTo: window.contentView?.subviews.first)
            window.closeInterceptor = { [weak entry] in
                entry?.close()
                return true
            }

            telegramUpdateTheme(theme, window: window, animated: false)
            applicationContext.applyNewTheme()
            self.contexts.append(entry)
            entry.presentWhenReady()
        })
        
    }
    
    func close(peerIds: Set<PeerId>, accountId: AccountRecordId) {
        for peerId in peerIds { close(.init(peerId: peerId, accountId: accountId)) }
    }

    private func close(_ key: ExternalChat.Key) {
        guard let external = externalChats.removeValue(forKey: key) else { return }
        external.subscriptions.dispose()
        guard let window = external.navigation.window else { return }
        window.closeInterceptor = nil
        window.removeAllHandlers(for: external.navigation)
        window.orderOut(nil)
        window.contentView?.subviews = []
    }

    private func close(account: Account) {
        guard let index = contexts.firstIndex(where: { $0.context.account.id == account.id }) else { return }
        self.contexts[index].dispose()
        let value = self.contexts.remove(at: index)
        value.context.window.closeInterceptor = nil
        self.windows.append(value.context.window)
        value.context.window.orderOut(nil)
        value.context.window.contentView?.subviews = []
    }
    
    func enumerateExternalChatContext(_ f:(AccountContext)->Void) {
        externalChats.values.forEach { f($0.context) }
    }
    func enumerateApplicationContext(_ f:(AuthorizedApplicationContext)->Void) {
        contexts.forEach { f($0.application) }
    }
    
    deinit {
        contexts.forEach { $0.dispose() }
    }
}

private func externalChatWindowTitle(chat: EnginePeer?, account: EnginePeer?, isSavedMessages: Bool, passcodeLocked: Bool) -> String {
    let chatTitle: String
    if passcodeLocked {
        chatTitle = appName
    } else if isSavedMessages {
        chatTitle = L.peer.savedMessages
    } else if let chat {
        chatTitle = chat._asPeer().displayTitle
    } else {
        chatTitle = appName
    }
    guard let account else { return chatTitle }
    return chatTitle + " @ " + account._asPeer().compactDisplayTitle
}
