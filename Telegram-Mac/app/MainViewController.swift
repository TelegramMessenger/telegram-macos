import AppWiring
import Foundation
import LoomCore
import PlatformServices
import TelegramCore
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

final class MainShellSession: AppShell<AccountContext> {
    static func binding(_ controller: AnyObject) -> MainShellSession? { owner(of: controller) as? MainShellSession }

    private var showsAIAssistantTab = false
    private var previousTheme: TelegramPresentationTheme?
    private var previousIconColor: PlatformColor?

    deinit { aiAssistantRestoreDisposable.dispose() }

    override var initialTabs: (showsNews: Bool, showsContactsSlot: Bool) {
        (super.initialTabs.showsNews, showsAIAssistantTab || context.sharedContext.baseSettings.showContactsTab)
    }
    override var showsAssistantTab: Bool { showsAIAssistantTab }
    override var tabFooterHeight: CGFloat { showsAIAssistantTab && tabController.current != nil && tabController.current === aiAssistantTab ? AIAssistantChats.tabFooterHeight : 0 }

    override func willInstallTabs() {
        let settings = baseAppSettings(accountManager: context.sharedContext.accountManager)
        subscriptions.add((combineLatest(settings, AIAssistantService.shared.assistantTabVisibility) |> deliverOnMainQueue).start(next: { [weak self] settings, showAssistant in
            self?.updateContactsTab(showAssistant: showAssistant, showContacts: settings.showContactsTab)
        }))
        showsAIAssistantTab = AIAssistantService.shared.isAssistantTabVisible
        super.willInstallTabs()
    }

    override func didInstallTabs() { refreshPluginTabs() }
    override func updateContactsTab(_ isVisible: Bool) {}
    override func isChatPane(_ page: LoomScreenHost) -> Bool {
        super.isChatPane(page) || isEmptyChatPane(page)
    }

    override func controller(for tab: MainTab) -> LoomScreenHost? {
        switch tab {
        case .contacts where showsAIAssistantTab: aiAssistantTab ?? contacts
        default: super.controller(for: tab)
        }
    }

    override func makeTab(_ tab: MainTab) -> TabAnimatedItem? {
        if tab == .contacts, showsAIAssistantTab, let aiAssistantTab { return makeAIAssistantTab(aiAssistantTab) }
        return super.makeTab(tab)
    }

    override func performSettingsAction(_ action: String) {
        switch action {
        case "toggleDark": toggleDarkMode(context: context)
        default: super.performSettingsAction(action)
        }
    }

    override func themeChanged() {
        if !tabController.isEmpty, previousTheme?.colors != theme.colors || previousIconColor != theme.colors.accentIcon,
           showsAIAssistantTab, let index = controller(for: .contacts).flatMap(tabController.index(of:)), let tab = makeTab(.contacts) {
            tabController.replace(tab: tab, at: index)
        }
        previousTheme = theme
        previousIconColor = theme.colors.accentIcon
        tabController.controller.view.needsLayout = true
    }

    override func tabDidEnter(_ entered: LoomScreenHost, from previous: LoomScreenHost?) {
        guard showsAIAssistantTab else { return }
        updateAIAssistantChat(entering: entered === aiAssistantTab, leaving: previous != nil && previous === aiAssistantTab && entered !== aiAssistantTab)
    }

    override func tabWasUsed(_ tab: LoomScreenHost?) {
        let features: [(LoomScreenHost, String)] = [(settings, "Settings"), (phoneCalls, "Calls"), (contacts, "Contacts"), (news.controller, "News")]
        if let feature = features.first(where: { $0.0 === tab })?.1 { LocalAgentUsageCollector.shared.recordFeature(feature) }
    }

    func prepareControllers() {
        preloadNews()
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

    private func showAIAssistantTabMenu(_ event: PlatformInputEvent) {
        let chats = AIAssistantChats.shared(context: context)
        _ = tabMenus.show("ai", facts: ["unread": .int(Int(chats.totalUnread))], event: event, context: context) { id in
            if id.asString == "readAll" { chats.markAllRead() }
        }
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
                context.openChat(location, in: navigation, animated: false, present: { [weak self, weak assistantChat] navigation, restored in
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
            replaceReturnPage(assistantChat, with: restored)
        default: break
        }
    }
}

extension AccountContextBindings {
    var mainViewController: MainShellSession? { MainShellSession.binding(mainController()) }
    var entertainmentViewController: LoomScreenHost { entertainment() as! LoomScreenHost }
}
