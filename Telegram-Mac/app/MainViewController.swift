import Foundation
import LoomCore
import FoundationUtils; import PlatformServices
import TelegramCore
import HiddenChats
import Postbox
import SwiftSignalKit
import Strings
import NewsUI
import AIAssistantUI
import LocalAgent
import ChatListUI
import PrivateCallScreen
import InputDataUI
import LoomUI
import SettingsUI
import TelegramContext
import TelegramTheme
import TelegramUtils

#if APP_STORE
let storeUpdateDismissed = ValuePipe<Bool>()
func storeUpdateAvailability() -> Signal<Bool, NoError> {
    Signal { subscriber in
        let interval = Signal<Void, NoError>.single(Void())
        |> then(.single(Void()) |> delay(24 * 60 * 60, queue: .mainQueue()))
        |> restart
        let requests = DisposableSet()
        requests.add(storeUpdateDismissed.signal().start(next: subscriber.putNext))
        requests.add(interval.start(next: { checkForAppstoreUpdate { available in subscriber.putNext(available) } }))
        return requests
    }
}
#endif

func performAfterNextFrameCommit(_ work: @escaping () -> Void) {
    guard let observer = CFRunLoopObserverCreateWithHandler(kCFAllocatorDefault, CFRunLoopActivity.beforeWaiting.rawValue, false, CFIndex.max, { _, _ in
        DispatchQueue.main.async(execute: work)
    }) else {
        DispatchQueue.main.async(execute: work)
        return
    }
    CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
}

final class MainShellSession: NSObject {
    static func binding(_ controller: AnyObject) -> MainShellSession? {
        let owner: Weak<MainShellSession>? = (controller as? LoomScreenController)?.hostObject("main.shell")
        return owner?.value
    }

    let context: AccountContext
    private var shell: LoomScreenController? { root as? LoomScreenController }
    private var bounds: CGRect { root.bounds }
    private let subscriptions = DisposableSet()
    private var attached = false

    private(set) lazy var root: LoomScreenHost = {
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
        _ = page.hostObject("main.shell") { Weak(self) }
        page.hostedAgentScreen = { [weak self] in self?.tabController.current?.agentScreen }
        page.onEvent = { [weak self, weak page] event, args in
            guard let self, let page else { return }
            switch event {
            case "attach": self.attach()
            case "resize": if self.attached { self.resize() }
            case "prepare": self.forwardAppearance { $0.viewWillAppear(page.appearanceAnimated) }
            case "activate": self.navigation.viewDidAppear(page.appearanceAnimated)
            case "hide": self.forwardAppearance { $0.viewWillDisappear(page.appearanceAnimated) }
            case "suspend": self.forwardAppearance { $0.viewDidDisappear(page.appearanceAnimated) }
            case "navigate": self.navigationWillChangeController()
            case "forgetSidebar": self.forgetSidebar()
            case "returnSidebar": self.returnSidebar()
            case "closeRoot": self.context.bindings.rootNavigation().close()
            case "focusTab":
                if self.tabController.current === self.settings { self.tabController.select(index: self.chatIndex) }
                self.tabController.current?.focusSearch(animated: args.first?.isTruthy == true, text: args.last?.asString)
            case "openChat":
                if let index = args.first?.asInt { self.activeList?.openChat(index, force: args.last?.isTruthy == true) }
            case "downloadSearch": self.activeList?.makeDownloadSearch()
            case "dual": self.context.bindings.switchSplitLayout(.dual)
            case "fullsize": self.context.bindings.needFullsize()
            case "closeOwn": self.root.navigationController?.close()
            case "checkLayout": page.handle("routeTab", [args.first ?? .null, .bool(self.context.layout == .minimisize), .bool(self.context.layout == .single)])
            case "selectTab":
                if let index = args.first?.asInt, (0 ..< self.tabController.count).contains(index) { self.tabController.select(index: index) }
            case "openSearch":
                guard args.count == 3 else { return }
                let cached = self.cachedSearch
                self.cachedSearch = nil
                PeerListSession.openSearch(in: self.navigation, context: self.context, source: page, query: args[0].text, peerId: args[1].asString, isSuperTag: args[2].isTruthy, cached: cached)
            case "search": self.focusSearch(animated: true, text: args.first?.asString)
            case "labels": self.applyTabLabels(args.first?.asList ?? [])
            case "sidebar":
                guard let width = args.first?.asDouble, let split = LoomSplit.owning(page) else { return }
                split.updateStartSize(size: CGSize(width: width, height: width), pane: page)
            default: break
            }
        }
        return page
    }()

    private lazy var tabSlots = MainTabSlots(container: tabController, order: MainTabOrder(), controller: { [weak self] in
        self?.controller(for: $0)
    }, makeTab: { [weak self] in self?.makeTab($0) })

    let chatList: ChatListSession
    let chatPage: LoomScreenHost
    let navigation: LoomNavigationHost
    private(set) lazy var tabController = makeMainTabContainer(context: context)

    let contacts:LoomNavigationHost
    let settings:LoomScreenHost
    var settingsRoot: SettingsRootData<AccountContext>? { (settings as? LoomScreenController)?.hostObject("settings.root") }
    private let phoneCalls: LoomScreenHost
    private let news: NewsPaneSession<AccountContext>
    private var skinSidebarWidth: CGFloat?
    private var navigationTabHeight: CGFloat?
    @objc private func skinChanged() {
        refreshSplitLayout()
        updateTabBarVisibility()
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

    private var connectingChrome: MainShellOverlay?
    private var updateChrome: MainShellOverlay?
    private func resize() {
        navigation.frame = bounds
        contacts.frame = bounds
        updateChrome?.updateLayout(compact: context.layout == .minimisize, parentSize: bounds.size)
        updateChatListBottomOverlays()
    }

    private func placeOverlays(listBottom: CGFloat? = nil) -> CGRect? {
        guard let shell else { return nil }
        let footer: CGFloat = showsAIAssistantTab && tabController.current != nil && tabController.current === aiAssistantTab ? AIAssistantChats.tabFooterHeight : 0
        shell.handle("overlays", [.double(Double(tabController.contentBottomInset)), .double(Double(footer)),
                                  .bool(connectingChrome?.metrics == .bool(true)), updateChrome?.metrics ?? .null,
                                  listBottom.map { .double(Double($0)) } ?? .null])
        guard case let .record(rect)? = shell.currentState["updateRect"],
              let x = rect["x"]?.asDouble, let y = rect["y"]?.asDouble,
              let width = rect["width"]?.asDouble, let height = rect["height"]?.asDouble else { return nil }
        return CGRect(x: x, y: y, width: width, height: height)
    }

    private func updateChatListBottomOverlays() {
        guard attached else { return }
        let activeController = tabController.current === navigation ? navigation.controller : nil
        if activeController?.isLoaded() != true || PeerListSession.binding(activeController) == nil { _ = placeOverlays() }
        let updateContainer: (LoomScreenHost) -> Void = { [weak self] controller in
            guard controller.isLoaded(), let list = PeerListSession.binding(controller)?.pane else { return }
            list.layoutBottomOverlay = { [weak self, weak controller] bottomY, _ in
                guard let self, let view = controller?.view, self.tabController.current === self.navigation, self.navigation.controller === controller,
                      let container = self.shell?.loomView, view.isDescendant(of: container),
                      let rect = self.placeOverlays(listBottom: container.convert(CGPoint(x: 0, y: bottomY), from: view).y) else { return nil }
                return view.convert(rect, from: container)
            }
            list.updateBottomControls(size: list.frame.size, transition: .immediate)
        }
        let displayed = navigation.controller
        updateContainer(displayed)
        for page in navigation.stack.reversed() where page !== displayed { updateContainer(page) }
        if settings.isLoaded() {
            var insets = tabController.controller.containerContentInsets
            insets.bottom += tabController.current === settings ? CGFloat(shell?.currentState["settingsInset"]?.asDouble ?? 0) : tabController.contentBottomInset
            settings.updateContainerContentInsets(insets, transition: .immediate)
        }
    }

    private func attach() {
        guard !attached else { return }
        attached = true
        contacts.applyAppearOnLoad = false
        contacts._frameRect = bounds
        tabController.controller._frameRect = bounds
        navigation._frameRect = bounds
        let context = self.context
        observeTabs()

        let refreshOverlays: () -> Void = { [weak self] in self?.updateChatListBottomOverlays() }
        if !context.isSupport {
            updateChrome = MainShellOverlay(context: context, id: "main.update", hitTarget: "install-update")
            updateChrome?.changed = refreshOverlays
        }
        navigation.controllerDidChange = { [weak self] in refreshOverlays() }
        connectingChrome = MainShellOverlay(context: context, id: "main.connecting", hitTarget: "connecting")
        connectingChrome?.changed = refreshOverlays

        showsAIAssistantTab = AIAssistantService.shared.isAssistantTabVisible
        let showsContactsSlot = showsAIAssistantTab || context.sharedContext.baseSettings.showContactsTab
        tabController.didChangeTabs = { [weak self] in self?.updateTabAccessibility() }
        news.revealReader = { [weak self] in
            guard let self else { return false }
            self.newsNavigationGeneration += 1
            return self.showNewsReader()
        }
        tabSlots.install(showsNews: isNewsFeedEnabled(context: context), showsContactsSlot: showsContactsSlot)
        refreshPluginTabs()
        tabController.allowsTabReordering = true
        tabController.didReorderTabs = { [weak self] in self?.tabSlots.saveOrder() }

        tabController.installChrome(context: context, menus: tabMenus)
        tabController.updateLocalizationAndTheme(theme: theme)

        subscriptions.add((chatPage.ready.get() |> deliverOnMainQueue).start(next: { [weak self] ready in
            self?.shell?.set("listReady", .bool(ready))
        }))
        subscriptions.add(appearanceSignal.start(next: { [weak self] value in
            self?.updateLocalizationAndTheme(theme: value.presentation)
        }))

        NotificationCenter.default.addObserver(self, selector: #selector(skinChanged), name: LoomSkinHost.changed, object: nil)
        refreshSplitLayout()
        subscriptions.add(context.layoutValue.start(next: { [weak self] state in
            guard let self else { return }
            if state == .dual, let width = self.skinSidebarWidth { self.applySidebarWidth(width) }
            self.tabController.hideTabView(self.tabBarHidden(state))
            if state == .minimisize { self.tabController.select(index: self.chatIndex) }
            self.updateNewsReader()
            self.resize()
        }))

        tabController.didChangedIndex = { [weak self] index in
            self?.updateTabNavigation(index)
            self?.updateTabBarVisibility()
            self?.updateChatListBottomOverlays()
            self?.recordTabUsage()
        }
    }

    private func recordTabUsage() {
        let current = tabController.current
        let features: [(LoomScreenHost, String)] = [(settings, "Settings"), (phoneCalls, "Calls"), (contacts, "Contacts"), (news.controller, "News")]
        if let feature = features.first(where: { $0.0 === current })?.1 { LocalAgentUsageCollector.shared.recordFeature(feature) }
    }

    func prepareControllers() {
        NewsTraceMonitor.installAtLaunch()
        chatPage.loadViewIfNeeded(bounds)
        news.preload()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.prewarmNews() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.625) { [weak self] in self?.prewarmSettings() }
    }

    private func prewarmSettings() {
        NewsIdlePasses.run("settings", [{ [weak self] in
            guard let self else { return }
            self.settings.loadViewIfNeeded(self.bounds)
        }, { [weak self] in
            guard let self else { return }
            PeerCallChromePrewarm.warmOnce(dark: theme.colors.isDark, environment: self.context.loomUI)
        }])
    }

    private func prewarmNews() {
        guard isNewsFeedEnabled(context: context), tabController.current !== news.controller else { return }
        news.prewarm(bounds: bounds, readerPane: { [weak self] in
            guard let self, self.allowsNewsReader else { return nil }
            return self.context.bindings.rootNavigation().frame.size
        }, stillHidden: { [weak self] in
            guard let self else { return false }
            return self.tabController.current !== self.news.controller
        })
    }

    private lazy var aiAssistantTab: LoomScreenHost? = {
        let controller = LoomScreens.controller("ai.sidebar", context: context, state: ["tabChrome": true]) as? LoomScreenHost
        controller?._frameRect = self.root._frameRect
        return controller
    }()

    private func makeAIAssistantTab(_ controller: LoomScreenHost) -> TabAnimatedItem {
        let size = theme.icons[.tab_contacts].backingSize
        let icons = AIAssistantChats.tabIcons(size: size)
        tabMenus.setBadgeCount(AIAssistantChats.shared(context: context).unread, for: controller)
        return TabAnimatedItem(.images(icons?.normal ?? theme.icons[.tab_contacts], icons?.selected ?? theme.icons[.tab_contacts_active]), controller: controller, menuHandler: { [weak self] event in
            self?.showAIAssistantTabMenu(event)
        })
    }

    private var showsAIAssistantTab: Bool = false

    private var pendingContactsTab: (showAssistant: Bool, showContacts: Bool)?

    private func updateContactsTab(showAssistant: Bool, showContacts: Bool) {
        guard showAssistant, !showsAIAssistantTab else {
            pendingContactsTab = nil
            applyContactsTab(showAssistant: showAssistant, showContacts: showContacts)
            return
        }
        let scheduled = pendingContactsTab != nil
        pendingContactsTab = (showAssistant, showContacts)
        guard !scheduled else { return }
        performAfterNextFrameCommit { [weak self] in
            guard let self, let pending = self.pendingContactsTab else { return }
            self.pendingContactsTab = nil
            self.applyContactsTab(showAssistant: pending.showAssistant, showContacts: pending.showContacts)
        }
    }

    private func applyContactsTab(showAssistant: Bool, showContacts: Bool) {
        if showAssistant != showsAIAssistantTab {
            tabSlots.setVisible(.contacts, false)
            showsAIAssistantTab = showAssistant
        }
        tabSlots.setVisible(.contacts, showAssistant || showContacts)
    }

    private func controller(for tab: MainTab) -> LoomScreenHost {
        switch tab {
        case .contacts: return showsAIAssistantTab ? (aiAssistantTab ?? contacts) : contacts
        case .calls: return phoneCalls
        case .chats: return navigation
        case .news: return news.controller
        case .settings: return settings
        }
    }

    private func makeTab(_ tab: MainTab) -> TabAnimatedItem {
        switch tab {
        case .contacts:
            if showsAIAssistantTab, let aiAssistantTab { return makeAIAssistantTab(aiAssistantTab) }
            return TabAnimatedItem(.sticker(.tab_contacts), controller: contacts)
        case .calls: return TabAnimatedItem(.sticker(.tab_calls), controller: phoneCalls)
        case .chats:
            return TabAnimatedItem(chats: context, controller: navigation, menuHandler: { [weak self] event in
                self?.showFastChatSettings(event)
            })
        case .news:
            return TabAnimatedItem(.sticker(.tab_news), controller: news.controller)
        case .settings:
            return TabAnimatedItem(settings: context, controller: settings, menuHandler: { [weak self] event in
                self?.showFastSettings(event)
            })
        }
    }

    private var pluginTabs: [String: LoomScreenHost] = [:]

    func refreshPluginTabs() {
        guard tabSlots.isInstalled else { return }
        let items = TelegramLoomPlugins.tabItems(context)
        let keys = items.map { $0.pluginID + ":" + $0.entryID }
        for (key, controller) in pluginTabs where !keys.contains(key) {
            if tabController.current === controller, let chats = tabSlots.index(of: .chats) { tabController.select(index: chats) }
            if let index = tabController.index(of: controller) { tabController.remove(at: index) }
            PluginMount.binding(controller)?.release()
            pluginTabs[key] = nil
        }
        for item in items {
            let key = item.pluginID + ":" + item.entryID
            guard pluginTabs[key] == nil, let controller = LoomScreens.controller("plugin.mount", context: context, native: ["mount": PluginMount(context, item: item)]) as? LoomScreenController else { continue }
            controller._frameRect = bounds
            let tab = TabAnimatedItem(.symbol(item.symbolName), controller: controller)
            tab.accessibilityTitle = item.title
            tabController.insert(tab: tab, at: tabSlots.index(of: .settings) ?? tabController.count)
            pluginTabs[key] = controller
        }
    }

    func selectPluginTab(_ key: String) -> Bool {
        guard let controller = pluginTabs[key], let index = tabController.index(of: controller) else { return false }
        tabController.select(index: index)
        return true
    }

    private func observeTabs() {
        tabController.navigationController = navigation
        (root as? LoomScreenController)?.observeNavigation(context.bindings.rootNavigation())
                
        let settings = baseAppSettings(accountManager: context.sharedContext.accountManager)
        let assistantShown = AIAssistantService.shared.assistantTabVisibility
        subscriptions.add((combineLatest(settings, assistantShown) |> deliverOnMainQueue).start(next: { [weak self] settings, showAssistant in
            guard let self else { return }
            self.updateContactsTab(showAssistant: showAssistant, showContacts: settings.showContactsTab)
            self.tabSlots.setVisible(.calls, settings.showCallsTab)
        }))

        subscriptions.add((newsFeedEnabled(context: context) |> deliverOnMainQueue).start(next: { [weak self] show in
            guard let self else { return }
            self.tabSlots.setVisible(.news, show)
            self.news.updateFeedAccess(show)
            self.newsFeed?.updateFeedAccess(show)
        }))
    }
    
    private func _showFastChatSettings(_ event: PlatformInputEvent, unreadCount: Int32, excluded: Int32) {
        let context = self.context
        guard self.tabController.current == navigation else { return }
        _ = tabMenus.show("chats", facts: ["unread": .int(Int(unreadCount)), "excluded": .int(Int(excluded))], event: event, context: context) { id in
            guard id.asString == "readAll" else { return }
            LoomAppUI.ask(L.chatList.popoverConfirm, for: context.window) { answer in
                guard answer.ok else { return }
                let hiddenPeerIds = HiddenChatsContext.context(for: context.account).current.hiddenPeerIds
                let predicate: ChatListFilterPredicate? = hiddenPeerIds.isEmpty ? nil : ChatListFilterPredicate(includePeerIds: [], excludePeerIds: hiddenPeerIds, pinnedPeerIds: [], messageCounterKind: nil, includeAdditionalPeerGroupIds: [], include: { _, _, _, _, _ in true })
                _ = context.engine.messages.markAllChatsAsReadInteractively(items: [(.root, predicate), (.archive, predicate)]).start()
            }
        }
    }

    private let tabMenus = MainTabBarMenus()

    private func showAIAssistantTabMenu(_ event: PlatformInputEvent) {
        let chats = AIAssistantChats.shared(context: context)
        _ = tabMenus.show("ai", facts: ["unread": .int(Int(chats.totalUnread))], event: event, context: context) { id in
            if id.asString == "readAll" { chats.markAllRead() }
        }
    }

    private func showFastChatSettings(_ event: PlatformInputEvent) {
        
        let context = self.context
        let hiddenPeerIds = HiddenChatsContext.context(for: context.account).current.hiddenPeerIds
        let hidden = excludedUnreadCounts(account: context.account, peerIds: hiddenPeerIds) |> take(1)
        let total = context.engine.data.get(TelegramEngine.EngineData.Item.Messages.TotalReadCounters())
        _ = (combineLatest(total, hidden) |> deliverOnMainQueue).start(next: { [weak self] counters, hidden in
            let unread = counters._asCounters().absoluteCounters.values.reduce(Int32(0)) { $0 + $1.messageCount }
            self?._showFastChatSettings(event, unreadCount: unread, excluded: hidden.reduce(0) { $0 + $1.count })
        })
    }
    private let settingsDisposable = MetaDisposable()
    private func showFastSettings(_ event: PlatformInputEvent) {
        let shared = context.sharedContext
        let passcode = shared.accountManager.transaction { transaction -> Bool in
            if case .none = transaction.getAccessChallengeData() { return false }
            return true
        }
        let settings = appNotificationSettings(accountManager: shared.accountManager) |> take(1)
        let accounts = shared.activeAccountsWithInfo |> take(1) |> mapToSignal { value -> Signal<([AccountWithInfo], [AccountRecordId: Int32]), NoError> in
            let accounts = value.accounts
            guard !accounts.isEmpty else { return .single(([], [:])) }
            return combineLatest(accounts.map { info in
                accountBadgeCount(info.account, sharedContext: shared) |> take(1) |> map { (info.account.id, $0) }
            }) |> map { (accounts, Dictionary($0, uniquingKeysWith: { first, _ in first })) }
        }
        settingsDisposable.set((combineLatest(passcode, settings, accounts) |> deliverOnMainQueue).start(next: { [weak self] passcode, settings, counts in
            self?.presentSettingsMenu(event, accounts: counts.0, passcode: passcode, muted: settings.muteUntil >= Int32(Date().timeIntervalSince1970), unread: counts.1)
        }))
    }

    private func presentSettingsMenu(_ event: PlatformInputEvent, accounts: [AccountWithInfo], passcode: Bool, muted: Bool, unread: [AccountRecordId: Int32]) {
        let context = self.context
        let facts: [String: Value] = [
            "support": .bool(context.isSupport),
            "current": .string(String(context.account.id.int64)),
            "privateSpace": .bool(HiddenChatsContext.context(for: context.account).isPrivate),
            "accounts": .list(accounts.map { MainTabBarMenus.accountFacts($0, unread: unread) }),
            "passcode": .bool(passcode),
            "dark": .bool(theme.colors.isDark),
            "muted": .bool(muted),
        ]
        _ = tabMenus.show("settings", facts: facts, accounts: accounts, event: event, context: context) { [weak self] id in
            switch id.asString {
            case "leave":
                HiddenChatsCoordinator.shared.leaveAll(animated: true)
            case "setPasscode":
                guard let self else { return }
                self.tabController.select(index: self.settingsIndex)
                LoomScreens.open("settings.passcode_settings", context: self.context, presentation: .push)
            case "lock":
                context.window.sendKeyEvent(KeyboardKey.L, modifierFlags: [.command])
            case "toggleDark":
                toggleDarkMode(context: context)
            case "toggleMute":
                let time = Int32(Date().timeIntervalSince1970 + 2 * 60 * 60)
                _ = updateInAppNotificationSettingsInteractively(accountManager: context.sharedContext.accountManager, {$0.withUpdatedMuteUntil(muted ? 0 : time)}).start()
            default:
                guard let pair = id.asList, pair.count == 2, let raw = pair[1].asString.flatMap(Int64.init), let account = accounts.first(where: { $0.account.id.int64 == raw && $0.account.id != context.account.id }) else { return }
                context.sharedContext.switchToAccount(id: account.account.id, action: nil)
            }
        }
    }
    private var previousTheme:TelegramPresentationTheme?
    private var previousIconColor:PlatformColor?
    private func updateLocalizationAndTheme(theme presentation: PresentationTheme) {
        tabController.updateLocalizationAndTheme(theme: presentation)
        if !tabController.isEmpty && (previousTheme?.colors != theme.colors ||  previousIconColor != theme.colors.accentIcon) {
            if showsAIAssistantTab, let index = tabController.index(of: controller(for: .contacts)) {
                tabController.replace(tab: makeTab(.contacts), at: index)
            }
        }
        self.previousTheme = theme
        self.previousIconColor = theme.colors.accentIcon
        updateTabAccessibility()
        tabController.controller.view.needsLayout = true
    }

    private func updateTabAccessibility() {
        let ids = (0 ..< tabController.count).map { Value.string(tabController.tabIdentifier(at: $0)) }
        shell?.handle("titles", [.list(ids), .bool(showsAIAssistantTab)])
    }

    private func applyTabLabels(_ labels: [Value]) {
        for (index, label) in labels.prefix(tabController.count).enumerated() {
            let tab = tabController.tab(at: index)
            guard let title = label.asString ?? tab.accessibilityTitle else { continue }
            tab.accessibilityTitle = title
        }
    }

    private weak var previousTabController: LoomScreenHost?
    private weak var settingsReturnController: LoomScreenHost?
    private weak var settingsReturnTab: LoomScreenHost?
    private weak var settingsEntry: LoomScreenHost?
    private weak var newsReaderEntry: LoomScreenHost?
    private weak var newsReturnController: LoomScreenHost?
    private weak var newsReturnTab: LoomScreenHost?
    private var newsNavigationGeneration = 0
    var entertainmentSidebarNavigationChanged: (() -> Void)?

    private var canShowNewsReader: Bool { tabController.current === news.controller && allowsNewsReader }

    private var allowsNewsReader: Bool { context.layout == .dual || context.layout == .triple }

    private func updateNewsReader() {
        if canShowNewsReader {
            if newsReaderEntry == nil { _ = showNewsReader() }
        } else { dismissNewsReader(keepsReader: allowsNewsReader) }
    }

    private func showNewsReader() -> Bool {
        guard canShowNewsReader else { return false }
        let navigation = context.bindings.rootNavigation()
        news.setReaderShown(true); let current = navigation.stack.first { $0 === newsReaderEntry }
        if current == nil { news.showReader(paneWidth: navigation.frame.width) }
        guard let entry = current ?? news.readerScreen else { return false }
        newsReaderEntry = entry
        if let index = navigation.stack.firstIndex(of: entry) {
            if navigation.controller !== entry { navigation.to(index: index) }
            return true
        }
        newsReturnController = navigation.controller
        navigation.push(entry, false, while: { [weak self, weak entry] in
            guard let self, let entry else { return false }
            return self.canShowNewsReader && self.newsReaderEntry === entry
        })
        news.attachReader()
        return true
    }

    private func dismissNewsReader(keepsReader: Bool) {
        let entry = newsReaderEntry
        newsReaderEntry = nil
        newsReturnController = nil
        if keepsReader { news.setReaderShown(false) }
        else { news.dismissReader() }
        guard let entry else { return }
        let navigation = context.bindings.rootNavigation()
        if let index = navigation.stack.firstIndex(of: entry), index > 0 { navigation.to(index: index - 1) }
    }

    func newsChannelNavigationGuard() -> (() -> Bool)? {
        guard canShowNewsReader, let entry = newsReaderEntry,
              context.bindings.rootNavigation().stack.firstIndex(of: entry) != nil else { return nil }
        newsNavigationGeneration += 1
        let generation = newsNavigationGeneration
        return { [weak self, weak entry] in
            guard let self, let entry else { return false }
            return self.canShowNewsReader && self.newsReaderEntry === entry
                && self.newsNavigationGeneration == generation
                && self.context.bindings.rootNavigation().stack.firstIndex(of: entry) != nil
        }
    }

    private func navigationWillChangeController() {
        defer { entertainmentSidebarNavigationChanged?() }
        let navigation = context.bindings.rootNavigation()
        if let feed = newsFeed, !navigation.stack.contains(where: { $0 === feed.controller }) { newsFeed = nil }
        if canShowNewsReader, navigation.controller === newsReturnController,
           !navigation.stack.contains(where: { $0 === newsReaderEntry }) {
            tabController.select(index: newsReturnTab.flatMap { tabController.index(of: $0) } ?? chatIndex)
            return
        }
        shell?.handle("settingsNavigation", [.bool(tabController.current === settings), .bool(settingsReturnController != nil), .bool(navigation.controller === settingsReturnController), .bool(settingsEntry.flatMap { navigation.stack.firstIndex(of: $0) } != nil)])
    }

    private func forgetSidebar() {
        settingsReturnController = nil
        settingsReturnTab = nil
        settingsEntry = nil
    }

    private func returnSidebar() {
        let sidebar = settingsReturnTab
        forgetSidebar()
        let index = (0 ..< tabController.count).first(where: { tabController.tab(at: $0).controller === sidebar }) ?? chatIndex
        previousTabController = tabController.tab(at: index).controller
        tabController.select(index: index)
    }

    private func updateTabNavigation(_ index: Int) {
        let entered = tabController.tab(at: index).controller
        if entered === news.controller {
            newsReturnTab = previousTabController
        } else if previousTabController === news.controller {
            dismissNewsReader(keepsReader: allowsNewsReader)
            newsReturnTab = nil
        }
        let isSettings = entered === settings
        
        let navigation = context.bindings.rootNavigation()

        if previousTabController === settings || isSettings {
            if isSettings && context.layout != .single {
                let returnController = navigation.stack.last { !$0.removeAfterDisapper && $0.stake.keepLeft == 0 }
                let entry = LoomScreens.controller("settings.general", context: context) as? LoomScreenHost
                settingsReturnController = returnController
                settingsReturnTab = previousTabController ?? self.navigation
                if let entry {
                    settingsEntry = entry
                    navigation.push(entry, false)
                }
            } else {
                forgetSidebar()
                if let index = navigation.stack.lastIndex(where: { controller in
                    (ChatController.binding(controller) != nil) || (PeerInfoSession.binding(controller) != nil) || (controller as? LoomScreenController)?.screenId == "channel.admins" || isEmptyChatPane(controller)
                }) { navigation.to(index: index) }
            }
        }
        updateAIAssistantChat(entering: showsAIAssistantTab && entered === aiAssistantTab, leaving: showsAIAssistantTab && previousTabController != nil && previousTabController === aiAssistantTab && entered !== aiAssistantTab)
        self.previousTabController = entered
        updateNewsReader()
    }

    private var previousLocation: ChatLocation?
    private let aiAssistantRestoreDisposable = MetaDisposable()

    private func updateAIAssistantChat(entering: Bool, leaving: Bool) {
        let navigation = context.bindings.rootNavigation()
        let chat = ChatController.binding(navigation.controller)
        let isAssistantChat = (chat?.mode.customChatContents as? AIAssistantChatContents) != nil
        if entering {
            guard context.layout != .single else { return }
            let historyChat: ChatLocation?
            if let chat, case .history = chat.mode {
                historyChat = chat.chatLocation
            } else { historyChat = nil }
            if !isAssistantChat { previousLocation = historyChat }
            shell?.handle("assistantEntered", [.bool(isAssistantChat), .bool(historyChat != nil), .bool(isEmptyChatPane(navigation.controller))])
            let chats = AIAssistantChats.shared(context: context)
            if let picked = chats.tabPick, chats.store.conversation(picked) != nil {
                chats.open(picked)
            } else {
                chats.tabPick = nil
                chats.newChat()
            }
        } else if leaving {
            if !isAssistantChat { AIAssistantChats.shared(context: context).tabPick = nil }
            shell?.handle("assistantLeft", [.bool(isAssistantChat)])
            defer { previousLocation = nil }
            switch shell?.loomView?.runtime.value(of: "assistantAction")?.asString {
            case "chat":
                guard let location = previousLocation else { return }
                let assistantChat = navigation.controller
                aiAssistantRestoreDisposable.set(nil)
                navigateToChat(navigation: navigation, context: context, chatLocation: location, animated: false, present: { [weak self, weak assistantChat] navigation, restored in
                    guard let self, let assistantChat else { return }
                    self.landRestoredChat(restored, replacing: assistantChat, in: navigation, isReady: false)
                })
            case "close": navigation.close()
            default: break
            }
        }
    }

    private func landRestoredChat(_ restored: LoomScreenHost, replacing assistantChat: LoomScreenHost, in navigation: LoomNavigationHost, isReady: Bool) {
        let index = navigation.stack.firstIndex(of: assistantChat)
        shell?.handle("restoreChat", [.bool(navigation.controller === assistantChat), .bool(index != nil), .bool(isReady)])
        switch shell?.loomView?.runtime.value(of: "restoredChat")?.asString {
        case "push":
            navigation.push(restored, false)
        case "wait":
            restored.navigationController = navigation
            restored.loadViewIfNeeded(navigation.bounds)
            aiAssistantRestoreDisposable.set((restored.ready.get() |> filter { $0 } |> take(1) |> deliverOnMainQueue).start(next: { [weak self, weak navigation, weak assistantChat] _ in
                guard let self, let navigation, let assistantChat else { return }
                self.landRestoredChat(restored, replacing: assistantChat, in: navigation, isReady: true)
            }))
        case "insert":
            guard let index else { return }
            navigation.stackInsert(restored, at: index)
            navigation.removeImmediately(assistantChat, upNext: false)
            if newsReturnController === assistantChat { newsReturnController = restored }
            if settingsReturnController === assistantChat { settingsReturnController = restored }
        default: break
        }
    }

    private var activeList: ChatListSession? {
        let top = navigation.controller
        return ChatListSession.binding(MainTabContainerHost.active(in: top) ?? top) as? ChatListSession
    }

    func focusSearch(animated: Bool, text: String? = nil) {
        shell?.handle("routeSearch", [.bool(context.layout == .minimisize), .bool(context.layout == .single), .int(context.bindings.rootNavigation().stack.count), .bool(animated), text.map(Value.string) ?? .null])
    }

    private var cachedSearch: CachedSearchMessages?

    func globalSearch(_ query: String, peerId: PeerId?, cached: CachedSearchMessages?) {
        cachedSearch = cached
        shell?.handle("globalSearch", [.string(query), peerId.map { .string(String($0.toInt64())) } ?? .null])
    }

    func makeDownloadSearch() { shell?.handle("routeChat", [.bool(tabController.current === navigation), .null, .bool(false)]) }

    private func forwardAppearance(_ notify: (LoomScreenHost) -> Void) {
        notify(navigation)
        if let current = tabController.current { notify(current) }
    }

    var chatIndex: Int { return tabController.index(of: navigation) ?? 0 }

    var settingsIndex: Int { return tabController.index(of: settings) ?? 0 }

    func openChat(_ index: Int, force: Bool = false) { shell?.handle("routeChat", [.bool(tabController.current === navigation), .int(index), .bool(force)]) }

    func showPreferences() { shell?.handle("requestTab", [.string("settings"), .int(settingsIndex), .bool(context.layout == .minimisize)]) }

    func showCalls() {
        guard !presentSeparately(phoneCalls) else { return }
        shell?.handle("requestTab", [.string("calls"), tabController.index(of: phoneCalls).map(Value.int) ?? .null, .bool(context.layout == .minimisize)])
    }

    func showContacts() {
        guard !presentSeparately(contacts) else { return }
        if let index = tabController.index(of: contacts) { tabController.select(index: index) }
        else { context.bindings.rootNavigation().push(PeerListSession(context, isContacts: true, searchOptions: [.chats]).makePage()) }
    }

    private var presentationTabs: [(id: String, tab: LoomScreenHost)] {
        [("settings.root", settings), ("contacts.list", contacts), ("calls.recent", phoneCalls)]
    }
    var presentationHost: LoomSkinHost.SkinPresentationHost {
        let tabs = presentationTabs, container = tabController
        func index(_ id: String) -> Int? { tabs.first { $0.id == id }.flatMap { container.index(of: $0.tab) } }
        return (activeTab: tabs.first { $0.tab === container.current }?.id, hasTab: { index($0) != nil },
                selectTab: { id in if let i = index(id) { container.select(index: i) } },
                selectDefaultTab: { [weak self] in
                    if let self, container.current !== self.navigation, container.current !== self.news.controller { self.showChatList() }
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

    var hasNewsTab: Bool { tabController.index(of: news.controller) != nil }
    private var newsFeed: NewsPaneSession<AccountContext>?
    func showNews(inChatPane: Bool) {
        guard let index = tabController.index(of: news.controller) else { return }
        guard inChatPane else { return tabController.select(index: index) }
        if tabController.current !== navigation { showChatList() }
        let root = context.bindings.rootNavigation(), feed = newsFeed ?? news.makeStandaloneFeed()
        newsFeed = feed
        guard root.controller !== feed.controller else { return }
        if let index = root.stack.firstIndex(of: feed.controller) { root.to(index: index) } else { root.push(feed.controller, clearStack: true) }
    }

    func showChatList() { self.tabController.select(index: self.chatIndex) }

    func isCanMinimisize() -> Bool { tabController.current === navigation || tabController.current === news.controller || tabController.current === settings }

    init(_ context: AccountContext) {
        self.context = context
        self.chatList = ChatListSession(context, mode: .plain)
        self.chatPage = chatList.makePage()
        self.contacts = LoomNavigationHost(PeerListSession(context, isContacts: true, searchOptions: [.chats]).makePage(), context.window)
        self.settings = LoomScreens.controller("settings.root", context: context) as? LoomScreenHost ?? LoomScreenHost()
        self.phoneCalls = LoomScreens.controller("calls.recent", context: context) as? LoomScreenHost ?? LoomScreenHost()
        self.news = NewsPaneSession(context)
        self.navigation = LoomNavigationHost(self.chatPage, context.window)

        super.init()
        tabController.presentSeparately = { [weak self] controller in self?.presentSeparately(controller) ?? false }

    }

    deinit {
        subscriptions.dispose()
        aiAssistantRestoreDisposable.dispose()
        settingsDisposable.dispose()
    }
}
