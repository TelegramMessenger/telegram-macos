import Foundation
import LoomTelegramAPI
import LoomAppKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext

struct ChatTopVisibleMessageRange: Equatable {
    var lowerBound: MessageId
    var upperBound: MessageId
    var isLast: Bool
}

struct ChatDismissedPins : Equatable {
    let ids: [MessageId]
    let tempMaxId: MessageId?
}

final class ChatAdData {
    var pendingDynamicAdMessages: [Message] = []
    var pendingDynamicAdMessageInterval: Int?
    var remainingDynamicAdMessageInterval: Int?
    var remainingDynamicAdMessageDistance: CGFloat?
    var nextPendingDynamicMessageId: Int32 = 1
    private var seenMessageIds = Set<MessageId>()
    private var height: CGFloat = 0
    private let disposable = MetaDisposable()
    let actions: LoomSponsoredActions
    typealias Feed = (fixed: Message?, opportunistic: [Message], version: Int)
    private let allAdMessagesPromise = Promise<Feed>((nil, [], 0))
    private var allAdMessages: Feed = (nil, [], 0) {
        didSet { allAdMessagesPromise.set(.single(allAdMessages)) }
    }
    var allMessages: Signal<Feed, NoError> { allAdMessagesPromise.get() }

    init(context: any AccountContextProtocol, height: Signal<CGFloat, NoError>, peerId: PeerId) {
        let history = ChatUIHooks.shared.sponsoredHistory(context, peerId)
        actions = history.actions
        let signal = combineLatest(history.messages, height) |> deliverOnMainQueue
        disposable.set(signal.start(next: { [weak self] data, height in
            guard let self else { return }
            let (interPostInterval, messages) = data
            self.height = height
            if let interPostInterval {
                self.pendingDynamicAdMessages = messages
                self.pendingDynamicAdMessageInterval = Int(interPostInterval)
                self.remainingDynamicAdMessageInterval = self.remainingDynamicAdMessageInterval ?? Int(interPostInterval)
                self.remainingDynamicAdMessageDistance = self.remainingDynamicAdMessageDistance ?? height
            }
            let current = self.allAdMessages
            if current.fixed !== messages.first || !current.opportunistic.isEmpty || current.version != 0 {
                self.allAdMessages = (messages.first, [], 0)
            }
        }))
    }

    private func maybeInsertPendingAdMessage(tableView: ChatHistoryViewport, position: ScrollPosition, toLaterRange: (Int, Int), toEarlierRange: (Int, Int)) {
        guard !pendingDynamicAdMessages.isEmpty else { return }
        let isToLater = position.direction == .top
        let range = isToLater ? toLaterRange : toEarlierRange
        guard range.0 <= range.1 else { return }
        let indices = Array(range.0 ... range.1)

        var insertionTimestamp: Int32?
        for i in isToLater ? indices.reversed() : indices {
            let item = tableView.item(at: i) as? ChatHistoryMessageRow
            if let message = item?.message, message.id.namespace == Namespaces.Message.Cloud, message.adAttribute == nil {
                insertionTimestamp = message.timestamp
                break
            }
        }

        if let insertionTimestamp = insertionTimestamp {
            let initialMessage = self.pendingDynamicAdMessages.removeFirst()
            let message = Message(
                stableId: UInt32.max - 1 - UInt32(self.nextPendingDynamicMessageId),
                stableVersion: initialMessage.stableVersion,
                id: MessageId(peerId: initialMessage.id.peerId, namespace: initialMessage.id.namespace, id: self.nextPendingDynamicMessageId),
                globallyUniqueId: nil,
                groupingKey: nil,
                groupInfo: nil,
                threadId: nil,
                timestamp: insertionTimestamp,
                flags: initialMessage.flags,
                tags: initialMessage.tags,
                globalTags: initialMessage.globalTags,
                localTags: initialMessage.localTags, 
                customTags: initialMessage.customTags,
                forwardInfo: initialMessage.forwardInfo,
                author: initialMessage.author,
                text: initialMessage.text,
                attributes: initialMessage.attributes,
                media: initialMessage.media,
                peers: initialMessage.peers,
                associatedMessages: initialMessage.associatedMessages,
                associatedMessageIds: initialMessage.associatedMessageIds,
                associatedMedia: initialMessage.associatedMedia,
                associatedThreadInfo: initialMessage.associatedThreadInfo,
                associatedStories: initialMessage.associatedStories
            )
            self.nextPendingDynamicMessageId += 1

            var allAdMessages = self.allAdMessages
            if allAdMessages.fixed?.adAttribute?.opaqueId == message.adAttribute?.opaqueId {
                allAdMessages.fixed = self.pendingDynamicAdMessages.first?.withUpdatedStableVersion(stableVersion: UInt32(self.nextPendingDynamicMessageId))
            }
            allAdMessages.opportunistic.append(message)
            allAdMessages.version += 1
            self.allAdMessages = allAdMessages
        }
    }
    
    func update(items allVisibleAnchorMessageIds: [(MessageId, Int)], tableView: ChatHistoryViewport, position: ScrollPosition) {
        let visible = tableView.visibleRows()
        
        let toEarlierRange = (visible.upperBound + 1, tableView.count - 1)
        let toLaterRange = (0, visible.lowerBound)

        for (messageId, index) in allVisibleAnchorMessageIds {
            guard seenMessageIds.insert(messageId).inserted, let interval = remainingDynamicAdMessageInterval,
                  let distance = remainingDynamicAdMessageDistance else { continue }
            let remaining = distance - tableView.item(at: index).height
            if interval <= 1 && remaining <= 0 {
                remainingDynamicAdMessageInterval = pendingDynamicAdMessageInterval
                remainingDynamicAdMessageDistance = height
                maybeInsertPendingAdMessage(tableView: tableView, position: position, toLaterRange: toLaterRange, toEarlierRange: toEarlierRange)
            } else {
                remainingDynamicAdMessageInterval = interval - 1
                remainingDynamicAdMessageDistance = remaining
            }
        }
    }

    func markAsSeen(opaqueId: Data) {
        if let index = self.pendingDynamicAdMessages.firstIndex(where: { $0.adAttribute?.opaqueId == opaqueId }) {
            self.pendingDynamicAdMessages.remove(at: index)
        }
        actions.viewed(opaqueId)
    }

    deinit { disposable.dispose() }
}
