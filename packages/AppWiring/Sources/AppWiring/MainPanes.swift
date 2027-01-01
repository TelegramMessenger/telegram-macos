import AppAnalytics
import ChatListUI
import ChatUI
import EntertainmentUI
import FeatureScreensUI
import Foundation
import InAppSettings
import InputDataUI
import LockdownMode
import LoomApp; import LoomUI
import LoomPlugins
import PeerInfoUI
import PlatformServices
import Strings
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils
import WindowChrome

public func folderWindow(_ frame: CGRect, screen: CGRect?, fixed: Bool, width: CGFloat, delta: CGFloat, onRight: Bool, movable: Bool = true) -> (frame: CGRect?, minimum: CGSize) {
    var minimum = WindowColumns.minimumSize
    minimum.width += width
    guard let screen, !screen.isEmpty else { return (nil, minimum) }
    minimum.width = min(minimum.width, screen.width)
    minimum.height = min(minimum.height, screen.height)
    guard delta != 0, !fixed else { return (nil, minimum) }
    guard frame.height < screen.height || (frame.minX > screen.minX && frame.maxX < screen.maxX) else { return (nil, minimum) }
    let size = min(screen.width, max(minimum.width, frame.width + delta))
    let x = onRight ? frame.minX : frame.maxX - size
    return (CGRect(x: movable ? min(max(screen.minX, x), screen.maxX - size) : frame.minX, y: frame.minY, width: size, height: frame.height), minimum)
}

private let emojiToggles = ValuePipe<Bool>()

func installNumberKeys(in window: any HandlerWindow, for owner: AnyObject, openChat: ((Int, Bool) -> Void)?, switchAccount: @escaping (Int) -> Void) {
    #if os(macOS)
    let account: PlatformModifierFlags = .control
    #else
    let account: PlatformModifierFlags = [.command, .shift]
    #endif
    func on(_ key: KeyboardKey, _ modifiers: PlatformModifierFlags, _ action: @escaping (PlatformInputEvent) -> Void) {
        window.set(key, modifiers, with: owner, LoomModals.pageKey(in: window) { action($0); return .invoked })
    }
    for (index, key) in [KeyboardKey.One, .Two, .Three, .Four, .Five, .Six, .Seven, .Eight, .Nine, .Minus].enumerated() {
        if let openChat { on(key, key == .Minus ? [.command, .option] : .command) { openChat(index, $0.modifiers.contains(.option)) } }
        if key != .Minus { on(key, account) { _ in switchAccount(index) } }
    }
}

func switchAccount(number index: Int, of context: any AppAccountContext) {
    _ = (context.sharedContext.activeAccounts |> take(1) |> deliverOnMainQueue).start(next: { value in
        if value.accounts.indices.contains(index) { context.sharedContext.switchToAccount(id: value.accounts[index].0, action: nil) }
    })
}

public final class MainPanes<Context: AppAccountContext>: WindowPanes {
    public let columns: WindowColumns
    public var layoutWillChange: ((LoomSplitState) -> Void)?
    public var placesBar = true
    public var isFullScreen: () -> Bool = { false }
    public var foldersMoved: ((CGFloat, Bool) -> Void)?
    public var changed: (() -> Void)?
    public var hasDock: () -> Bool = { false }
    public var showsDock: ((Bool, Bool) -> Bool)?
    public var hasSelectedChat: Bool { context.openChatLocation != nil }

    private unowned let context: Context
    private weak var window: (any HandlerWindow)?
    private let shell: AppShell<Context>
    private let pages: LoomNavigationHost
    private var split: LoomSplit { columns.split }
    private enum Launch { case page(LoomScreenHost), chat(EnginePeer.Id), settings, story(EnginePeer.Id) }
    private var launch: Launch?
    private let ready = Promise<Bool>()
    public var isReady: Signal<Bool, NoError> { ready.get() |> filter { $0 } |> take(1) }
    private let subscriptions = DisposableSet()
    private let foldersReady = MetaDisposable()
    private var layout = MainSplitLoomLayout.current
    private var layoutObservation: MainSplitLoomLayout.Observation?
    private var folders: ChatListFolders?
    private var folderColumn: LeftSidebar?
    private lazy var emojiPanel = EntertainmentPanel.screen(context: context)
    private var emojiPane: EntertainmentSidebarPane?
    private var prefersEmoji = false
    private weak var topicsOwner: LoomScreenHost?
    private var topics: LoomScreenHost?
    private var topicsOpen = false
    private var infoPane: LoomNavigationHost?
    private var infoRequested = false

    public static func pages(_ empty: LoomScreenHost, in window: LoomPlatformWindow & HandlerWindow) -> LoomNavigationHost {
        LoomScreenController.replacesPages = { ChatController<Context>.binding($0)?.isPrimaryChat == true }
        let pages = LoomNavigationHost(empty, window, isPrimary: LoomScreenController.replacesPages)
        pages.pushInterceptor = { [weak window] page in window.map { LoomSkinHost.routePush(page, in: $0) } ?? false }
        return pages
    }

    public init(_ context: Context, frame: CGRect, shell: AppShell<Context>, pages: LoomNavigationHost, cursor: @escaping (PlatformCursorShape) -> LoomSplitCursor?) {
        columns = WindowColumns(frame: frame, list: { shell.root }, content: pages,
                                settings: .init(width: { DeviceSettings.leftColumnWidth ?? MainSplitLoomLayout.current.sidebarWidth ?? 300 }, setWidth: DeviceSettings.updateLeftColumnWidth, isNarrow: { DeviceSettings.isMinimisize }, setNarrow: { DeviceSettings.isMinimisize = $0 }),
                                cursor: cursor)
        (self.context, self.shell, self.pages) = (context, shell, pages)
        split.layoutTokens = LoomSkinHost.tokens
        split.sidebarSide = layout.sidebarSide
        columns.canFold = { shell.isCanMinimisize() }
        columns.holdsKeyboard = { [weak self] in self?.window?.hasFocus(in: $0) == true }
        columns.willChange = { [weak self] in
            self?.layoutWillChange?($0.legacy)
            if $0 == .minimisize { self?.shell.showChatList() }
            if self?.split.isFolding == false || $0 != .minimisize { self?.updateChrome(for: $0.legacy) }
        }
        columns.didChange = { [weak self, weak context] in
            context?.layout = $0.legacy
            self?.changed?()
        }
    }

    public func bind(turnWallpaper: @escaping () -> Void) {
        let root = { [weak pages] in pages ?? LoomNavigationHost(LoomScreenHost(), nil) }, main = { [weak shell] in shell?.root ?? LoomScreenHost() }, emoji = { [weak self] in self?.emojiPanel ?? LoomScreenHost() }
        context.bindings = AccountContextBindings(rootNavigation: root, mainController: main, globalSearch: { [weak shell] query, peerId, cached in
            shell?.showChatList()
            shell?.globalSearch(query, peerId: peerId, cached: cached)
        }, entertainment: emoji, switchSplitLayout: { [weak split] state in
            split?.state = state.loom
            split?.needsLayout = true
        }, needFullsize: { [weak split] in split?.needFullsize() })
        context.bindings.doGlobalBackgroundAction = turnWallpaper
        context.bindings.panes = self
        pages.controllerDidChange = { [weak self] in
            self?.updatePluginScreen()
            if LoomSkinHost.token("peerSidebarWidth", screen: "chat.screen") != nil { self?.updateTrailing() }
        }
        subscriptions.add(emojiToggles.signal().start(next: { [weak self] in self?.toggleEmoji($0) }))
    }

    deinit {
        window?.removeAllHandlers(for: self)
        subscriptions.dispose()
        foldersReady.dispose()
    }

    public func prepare(_ navigation: LaunchNavigation?) {
        if case .settings = navigation {
            launch = .settings
            ready.set(shell.settings.ready.get())
            return shell.tabController.select(index: shell.settingsIndex)
        }
        ready.set(shell.chatPage.ready.get())
        shell.showChatList()
        func prepare(_ page: LoomScreenHost?) {
            guard let page else { return }
            page.navigationController = pages
            page.loadViewIfNeeded(pages.bounds)
            launch = .page(page)
            ready.set(combineLatest(shell.chatPage.ready.get(), page.ready.get()) |> map { $0 && $1 })
        }
        switch navigation {
        case let .profile(peer, necessary):
            if necessary || context.layout != .single { prepare(PeerInfoSession(context: context, peer: peer._asPeer()).makePage()) }
        case let .chat(peerId, necessary):
            guard necessary || context.layout != .single else { return }
            let secret = peerId.namespace == Namespaces.Peer.SecretChat
            if LockdownMode.requiresChatAuthorization(scope: secret ? .extended : .baseline), peerId.namespace == Namespaces.Peer.CloudUser || secret, peerId != context.peerId {
                launch = .chat(peerId)
            } else {
                prepare(LoomScreens.controller("chat.screen", context: context, state: ["peerId": .int(Int(peerId.toInt64()))]) as? LoomScreenController)
            }
        case let .story(peerId): launch = .story(peerId)
        case let .thread(threadId, fromId?, _, _): context.navigateToThread(threadId, fromId: fromId)
        case let .thread(threadId, nil, data?, _):
            withExtendedLifetime(data) { _ = (ForumUI.openTopic(Int64(threadId.id), peerId: threadId.peerId, context: context) |> take(1)).start() }
        case .thread, .settings, nil: break
        }
    }

    public func open() {
        if case .settings = launch { shell.tabController.select(index: shell.settingsIndex) } else { shell.showChatList() }
        switch launch {
        case let .page(page): pages.push(page, context.layout == .single)
        case let .chat(peerId): context.openChat(.peer(peerId), animated: context.layout == .single)
        case let .story(peerId): context.showStories(StoryInitialIndex(peerId: peerId, id: nil, messageId: nil))
        case .settings, nil: break
        }
        launch = nil
        let shared = context.sharedContext as? AppShared
        shared?.mainContext = context
        shared?.mainWindowOpened.putNext(context)
    }

    public func installKeys(in window: any HandlerWindow) {
        self.window = window
        let context = context
        func on(_ command: String, _ action: @escaping () -> Void) {
            window.set(shortcut: command, with: self, handler: LoomModals.pageKey(in: window) { _ in action(); return .invoked })
        }
        func on(_ key: KeyboardKey, _ modifiers: PlatformModifierFlags, _ action: @escaping (PlatformInputEvent) -> Void) {
            window.set(key, modifiers, with: self, LoomModals.pageKey(in: window) { action($0); return .invoked })
        }
        on("open_saved_messages") { [weak pages] in
            if let pages { LoomScreens.open("chat.screen", context: context, state: ["peerId": .int(Int(context.peerId.toInt64()))], presentation: .push, navigation: pages) }
        }
        on("show_chats") { [weak shell] in shell?.showChatList() }
        on("show_calls") { [weak shell] in shell?.showCalls() }
        on("show_settings") { [weak shell] in shell?.showPreferences() }
        window.set(shortcut: "switch_account", with: self, priority: .supreme) { _ in LoomScreens.open("quick.switcher", context: context, state: ["mode": .string("accounts")]); return .invoked }
        Self.installQuickSearch(in: window, context: context, for: self)
        Self.installSearch("global_search", in: window, context: context, for: self) { [weak shell] _, event in
            if event?.kind == .keyDown { Analytics.shared.send(AnalyticsEvents.shortcutUse(shortcut: .globalSearch)) }
            shell?.focusSearch(animated: true)
        }
        on(.Slash, .command) { _ in LoomScreens.open("settings.shortcuts", context: context, presentation: .push) }
        installNumberKeys(in: window, for: self, openChat: { [weak shell] in shell?.openChat($0, force: $1) }) { switchAccount(number: $0, of: context) }
        weak var switcher: AltTabSwitcher?
        var recent: AltTabSwitcherData?
        subscriptions.add((preloadAltTabSwitcherData(context: context) |> deliverOnMainQueue).start(next: { recent = $0 }))
        window.set(.Tab, .control, with: self, priority: .supreme) { [weak window] _ in
            if let switcher, switcher.isLoaded() { switcher.selectNext(); return .invoked }
            guard let window, !LoomModals.blocksContent(in: window), let data = recent, !data.isEmpty else { return .rejected }
            let modal = LoomScreens.open("chat.switcher", context: context, state: ["ids": .list(data.peers.map { .string(String($0.id.toInt64())) })], native: ["avatarPeers": data.peers.map { $0._asPeer() }]) as? LoomScreenModal
            switcher = modal?.screen.host()
            return .invoked
        }
        window.set(.Tab, [.control, .shift], with: self, priority: .supreme) { _ in
            guard let switcher, switcher.isLoaded() else { return .rejected }
            switcher.selectPrevious()
            return .invoked
        }
    }

    static func installQuickSearch(in window: any HandlerWindow, context: Context, for owner: AnyObject) {
        installSearch("quick_search", in: window, context: context, for: owner) { context, _ in LoomScreens.open("quick.switcher", context: context) }
    }

    private static func installSearch(_ command: String, in window: any HandlerWindow, context: Context, for owner: AnyObject, open: @escaping (Context, PlatformInputEvent?) -> Void) {
        window.set(shortcut: command, with: owner) { [weak window, weak context] event in
            guard let window, let context, !context.sharedContext.lockState.isLocked else { return .rejected }
            let notices = LoomModals.controllers(in: window).filter { ($0 as? LoomScreenModal)?.isPassive == true }; notices.forEach { $0.close() }
            guard !LoomModals.has(in: window) else { return .rejected }
            guard notices.isEmpty else { return window.perform(shortcut: command, event: event) }
            open(context, event); return .invoked
        }
    }

    public func follow() {
        layoutObservation = MainSplitLoomLayout.observe { [weak self] in self?.apply($0) }
        subscriptions.add(context.openChatLocations.start(next: { [weak self] _ in self?.updateTrailing() }))
        subscriptions.add(combineLatest(queue: .mainQueue(), chatListFilterPreferences(engine: context.engine), context.layoutValue).start(next: { [weak self] in self?.show($0, layout: $1) }))
    }

    public var hasFolders: Bool { folders.map { !$0.isEmpty && $0.sidebar } ?? false }
    public var foldersWidth: CGFloat { hasFolders ? foldersWidth(for: .single) : 0 }
    private var foldersOnRight: Bool { (layout.foldersSide == .trailing) != (split.userInterfaceLayoutDirection == .rightToLeft) }
    private func isListOnRight(in state: LoomSplitState) -> Bool { state != .single && layout.sidebarSide == .trailing }
    private func foldersWidth(for state: LoomSplitState) -> CGFloat { state == .minimisize ? layout.foldersCollapsedWidth : layout.foldersWidth }

    private func apply(_ layout: MainSplitLoomLayout) {
        split.layoutTokens = LoomSkinHost.tokens
        if infoRequested || infoPane != nil { updateTrailing() }
        guard layout != self.layout else { return updateChrome(for: split.state.legacy, animated: true) }
        let previous = foldersWidth(for: .single)
        split.updateSidebarLayout(animated: true) {
            self.layout = layout
            split.sidebarSide = layout.sidebarSide
            columns.resizeList()
            placeFolders()
            updateChrome(for: split.state.legacy, animated: true)
        }
        if hasFolders, previous != foldersWidth(for: .single) { foldersMoved?(0, false) }
    }

    private func placeFolders() {
        guard let column = folderColumn?.controller, split.contains(pane: column) else { return }
        split.setSidebarAccessory(pane: column, side: layout.foldersSide, width: layout.foldersWidth, collapsedWidth: layout.foldersCollapsedWidth)
    }

    public func updateChrome(for state: LoomSplitState, animated: Bool = false) {
        let listOnRight = isListOnRight(in: state), fullScreen = isFullScreen(), titlebar = LoomSkinHost.titlebar != nil
        shell.root.insets = NSEdgeInsets()
        let foldersAtEdge = hasFolders && !listOnRight && !foldersOnRight
        folderColumn?.setWindowFacts(SidebarWindowFacts(atLeadingEdge: foldersAtEdge && Hosts.current.controlsInset > 0, underWindowButtons: layout.foldersUnderWindowButtons, fullScreen: fullScreen, skinTitlebar: titlebar), animated: animated)
        let leadingWidth = foldersAtEdge ? foldersWidth(for: state) : 0
        let controlsInset = !fullScreen && !titlebar && !(state == .single && !hasFolders) ? Hosts.current.controlsInset : 0
        let listInset = listOnRight ? 0 : max(0, controlsInset - leadingWidth - shell.root.insets.left)
        shell.chatList.setFolderSidebarWindowControlsInset(hasFolders ? listInset : nil)
        let pageInset = state == .minimisize ? 0 : listInset
        if shell.navigation.navigationBarLeftPosition != pageInset {
            shell.navigation.navigationBarLeftPosition = pageInset
            for page in shell.navigation.stack.reversed() {
                if let forum = PeerListSession<Context>.binding(page), forum.mode.isFullForum {
                    forum.setWindowButtonsInset(pageInset)
                } else if let community = page as? LoomScreenController, community.screenId == "chatlist.community" {
                    community.set("windowControlsInset", .double(Double(pageInset)))
                }
            }
        }
        shell.chatList.setWindowButtonsInset(pageInset)
        if placesBar {
            let inset = state == .single || listOnRight ? max(0, controlsInset - leadingWidth) : 0
            if pages.navigationBarLeftPosition != inset { pages.navigationBarLeftPosition = inset }
        }
        split.needsLayout = true
    }

    public func show(_ folders: ChatListFolders, layout state: LoomSplitState) {
        let previous = self.folders.map { !$0.isEmpty && $0.sidebar }
        self.folders = folders
        let shown = hasFolders
        guard shown != previous else { return }
        if shown {
            folderColumn = LeftSidebar(context, filterData: shell.chatList.filterSignal, frame: NSMakeRect(0, 0, foldersWidth(for: state), split.view.bounds.height))
        } else {
            if let column = folderColumn?.controller { split.remove(pane: column) }
            folderColumn = nil
        }
        foldersReady.set((folderColumn?.ready ?? .single(true)).start(next: { [weak self] _ in
            guard let self else { return }
            let state = split.state.legacy, width = foldersWidth(for: state)
            updateChrome(for: state)
            if let column = folderColumn?.controller, !split.contains(pane: column) {
                split.insert(pane: column, proportion: LoomSplitProportion(min: width, max: width), at: 0)
                placeFolders()
            }
            foldersMoved?(previous == nil ? 0 : shown ? width : -width, state == .single ? foldersOnRight : isListOnRight(in: state))
        }))
        changed?()
    }

    public func setTopics(owner: LoomScreenHost, page: LoomScreenHost?, open: Bool) {
        guard pages.controller === owner || topicsOwner === owner else { return }
        let opening = topicsOwner !== owner || !topicsOpen
        topicsOwner = page == nil ? nil : owner
        topics = page
        topicsOpen = page != nil && open
        if topicsOpen && opening { (prefersEmoji, infoRequested) = (false, false) }
        updateTrailing(animated: true, replacementIsPop: !topicsOpen)
    }

    public func focusEmoji(_ visible: Bool, animated: Bool) {
        if animated { emojiToggles.putNext(visible) } else { updateTrailing(animated: true, replacementIsPop: true) }
    }

    private func toggleEmoji(_ visible: Bool) {
        if visible { infoRequested = false }
        prefersEmoji = visible
        updateTrailing(animated: true, replacementIsPop: !visible)
    }

    private var chat: ChatController<Context>? { ChatController<Context>.binding(pages.controller) }
    private var fitsEmoji: Bool {
        split.state.legacy != .single && split.state.legacy != .minimisize && split.canShowTrailing(width: EntertainmentSidebarPane.paneWidth, minimumLeadingWidth: 380)
    }
    public var offersEmoji: Bool { chat?.canShowEntertainmentSidebar == true && fitsEmoji }
    public var showsEmoji: Bool { !hasDock() && infoPane == nil && selected is EntertainmentSidebarPane }

    private var selected: LoomSplitPane? {
        let topics = topicsOpen && topicsOwner === pages.controller && hasSelectedChat ? topics : nil
        guard DeviceSettings.sidebarShown, hasSelectedChat, let emojiPane, emojiPane.canShow(inChat: chat?.canShowEntertainmentSidebar == true), fitsEmoji, topics == nil || prefersEmoji else { return topics }
        return emojiPane
    }

    public func updateTrailing(animated: Bool = false, replacementIsPop: Bool = false) {
        defer { chat?.chatInteraction.update { $0.withToggledSidebarShown(showsEmoji) } }
        let sideWidth = LoomSkinHost.token("peerSidebarWidth", screen: "chat.screen")
        if let sideWidth, sideWidth > 0, let chat, chat.mode == .history, chat.isLoaded() {
            let header = chat.genericView.bubblesView, width = CGFloat(sideWidth)
            let available = (chat.chatInteraction.peerId != context.peerId || !header.showsForumSidebarButton) && split.canShowTrailing(width: width, minimumLeadingWidth: 380) && split.state.legacy != .single && !hasDock()
            header.infoHandler = available ? { [weak self] in self?.toggleInfo() } : nil
            header.infoVisible = available && infoRequested
            if available && infoRequested, let peer = chat.chatInteraction.presentation.peer, peer.restrictionText(context.contentSettings) == nil {
                if PeerInfoSession<Context>.binding(infoPane?.empty)?.peerId != peer.id {
                    infoPane = LoomNavigationHost(PeerInfoSession(context: context, peer: peer, sidebarClose: { [weak self, weak chat] in
                        guard let self, let chat, pages.controller === chat.page, infoRequested else { return }
                        toggleInfo()
                    }).makePage(), context.window)
                    infoPane?.navigationController = pages
                }
                split.setTrailing(pane: infoPane, width: width, minimumLeadingWidth: 380, animated: animated, replacementIsPop: false, owner: chat.page)
                return
            }
        }
        if sideWidth == nil { infoRequested = false }
        infoPane = nil
        if showsDock?(animated, replacementIsPop) == true { return }
        if DeviceSettings.sidebarShown, hasSelectedChat, emojiPane == nil {
            emojiPane = EntertainmentSidebarPane(context: context) { [weak self] _ in self?.updateTrailing(animated: true, replacementIsPop: true) }
            if emojiPane != nil { shell.entertainmentSidebarNavigationChanged = { [weak self] in self?.updateTrailing(animated: true, replacementIsPop: true) } }
        }
        let selected = selected, isTopics = selected != nil && selected === topics
        let width = isTopics ? sideWidth.map { CGFloat($0) } : nil
        split.setTrailing(pane: selected, width: selected == nil ? 0 : (width ?? EntertainmentSidebarPane.paneWidth), minimumLeadingWidth: selected == nil ? 0 : 380, animated: animated, overlayWhenNarrow: isTopics, replacementIsPop: replacementIsPop, owner: chat?.page)
    }

    public var pluginColumns: (left: PlatformHost, right: PlatformHost) { (shell.root.view, pages.view) }
    public func selectPluginTab(_ item: LoomPluginContribution) -> Bool { shell.selectPluginTab(item.pluginID + ":" + item.entryID) }

    public func refreshPluginSurfaces() {
        chat?.refreshPluginSurfaces()
        shell.chatList.refreshPluginBadges()
        shell.refreshPluginTabs()
        TelegramLoomPlugins.setChatListOverlay(context, view: shell.chatPage.view)
        updatePluginScreen()
    }

    private func updatePluginScreen() {
        let peer = chat?.chatInteraction.peerId ?? PeerInfoSession<Context>.binding(pages.controller)?.peerId
        TelegramLoomPlugins.setCurrentScreen(context, peer: peer, screen: chat != nil ? "chat" : peer != nil ? "profile" : "", view: pages.controller.view)
    }

    private func toggleInfo() {
        infoRequested.toggle()
        updateTrailing(animated: true, replacementIsPop: !infoRequested)
    }
}
