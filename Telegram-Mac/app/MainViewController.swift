import Cocoa
import Localization
import TGUIKit
import TelegramCore
import HiddenChats
import InAppSettings
import Postbox
import SwiftSignalKit
import KeyboardKey
import NewsUI
import AIAssistantUI
import LocalAgent
import ChatListUI
import CallsUI
import PrivateCallScreen
import InputDataUI
import FoundationUtils
import PasscodeUI
import SettingsUI
import TelegramContext
import AlertsUI
import LocalAnimations
import TelegramTheme
import TelegramUtils

typealias AccountViewController = SettingsUI.AccountViewController<AccountContext>

#if !APP_STORE
import Sparkle
#endif

#if APP_STORE
func storeUpdateAvailability() -> Signal<Bool, NoError> {
    Signal { subscriber in
        let interval = Signal<Void, NoError>.single(Void())
        |> then(.single(Void()) |> delay(24 * 60 * 60, queue: .mainQueue()))
        |> restart
        return interval.start(next: {
            checkForAppstoreUpdate { available in
                subscriber.putNext(available)
            }
        })
    }
}

private func makeStoreMainUpdateContext() -> MainUpdateContext {
    let dismissed = ValuePipe<MainUpdatePhase>()
    let status = Signal<MainUpdatePhase, NoError> { subscriber in
        subscriber.putNext(.unavailable)
        let disposables = DisposableSet()
        disposables.add(dismissed.signal().start(next: { subscriber.putNext($0) }))
        disposables.add(storeUpdateAvailability().start(next: { available in
            subscriber.putNext(available ? .ready : .unavailable)
        }))
        return disposables
    }
    return MainUpdateContext(status: status, install: {
        execute(inapp: inAppLink.external(link: itunesAppLink, false))
        dismissed.putNext(.unavailable)
    }, agesUpdate: false)
}
#endif

final class MainController_View: View {
    private let contentView = View()
    private var backdrop: MainShellBackdrop?

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)

        self.layer?.masksToBounds = false
        self.backgroundColor = .clear

        contentView.backgroundColor = .clear
        contentView.layer?.masksToBounds = true
        addSubview(contentView)
    }

    func installBackdrop(_ backdrop: MainShellBackdrop) {
        backdrop.frame = bounds
        addSubview(backdrop, positioned: .below, relativeTo: contentView)
        self.backdrop = backdrop
        backdrop.update(cornerRadius: 0)
    }

    func addContentView(_ view: NSView) {
        contentView.addSubview(view)
    }

    override func accessibilityChildren() -> [Any]? {
        guard TGUIKitAccessibility.isEnabled else {
            return super.accessibilityChildren()
        }
        let base: [NSView] = backdrop.map { [$0, contentView] } ?? [contentView]
        var content = NSAccessibility.unignoredChildren(from: base)
        let overlays = NSAccessibility.unignoredChildren(from: subviews.filter { view in !base.contains(where: { $0 === view }) })
        func frame(_ element: Any) -> CGRect {
            return (element as? NSAccessibilityProtocol)?.accessibilityFrame() ?? .zero
        }
        let overlayTop = overlays.map { frame($0).minY }.min() ?? 0
        let bottomTabs = content.indices
            .filter { (content[$0] as? NSAccessibilityProtocol)?.accessibilityRole() == .tabGroup && frame(content[$0]).maxY <= overlayTop + 1 }
            .min { frame(content[$0]).minY < frame(content[$1]).minY }
        content.insert(contentsOf: overlays, at: bottomTabs ?? content.count)
        return content
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        updateLayout(size: bounds.size, transition: .immediate)
    }

    func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        if let backdrop {
            transition.updateFrame(view: backdrop, frame: CGRect(origin: .zero, size: size))
        }
        transition.updateFrame(view: contentView, frame: CGRect(origin: .zero, size: size))
    }
}

func performAfterNextFrameCommit(_ work: @escaping () -> Void) {
    guard let observer = CFRunLoopObserverCreateWithHandler(kCFAllocatorDefault, CFRunLoopActivity.beforeWaiting.rawValue, false, CFIndex.max, { _, _ in
        DispatchQueue.main.async(execute: work)
    }) else {
        DispatchQueue.main.async(execute: work)
        return
    }
    CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
}

class MainViewController: TelegramGenericViewController<MainController_View> {

    private lazy var tabSlots = MainTabSlots(container: tabController, order: MainTabOrder(), controller: { [weak self] in
        self?.controller(for: $0)
    }, makeTab: { [weak self] in
        self?.makeTab($0)
    })

    let chatList: ChatListController
    let navigation: NavigationViewController
    let tabController: MainTabContainerHost = makeMainTabContainer()

    override var agentScreen: AgentScreen {
        return tabController.current?.agentScreen ?? super.agentScreen
    }
    let contacts:NavigationViewController
    let settings:AccountViewController
    private let phoneCalls: ViewController
    private let news: NewsController<AccountContext>
    private let layoutDisposable:MetaDisposable = MetaDisposable()
    private let connectingStatusDisposable = MetaDisposable()
    private var connectingChrome: MainConnectingStatusChrome?
    private var updateChrome: MainUpdateChrome?
    private func layoutUpdateOverlay(_ state: SplitViewState, parentSize: NSSize) {
        updateChrome?.updateLayout(compact: state == .minimisize, parentSize: parentSize)
    }

    override var containerCornerRadius: CGFloat {
        return 0
    }

    override func initializer() -> MainController_View {
        return MainController_View(frame: _frameRect)
    }

    override var backdorColor: NSColor {
        return .clear
    }

    override func viewDidResized(_ size: NSSize) {
        super.viewDidResized(size)
        self.genericView.updateLayout(size: bounds.size, transition: .immediate)
        tabController.view.frame = bounds
        self.navigation.frame = bounds
        self.contacts.frame = bounds
        layoutUpdateOverlay(context.layout, parentSize: size)
        layoutConnectingStatusView()
        updateChatListBottomOverlays()
    }

    private func updateButtonBottomY(_ bottomY: CGFloat) -> CGFloat {
        guard context.layout == .minimisize else { return bottomY }
        guard let connectingChrome, connectingChrome.isShowingStatus else { return bottomY }
        return min(bottomY, connectingChrome.pillMinY)
    }

    private func updateChatListBottomOverlays() {
        guard let updateView = updateChrome else { return }
        let activeController = tabController.current === navigation ? navigation.controller : nil
        if activeController?.isLoaded() != true || !(activeController?.view is PeerListContainerView) {
            let footer: CGFloat = showsAIAssistantTab && tabController.current != nil && tabController.current === aiAssistantTab ? AIAssistantChats.tabFooterHeight : 0
            let bottom = updateButtonBottomY(bounds.height - tabController.contentBottomInset - footer)
            updateView.setFrameOrigin(NSMakePoint(updateView.frame.minX, bottom - updateView.frame.height - 12))
        }
        let updateContainer: (ViewController) -> Void = { [weak self, updateView] controller in
            guard controller.isLoaded(), let listView = controller.view as? PeerListContainerView else {
                return
            }
            listView.layoutBottomOverlay = { [weak self, weak listView, weak updateView] bottomY, transition in
                guard let self, self.tabController.current === self.navigation, self.navigation.controller.view === listView,
                      let listView, let updateView, !updateView.isHidden, let container = updateView.superview, listView.isDescendant(of: container) else {
                    return nil
                }
                let gap: CGFloat = 12
                let bottom = self.updateButtonBottomY(container.convert(NSMakePoint(0, bottomY), from: listView).y)
                var rect = updateView.frame
                rect.origin.y = bottom - rect.height - gap
                if rect != updateView.frame {
                    transition.updateFrame(view: updateView, frame: rect)
                }
                return listView.convert(rect, from: container)
            }
            listView.updateBottomControls(size: listView.frame.size, transition: .immediate)
        }
        updateContainer(navigation.controller)
        navigation.enumerateControllers { controller, _ in
            updateContainer(controller)
            return false
        }
        updateSettingsBottomInset(updateView: updateView)
    }

    private func updateSettingsBottomInset(updateView: NSView) {
        guard settings.isLoaded() else { return }
        var insets = tabController.containerContentInsets
        insets.bottom += tabController.contentBottomInset
        let settingsView = settings.view
        if tabController.current === settings, !updateView.isHidden, let container = updateView.superview, settingsView.isDescendant(of: container) {
            let rect = settingsView.convert(updateView.frame, from: container)
            if rect.intersects(settingsView.bounds) {
                let buttonTop = settingsView.isFlipped ? rect.minY : settingsView.bounds.height - rect.maxY
                insets.bottom = max(insets.bottom, settingsView.bounds.height - buttonTop + 12)
            }
        }
        settings.updateContainerContentInsets(insets, transition: .immediate)
    }

    override var absorbsNavigationHeaderOverflow: Bool {
        return true
    }

    private func layoutConnectingStatusView() {
        guard let connectingChrome else { return }
        let origin = NSMakePoint(20, bounds.height - MainConnectingStatusChrome.pillHeight - tabController.contentBottomInset - 12)
        connectingChrome.place(pillOrigin: origin)
    }
    
    

    override func loadView() {
        
        
        self.contacts.applyAppearOnLoad = false
        self.contacts._frameRect = self._frameRect

        tabController._frameRect = self._frameRect
        self.navigation._frameRect = self._frameRect

        super.loadView()
        
        let context = self.context
        
        

        self.bar = .init(height: 0)
        self.tabController.bar = .init(height: 0)

        if let backdrop = makeMainShellBackdrop(context: context, cornerRadius: 0) {
            genericView.installBackdrop(backdrop)
        }
        genericView.addContentView(self.tabController.view)

        if !context.isSupport {
            #if APP_STORE
            updateChrome = makeMainUpdate(context: context, update: makeStoreMainUpdateContext())
            #else
            let sharedContext = context.sharedContext
            let status = appUpdateStateSignal |> map { state -> MainUpdatePhase in
                switch state.loadingState {
                case let .readyToInstall(item):
                    return item.isCritical ? .critical : .ready
                case .installing:
                    return .installing
                default:
                    return .unavailable
                }
            }
            updateChrome = makeMainUpdate(context: context, update: MainUpdateContext(status: status, install: {
                updateApplication(sharedContext: sharedContext)
            }))
            #endif
            if let updateChrome {
                addSubview(updateChrome)
                updateChrome.bottomOverlayChanged = { [weak self] in
                    self?.updateChatListBottomOverlays()
                }
            }
        }

        navigation.controllerDidChange = { [weak self] in
            self?.updateChatListBottomOverlays()
        }

        connectingChrome?.removeFromSuperview()
        connectingChrome = makeMainConnectingStatus(context: context)
        if let connectingChrome {
            addSubview(connectingChrome)
        }
        connectingStatusDisposable.set((context.networkStatusManager.statusSignal |> deliverOnMainQueue).start(next: { [weak self] status in
            guard let self = self else { return }
            self.connectingChrome?.update(status: status.map { MainConnectingStatus(text: $0.text, progress: $0.shouldAddProgress) })
            self.layoutConnectingStatusView()
            if self.context.layout == .minimisize {
                self.updateChatListBottomOverlays()
            }
        }))
                
        showsAIAssistantTab = AIAssistantService.shared.isAssistantTabVisible
        let showsContactsSlot = showsAIAssistantTab || context.sharedContext.baseSettings.showContactsTab
        tabController.didChangeTabs = { [weak self] in
            self?.updateTabAccessibility()
        }
        news.revealReader = { [weak self] in
            guard let self else { return false }
            self.newsNavigationGeneration += 1
            return self.showNewsReader()
        }
        tabSlots.install(showsNews: isNewsFeedEnabled(context: context), showsContactsSlot: showsContactsSlot)
        refreshPluginTabs()
        if let index = tabController.index(of: settings) {
            let control = tabController.control(for: index)
            control.set(handler: { [weak self] _ in
                guard let self, self.context.layout != .single else { return }
                settingsLoomScreen("settings.general").prewarmBundledDocument(ignoring: "settings.root")
            }, for: .Hover)
            control.set(handler: { [weak self] _ in
                guard let self, self.tabController.current !== self.settings else { return }
                settingsLoomScreen("settings.general").cancelBundledDocumentPrewarm(ignoring: "settings.root")
            }, for: .Normal)
        }
        tabController.allowsTabReordering = true
        tabController.didReorderTabs = { [weak self] in
            self?.saveTabOrder()
        }

        tabController.installChrome(context: context, menus: tabMenus)
        tabController.updateLocalizationAndTheme(theme: theme)

        self.ready.set(self.chatList.ready.get())
        
        
        
        layoutDisposable.set(context.layoutValue.start(next: { [weak self] state in
            guard let `self` = self else {
                return
            }
            self.tabController.hideTabView(state == .minimisize)
            if state == .minimisize {
                self.tabController.select(index: self.chatIndex)
            }
            self.updateNewsReader()
            self.layoutUpdateOverlay(state, parentSize: self.frame.size)
            self.layoutConnectingStatusView()
            self.updateChatListBottomOverlays()
        }))
        
        tabController.didChangedIndex = { [weak self] index in
            self?.updateTabNavigation(index)
            self?.updateChatListBottomOverlays()
            self?.recordTabUsage()
        }
    }

    private func recordTabUsage() {
        let current = tabController.current
        let features: [(ViewController, String)] = [(settings, "Settings"), (phoneCalls, "Calls"), (contacts, "Contacts"), (news, "News")]
        if let feature = features.first(where: { $0.0 === current })?.1 {
            LocalAgentUsageCollector.shared.recordFeature(feature)
        }
    }
    
    func prepareControllers() {
        NewsTraceMonitor.installAtLaunch()
        chatList.loadViewIfNeeded(bounds)
        news.preload()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.prewarmNews()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.625) { [weak self] in
            self?.prewarmSettings()
        }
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
        guard isNewsFeedEnabled(context: context), tabController.current !== news else { return }
        news.prewarm(bounds: bounds, readerPane: { [weak self] in
            guard let self, self.allowsNewsReader else { return nil }
            return self.context.bindings.rootNavigation().frame.size
        }, stillHidden: { [weak self] in
            guard let self else { return false }
            return self.tabController.current !== self.news
        })
    }

    private lazy var aiAssistantTab: ViewController? = {
        let controller = AIAssistantChats.shared(context: context).makeTabController()
        controller?._frameRect = self._frameRect
        return controller
    }()

    private func makeAIAssistantTab(_ controller: ViewController) -> TabItem {
        let size = theme.icons.tab_contacts.backingSize
        let icons = AIAssistantChats.tabIcons(size: size)
        tabMenus.setBadgeCount(AIAssistantChats.shared(context: context).unread, for: controller)
        return TabItem(image: icons?.normal ?? theme.icons.tab_contacts, selectedImage: icons?.selected ?? theme.icons.tab_contacts_active, controller: controller, longHoverHandler: { [weak self] control in
            self?.showAIAssistantTabMenu(control)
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

    private func controller(for tab: MainTab) -> ViewController {
        switch tab {
        case .contacts: return showsAIAssistantTab ? (aiAssistantTab ?? contacts) : contacts
        case .calls: return phoneCalls
        case .chats: return navigation
        case .news: return news
        case .settings: return settings
        }
    }

    private func makeTab(_ tab: MainTab) -> TabItem {
        switch tab {
        case .contacts:
            if showsAIAssistantTab, let aiAssistantTab {
                return makeAIAssistantTab(aiAssistantTab)
            }
            return TabAnimatedItem(.tab_contacts, image: theme.icons.tab_contacts, selectedImage: theme.icons.tab_contacts_active, controller: contacts)
        case .calls:
            return TabAnimatedItem(.tab_calls, image: theme.icons.tab_calls, selectedImage: theme.icons.tab_calls_active, controller: phoneCalls)
        case .chats:
            return TabBadgeItem(context, controller: navigation, image: theme.icons.tab_chats, selectedImage: theme.icons.tab_chats_active, longHoverHandler: { [weak self] control in
                self?.showFastChatSettings(control)
            })
        case .news:
            return TabAnimatedItem(.tab_news, image: newsTabIcon(theme.colors.grayIcon), selectedImage: newsTabIcon(theme.colors.accentIcon), controller: news)
        case .settings:
            return TabAllBadgeItem(context, image: theme.icons.tab_settings, selectedImage: theme.icons.tab_settings_active, controller: settings, longHoverHandler: { [weak self] control in
                self?.showFastSettings(control)
            })
        }
    }

    private var pluginTabs: [TelegramLoomPluginTabController] = []

    func refreshPluginTabs() {
        guard tabSlots.isInstalled else { return }
        let items = TelegramLoomPlugins.tabItems(context)
        let keys = items.map { $0.pluginID + ":" + $0.entryID }
        for controller in pluginTabs where !keys.contains(controller.key) {
            if tabController.current === controller, let chats = tabSlots.index(of: .chats) {
                tabController.select(index: chats)
            }
            if let index = tabController.index(of: controller) {
                tabController.remove(at: index)
            }
            controller.close()
        }
        pluginTabs.removeAll { !keys.contains($0.key) }
        for item in items {
            let key = item.pluginID + ":" + item.entryID
            guard !pluginTabs.contains(where: { $0.key == key }) else { continue }
            let controller = TelegramLoomPluginTabController(context: context, item: item, frame: bounds)
            let icons = pluginTabIcons(symbolName: item.symbolName)
            let tab = TabItem(image: icons.normal, selectedImage: icons.selected, controller: controller)
            tab.accessibilityTitle = item.title
            tabController.insert(tab: tab, at: tabSlots.index(of: .settings) ?? tabController.count)
            pluginTabs.append(controller)
        }
    }

    func selectPluginTab(_ key: String) -> Bool {
        guard let controller = pluginTabs.first(where: { $0.key == key }), let index = tabController.index(of: controller) else { return false }
        tabController.select(index: index)
        return true
    }

    private func pluginTabIcons(symbolName: String?) -> (normal: CGImage, selected: CGImage) {
        let size = theme.icons.tab_contacts.backingSize
        func icon(_ color: NSColor, fallback: CGImage) -> CGImage {
            guard #available(macOS 11.0, *) else { return fallback }
            let configuration = NSImage.SymbolConfiguration(pointSize: 19, weight: .regular)
            let custom = symbolName.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
            guard let symbol = (custom ?? NSImage(systemSymbolName: "puzzlepiece.extension", accessibilityDescription: nil))?
                .withSymbolConfiguration(configuration) else { return fallback }
            let glyph = symbol.precomposed(color)
            let fit = min(1, size.width / max(glyph.backingSize.width, 1), size.height / max(glyph.backingSize.height, 1))
            let glyphSize = NSSize(width: glyph.backingSize.width * fit, height: glyph.backingSize.height * fit)
            return generateImage(size, contextGenerator: { size, context in
                context.clear(CGRect(origin: .zero, size: size))
                context.draw(glyph, in: CGRect(x: (size.width - glyphSize.width) / 2, y: (size.height - glyphSize.height) / 2, width: glyphSize.width, height: glyphSize.height))
            }) ?? fallback
        }
        return (icon(theme.colors.grayIcon, fallback: theme.icons.tab_contacts), icon(theme.colors.accentIcon, fallback: theme.icons.tab_contacts_active))
    }

    private func saveTabOrder() {
        tabSlots.saveOrder()
    }

    override var removeAfterDisapper: Bool {
        return false
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
                
        tabController.navigationController = navigation
        context.bindings.rootNavigation().add(listener: WeakReference(value: self))
                
        let settings = baseAppSettings(accountManager: context.sharedContext.accountManager)
        let assistantShown = AIAssistantService.shared.assistantTabVisibility
        prefDisposable.set((combineLatest(settings, assistantShown) |> deliverOnMainQueue).start(next: { [weak self] settings, showAssistant in
            guard let self else { return }
            self.updateContactsTab(showAssistant: showAssistant, showContacts: settings.showContactsTab)
            self.tabSlots.setVisible(.calls, settings.showCallsTab)
        }))

        newsTabDisposable.set((newsFeedEnabled(context: context) |> deliverOnMainQueue).start(next: { [weak self] show in
            guard let self else { return }
            self.tabSlots.setVisible(.news, show)
            self.news.updateFeedAccess(show)
        }))
    }
    
    private func _showFastChatSettings(_ control: Control, unreadCount: Int32) {
        var items: [ContextMenuItem] = []
        let context = self.context
        
        if unreadCount > 0 {
            items.append(ContextMenuItem(L.chatList.popoverReadAll, handler: {
                verifyAlert_button(for: context.window, information: L.chatList.popoverConfirm, successHandler: { _ in
                    let hiddenPeerIds = HiddenChatsContext.context(for: context.account).current.hiddenPeerIds
                    let predicate: ChatListFilterPredicate? = hiddenPeerIds.isEmpty ? nil : ChatListFilterPredicate(includePeerIds: [], excludePeerIds: hiddenPeerIds, pinnedPeerIds: [], messageCounterKind: nil, includeAdditionalPeerGroupIds: [], include: { _, _, _, _, _ in true })
                    _ = context.engine.messages.markAllChatsAsReadInteractively(items: [(.root, predicate), (.archive, predicate)]).start()
                })
            }, itemImage: MenuAnimation.menu_folder_read.value))
        }
        
        if self.tabController.current == navigation, !items.isEmpty, let event = Control.currentInteractionEvent {
            showTabMenu(items, event: event, control: control)
        }
    }

    private let tabMenus = MainTabBarMenus()

    private func showTabMenu(_ items: [ContextMenuItem], event: NSEvent, control: Control, unread: [AccountRecordId: Int32] = [:]) {
        let menu = ContextMenu(betterInside: true)
        items.forEach { menu.addItem($0) }
        _ = tabMenus.show(menu, event: event, anchor: control, context: context, unread: unread)
    }
    
    private func showAIAssistantTabMenu(_ control: Control) {
        let chats = AIAssistantChats.shared(context: context)
        guard chats.totalUnread > 0, let event = Control.currentInteractionEvent else {
            return
        }
        showTabMenu([ContextMenuItem(L.chatList.popoverReadAll, handler: {
            chats.markAllRead()
        }, itemImage: MenuAnimation.menu_folder_read.value)], event: event, control: control)
    }

    private func showFastChatSettings(_ control: Control) {
        
        let context = self.context
        let unreadCountsKey = PostboxViewKey.unreadCounts(items: [.total(nil)])
        let hiddenPeerIds = HiddenChatsContext.context(for: context.account).current.hiddenPeerIds
        let hiddenUnread = excludedUnreadCounts(account: context.account, peerIds: hiddenPeerIds) |> take(1) |> map { counts in
            return counts.reduce(Int32(0), { $0 + $1.count })
        }
        
        _ = (combineLatest(context.account.postbox.combinedView(keys: [unreadCountsKey]) |> take(1), hiddenUnread) |> deliverOnMainQueue).start(next: { [weak self, weak control] view, hiddenUnread in
            let totalUnreadState: ChatListTotalUnreadState
            if let value = view.views[unreadCountsKey] as? UnreadMessageCountsView, let (_, total) = value.total() {
                totalUnreadState = total
            } else {
                totalUnreadState = ChatListTotalUnreadState(absoluteCounters: [:], filteredCounters: [:])
            }
            let total = max(0, totalUnreadState.absoluteCounters.reduce(0, { current, value in
                return current + value.value.messageCount
            }) - hiddenUnread)
            if let control = control {
                self?._showFastChatSettings(control, unreadCount: total)
            }
        })
    }
    private let settingsDisposable = MetaDisposable()
    private let prefDisposable = MetaDisposable()
    private let newsTabDisposable = MetaDisposable()
    private func showFastSettings(_ control:Control) {
        
        
        let passcodeData = context.sharedContext.accountManager.transaction { transaction -> PostboxAccessChallengeData in
            return transaction.getAccessChallengeData()
        } |> deliverOnMainQueue

        let applicationSettings = appNotificationSettings(accountManager: context.sharedContext.accountManager) |> take(1)  |> deliverOnMainQueue


        let accountManager = context.sharedContext.accountManager
        let accounts = context.sharedContext.activeAccountsWithInfo |> take(1) |> map {$0.accounts}
        let unread: Signal<[AccountRecordId: Int32], NoError> = accounts |> mapToSignal { accounts in
            if accounts.isEmpty {
                return .single([:])
            }
            return combineLatest(accounts.map { info in
                combineLatest(renderedTotalUnreadCount(accountManager: accountManager, postbox: info.account.postbox), excludedPeerIds(account: info.account) |> mapToSignal { excludedUnreadCounts(account: info.account, peerIds: $0) }, appNotificationSettings(accountManager: accountManager)) |> take(1) |> map { count, excluded, settings in
                    (info.account.id, settings.badgeEnabled ? max(0, count.0 - excludedUnreadValue(excluded, inAppSettings: settings)) : Int32(0))
                }
            }) |> map { Dictionary($0, uniquingKeysWith: { first, _ in first }) }
        }

        settingsDisposable.set(combineLatest(passcodeData, applicationSettings, accounts |> deliverOnMainQueue, unread |> deliverOnMainQueue).start(next: { [weak self] passcode, notifications, accounts, unread in
            self?._showFast(control: control, accounts: accounts, passcodeData: passcode, notifications: notifications, unread: unread)
        }))
        
       
    }
    
    private func _showFast( control: Control, accounts: [AccountWithInfo], passcodeData: PostboxAccessChallengeData, notifications: InAppNotificationSettings, unread: [AccountRecordId: Int32]) {
        

        var items:[ContextMenuItem] = []
        let context = self.context
        
        func makeItem(_ account: AccountWithInfo) -> ContextMenuItem {
            let item = ContextAccountMenuItem(account: account, context: context, handler: {
                context.sharedContext.switchToAccount(id: account.account.id, action: nil)
            })
            return item
        }
        
        if !context.isSupport {
            if HiddenChatsContext.context(for: context.account).isPrivate, let current = accounts.first(where: { $0.account.id == context.account.id }) {
                items.append(ContextAccountMenuItem(account: current, context: context, handler: {
                    HiddenChatsCoordinator.shared.leaveAll(animated: true)
                }))
            }
            for account in accounts {
                if account.account.id != context.account.id {
                    items.append(makeItem(account))
                }
            }
            if !items.isEmpty {
                items.append(ContextSeparatorItem())
            }
        }
        
        switch passcodeData {
        case .none:
            items.append(ContextMenuItem(L.fastSettings.setPasscode, handler: { [weak self] in
                guard let `self` = self else {return}
                self.tabController.select(index: self.settingsIndex)
                LoomScreens.open("settings.passcode_settings", context: self.context, presentation: .push)
            }, itemImage: MenuAnimation.menu_lock.value))
        default:
            items.append(ContextMenuItem(L.fastSettings.lockTelegram, handler: {
                context.window.sendKeyEvent(KeyboardKey.L, modifierFlags: [.command])
            }, itemImage: MenuAnimation.menu_lock.value))
        }
        items.append(ContextMenuItem(theme.colors.isDark ? L.fastSettings.disableDarkMode : L.fastSettings.enableDarkMode, handler: {
            toggleDarkMode(context: context)
        }, itemImage: theme.colors.isDark ? MenuAnimation.menu_sun.value : MenuAnimation.menu_moon.value))
       
        
        let time = Int32(Date().timeIntervalSince1970)
        let unmuted = notifications.muteUntil < time
        items.append(ContextMenuItem(unmuted ? L.fastSettings.mute2Hours : L.fastSettings.unmute, handler: { [weak self] in
            if let context = self?.context {
                let time = Int32(Date().timeIntervalSince1970 + 2 * 60 * 60)
                _ = updateInAppNotificationSettingsInteractively(accountManager: context.sharedContext.accountManager, {$0.withUpdatedMuteUntil(unmuted ? time : 0)}).start()
            }
            
        }, itemImage: notifications.muteUntil < time ? MenuAnimation.menu_mute.value : MenuAnimation.menu_unmuted.value))
        
        if let event = Control.currentInteractionEvent {
            showTabMenu(items, event: event, control: control, unread: unread)
        }
    }
    private var previousTheme:TelegramPresentationTheme?
    private var previousIconColor:NSColor?
    override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        tabController.updateLocalizationAndTheme(theme: theme)

        updateTabsIfNeeded()
        self.tabController.view.needsLayout = true
    }
    
    private func updateTabsIfNeeded() {
        if !tabController.isEmpty && (previousTheme?.colors != theme.colors ||  previousIconColor != theme.colors.accentIcon) {
            let icons = theme.icons
            for (tab, image, selectedImage) in [
                (MainTab.contacts, icons.tab_contacts, icons.tab_contacts_active),
                (.calls, icons.tab_calls, icons.tab_calls_active),
                (.chats, icons.tab_chats, icons.tab_chats_active),
                (.news, newsTabIcon(theme.colors.grayIcon), newsTabIcon(theme.colors.accentIcon)),
                (.settings, icons.tab_settings, icons.tab_settings_active)
            ] {
                if let index = tabController.index(of: controller(for: tab)) {
                    if tab == .contacts && showsAIAssistantTab {
                        tabController.replace(tab: makeTab(.contacts), at: index)
                    } else {
                        tabController.replace(tab: tabController.tab(at: index).withUpdatedImages(image, selectedImage), at: index)
                    }
                }
            }
            for pluginTab in pluginTabs {
                if let index = tabController.index(of: pluginTab) {
                    let icons = pluginTabIcons(symbolName: pluginTab.symbolName)
                    tabController.replace(tab: tabController.tab(at: index).withUpdatedImages(icons.normal, icons.selected), at: index)
                }
            }
        }
        self.previousTheme = theme
        self.previousIconColor = theme.colors.accentIcon
        updateTabAccessibility()
    }

    private func updateTabAccessibility() {
        for index in 0 ..< tabController.count {
            let tab = tabController.tab(at: index)
            let title: String
            if tab.controller === contacts {
                title = L.contacts.contacsSeparator
            } else if showsAIAssistantTab && tab.controller === aiAssistantTab {
                title = L.mainViewController.aiAssistant
            } else if tab.controller === phoneCalls {
                title = L.telegram.layoutRecentCallsViewController
            } else if tab.controller === news {
                title = L.mainViewController.news
            } else if tab.controller === settings {
                title = L.telegram.layoutAccountController
            } else if tab.controller === news {
                title = L.mainViewController.news
            } else {
                title = L.peerMedia.savedMessages
            }
            tab.accessibilityTitle = title
            let control = tabController.control(for: index)
            control.setAccessibilityLabel(title)
            control.toolTip = title
        }
    }
    
    private weak var previousTabController: ViewController?
    private let settingsReturn = MainSettingsReturn()
    private weak var newsReaderEntry: ViewController?
    private weak var newsReturnController: ViewController?
    private weak var newsReturnTab: ViewController?
    private var newsNavigationGeneration = 0
    var entertainmentSidebarNavigationChanged: (() -> Void)?

    private var canShowNewsReader: Bool {
        tabController.current === news && (context.layout == .dual || context.layout == .triple)
    }

    private var allowsNewsReader: Bool {
        context.layout == .dual || context.layout == .triple
    }

    private func updateNewsReader() {
        if canShowNewsReader {
            if newsReaderEntry == nil {
                _ = showNewsReader()
            }
        } else {
            dismissNewsReader(keepsReader: allowsNewsReader)
        }
    }

    private func showNewsReader() -> Bool {
        guard canShowNewsReader else { return false }
        let navigation = context.bindings.rootNavigation()
        news.setReaderShown(true)
        if let entry = newsReaderEntry, let index = navigation.index(of: entry) {
            if navigation.controller !== entry {
                navigation.to(index: index)
            }
            return true
        }
        guard let entry = news.makeReader(paneWidth: navigation.frame.width) else { return false }
        if let index = navigation.index(of: entry) {
            newsReaderEntry = entry
            if navigation.controller !== entry {
                navigation.to(index: index)
            }
            return true
        }
        newsReturnController = navigation.controller
        newsReaderEntry = entry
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
        if keepsReader {
            news.setReaderShown(false)
        } else {
            news.dismissReader()
        }
        guard let entry else { return }
        let navigation = context.bindings.rootNavigation()
        if let index = navigation.index(of: entry), index > 0 {
            navigation.to(index: index - 1)
        }
    }

    func newsChannelNavigationGuard() -> (() -> Bool)? {
        guard canShowNewsReader, let entry = newsReaderEntry,
              context.bindings.rootNavigation().index(of: entry) != nil else { return nil }
        newsNavigationGeneration += 1
        let generation = newsNavigationGeneration
        return { [weak self, weak entry] in
            guard let self, let entry else { return false }
            return self.canShowNewsReader && self.newsReaderEntry === entry
                && self.newsNavigationGeneration == generation
                && self.context.bindings.rootNavigation().index(of: entry) != nil
        }
    }

    override func navigationWillChangeController() {
        super.navigationWillChangeController()
        defer { entertainmentSidebarNavigationChanged?() }
        if canShowNewsReader, let previous = newsReturnController {
            let navigation = context.bindings.rootNavigation()
            if navigation.controller === previous, newsReaderEntry.map({ navigation.index(of: $0) == nil }) ?? true {
                let index = newsReturnTab.flatMap { tabController.index(of: $0) } ?? chatIndex
                tabController.select(index: index)
                return
            }
        }
        guard tabController.current === settings, settingsReturn.returnController != nil else { return }
        let navigation = context.bindings.rootNavigation()
        guard let sidebar = settingsReturn.navigationChanged(isSettingsTab: true, current: navigation.controller, entryInStack: { entry in
            var found = false
            navigation.enumerateControllers { controller, _ in
                found = controller === entry
                return found
            }
            return found
        }) else { return }
        let index = (0 ..< tabController.count).first(where: { tabController.tab(at: $0).controller === sidebar }) ?? chatIndex
        previousTabController = tabController.tab(at: index).controller
        tabController.select(index: index)
    }
    
    private func updateTabNavigation(_ index: Int) {
        let entered = tabController.tab(at: index).controller
        if entered === news {
            newsReturnTab = previousTabController
        } else if previousTabController === news {
            dismissNewsReader(keepsReader: allowsNewsReader)
            newsReturnTab = nil
        }
        let isSettings = tabController.tab(at: index).controller is AccountViewController
        
        let navigation = context.bindings.rootNavigation()
        
        if previousTabController === settings || isSettings {
            if isSettings && context.layout != .single {
                var returnController: ViewController?
                navigation.enumerateControllers { controller, _ in
                    guard !controller.removeAfterDisapper, controller.stake.keepLeft == 0 else { return false }
                    returnController = controller
                    return true
                }
                let entry = LoomScreens.controller("settings.general", context: context)
                settingsReturn.arm(returnController: returnController, sidebar: previousTabController ?? self.navigation, entry: entry ?? settingsReturn.entryController)
                if let entry {
                    navigation.push(entry, false)
                }
            } else {
                settingsReturn.clear()
                navigation.enumerateControllers( { controller, index in
                    if (controller is ChatController) || (controller is PeerInfoController) || (controller as? LoomScreenController)?.screenId == "channel.admins" || isEmptyChatPane(controller) {
                        self.backFromSettings(index)
                        return true
                    }
                    return false
                })
            }
        }
        updateAIAssistantChat(entering: showsAIAssistantTab && entered === aiAssistantTab, leaving: showsAIAssistantTab && previousTabController != nil && previousTabController === aiAssistantTab && entered !== aiAssistantTab)
        self.previousTabController = entered
        updateNewsReader()
    }

    private var aiAssistantReturn = MainAIAssistantReturn<ChatLocation>()

    private func updateAIAssistantChat(entering: Bool, leaving: Bool) {
        let navigation = context.bindings.rootNavigation()
        let chat = navigation.controller as? ChatController
        let isAssistantChat = (chat?.mode.customChatContents as? AIAssistantChatContents) != nil
        if entering {
            guard context.layout != .single else {
                return
            }
            let historyChat: ChatLocation?
            if let chat, case .history = chat.mode {
                historyChat = chat.chatLocation
            } else {
                historyChat = nil
            }
            aiAssistantReturn.enter(isAssistantChat: isAssistantChat, historyChat: historyChat, isEmptyPane: historyChat == nil && isEmptyChatPane(navigation.controller))
            let chats = AIAssistantChats.shared(context: context)
            if let picked = chats.tabPick, chats.store.conversation(picked) != nil {
                chats.open(picked)
            } else {
                chats.tabPick = nil
                chats.newChat()
            }
        } else if leaving {
            if !isAssistantChat {
                AIAssistantChats.shared(context: context).tabPick = nil
            }
            switch aiAssistantReturn.leave(isAssistantChat: isAssistantChat) {
            case let .chat(location):
                navigateToChat(navigation: navigation, context: context, chatLocation: location, animated: false)
            case .close:
                navigation.close()
            case .none:
                break
            }
        }
    }

    private func backFromSettings(_ index:Int) {
        context.bindings.rootNavigation().to(index: index)
    }
    
    private lazy var routingTarget = MainRoutingTarget(
        layout: { [weak self] in self?.context.layout ?? .minimisize },
        rootStackCount: { [weak self] in self?.context.bindings.rootNavigation().stackCount ?? 0 },
        closeRoot: { [weak self] in self?.context.bindings.rootNavigation().close() },
        closeOwnNavigation: { [weak self] in self?.navigationController?.close() },
        needFullsize: { [weak self] in self?.context.bindings.needFullsize() },
        switchSplitLayout: { [weak self] in self?.context.bindings.switchSplitLayout($0) },
        currentTab: { [weak self] in self?.tabController.current },
        isChatsTabCurrent: { [weak self] in self.map { $0.tabController.current == $0.navigation } ?? false },
        chatsTop: { [weak self] in self?.navigation.controller },
        isSettings: { $0 is AccountViewController },
        selectTab: { [weak self] in self?.tabController.select(index: $0) },
        chatIndex: { [weak self] in self?.chatIndex ?? 0 },
        settingsIndex: { [weak self] in self?.settingsIndex ?? 0 },
        callsIndex: { [weak self] in self.flatMap { $0.tabController.index(of: $0.phoneCalls) } }
    )

    override func focusSearch(animated: Bool, text: String? = nil) {
        MainRouting.focusSearch(animated: animated, text: text, in: routingTarget)
    }
    
    override func getCenterBarViewOnce() -> TitledBarView {
        return TitledBarView(controller: self)
    }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        navigation.viewDidAppear(animated)
    }
    
    func globalSearch(_ query: String, peerId: PeerId?, cached: CachedSearchMessages?) {
        MainSearchLoomLibrary.globalSearch(query, peerId: peerId, cached: cached, context: context, navigation: navigation)
    }
    
    func makeDownloadSearch() {
        MainRouting.makeDownloadSearch(in: routingTarget)
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigation.viewWillAppear(animated)
        self.tabController.current?.viewWillAppear(animated)
    }
    
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        navigation.viewWillDisappear(animated)
        self.tabController.current?.viewWillDisappear(animated)
    }
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        navigation.viewDidDisappear(animated)
        self.tabController.current?.viewDidDisappear(animated)
    }
    
    override func didRemovedFromStack() {
        super.didRemovedFromStack()
    }
    
    var chatIndex: Int {
        return tabController.index(of: navigation) ?? 0
    }

    var settingsIndex: Int {
        return tabController.index(of: settings) ?? 0
    }

    func openChat(_ index: Int, force: Bool = false) {
        MainRouting.openChat(index, force: force, in: routingTarget)
    }

    func showPreferences() {
        MainRouting.showPreferences(in: routingTarget)
    }

    func showCalls() {
        MainRouting.showCalls(in: routingTarget)
    }
    
    var effectiveNavigation: NavigationViewController {
        return self.navigation
    }
    
    func showChatList() {
       self.tabController.select(index: self.chatIndex)
    }
    
    override var responderPriority: HandlerPriority {
        return context.layout == .single ? .medium : .low
    }
    
    func isCanMinimisize() -> Bool{
        let current = self.tabController.current
        return current == navigation || current == news
    }
    
    override func updateFrame(_ frame: NSRect, transition: ContainedViewLayoutTransition) {
        super.updateFrame(frame, transition: transition)
        self.tabController.updateFrame(frame.size.bounds, transition: transition)
    }
    
    override init(_ context: AccountContext) {

        self.chatList = ChatListController(context, mode: .plain)
        self.contacts = NavigationViewController(ContactsController(context), context.window)
        self.settings = AccountViewController(context)
        self.phoneCalls = RecentCallsViewController(context: context) ?? ViewController()
        self.news = NewsController(context)
        self.navigation = NavigationViewController(self.chatList, context.window)

        super.init(context)
        
        self.insets.right = 0
    }

    deinit {
        layoutDisposable.dispose()
        prefDisposable.dispose()
        newsTabDisposable.dispose()
        settingsDisposable.dispose()
        connectingStatusDisposable.dispose()
    }
}
