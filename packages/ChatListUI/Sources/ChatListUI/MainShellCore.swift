import FeatureNavigation
import Foundation
import FoundationUtils
import HiddenChats
import InAppSettings
import InputDataUI
import LoomCore
import LoomUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme

func mainChatList<Context: AccountContextProtocol>(_ context: Context) -> (any ChatListControllerKind)? {
    MainShellCore<Context>.owner(of: context.bindings.mainController())?.chatList
}

open class MainShellCore<Context: AccountContextProtocol>: MainShell {
    public static func owner(of controller: AnyObject?) -> MainShellCore<Context>? {
        let owner: Weak<AnyObject>? = (controller as? LoomScreenController)?.hostObject("main.shell")
        return owner?.value as? MainShellCore<Context>
    }

    public let context: Context
    public let chatList: ChatListSession<Context>
    public let chatPage: LoomScreenHost
    public let navigation: LoomNavigationHost
    public let contacts: LoomNavigationHost
    public let settings: LoomScreenHost
    public let phoneCalls: LoomScreenHost
    public let tabMenus = MainTabBarMenus()
    public let subscriptions = DisposableSet()
    public private(set) lazy var tabController = MainTabContainerHost(context: context)
    public private(set) lazy var root: LoomScreenHost = makeRoot()
    public private(set) lazy var tabSlots = MainTabSlots(container: tabController, order: MainTabOrder(), controller: { [weak self] in
        self?.controller(for: $0)
    }, makeTab: { [weak self] in self?.makeTab($0) })
    public var entertainmentSidebarNavigationChanged: (() -> Void)?
    public var searchField: PlatformHost? { chatList.pane.searchView.searchView }
    public var shell: LoomScreenController? { root as? LoomScreenController }
    public var bounds: CGRect { root.bounds }
    public var chatIndex: Int { tabController.index(of: navigation) ?? 0 }
    public var settingsIndex: Int { tabController.index(of: settings) ?? 0 }
    public private(set) weak var previousTab: LoomScreenHost?
    public weak var settingsReturnController: LoomScreenHost?

    private var attached = false
    private var skinSidebarWidth: CGFloat?
    private var navigationTabHeight: CGFloat?
    private var skinObserver: NSObjectProtocol?
    private var connectingChrome: MainShellOverlay?
    private var updateChrome: MainShellOverlay?
    private weak var settingsReturnTab: LoomScreenHost?
    private weak var settingsEntry: LoomScreenHost?
    private var cachedSearch: CachedSearchMessages?
    let settingsMenu = MetaDisposable()

    public init(_ context: Context) {
        self.context = context
        chatList = ChatListSession(context, mode: .plain)
        chatPage = chatList.makePage()
        contacts = LoomNavigationHost(PeerListSession(context, isContacts: true, searchOptions: [.chats]).makePage(), context.window)
        settings = LoomScreens.controller("settings.root", context: context) as? LoomScreenHost ?? LoomScreenHost()
        phoneCalls = LoomScreens.controller("calls.recent", context: context) as? LoomScreenHost ?? LoomScreenHost()
        navigation = LoomNavigationHost(chatPage, context.window)
        tabController.requestSelection = { [weak self] tab, select in
            if let self, !self.presentSeparately(tab) { leavingSettings(for: tab, select) }
        }
    }

    deinit {
        if let skinObserver { NotificationCenter.default.removeObserver(skinObserver) }
        subscriptions.dispose()
        settingsMenu.dispose()
    }

    public func closeForum() { if PeerListSession<Context>.binding(navigation.controller)?.mode.isForumLike == true { navigation.close(animated: false) } }
    open var initialTabs: (showsNews: Bool, showsContactsSlot: Bool) { (false, context.sharedContext.baseSettings.showContactsTab) }
    open var tabFooterHeight: CGFloat { 0 }
    open var showsAssistantTab: Bool { false }
    open func willInstallTabs() {}
    open func didInstallTabs() {}
    open func updateContactsTab(_ isVisible: Bool) { tabSlots.setVisible(.contacts, isVisible) }
    open func themeChanged() {}
    open func layoutChanged() {}
    open func navigationChanged() -> Bool { false }
    open func newsChannelNavigationGuard() -> (() -> Bool)? { nil }
    open func tabWillEnter(_ entered: LoomScreenHost, from previous: LoomScreenHost?) {}
    open func tabDidEnter(_ entered: LoomScreenHost, from previous: LoomScreenHost?) {}
    open func tabWasUsed(_ tab: LoomScreenHost?) {}
    open func isChatPane(_ page: LoomScreenHost) -> Bool { ["channel.admins", "widget.emptychat"].contains((page as? LoomScreenController)?.screenId) }
    open func keepsTab(_ tab: LoomScreenHost?) -> Bool { tab === navigation }
    open func performSettingsAction(_ action: String) {
        switch action {
        case "leave": HiddenChatsEntry.shared.leave?(context.account)
        case "lock": context.window.perform(shortcut: "lock_passcode")
        default: break
        }
    }

    open func controller(for tab: MainTab) -> LoomScreenHost? {
        switch tab {
        case .contacts: contacts
        case .calls: phoneCalls
        case .chats: navigation
        case .settings: settings
        case .news: nil
        }
    }

    open func makeTab(_ tab: MainTab) -> TabAnimatedItem? {
        switch tab {
        case .contacts: TabAnimatedItem(.sticker(.tab_contacts), controller: contacts)
        case .calls: TabAnimatedItem(.sticker(.tab_calls), controller: phoneCalls)
        case .chats: TabAnimatedItem(chats: context, controller: navigation, menuHandler: { [weak self] in self?.showChatsMenu($0) })
        case .settings: TabAnimatedItem(settings: context, controller: settings, menuHandler: { [weak self] in self?.showSettingsMenu($0) })
        case .news: nil
        }
    }

    private func makeRoot() -> LoomScreenHost {
        let media: LoomNativeControlFactory = { [weak self] element, _ in
            guard let self else { return nil }
            switch element.style.image {
            case "tabs": return LoomDocumentModalView.HostedControl(view: self.tabController.controller.view)
            case "update": return self.updateChrome.map { LoomDocumentModalView.HostedControl(view: $0.view) }
            case "connecting": return self.connectingChrome.map { LoomDocumentModalView.HostedControl(view: $0.view) }
            default: return nil
            }
        }
        guard let page = LoomScreens.controller("main.shell", context: context, state: ["mounted": true, "radius": 0], native: ["media": media]) as? LoomScreenController else { return LoomScreenHost() }
        page.isEmbeddedPage = true
        _ = page.hostObject("main.shell") { Weak<AnyObject>(self) }
        page.hostedAgentScreen = { [weak self] in self?.tabController.current?.agentScreen }
        page.onEvent = { [weak self, weak page] event, args in
            guard let self, let page else { return }
            self.handle(event, args, from: page)
        }
        return page
    }

    private func handle(_ event: String, _ args: [Value], from page: LoomScreenController) {
        switch event {
        case "attach": attach()
        case "resize": if attached { resize() }
        case "prepare": tabController.current?.viewWillAppear(page.appearanceAnimated)
        case "activate":
            tabController.current?.viewDidAppear(page.appearanceAnimated)
            chatList.leaveChat(page.appearanceAnimated)
        case "hide": tabController.current?.viewWillDisappear(page.appearanceAnimated)
        case "suspend": tabController.current?.viewDidDisappear(page.appearanceAnimated)
        case "navigate": navigationWillChangeController()
        case "forgetSidebar": forgetSidebar()
        case "returnSidebar": returnSidebar()
        case "closeRoot": context.bindings.rootNavigation().close()
        case "focusTab":
            leavingSettings(for: navigation) { [self] in
                if tabController.current === settings || tabController.current === phoneCalls { showChatList() }
                ((tabController.current as? LoomNavigationHost)?.controller ?? tabController.current)?.focusSearch(animated: args.first?.isTruthy == true, text: args.last?.asString)
            }
        case "openChat":
            if let index = args.first?.asInt { activeList?.openChat(index, force: args.last?.isTruthy == true) }
        case "downloadSearch": activeList?.makeDownloadSearch()
        case "dual": context.bindings.switchSplitLayout(.dual)
        case "fullsize": context.bindings.needFullsize()
        case "closeOwn": root.navigationController?.close()
        case "checkLayout": page.handle("routeTab", [args.first ?? .null, .bool(context.layout == .minimisize), .bool(context.layout == .single)])
        case "selectTab":
            if let index = args.first?.asInt, (0 ..< tabController.count).contains(index) { tabController.select(index: index) }
        case "openSearch":
            guard args.count == 3 else { return }
            let cached = cachedSearch
            cachedSearch = nil
            PeerListSession.openSearch(in: navigation, context: context, source: page, query: args[0].text, peerId: args[1].asString, isSuperTag: args[2].isTruthy, cached: cached)
        case "search": focusSearch(animated: true, text: args.first?.asString)
        case "labels": applyTabLabels(args.first?.asList ?? [])
        case "sidebar":
            guard let width = args.first?.asDouble, let split = LoomSplit.owning(page) else { return }
            split.updateStartSize(size: CGSize(width: width, height: width), pane: page)
        default: break
        }
    }

    private func attach() {
        guard !attached else { return }
        attached = true
        contacts.applyAppearOnLoad = false
        contacts._frameRect = bounds
        tabController.controller._frameRect = bounds
        navigation._frameRect = bounds
        observeTabs()
        context.window.set(.Escape, nil, with: self, priority: .low) { [weak self] _ in self?.leaveTab() ?? .rejected }

        let refreshOverlays: () -> Void = { [weak self] in self?.updateChatListBottomOverlays() }
        if !context.isSupport {
            updateChrome = MainShellOverlay(context: context, id: "main.update", hitTarget: "install-update")
            updateChrome?.changed = refreshOverlays
        }
        navigation.controllerDidChange = refreshOverlays
        connectingChrome = MainShellOverlay(context: context, id: "main.connecting", hitTarget: "connecting")
        connectingChrome?.changed = refreshOverlays

        willInstallTabs()
        tabController.didChangeTabs = { [weak self] in self?.updateTabAccessibility() }
        let tabs = initialTabs
        tabSlots.install(showsNews: tabs.showsNews, showsContactsSlot: tabs.showsContactsSlot)
        didInstallTabs()
        tabController.allowsTabReordering = true
        tabController.didReorderTabs = { [weak self] in self?.tabSlots.saveOrder() }

        tabController.installChrome(context: context, menus: tabMenus)

        subscriptions.add((chatPage.ready.get() |> deliverOnMainQueue).start(next: { [weak self] ready in
            self?.shell?.set("listReady", .bool(ready))
        }))
        subscriptions.add(appearanceSignal.start(next: { [weak self] value in
            guard let self else { return }
            for case let page as LoomNavigationHost in (0 ..< tabController.count).map({ self.tabController.tab(at: $0).controller }) where page.isLoaded() {
                page.applyAppearance(value.presentation)
            }
            themeChanged()
            updateTabAccessibility()
        }))

        skinObserver = NotificationCenter.default.addObserver(forName: LoomSkinHost.changed, object: nil, queue: nil) { [weak self] _ in
            guard let self else { return }
            refreshSplitLayout()
            updateTabBarVisibility()
            LoomSkinHost.rebuildPresentation(in: self.context.window, navigation: self.context.bindings.rootNavigation(), host: presentationHost)
        }
        refreshSplitLayout()
        subscriptions.add(context.layoutValue.start(next: { [weak self] state in
            guard let self else { return }
            if state == .dual, let width = self.skinSidebarWidth { self.applySidebarWidth(width) }
            self.tabController.hideTabView(self.tabBarHidden(state))
            if state == .minimisize { self.tabController.select(index: self.chatIndex) }
            self.layoutChanged()
            self.resize()
        }))

        tabController.didChangedIndex = { [weak self] in self?.updateTabNavigation($0) }
    }

    private func observeTabs() {
        tabController.navigationController = navigation
        shell?.observeNavigation(context.bindings.rootNavigation())
        subscriptions.add((baseAppSettings(accountManager: context.sharedContext.accountManager) |> deliverOnMainQueue).start(next: { [weak self] settings in
            self?.updateContactsTab(settings.showContactsTab)
            self?.tabSlots.setVisible(.calls, settings.showCallsTab)
        }))
    }

    private func resize() {
        navigation.frame = bounds
        contacts.frame = bounds
        updateChrome?.updateLayout(compact: context.layout == .minimisize, parentSize: bounds.size)
        updateChatListBottomOverlays()
    }

    private func tabBarHidden(_ state: SplitViewState) -> Bool {
        shell?.handle("split", [.bool(state == .minimisize), .bool(state == .single), navigationTabHeight.map { .double(Double($0)) } ?? .null])
        return shell?.currentState["tabHidden"]?.isTruthy == true
    }

    private func updateTabBarVisibility() {
        let hidden = tabBarHidden(context.layout)
        guard hidden != tabController.tabBarHidden else { return }
        tabController.hideTabView(hidden)
        updateChatListBottomOverlays()
    }

    private func refreshSplitLayout() {
        let split = LoomSkinHost.split == nil ? nil : MainSplitLoomLayout.current
        navigationTabHeight = split?.navigationTabHeight
        let width = split?.sidebarWidth
        guard width != skinSidebarWidth else { return }
        skinSidebarWidth = width
        if context.layout == .dual { applySidebarWidth(width ?? FastSettings.leftColumnWidth) }
    }

    private func applySidebarWidth(_ width: CGFloat) {
        guard root.isLoaded(), let split = LoomSplit.owning(root) else { return }
        shell?.handle("sidebar", [.double(Double(width)), .double(Double(split.bounds.width - split.fixedLeadingWidth))])
    }

    private func placeOverlays(listBottom: CGFloat? = nil) -> CGRect? {
        guard let shell else { return nil }
        shell.handle("overlays", [.double(Double(tabController.contentBottomInset)), .double(Double(tabFooterHeight)),
                                  .bool(connectingChrome?.metrics == .bool(true)), updateChrome?.metrics ?? .null,
                                  listBottom.map { .double(Double($0)) } ?? .null, .bool(LoomSkinHost.token("dockedBars", screen: "main.shell") == 1)])
        guard case let .record(rect)? = shell.currentState["updateRect"],
              let x = rect["x"]?.asDouble, let y = rect["y"]?.asDouble,
              let width = rect["width"]?.asDouble, let height = rect["height"]?.asDouble else { return nil }
        return CGRect(x: x, y: y, width: width, height: height)
    }

    private func updateChatListBottomOverlays() {
        guard attached else { return }
        let activeController = tabController.current === navigation ? navigation.controller : nil
        if activeController?.isLoaded() != true || PeerListSession<Context>.binding(activeController) == nil { _ = placeOverlays() }
        let displayed = navigation.controller
        updateBottomControls(of: displayed)
        for page in navigation.stack.reversed() where page !== displayed { updateBottomControls(of: page) }
        if settings.isLoaded() {
            var insets = tabController.controller.containerContentInsets
            insets.bottom += tabController.current === settings ? CGFloat(shell?.currentState["settingsInset"]?.asDouble ?? 0) : tabController.contentBottomInset
            settings.updateContainerContentInsets(insets)
        }
    }

    private func updateBottomControls(of controller: LoomScreenHost) {
        guard controller.isLoaded(), let list = PeerListSession<Context>.binding(controller)?.pane else { return }
        list.layoutBottomOverlay = { [weak self, weak controller] bottomY in
            guard let self, let view = controller?.view, self.tabController.current === self.navigation, self.navigation.controller === controller,
                  let container = self.shell?.loomView, view.isDescendant(of: container),
                  let rect = self.placeOverlays(listBottom: container.convert(CGPoint(x: 0, y: bottomY), from: view).y) else { return nil }
            return view.convert(rect, from: container)
        }
        list.updateBottomControls(size: list.frame.size)
    }

    private func updateTabAccessibility() {
        let ids = (0 ..< tabController.count).map { Value.string(tabController.identifier(of: tabController.tab(at: $0))) }
        shell?.handle("titles", [.list(ids), .bool(showsAssistantTab)])
    }

    private func applyTabLabels(_ labels: [Value]) {
        for (index, label) in labels.prefix(tabController.count).enumerated() {
            let tab = tabController.tab(at: index)
            guard let title = label.asString ?? tab.accessibilityTitle else { continue }
            tab.accessibilityTitle = title
        }
    }

    private func navigationWillChangeController() {
        defer { entertainmentSidebarNavigationChanged?() }
        guard !navigationChanged() else { return }
        let navigation = context.bindings.rootNavigation()
        shell?.handle("settingsNavigation", [.bool(tabController.current === settings), .bool(settingsReturnController != nil), .bool(navigation.controller === settingsReturnController), .bool(settingsEntry.flatMap { navigation.stack.firstIndex(of: $0) } != nil)])
    }

    private func forgetSidebar() {
        settingsReturnController = nil
        settingsReturnTab = nil
        settingsEntry = nil
    }

    private func returnSidebar() {
        let index = settingsReturnTab.flatMap(tabController.index(of:)) ?? chatIndex
        forgetSidebar()
        previousTab = tabController.tab(at: index).controller
        tabController.select(index: index)
    }

    private func returnsToChat(_ tab: LoomScreenHost) -> Bool {
        tab === settings ? context.layout == .single : previousTab === settings
    }

    private func leavingSettings(for tab: LoomScreenHost, _ leave: @escaping () -> Void) {
        let pages = context.bindings.rootNavigation()
        guard tab !== tabController.current, tab === settings || returnsToChat(tab), let index = pages.stack.lastIndex(where: isChatPane) else { return leave() }
        pages.replacing(keeping: index + 1, dropping: tab === settings, leave)
    }

    private func updateTabNavigation(_ index: Int) {
        let entered = tabController.tab(at: index).controller, previous = previousTab
        tabWillEnter(entered, from: previous)
        let pages = context.bindings.rootNavigation()
        if returnsToChat(entered) {
            forgetSidebar()
            if let index = pages.stack.lastIndex(where: isChatPane) { pages.to(index: index) }
        } else if entered === settings {
            settingsReturnController = pages.stack.last { !$0.removeAfterDisapper && $0.stake.keepLeft == 0 }
            settingsReturnTab = previous ?? navigation
            if let entry = LoomScreens.controller("settings.general", context: context) as? LoomScreenHost {
                settingsEntry = entry
                pages.push(entry, false)
            }
        }
        tabDidEnter(entered, from: previous)
        previousTab = entered
        layoutChanged()
        updateTabBarVisibility()
        updateChatListBottomOverlays()
        tabWasUsed(tabController.current)
    }

    private var activeList: ChatListSession<Context>? {
        let top = navigation.controller
        return ChatListSession.binding(MainTabContainerHost.active(in: top) ?? top) as? ChatListSession
    }

    public func focusSearch(animated: Bool, text: String? = nil) {
        shell?.handle("routeSearch", [.bool(context.layout == .minimisize), .bool(context.layout == .single), .int(context.bindings.rootNavigation().stack.count), .bool(animated), text.map(Value.string) ?? .null])
    }

    public func globalSearch(_ query: String, peerId: PeerId?, cached: CachedSearchMessages?) {
        cachedSearch = cached
        shell?.handle("globalSearch", [.string(query), peerId.map { .string(String($0.toInt64())) } ?? .null])
    }

    public func makeDownloadSearch() { shell?.handle("routeChat", [.bool(tabController.current === navigation), .null, .bool(false)]) }

    public func openChat(_ index: Int, force: Bool = false) { shell?.handle("routeChat", [.bool(tabController.current === navigation), .int(index), .bool(force)]) }

    public func showPreferences() { shell?.handle("requestTab", [.string("settings"), .int(settingsIndex), .bool(context.layout == .minimisize)]) }

    public func showCalls() {
        guard !presentSeparately(phoneCalls) else { return }
        shell?.handle("requestTab", [.string("calls"), tabController.index(of: phoneCalls).map(Value.int) ?? .null, .bool(context.layout == .minimisize)])
    }

    public func showContacts() {
        guard !presentSeparately(contacts) else { return }
        if let index = tabController.index(of: contacts) { tabController.select(index: index) }
        else { context.bindings.rootNavigation().push(PeerListSession(context, isContacts: true, searchOptions: [.chats]).makePage()) }
    }

    public func showChatList() { tabController.select(index: chatIndex) }

    private func leaveTab() -> KeyHandlerResult {
        guard Platform.hasBackButton, tabController.current !== navigation, context.bindings.rootNavigation().stack.count < 2 else { return .rejected }
        showChatList()
        return .invoked
    }

    public func showComposeMenu() { chatList.pane.showComposeMenu() }

    public func selectChatFilter(_ id: Int32?) {
        leavingSettings(for: navigation) { [self] in
            chatList.updateFilter { $0.withUpdatedFilterId(id) }
            showChatList()
            navigation.close(animated: true)
            if context.layout == .single { context.bindings.rootNavigation().close(animated: true) }
        }
    }

    public func isCanMinimisize() -> Bool { tabController.current === settings || keepsTab(tabController.current) }

    private var presentationTabs: [(id: String, tab: LoomScreenHost)] {
        [("settings.root", settings), ("contacts.list", contacts), ("calls.recent", phoneCalls)]
    }

    private var presentationHost: LoomSkinHost.SkinPresentationHost {
        let tabs = presentationTabs, container = tabController
        func index(_ id: String) -> Int? { tabs.first { $0.id == id }.flatMap { container.index(of: $0.tab) } }
        return (activeTab: tabs.first { $0.tab === container.current }?.id, hasTab: { index($0) != nil },
                selectTab: { id in if let i = index(id) { container.select(index: i) } },
                selectDefaultTab: { [weak self] in
                    if let self, !self.keepsTab(container.current) { self.showChatList() }
                }, makeTabRoot: { [context] id in
                    guard tabs.contains(where: { $0.id == id }) else { return nil }
                    if id == "contacts.list" { return PeerListSession(context, isContacts: true, searchOptions: [.chats]).makePage() }
                    return LoomScreens.controller(id, context: context) as? LoomScreenHost
                })
    }

    private func presentSeparately(_ tab: LoomScreenHost) -> Bool {
        guard let id = presentationTabs.first(where: { $0.tab === tab })?.id, LoomSkinHost.presents(id), let page = presentationHost.makeTabRoot(id) else { return false }
        return LoomSkinHost.present(id, controller: page, in: context.window)
    }
}
