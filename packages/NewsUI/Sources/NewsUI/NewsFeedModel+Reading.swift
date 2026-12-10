import Cocoa
import AlertsUI
import LoomCore
import TGUIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramContext
import TelegramTheme
import TelegramUtils
import InAppSettings

extension NewsFeedModel {
    private var visibleReaderList: NewsFeedList? {
        guard readerPage == currentPage, let readerList, readerList.view?.window != nil, readerList.count > 0 else { return nil }
        return readerList
    }

    func updateHistoryPreload() {
        guard isShown, isAttached else {
            return
        }
        let tableView = searchLink == nil ? visibleReaderList ?? activeFeedTable : activeFeedTable
        var peerIds: [PeerId] = []
        tableView.enumerateVisibleItems(inset: tableView.frame.height / 2, with: { item in
            if let item = item as? NewsPostRowItem, !peerIds.contains(item.post.peer.id) {
                peerIds.append(item.post.peer.id)
            }
            return true
        })
        preloader.addHistory(peerIds: peerIds)
    }

    func trackNewsReading(activity: Bool = false) {
        let tracksFeed = self.isShown && self.searchLink == nil
        let tab = self.stateValue.with { $0.tab }
        let reader = visibleReaderList
        let forYou = tab == .recommended ? reader ?? self.forYouList.feed : self.forYouList.feed
        let added = tab == .added ? reader ?? self.addedList.feed : self.addedList.feed
        self.forYouReadTracking?.update(visible: tracksFeed && tab == .recommended ? { [weak forYou] in forYou?.visible() } : nil, activity: activity)
        self.addedReadTracking?.update(visible: tracksFeed && tab == .added ? { [weak added] in added?.visible() } : nil, activity: activity)
        self.searchLink?.tracking(self.isShown, activity)
    }

    func trackAddedReading(activity: Bool = false) {
        self.trackNewsReading(activity: activity)
        guard isShown, isAttached, searchLink == nil, !addedAwaitingReposition, !FastSettings.newsSkipReadHistory, let feed = addedFeed else {
            return
        }
        guard NSApp.isActive, context.window.isKeyWindow, context.window.occlusionState.contains(.visible) else {
            return
        }
        guard stateValue.with({ $0.tab }) == .added else {
            return
        }
        let tableView = visibleReaderList ?? addedList.feed
        let topInset = tableView.contentInsets.top
        let viewport = NSMakeRect(0, tableView.documentOffset.y + topInset, tableView.frame.width, tableView.frame.height - topInset).insetBy(dx: 0, dy: -0.5)
        var newest: EngineFeedPosition?
        tableView.enumerateVisibleItems(with: { item in
            if let item = item as? NewsPostRowItem {
                let rect = tableView.rectOf(item: item)
                if rect.minY >= viewport.minY && rect.maxY <= viewport.maxY {
                    if let current = newest, item.post.position <= current {
                        return true
                    }
                    newest = item.post.position
                }
            }
            return true
        })
        if let newest = newest {
            feed.markRead(upTo: newest)
        }
    }

    func closeRevealedRows() {
        guard isAttached else {
            return
        }
        activeFeedTable.closeRevealedRows()
        searchLink?.closeReveal()
    }

    func updateTimeTimer() {
        if isShown && context.window.occlusionState.contains(.visible) {
            if timeTimer == nil {
                let timer = SwiftSignalKit.Timer(timeout: 1, repeat: true, completion: { [weak self] in
                    self?.updateVisibleTimes()
                }, queue: Queue.mainQueue())
                timeTimer = timer
                timer.start()
                updateVisibleTimes()
            }
        } else {
            timeTimer?.invalidate()
            timeTimer = nil
        }
    }

    func updateVisibleTimes() {
        guard isAttached else {
            return
        }
        let now = context.timestamp
        let started = CACurrentMediaTime()
        var rows = 0
        var changed = 0
        NewsFeedTrace.section("times") {
            updateVisibleTimes(in: activeFeedTable, now: now, rows: &rows, changed: &changed)
            if let reader = visibleReaderList {
                updateVisibleTimes(in: reader, now: now, rows: &rows, changed: &changed)
            }
        }
        if NewsFeedTrace.enabled {
            NewsFeedTrace.log("times rows \(rows) changed \(changed) \(String(format: "%.3f", (CACurrentMediaTime() - started) * 1000)) ms")
        }
    }

    private func updateVisibleTimes(in tableView: NewsFeedList, now: Int32, rows: inout Int, changed: inout Int) {
        var updated = 0
        var visited = 0
        tableView.enumerateVisibleItems(with: { item in
            if let item = item as? NewsPostRowItem {
                visited += 1
                if item.updateTime(now: now) {
                    updated += 1
                }
            }
            return true
        })
        rows += visited
        changed += updated
        if updated > 0 {
            tableView.republishRows()
        }
    }

    func updatePill(animated: Bool) {
        guard isAttached else {
            return
        }
        if !addedList.feed.isRestoring, !addedList.feed.isUnloaded {
            addedList.updatePill(unreadAbove: addedUnreadAbove(in: addedList.feed), animated: animated)
        }
        if !forYouList.feed.isRestoring, !forYouList.feed.isUnloaded {
            forYouList.updatePill(unreadAbove: forYouHasUnseenAbove(in: forYouList.feed, unseen: &forYouUnseenPosts) ? 0 : nil, animated: animated)
        }
        if let readerPane, !readerPane.feed.isRestoring {
            readerPane.updatePill(unreadAbove: readerUnreadAbove(readerPane.feed), animated: animated)
        }
    }

    private func readerUnreadAbove(_ table: NewsFeedList) -> Int? {
        switch readerPage {
        case 0:
            return forYouHasUnseenAbove(in: table, unseen: &readerForYouUnseenPosts) ? 0 : nil
        case 1:
            return addedUnreadAbove(in: table)
        default:
            return nil
        }
    }

    private func forYouHasUnseenAbove(in table: NewsFeedList, unseen: inout NewsForYouUnseenPosts) -> Bool {
        guard !unseen.isEmpty, searchLink == nil,
              stateValue.with({ $0.reloading }) != .recommended else { return false }
        let topInset = table.contentInsets.top
        let viewport = CGRect(x: 0, y: table.documentOffset.y + topInset, width: table.frame.width, height: max(0, table.frame.height - topInset))
        var firstVisible: Int?
        var firstFullyVisible: Int?
        table.enumerateVisibleItems(with: { item in
            let rect = table.rectOf(item: item)
            if firstVisible == nil, rect.maxY > viewport.minY + 1, rect.minY < viewport.maxY {
                firstVisible = item.index
            }
            if firstFullyVisible == nil, viewport.insetBy(dx: -0.5, dy: -0.5).contains(rect) {
                firstFullyVisible = item.index
            }
            return firstFullyVisible == nil
        })
        let atTop = isAtTop(table)
        return unseen.hasPostsAbove(rows: table.allItems.lazy.map(\.stableId), firstVisible: firstVisible, firstFullyVisible: firstFullyVisible, atTop: atTop)
    }

    private func addedUnreadAbove(in tableView: NewsFeedList) -> Int? {
        let state = stateValue.with { $0 }
        guard searchLink == nil, !addedJumpInFlight, !state.addedJumping, state.reloading != .added, let feed = state.added else {
            return nil
        }
        if feed.state.hasNewer {
            return 0
        }
        guard let readMax = feed.state.readMaxPosition else {
            return nil
        }
        let viewportMinY = tableView.documentOffset.y + tableView.contentInsets.top
        var firstVisibleIndex: Int?
        tableView.enumerateVisibleItems(with: { item in
            if tableView.rectOf(item: item).maxY > viewportMinY + 1 {
                firstVisibleIndex = item.index
                return false
            }
            return true
        })
        guard let firstVisibleIndex = firstVisibleIndex else {
            return nil
        }
        var unreadAbove = 0
        for index in 0 ..< firstVisibleIndex {
            if let item = tableView.item(at: index), item is NewsPostRowItem, let post = item.feedPost, post.position > readMax {
                unreadAbove += 1
            }
        }
        return unreadAbove > 0 ? unreadAbove : nil
    }

    func pillTapped() {
        goToTopOfAdded()
    }
}
