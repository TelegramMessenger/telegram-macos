import Foundation
import HostedRows
import LoomCore; import LoomUI; import PlatformServices
import TelegramCore
import TelegramContext
import Postbox
import SwiftSignalKit
import SceneEffects
import HiddenChats
import ChatHistoryModel
import ChatModeTypes
import TelegramUtils
import InputDataUI

func chatHasCoveringModal(_ context: any AccountContextProtocol) -> Bool {
    let window = context.window
    guard LoomModals.has(in: window) else { return false }
    return LoomModals.controllers(in: window).contains { modal in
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
    var visible: MessageIndex?
    private var applied: [MessageId.Namespace: MessageIndex] = [:]

    mutating func next(canRead: Bool, keepsReadState: Bool) -> MessageIndex? {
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
        let isLocked = ChatUIHooks.shared.appIsLocked() ?? .single(false)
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

    func advanceReadMark(to newest: MessageIndex? = nil) {
        let location = chatLocation
        guard let view = uiState.header.peer, historyView?.locationInput.chatLocation == location else { return }
        readMark.visible = newest ?? readMark.visible
        let keepsReadState = chatHistoryKeepsReadState(peer: view.peers[location.peerId], chatLocation: location)
        guard let index = readMark.next(canRead: interactiveReadEnabled && !chatHasCoveringModal(context), keepsReadState: keepsReadState) else { return }
        ChatUIHooks.shared.clearNotifies(location.peerId, index.id)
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
        if self.installedInteractiveReadingKey == key {
            return
        }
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
        guard !indices.isEmpty, window.isKeyWindow, DustLayer.isAvailable, !TelegramUtilsHooks.shared.isLite(.animations), !LoomModals.has(in: window) else { return }
        let kept = Set(view.filteredEntries.map(\.entry.stableId)), contents = mode.customChatContents, now = Int32(context.timestamp)
        let removed = indices.compactMap { index -> (row: ChatHistoryMessageRow, message: Message)? in
            guard index < history.count, let row = history.item(at: index) as? ChatHistoryMessageRow, row.height < 300, !kept.contains(row.entry.stableId),
                  let message = row.entry.firstMessage else { return nil }
            return (row, message)
        }
        let deleted = Set(context.engine.messages.synchronouslyIsMessageDeletedInteractively(ids: removed.map(\.message.id)))
        let rows = removed.filter { deleted.contains($0.message.id) || $0.message.isAutoremoved(at: now) || contents?.dissolvesOnRemoval($0.message.id) == true }.map(\.row)
        for row in rows where row.view == nil && !(row is ChatHistoryServiceRow) {
            _ = list.drawnDustSnapshot(for: row)?.start { frame, image in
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
        var lowerBound: MessageIndex?
        var upperBound: MessageIndex?
        for i in range.lowerBound ..< range.upperBound {
            let item = genericView.history.item(at: i) as? ChatHistoryMessageRow
            if let message = item?.firstMessage {
                upperBound = MessageIndex(message)
                lowerBound = lowerBound ?? upperBound
            }
        }
        _ = self.visibleMessageRange.swap(upperBound.map { VisibleMessageRange(lowerBound: $0, upperBound: lowerBound) })
    }

    func visibleMessageIdsForReading(_ messageIds: Set<MessageId>) -> Set<MessageId> {
        let history = genericView.history
        guard interactiveReadEnabled, context.window.isKeyWindow, ChatUIHooks.shared.appIsLockedValue() != true, !history.isAnimateScrolling else { return [] }
        let visible = historyMessages().filter { history.visibleHeight(of: $0) > 0 }.flatMap(\.messages)
        return Set(visible.map(\.id).filter { $0.namespace == Namespaces.Message.Cloud && messageIds.contains($0) })
    }

    func scrollToPendingUnread() {
        guard pendingUnreadScroll else {
            return
        }
        var unread: HostedRowItem?
        genericView.history.enumerateItems(reversed: true) { item in
            if item.stableId == AnyHashable(ChatHistoryEntryId.unread) {
                unread = item
                return false
            }
            return true
        }
        guard let item = unread else {
            return
        }
        pendingUnreadScroll = false
        genericView.history.scroll(to: .top(id: item.stableId, innerId: nil, animated: false, focus: .init(focus: false), inset: 0))
    }
}

enum ChatReadingHelpers {
    struct InteractiveReadingKey: Equatable {
        let peerId: PeerId
        let threadId: Int64?
    }

    static func interactiveReadingKey(mode: ChatMode, location: ChatLocation) -> InteractiveReadingKey? {
        switch (mode, location) {
        case (.history, .peer(let peerId)):
            return .init(peerId: peerId, threadId: nil)
        case (.history, .thread(let topic)), (.thread, .thread(let topic)):
            guard topic.isForumPost || topic.isMonoforumPost, topic.threadId != Message.newTopicThreadId else { return nil }
            return .init(peerId: topic.peerId, threadId: topic.threadId)
        default:
            return nil
        }
    }
}

extension Message {
    func isAutoremoved(at now: Int32) -> Bool {
        guard let attribute = autoremoveAttribute, let begin = attribute.countdownBeginTime else { return false }
        return Int64(begin) + Int64(attribute.timeout) < Int64(now)
    }
}
