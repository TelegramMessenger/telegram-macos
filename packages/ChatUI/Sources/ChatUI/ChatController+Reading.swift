import Cocoa
import HostedRows
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import DustLayer
import ChatModeTypes
import TelegramUtils

func chatHasCoveringModal(_ window: Window) -> Bool {
    guard hasModals(window) else { return false }
    return activeModalControllers(for: window).contains { controller in
        guard let modal = controller as? ModalViewController else { return true }
        return modal.isFullScreen || modal.isVisualEffectBackground || modal.background.alphaComponent > 0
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
        let observer = NotificationCenter.default.addObserver(forName: .modalStackDidChange, object: window, queue: .main, using: { [weak window] _ in
            guard let window else { return }
            subscriber.putNext(chatHasCoveringModal(window))
        })
        return ActionDisposable {
            NotificationCenter.default.removeObserver(observer)
        }
    } |> distinctUntilChanged
}

extension ChatController {
    func updateInteractiveReading() {
        switch mode {
        case .history:
            if self.canInteractiveRead() {
                let key = InteractiveReadingKey(peerId: chatInteraction.peerId, threadId: self.chatLocation.threadId)
                if self.installedInteractiveReadingKey == key {
                    return
                }
                self.installedInteractiveReadingKey = key
                self.interactiveReadingDisposable.set(context.engine.messages.installInteractiveReadMessagesAction(peerId: chatInteraction.peerId, threadId: self.chatLocation.threadId))

                let visibleMessageRange = self.visibleMessageRange
                self.interactiveReadReactionsDisposable.set(context.engine.messages.installInteractiveReadReactionsAction(peerId: chatInteraction.peerId, getVisibleRange: {

                    return visibleMessageRange.with { $0 }
                }, didReadReactionsInMessages: { [weak self] idsAndReactions in
                    Queue.mainQueue().after(0.1, {
                        self?.playUnseenReactions(Set(idsAndReactions.keys))
                    })
                }))


            } else {
                self.installedInteractiveReadingKey = nil
                self.interactiveReadingDisposable.set(nil)
                self.interactiveReadReactionsDisposable.set(nil)
            }

        default:
            self.installedInteractiveReadingKey = nil
            self.interactiveReadingDisposable.set(nil)
            self.interactiveReadReactionsDisposable.set(nil)
        }
        
    }

    func checkMessageDeletions(_ previous: ChatHistoryView?, _ currentView: ChatHistoryView, deleted: [Int]) {
        if deleted.isEmpty || TelegramUtilsHooks.shared.isLite(.animations) {
            return
        }
        if hasModals(context.window) || !context.window.isKeyWindow || !DustLayer.isAvailable {
            return
        }
        
        CATransaction.begin()
        

        var expiredMessageStableIds = Set<ChatHistoryEntryId>()
        var dissolvedStableIds = Set<ChatHistoryEntryId>()
        if let previousHistoryView = previous {
            var existingStableIds = Set<ChatHistoryEntryId>()
            for entry in currentView.filteredEntries {
                switch entry.entry {
                case .MessageEntry:
                    existingStableIds.insert(entry.entry.stableId)
                case .groupedPhotos:
                    existingStableIds.insert(entry.entry.stableId)
                default:
                    break
                }
            }
            let currentTimestamp = Int32(context.timestamp)
            let customContents = self.mode.customChatContents
            var maybeRemovedInteractivelyMessageIds: [(ChatHistoryEntryId, EngineMessage.Id)] = []
            for entry in previousHistoryView.filteredEntries {
                let entryStableId = entry.entry.stableId
                switch entry.entry {
                case let .MessageEntry(message, _, _, _, _, _, _):
                    if !existingStableIds.contains(entryStableId) {
                        if customContents?.dissolvesOnRemoval(message.id) == true {
                            expiredMessageStableIds.insert(entryStableId)
                            dissolvedStableIds.insert(entryStableId)
                        } else if let autoremoveAttribute = message.autoremoveAttribute, let countdownBeginTime = autoremoveAttribute.countdownBeginTime {
                            let exipiresAt = countdownBeginTime + autoremoveAttribute.timeout
                            if exipiresAt <= currentTimestamp - 1 {
                                expiredMessageStableIds.insert(entryStableId)
                            } else {
                                maybeRemovedInteractivelyMessageIds.append((entryStableId, message.id))
                            }
                        } else {
                            maybeRemovedInteractivelyMessageIds.append((entryStableId, message.id))
                        }
                    }
                case let .groupedPhotos(entries, _):
                    let isRemoved = !existingStableIds.contains(entryStableId)
                    if isRemoved, let message = entries.first?.message {
                        if let autoremoveAttribute = message.autoremoveAttribute, let countdownBeginTime = autoremoveAttribute.countdownBeginTime {
                            let exipiresAt = countdownBeginTime + autoremoveAttribute.timeout
                            if exipiresAt <= currentTimestamp - 1 {
                                expiredMessageStableIds.insert(entryStableId)
                            } else {
                                maybeRemovedInteractivelyMessageIds.append((entryStableId, message.id))
                            }
                        } else {
                            maybeRemovedInteractivelyMessageIds.append((entryStableId, message.id))
                        }
                    }
                default:
                    break
                }
            }
            
            var testIds: [MessageId] = []
            if !maybeRemovedInteractivelyMessageIds.isEmpty {
                for (_, id) in maybeRemovedInteractivelyMessageIds {
                    testIds.append(id)
                }
            }
            for id in self.context.engine.messages.synchronouslyIsMessageDeletedInteractively(ids: testIds) {
                inner: for (stableId, listId) in maybeRemovedInteractivelyMessageIds {
                    if listId == id {
                        expiredMessageStableIds.insert(stableId)
                        break inner
                    }
                }
            }
        }
        self.currentDeleteAnimationCorrelationIds.formUnion(expiredMessageStableIds)

        if !self.currentDeleteAnimationCorrelationIds.isEmpty {
            var foundItemViews: [NSView] = []
            if let loomHistory = self.genericView.loomHistoryList {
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

    func updateReadingSpace(animated: Bool, isLoading: Bool) {
        guard let readingSpace, !isLoading else {
            return
        }
        let table = genericView.history
        var outgoing = Set<AnyHashable>()
        var newest: (stableId: AnyHashable, index: MessageIndex, outgoing: Bool, timestamp: Int32)?
        let lostAnchor = readingSpace.anchor.flatMap { table.item(stableId: $0) == nil ? readingAnchorIndex : nil }
        var successor: (stableId: AnyHashable, index: MessageIndex)?
        table.enumerateItems(with: { item in
            guard let item = item as? ChatHistoryMessageRow, let message = item.message else {
                return true
            }
            let isOutgoing = !message.flags.contains(.Incoming)
            if isOutgoing {
                outgoing.insert(item.stableId)
            }
            let index = MessageIndex(message)
            if newest == nil || index > newest!.index {
                newest = (item.stableId, index, isOutgoing, message.timestamp)
            }
            if let lostAnchor, index > lostAnchor, successor == nil || index < successor!.index {
                successor = (item.stableId, index)
            }
            return true
        })
        if let successor {
            readingSpace.transfer(to: successor.stableId)
            readingAnchorIndex = successor.index
        }
        let known = readingOutgoing
        readingOutgoing = outgoing
        if let known, let newest, newest.outgoing, !known.contains(newest.stableId), abs(Int32(Date().timeIntervalSince1970) - newest.timestamp) < 120 {
            if textSendFlight?.hasPending == true {
                readingSpace.delayNextGlide(ChatTextSendFlightMotion.verticalDelay)
            }
            readingAnchorIndex = newest.index
            readingSpace.begin(anchor: newest.stableId)
            return
        }
        readingSpace.update()
    }

    func updateVisibleRange(_ range: NSRange) -> Void {
        var lowerBound: MessageIndex?
        var upperBound: MessageIndex?
        for i in range.lowerBound ..< range.upperBound {
            let item = genericView.history.item(at: i) as? ChatHistoryMessageRow
            if lowerBound == nil {
                if let message = item?.firstMessage {
                    lowerBound = MessageIndex(message)
                }
            }
            if let message = item?.firstMessage {
                upperBound = MessageIndex(message)
            }
        }
        if let upperBound = upperBound {
            _ = self.visibleMessageRange.swap(.init(lowerBound: upperBound, upperBound: lowerBound))
        }
    }

    var canProcessVisibleMessageReads: Bool {
        self.interactiveReadEnabled && self.context.window.isKeyWindow
            && ChatUIHooks.shared.appIsLockedValue() != true
            && !self.genericView.history.isAnimateScrolling
    }

    func visibleMessageIdsForReading(_ messageIds: Set<MessageId>) -> Set<MessageId> {
        guard self.canProcessVisibleMessageReads else { return [] }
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

    func followBubbleGradients() {
        guard let readingSpace, !ChatController.debugLegacyMotion else {
            return
        }
        let table = genericView.history
        let range = table.visibleRows(table.frame.height)
        guard range.location != NSNotFound else {
            return
        }
        let loomList = genericView.loomHistoryList?.list
        for index in range.location ..< min(table.count, range.location + range.length) {
            guard let loomList, table.viewNecessary(at: index) == nil else { continue }
            let item = table.item(at: index)
            for image in loomList.readingViewportImages(for: item) {
                readingSpace.mirrorContents(image.layer, id: item.stableId, unitHeight: image.height, key: ChatReadingSpace.gradientKey)
            }
        }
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
