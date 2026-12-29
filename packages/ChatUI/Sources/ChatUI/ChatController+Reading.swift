import Foundation
import HostedRows
import LoomCore; import LoomUI; import PlatformServices
import TelegramCore
import TelegramContext
import SwiftSignalKit
import SceneEffects
import HiddenChats
import ChatHistoryModel
import ChatModeTypes
import TelegramUtils
import InputDataUI

func chatHasCoveringModal(_ context: any AccountContextProtocol) -> Bool {
    LoomModals.controllers(in: context.window).contains { modal in
        modal.isFullScreen || modal.isVisualEffectBackground || modal.background.alphaComponent > 0
    }
}

func chatCoveringModalSignal(_ context: any AccountContextProtocol) -> Signal<Bool, NoError> {
    Signal { [weak context] subscriber in
        let update: (Notification?) -> Void = { _ in subscriber.putNext(context.map(chatHasCoveringModal) ?? false) }
        update(nil)
        let observer = NotificationCenter.default.addObserver(forName: LoomModals.stackDidChange, object: context?.window, queue: .main, using: update)
        return ActionDisposable { NotificationCenter.default.removeObserver(observer) }
    } |> distinctUntilChanged
}

struct ChatReadMark {
    var visible: EngineMessage.Index?
    private var applied: [EngineMessage.Id.Namespace: EngineMessage.Index] = [:]

    mutating func next(canRead: Bool, keepsReadState: Bool) -> EngineMessage.Index? {
        guard let visible else { return nil }
        guard keepsReadState else {
            applied = [:]
            return nil
        }
        guard canRead, applied[visible.id.namespace].map({ $0 < visible }) ?? true else { return nil }
        applied[visible.id.namespace] = visible
        return visible
    }
}

extension ChatController {
    func followReading(_ page: LoomScreenController) {
        guard mode != .preview else { return }
        let isLocked = context.sharedContext.lockStates |> map(\.isScreenLocked) |> distinctUntilChanged
        let hidesUnread = chatInteraction.hiddenChatsFloor == nil ? .single(false) : HiddenChatsContext.context(for: context.account).hasUnread(peerId: chatLocation.peerId)
        let canRead = combineLatest(queue: .mainQueue(), isLocked, page.isKeyWindow.get(), chatCoveringModalSignal(context), hidesUnread)
            |> map { !$0 && $1 && !$2 && !$3 } |> distinctUntilChanged
        show(canRead) { chat, canRead in
            chat.interactiveReadEnabled = canRead
            chat.updateInteractiveReading()
            chat.advanceReadMark()
            if canRead { chat.genericView.history.notifyScrollHandlers() }
        }
    }

    func advanceReadMark(to newest: EngineMessage.Index? = nil) {
        let location = chatLocation
        guard let view = uiState.header.peer, historyView?.locationInput.chatLocation == location else { return }
        readMark.visible = newest ?? readMark.visible
        let keepsReadState = chatHistoryKeepsReadState(peer: view.peers[location.peerId], chatLocation: location)
        guard let index = readMark.next(canRead: interactiveReadEnabled && !chatHasCoveringModal(context), keepsReadState: keepsReadState) else { return }
        context.applyMaxReadIndex(for: location, contextHolder: chatLocationContextHolder, messageIndex: index)
    }

    func followGroupMembers() {
        guard mode != .scheduled, mode != .pinned else { return }
        let members = context.peerChannelMemberCategoriesContextsManager, peerId = chatInteraction.peerId
        let isGroup = peerView.get() |> map { view -> Bool in
            if case .group? = (view.peers[view.peerId] as? TelegramChannel)?.info { return true }
            return false
        } |> distinctUntilChanged
        show(isGroup) { chat, isGroup in
            guard isGroup else { return chat.cancel(.members) }
            let contexts = DisposableSet()
            contexts.add(members.recent(peerId: peerId, updated: { _ in }).0)
            contexts.add(members.admins(peerId: peerId, updated: { _ in }).0)
            chat.run(.members, contexts)
        }
    }

    func stopInteractiveReading() {
        self.installedInteractiveReadingKey = nil
        self.cancel(.reading)
        self.cancel(.readingReactions)
    }

    func updateInteractiveReading() {
        guard historyView?.locationInput.chatLocation == chatLocation,
              let key = ChatReadingHelpers.interactiveReadingKey(mode: mode, location: chatLocation),
              self.canInteractiveRead() else {
            self.stopInteractiveReading()
            return
        }
        guard installedInteractiveReadingKey != key else { return }
        self.installedInteractiveReadingKey = key
        self.run(.reading, context.engine.messages.installInteractiveReadMessagesAction(peerId: key.peerId, threadId: key.threadId))
        guard key.threadId == nil else {
            self.cancel(.readingReactions)
            return
        }

        let visibleMessageRange = self.visibleMessageRange
        self.run(.readingReactions, context.engine.messages.installInteractiveReadReactionsAction(peerId: key.peerId, getVisibleRange: {
            return visibleMessageRange.with { $0 }
        }, didReadReactionsInMessages: { [weak self] idsAndReactions in
            Queue.mainQueue().after(0.1, {
                self?.playUnseenReactions(Set(idsAndReactions.keys))
            })
        }))
    }

    func dissolveRemovedRows(_ indices: [Int], keeping view: ChatHistoryView) {
        let window = context.window, history = genericView.history, list = genericView.loomHistoryList.list
        guard !indices.isEmpty, window.isKeyWindow, DustLayer.isAvailable, !isLite(.animations), !LoomModals.has(in: window) else { return }
        let kept = Set(view.filteredEntries.map(\.entry.stableId)), contents = mode.customChatContents, now = context.timestamp
        let cleared = mode == .history && historyView?.locationInput.chatLocation == view.locationInput.chatLocation
            && ChatReadingHelpers.isCleared(view)
        let removed = indices.compactMap { index -> (row: ChatHistoryMessageRow, message: EngineMessage)? in
            guard let row = history.optionalItem(at: index) as? ChatHistoryMessageRow, row.height < 300, !kept.contains(row.entry.stableId),
                  let message = row.entry.firstMessage else { return nil }
            return (row: row, message: EngineMessage(message))
        }
        let deleted = cleared ? [] : Set(context.engine.messages.synchronouslyIsMessageDeletedInteractively(ids: removed.map(\.message.id)))
        let rows = removed.filter { _, message in
            cleared || deleted.contains(message.id) || message.isAutoremoved(at: now, includingDeadline: true) || contents?.dissolvesOnRemoval(message.id) == true
        }.map(\.row)
        for row in rows where row.view == nil && !(row is ChatLoomHistoryServiceItem) {
            list.drawnDust(for: row) { frame, image in
                guard let dust = ApplyDustAnimation(in: window, frame: frame, image: image, superview: dustLayerView) else { return false }
                dustLayerView = dust
                return true
            }
        }
        if #available(macOS 10.15, *) {
            let ids = Set(rows.map(\.entry.stableId))
            let cards = ChatLoomDrawnService.walletTransferEntries(in: history.view).filter { ids.contains($0.item.entry.stableId) }
            dustLayerView = ApplyDustAnimations(for: cards.map(\.view), superview: dustLayerView) ?? dustLayerView
        }
    }

    func updateVisibleRange(_ range: NSRange) -> Void {
        var lowerBound: EngineMessage.Index?
        var upperBound: EngineMessage.Index?
        for i in range.lowerBound ..< range.upperBound {
            let item = genericView.history.item(at: i) as? ChatHistoryMessageRow
            if let message = item?.firstMessage {
                upperBound = EngineMessage.Index(message)
                lowerBound = lowerBound ?? upperBound
            }
        }
        _ = self.visibleMessageRange.swap(upperBound.map { VisibleMessageRange(lowerBound: $0, upperBound: lowerBound) })
    }

    func visibleMessageIdsForReading(_ messageIds: Set<EngineMessage.Id>) -> Set<EngineMessage.Id> {
        let history = genericView.history
        guard interactiveReadEnabled, context.window.isKeyWindow, !context.sharedContext.lockState.isLocked, !history.isAnimateScrolling else { return [] }
        let visible = historyMessages().filter { history.visibleHeight(of: $0) > 0 }.flatMap(\.messages)
        return Set(visible.map(\.id).filter { $0.namespace == Namespaces.Message.Cloud && messageIds.contains($0) })
    }

    func scrollToPendingUnread() {
        guard pendingUnreadScroll, let item = genericView.history.list.last(where: { $0.stableId == AnyHashable(ChatHistoryEntryId.unread) }) else { return }
        pendingUnreadScroll = false
        genericView.history.scroll(to: .top(id: item.stableId, innerId: nil, animated: false, focus: .init(focus: false), inset: 0))
    }
}

enum ChatReadingHelpers {
    struct InteractiveReadingKey: Equatable {
        let peerId: EnginePeer.Id
        let threadId: Int64?
    }

    static func isCleared(_ historyView: ChatHistoryView) -> Bool {
        guard let view = historyView.originalView, view.tag == nil, !view.isLoading, !view.isLoadingEarlier, !view.isAnchorOnlyWhileLoading,
              !view.holeEarlier, !view.holeLater, view.earlierId == nil, view.laterId == nil else { return false }
        if view.entries.isEmpty { return true }
        guard view.entries.count == 1, case .historyCleared? = (view.entries[0].message.media.first as? TelegramMediaAction)?.action else { return false }
        return true
    }

    static func interactiveReadingKey(mode: ChatMode, location: ChatLocation) -> InteractiveReadingKey? {
        switch (mode, location) {
        case (.history, .peer(let peerId)):
            return .init(peerId: peerId, threadId: nil)
        case (.history, .thread(let topic)), (.thread, .thread(let topic)):
            guard topic.isForumPost || topic.isMonoforumPost, topic.threadId != EngineMessage.newTopicThreadId else { return nil }
            return .init(peerId: topic.peerId, threadId: topic.threadId)
        default:
            return nil
        }
    }
}

extension EngineMessage {
    func isAutoremoved(at now: Int32, includingDeadline: Bool = false) -> Bool {
        guard let attribute = attributes.first(where: { $0 is AutoremoveTimeoutMessageAttribute }) as? AutoremoveTimeoutMessageAttribute,
              let begin = attribute.countdownBeginTime else { return false }
        let deadline = Int64(begin) + Int64(attribute.timeout)
        return includingDeadline ? deadline <= Int64(now) : deadline < Int64(now)
    }
}
