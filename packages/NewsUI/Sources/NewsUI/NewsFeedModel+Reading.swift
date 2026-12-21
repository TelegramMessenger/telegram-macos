import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramTheme
import TelegramUtils
import InAppSettings
import PlatformServices

extension NewsFeedModel {
    private var visibleReaderList: NewsFeedList? {
        guard readerPage == currentPage, let readerList, readerList.view?.window != nil, readerList.count > 0 else { return nil }
        return readerList
    }

    func updateHistoryPreload() {
        guard isShown, isAttached else { return }
        let tableView = searchLink == nil ? visibleReaderList ?? activeFeedTable : activeFeedTable
        var peerIds: [PeerId] = []
        for case let item as NewsPostRowItem in tableView.visibleItems(inset: tableView.frame.height / 2) where !peerIds.contains(item.post.peer.id) {
            peerIds.append(item.post.peer.id)
        }
        preloader.addHistory(peerIds: peerIds)
    }

    func trackNewsReading(activity: Bool = false) {
        let tracksFeed = isShown && searchLink == nil
        let tab = stateValue.with(\.tab)
        let reader = visibleReaderList
        let forYou = tab == .recommended ? reader ?? forYouList.feed : forYouList.feed
        let added = tab == .added ? reader ?? addedList.feed : addedList.feed
        forYouReadTracking?.update(visible: tracksFeed && tab == .recommended ? { [weak forYou] in forYou?.visible() } : nil, activity: activity)
        addedReadTracking?.update(visible: tracksFeed && tab == .added ? { [weak added] in added?.visible() } : nil, activity: activity)
        searchLink?.tracking(isShown, activity)
    }

    func trackAddedReading(activity: Bool = false) {
        trackNewsReading(activity: activity)
        guard isShown, isAttached, searchLink == nil, !addedAwaitingReposition, !FastSettings.newsSkipReadHistory, let feed = addedFeed,
              Platform.current.application.isActive, context.window.isKeyWindow, context.window.occlusionState.contains(.visible),
              stateValue.with(\.tab) == .added else { return }
        let tableView = visibleReaderList ?? addedList.feed
        let viewport = visibleViewport(of: tableView).insetBy(dx: 0, dy: -0.5)
        var newest: EngineFeedPosition?
        for case let item as NewsPostRowItem in tableView.visibleItems() {
            let rect = tableView.rectOf(item: item)
            if rect.minY >= viewport.minY, rect.maxY <= viewport.maxY, newest.map({ item.post.position > $0 }) ?? true {
                newest = item.post.position
            }
        }
        if let newest { feed.markRead(upTo: newest) }
    }

    func closeRevealedRows() {
        guard isAttached else { return }
        activeFeedTable.closeRevealedRows()
        searchLink?.closeReveal()
    }

    func updateTimeTimer() {
        if isShown && context.window.occlusionState.contains(.visible) {
            guard timeTimer == nil else { return }
            let timer = SwiftSignalKit.Timer(timeout: 1, repeat: true, completion: { [weak self] in self?.updateVisibleTimes() }, queue: .mainQueue())
            timeTimer = timer
            timer.start()
            updateVisibleTimes()
        } else {
            timeTimer?.invalidate()
            timeTimer = nil
        }
    }

    private static func timeBucket(_ timestamp: Int32, now: Int32) -> Int32 {
        let delta = max(0, now - timestamp)
        if delta < 60 { return delta }
        if delta < 3600 { return 60 + delta / 60 }
        if delta < 86400 { return 120 + delta / 3600 }
        if delta < 604800 { return 144 + delta / 86400 }
        return 200
    }

    func updateVisibleTimes() {
        guard isAttached else { return }
        let now = context.timestamp
        if lastClockNow == 0 {
            lastClockNow = now
            clockUpdated?(now)
            return
        }
        guard now != lastClockNow else { return }
        let previous = lastClockNow
        let changed = [activeFeedTable, visibleReaderList].compactMap { $0 }.contains { tableView in
            tableView.visibleItems().contains { item in
                guard let timestamp = (item as? NewsPostRowItem)?.post.timestamp else { return false }
                return Self.timeBucket(timestamp, now: now) != Self.timeBucket(timestamp, now: previous)
            }
        }
        if changed {
            lastClockNow = now
            clockUpdated?(now)
        }
    }

    func updatePill(animated: Bool) {
        guard isAttached else { return }
        if !addedList.feed.isRestoring, !addedList.feed.isUnloaded {
            addedList.updatePill(unreadAbove: addedUnreadAbove(in: addedList.feed), animated: animated)
        }
        if !forYouList.feed.isRestoring, !forYouList.feed.isUnloaded {
            forYouList.updatePill(unreadAbove: offerFresh && searchLink == nil && !replacing ? 0 : nil, animated: animated)
        }
        if let readerPane, !readerPane.feed.isRestoring {
            let unread: Int? = readerPage == 0 ? (offerFresh && searchLink == nil && !replacing ? 0 : nil)
                : readerPage == 1 ? addedUnreadAbove(in: readerPane.feed) : nil
            readerPane.updatePill(unreadAbove: unread, animated: animated)
        }
    }

    private func addedUnreadAbove(in tableView: NewsFeedList) -> Int? {
        let state = stateValue.with { $0 }
        guard searchLink == nil, !addedJumpInFlight, !state.addedJumping, state.reloading != .added, let feed = state.added else { return nil }
        if feed.state.hasNewer { return 0 }
        guard let readMax = feed.state.readMaxPosition else { return nil }
        let viewportMinY = tableView.documentOffset.y + tableView.contentInsets.top
        guard let firstVisibleIndex = tableView.visibleItems().first(where: { tableView.rectOf(item: $0).maxY > viewportMinY + 1 })?.index else { return nil }
        let unreadAbove = (0 ..< firstVisibleIndex).reduce(0) { total, index in
            guard let item = tableView.item(at: index), item is NewsPostRowItem, let post = item.feedPost, post.position > readMax else { return total }
            return total + 1
        }
        return unreadAbove > 0 ? unreadAbove : nil
    }
}
