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
        if let feed = newsFeed, !navigation.stack.contains(where: { $0 === feed.controller }) { newsFeed = nil }
        guard canShowNewsReader, navigation.controller === newsReturnController, !navigation.stack.contains(where: { $0 === newsReaderEntry }) else { return false }
        tabController.select(index: newsReturnTab.flatMap { tabController.index(of: $0) } ?? chatIndex)
        return true
    }

    open override func tabWillEnter(_ entered: LoomScreenHost, from previous: LoomScreenHost?) {
        if entered === news.controller {
            newsReturnTab = previous
        } else if previous === news.controller {
            dismissNewsReader(keepsReader: allowsNewsReader)
            newsReturnTab = nil
        }
    }

    public func preloadNews() {
        NewsTraceMonitor.installAtLaunch()
        chatPage.loadViewIfNeeded(bounds)
        news.preload()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.prewarmNews() }
    }

    public func replaceReturnPage(_ page: LoomScreenHost, with other: LoomScreenHost) {
        if newsReturnController === page { newsReturnController = other }
        if settingsReturnController === page { settingsReturnController = other }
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

    public func showNews(inChatPane: Bool) {
        guard let index = tabController.index(of: news.controller) else { return }
        guard inChatPane else { return tabController.select(index: index) }
        if tabController.current !== navigation { showChatList() }
        let root = context.bindings.rootNavigation(), feed = newsFeed ?? news.makeStandaloneFeed()
        newsFeed = feed
        guard root.controller !== feed.controller else { return }
        if let index = root.stack.firstIndex(of: feed.controller) { root.to(index: index) } else { root.push(feed.controller, clearStack: true) }
    }
}
