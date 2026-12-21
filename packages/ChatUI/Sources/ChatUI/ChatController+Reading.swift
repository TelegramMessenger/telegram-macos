import Cocoa
import HostedRows
import LoomAppKit
import TelegramCore
import TelegramContext
import Postbox
import SwiftSignalKit
import SceneEffects
import ChatModeTypes
import TelegramUtils
import InputDataUI

func chatHasCoveringModal(_ window: Window) -> Bool {
    guard LoomModals.has(in: window) else { return false }
    return LoomModals.controllers(in: window).contains { modal in
        modal.isFullScreen || modal.isVisualEffectBackground || modal.background.alphaComponent > 0
    }
}

func chatCoveringModalSignal(_ window: Window) -> Signal<Bool, NoError> {
    return Signal<Bool, NoError> { [weak window] subscriber in
        guard let window else {
            subscriber.putNext(false)
            subscriber.putCompletion()
            return EmptyDisposable
        }
        subscriber.putNext(chatHasCoveringModal(window))
        let observer = NotificationCenter.default.addObserver(forName: LoomModals.stackDidChange, object: window, queue: .main, using: { [weak window] _ in
            guard let window else { return }
            subscriber.putNext(chatHasCoveringModal(window))
        })
        return ActionDisposable {
            NotificationCenter.default.removeObserver(observer)
        }
    } |> distinctUntilChanged
}

extension ChatController {
    func stopInteractiveReading() {
        self.installedInteractiveReadingKey = nil
        self.interactiveReadingDisposable.set(nil)
        self.interactiveReadReactionsDisposable.set(nil)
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
        self.interactiveReadingDisposable.set(context.engine.messages.installInteractiveReadMessagesAction(peerId: key.peerId, threadId: key.threadId))
        guard key.threadId == nil else {
            self.interactiveReadReactionsDisposable.set(nil)
            return
        }

        let visibleMessageRange = self.visibleMessageRange
        self.interactiveReadReactionsDisposable.set(context.engine.messages.installInteractiveReadReactionsAction(peerId: key.peerId, getVisibleRange: {
            return visibleMessageRange.with { $0 }
        }, didReadReactionsInMessages: { [weak self] idsAndReactions in
            Queue.mainQueue().after(0.1, {
                self?.playUnseenReactions(Set(idsAndReactions.keys))
            })
        }))
    }

    func checkMessageDeletions(_ previous: ChatHistoryView?, _ currentView: ChatHistoryView, deleted: [Int]) {
        if deleted.isEmpty || TelegramUtilsHooks.shared.isLite(.animations) {
            return
        }
        if LoomModals.has(in: context.window) || !context.window.isKeyWindow || !DustLayer.isAvailable {
            return
        }
        
        CATransaction.begin()
        

        var expiredMessageStableIds = Set<ChatHistoryEntryId>()
        var dissolvedStableIds = Set<ChatHistoryEntryId>()
        if let previousHistoryView = previous {
            var existingStableIds = Set<ChatHistoryEntryId>()
            for entry in currentView.filteredEntries {
                switch entry.entry {
                case .MessageEntry, .groupedPhotos:
                    existingStableIds.insert(entry.entry.stableId)
                default:
                    break
                }
            }
            let currentTimestamp = Int32(context.timestamp)
            let customContents = self.mode.customChatContents
            var maybeRemovedInteractivelyMessageIds: [(ChatHistoryEntryId, EngineMessage.Id)] = []
            func noteRemoved(_ message: Message, stableId: ChatHistoryEntryId) {
                if let autoremoveAttribute = message.autoremoveAttribute, let countdownBeginTime = autoremoveAttribute.countdownBeginTime,
                   ChatReadingHelpers.isAutoremoveExpired(countdownBeginTime: countdownBeginTime, timeout: autoremoveAttribute.timeout, currentTimestamp: currentTimestamp) {
                    expiredMessageStableIds.insert(stableId)
                } else {
                    maybeRemovedInteractivelyMessageIds.append((stableId, message.id))
                }
            }
            for entry in previousHistoryView.filteredEntries {
                let entryStableId = entry.entry.stableId
                switch entry.entry {
                case let .MessageEntry(message, _, _, _, _, _, _):
                    if !existingStableIds.contains(entryStableId) {
                        if customContents?.dissolvesOnRemoval(message.id) == true {
                            expiredMessageStableIds.insert(entryStableId)
                            dissolvedStableIds.insert(entryStableId)
                        } else {
                            noteRemoved(message, stableId: entryStableId)
                        }
                    }
                case let .groupedPhotos(entries, _):
                    let isRemoved = !existingStableIds.contains(entryStableId)
                    if isRemoved, let message = entries.first?.message {
                        noteRemoved(message, stableId: entryStableId)
                    }
                default:
                    break
                }
            }
            
            if !maybeRemovedInteractivelyMessageIds.isEmpty {
                let deletedIds = self.context.engine.messages.synchronouslyIsMessageDeletedInteractively(ids: maybeRemovedInteractivelyMessageIds.map { $0.1 })
                ChatReadingHelpers.matchInteractivelyDeletedStableIds(candidates: maybeRemovedInteractivelyMessageIds, deletedIds: deletedIds, into: &expiredMessageStableIds)
            }
        }
        self.currentDeleteAnimationCorrelationIds.formUnion(expiredMessageStableIds)

        if !self.currentDeleteAnimationCorrelationIds.isEmpty {
            var foundItemViews: [NSView] = []
            let loomHistory = self.genericView.loomHistoryList
            let history = self.genericView.history
            for index in deleted where (0 ..< history.count).contains(index) {
                guard let item = history.item(at: index) as? ChatHistoryMessageRow, item.height < 300,
                      self.currentDeleteAnimationCorrelationIds.contains(item.entry.stableId),
                      item.view == nil, !(item is ChatHistoryServiceRow),
                      let snapshot = loomHistory.list.drawnDustSnapshot(for: item) else { continue }
                if snapshot.start({ frame, image in
                    guard let dust = ApplyDustAnimation(in: self.context.window, frame: frame, image: image, superview: self.dustLayerView) else { return false }
                    self.dustLayerView = dust
                    return true
                }) {
                    self.currentDeleteAnimationCorrelationIds.remove(item.entry.stableId)
                }
            }
            if #available(macOS 10.15, *) {
                for entry in ChatLoomDrawnService.walletTransferEntries(in: self.genericView.history.view) where entry.item.height < 300 && self.currentDeleteAnimationCorrelationIds.contains(entry.item.entry.stableId) {
                    self.currentDeleteAnimationCorrelationIds.remove(entry.item.entry.stableId)
                    foundItemViews.append(entry.view)
                }
            }
            if let dust = ApplyDustAnimations(for: foundItemViews, superview: self.dustLayerView) {
                self.dustLayerView = dust
            }
        }
        self.currentDeleteAnimationCorrelationIds.subtract(dissolvedStableIds)
        CATransaction.commit()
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
        guard self.interactiveReadEnabled, self.context.window.isKeyWindow,
              ChatUIHooks.shared.appIsLockedValue() != true,
              !self.genericView.history.isAnimateScrolling else {
            return []
        }
        var visibleIds = Set<MessageId>()
        self.genericView.history.enumerateVisibleItems(with: { item in
            if let item = item as? ChatHistoryMessageRow, self.genericView.history.visibleHeight(of: item) > 0 {
                for message in item.messages where message.id.namespace == Namespaces.Message.Cloud && messageIds.contains(message.id) {
                    visibleIds.insert(message.id)
                }
            }
            return true
        })
        return visibleIds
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

    static func isAutoremoveExpired(countdownBeginTime: Int32, timeout: Int32, currentTimestamp: Int32) -> Bool {
        Int64(countdownBeginTime) + Int64(timeout) <= Int64(currentTimestamp) - 1
    }

    static func matchInteractivelyDeletedStableIds(candidates: [(ChatHistoryEntryId, EngineMessage.Id)], deletedIds: [EngineMessage.Id], into expired: inout Set<ChatHistoryEntryId>) {
        guard !candidates.isEmpty, !deletedIds.isEmpty else { return }
        var firstStableIdByMessageId: [EngineMessage.Id: ChatHistoryEntryId] = [:]
        firstStableIdByMessageId.reserveCapacity(candidates.count)
        for (stableId, messageId) in candidates where firstStableIdByMessageId[messageId] == nil {
            firstStableIdByMessageId[messageId] = stableId
        }
        for id in deletedIds {
            if let stableId = firstStableIdByMessageId[id] {
                expired.insert(stableId)
            }
        }
    }
}
