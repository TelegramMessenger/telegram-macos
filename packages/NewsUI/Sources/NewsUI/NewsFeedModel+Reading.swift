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
import Localization
import InAppSettings

extension NewsFeedModel {
    func updateHistoryPreload() {
        guard isShown, isAttached else {
            return
        }
        let tableView = activeFeedTable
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
        let forYou = self.forYouList.feed
        let added = self.addedList.feed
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
        let tableView = addedList.feed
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
        let tableView = activeFeedTable
        var changed = false
        tableView.enumerateVisibleItems(with: { item in
            if let item = item as? NewsPostRowItem, item.updateTime(now: now) {
                changed = true
            }
            return true
        })
        if changed {
            tableView.republishRows()
        }
    }

    func updatePill(animated: Bool) {
        guard isAttached else {
            return
        }
        addedList.updatePill(title: pillTitle(), animated: animated)
        forYouList.updatePill(title: forYouPillTitle(), animated: animated)
    }

    func forYouPillTitle() -> String? {
        guard !forYouUnseenPosts.isEmpty, searchLink == nil,
              stateValue.with({ $0.reloading }) != .recommended else { return nil }
        let table = forYouList.feed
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
        let show = forYouUnseenPosts.hasPostsAbove(rows: table.allItems.map(\.stableId), firstVisible: firstVisible, firstFullyVisible: firstFullyVisible, atTop: isAtTop(table))
        return show ? newsNewPostsPillTitle() : nil
    }

    func pillTitle() -> String? {
        let state = stateValue.with { $0 }
        guard searchLink == nil, !addedJumpInFlight, !state.addedJumping, state.reloading != .added, let feed = state.added else {
            return nil
        }
        if feed.state.hasNewer {
            return newsNewPostsPillTitle()
        }
        guard let readMax = feed.state.readMaxPosition else {
            return nil
        }
        let tableView = addedList.feed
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
            if let item = tableView.item(at: index) as? NewsPostRowItem, item.post.position > readMax {
                unreadAbove += 1
            }
        }
        if unreadAbove == 0 {
            return nil
        }
        let key = "News.NewPostsCount_other"
        let translation = translate(key: key, [unreadAbove])
        let title = translation == key || translation == "UndefinedKey" ? L.news.controllerNewCount(unreadAbove) : translation
        return "↑ \(title)"
    }

    func pillTapped() {
        goToTopOfAdded()
    }
}
