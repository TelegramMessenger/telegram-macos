import ChatListUI
import ChatUI
import Foundation
import InputDataUI
import LoomUI
import NewsUI
import PeerInfoUI
import SettingsUI
import SwiftSignalKit

open class AppShell<Context: AppAccountContext>: MainShellCore<Context> {
    public let news: NewsPaneSession<Context>
    private var newsFeed: NewsPaneSession<Context>?
    private weak var newsReaderEntry: LoomScreenHost?
    private weak var newsReturnController: LoomScreenHost?
    private weak var newsReturnTab: LoomScreenHost?
    private var newsNavigationGeneration = 0

    public var hasNewsTab: Bool { tabController.index(of: news.controller) != nil }

    public override init(_ context: Context) {
        ChatOpenWarmup.start(environment: context.loomUI) { [weak context] in context?.bindings.rootNavigation().isLocked == true }
        news = NewsPaneSession(context)
        super.init(context)
    }

    open override var initialTabs: (showsNews: Bool, showsContactsSlot: Bool) { (isNewsFeedEnabled(context: context), super.initialTabs.showsContactsSlot) }

    open override func willInstallTabs() {
        subscriptions.add((newsFeedEnabled(context: context) |> deliverOnMainQueue).start(next: { [weak self] show in
            guard let self else { return }
            self.tabSlots.setVisible(.news, show)
            self.news.updateFeedAccess(show)
            self.newsFeed?.updateFeedAccess(show)
        }))
        news.revealReader = { [weak self] in
            guard let self else { return false }
            self.newsNavigationGeneration += 1
            return self.showNewsReader()
        }
    }

    open override func didInstallTabs() { refreshPluginTabs() }
    open override func layoutChanged() { updateNewsReader() }
    open override func performSettingsAction(_ action: String) { action == "toggleDark" ? toggleDarkMode(context: context) : super.performSettingsAction(action) }
    open override func keepsTab(_ tab: LoomScreenHost?) -> Bool { super.keepsTab(tab) || tab === news.controller }
    open override func isChatPane(_ page: LoomScreenHost) -> Bool {
        super.isChatPane(page) || ChatController<Context>.binding(page) != nil || PeerInfoSession<Context>.binding(page) != nil
    }
    open override func controller(for tab: MainTab) -> LoomScreenHost? { tab == .news ? news.controller : super.controller(for: tab) }
    open override func makeTab(_ tab: MainTab) -> TabAnimatedItem? { tab == .news ? TabAnimatedItem(.sticker(.tab_news), controller: news.controller) : super.makeTab(tab) }

    open override func navigationChanged() -> Bool {
        let navigation = context.bindings.rootNavigation()
        guard canShowNewsReader, navigation.controller === newsReturnController, !navigation.stack.contains(where: { $0 === newsReaderEntry }) else { return false }
        tabController.select(index: newsReturnTab.flatMap { tabController.index(of: $0) } ?? chatIndex)
        return true
    }

    open override func tabWillEnter(_ entered: LoomScreenHost, from previous: LoomScreenHost?) {
        if entered === news.controller { newsReturnTab = previous }
        else if previous === news.controller {
            dismissNewsReader(keepsReader: allowsNewsReader)
            newsReturnTab = nil
        }
    }

    public func prepareControllers(afterSettings: [() -> Void] = []) {
        NewsTraceMonitor.installAtLaunch()
        chatPage.loadViewIfNeeded(bounds)
        news.preload()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.prewarmNews() }
        NewsIdlePasses.run("settings", [{ [weak self] in
            guard let self else { return }
            self.settings.loadViewIfNeeded(self.bounds)
        }] + afterSettings, settle: 2.625)
    }

    public func replaceReturnPage(_ page: LoomScreenHost, with other: LoomScreenHost) {
        if newsReturnController === page { newsReturnController = other }
        if settingsReturnController === page { settingsReturnController = other }
    }

    private var pluginTabs: [String: LoomScreenHost] = [:]

    func refreshPluginTabs() {
        guard tabSlots.isInstalled else { return }
        let items = TelegramLoomPlugins.tabItems(context).map { (key: $0.pluginID + ":" + $0.entryID, item: $0) }
        for (key, controller) in pluginTabs where !items.contains(where: { $0.key == key }) {
            if tabController.current === controller, let chats = tabSlots.index(of: .chats) { tabController.select(index: chats) }
            if let index = tabController.index(of: controller) { tabController.remove(at: index) }
            PluginMount.binding(controller)?.release()
            pluginTabs[key] = nil
        }
        for (key, item) in items where pluginTabs[key] == nil {
            guard let controller = PluginMount.controller(context, item: item) else { continue }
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

    private func prewarmNews() {
        guard isNewsFeedEnabled(context: context), tabController.current !== news.controller else { return }
        news.prewarm(bounds: bounds, readerPane: { [weak self] in
            self.flatMap { $0.allowsNewsReader ? $0.context.bindings.rootNavigation().frame.size : nil }
        }, stillHidden: { [weak self] in self?.tabController.current !== self?.news.controller })
    }

    private var canShowNewsReader: Bool { tabController.current === news.controller && allowsNewsReader }

    private var allowsNewsReader: Bool { context.layout == .dual || context.layout == .triple }

    private func updateNewsReader() {
        guard canShowNewsReader else { return dismissNewsReader(keepsReader: allowsNewsReader) }
        if newsReaderEntry == nil { _ = showNewsReader() }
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

    open override func newsChannelNavigationGuard() -> (() -> Bool)? {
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

    public func showNews(standalone: Bool) {
        guard let index = tabController.index(of: news.controller) else { return }
        guard standalone else { return tabController.select(index: index) }
        if tabController.current !== navigation { showChatList() }
        if let feed = newsFeed, let index = navigation.stack.firstIndex(of: feed.controller) { return navigation.to(index: index) }
        let feed = news.makeStandaloneFeed()
        newsFeed = feed
        (feed.controller as? LoomScreenController)?.onClose = { [weak self, weak feed] in if self?.newsFeed === feed { self?.newsFeed = nil } }
        navigation.push(feed.controller)
    }
}
