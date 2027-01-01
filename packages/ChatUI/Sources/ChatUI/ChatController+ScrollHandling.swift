import Foundation
import LoomCore
import LoomApp
import TelegramCore
import ChatHistoryModel

extension ChatController: ChatHistoryHost {
    func historyMessages(inset: CGFloat = 0) -> [ChatHistoryMessageRow] {
        let history = genericView.history, visible = history.visibleRows(inset)
        return history.list[visible.lowerBound ..< visible.upperBound].compactMap { $0 as? ChatHistoryMessageRow }
    }

    var loadedMessages: [ChatHistoryMessageRow] { genericView.history.list.compactMap { $0 as? ChatHistoryMessageRow } }

    var visibleHistoryRows: NSRange { genericView.history.visibleRows() }

    var historyPlace: ChatHistoryMachine.Place {
        let history = genericView.history, rows = history.visibleRows()
        let messages = history.list[rows.lowerBound ..< rows.upperBound].compactMap { $0 as? ChatHistoryMessageRow }
        let visible = messages.flatMap(\.messages).filter { $0.adAttribute == nil }.map(\.index).sorted()
        if chatInteraction.isProfileTab { return .init(visible: visible) }
        return .init(visible: visible, showsOldestRow: rows.max >= history.count, showsNewestRow: rows.location == 0, followsNewest: history.followsLiveEdge)
    }

    func applyHistory(_ step: ChatHistoryStep) {
        let removed = scheduledRemovals(step.transition)
        applyTransition(step)
        applyModePolicy(step.transition, removed: removed)
    }

    func afterHistoryFrame(_ work: @escaping () -> Void) -> () -> Void {
        var stopFrames: (() -> Void)?
        var timer: DispatchWorkItem?
        let cancel = { [weak self] in
            self?.remainingHistory = nil
            stopFrames?()
            stopFrames = nil
            timer?.cancel()
            timer = nil
        }
        let run = { [weak self] in
            guard let self, timer != nil else { return }
            cancel()
            if self.openingTransition { self.remainingHistory = work } else { work() }
        }
        if openingTransition { remainingHistory = work; return cancel }
        timer = DispatchWorkItem(block: run)
        stopFrames = genericView.view.loomFrames(maxFps: 0) { _ in run() }
        timer.map { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: $0) }
        return cancel
    }

    func performHistory(_ effect: ChatHistoryMachine.Effect) {
        switch effect {
        case .leaveMessage: cancelMessageFocus()
        case .leaveTopic:
            stopInteractiveReading()
            _ = visibleMessageRange.swap(nil)
        case .loadMoreContents: mode.customChatContents?.loadMore()
        case .scrollToUnread: pendingUnreadScroll = true
        default: break
        }
    }

    func pageProfile(_ direction: ScrollDirection, visible: NSRange) {
        guard visible.length > 0, !profileResetScroll, direction != .none || visible.location == 0 else { return }
        let edge: ChatHistoryMachine.Edge = direction == .bottom ? .newer : .older
        if profileResults.query.isEmpty {
            loader?.send(.scrolled(historyPlace, toward: edge))
        } else if edge == .older, profileCursor != nil {
            searchProfile(profileResults.query)
        }
    }

    func installScrollHandling() {
        let history = genericView.history
        if chatInteraction.isProfileTab {
            history.setScrollHandler(ignoreRestoredScroll: true) { [weak self] scroll in self?.pageProfile(scroll.direction, visible: scroll.visibleRows) }
            return
        }
        genericView.loomHistoryList.motionChanged = { [weak self] moving in
            guard let self else { return }
            loader?.scrolling = moving
            if !moving { updateVisibleRange(visibleHistoryRows) }
            updateInteractiveReading()
            visibleMessagesWork?.cancel()
            guard !moving else { return }
            if let counts = unreadAfterScroll { genericView.show(unread: counts) }
            unreadAfterScroll = nil
            visibleRowsChanged()
        }
        history.setScrollHandler { [weak self] in self?.historyScrolled($0) }
        history.addScroll(listener: TableScrollListener(dispatchWhenVisibleRangeUpdated: false) { [weak self] _ in
            if let self, !genericView.history.liveScrolling { updateInteractiveReading() }
        })
        history.addScroll(listener: TableScrollListener { [weak self] _ in self?.visibleRowsChanged() })
    }

    private func historyScrolled(_ scroll: ScrollPosition) {
        let place = historyPlace
        loader?.send(.scrolled(place, toward: scroll.direction == .top ? .newer : scroll.direction == .bottom ? .older : nil))
        if let pinned = chatInteraction.presentation.tempPinnedMaxId, !place.visible.contains(where: { $0.id == pinned }) {
            chatInteraction.update { $0.withUpdatedTempPinnedMaxId(nil) }
        }
    }

    private func visibleRowsChanged() {
        if mode.isThreadMode, let pinned = chatInteraction.presentation.pinnedMessageId?.others.first {
            let rows = historyMessages()
            if !rows.isEmpty { chatInteraction.update { $0.withUpdatedHidePinnedMessage(rows.contains { $0.message?.id == pinned }) } }
        }
        guard !genericView.history.liveScrolling else { return }
        visibleMessagesWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.handleVisibleMessages() }
        visibleMessagesWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: work)
    }
}
