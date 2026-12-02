import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import MessageUtils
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
    var preloadAdPeerId: PeerId?
    let preloadAdPeerDisposable = MetaDisposable()
    var pendingDynamicAdMessages: [Message] = []
    var pendingDynamicAdMessageInterval: Int?
    var remainingDynamicAdMessageInterval: Int?
    var remainingDynamicAdMessageDistance: CGFloat?
    var nextPendingDynamicMessageId: Int32 = 1
    private var seenMessageIds = Set<MessageId>()
    private var height: CGFloat = 0


    private let disposable = MetaDisposable()
    let context: AdMessagesHistoryContext
    
    private var allAdMessages: (fixed: Message?, opportunistic: [Message], version: Int) = (nil, [], 0) {
            didSet {
                self.allAdMessagesPromise.set(.single(self.allAdMessages))
            }
        }
    private let allAdMessagesPromise = Promise<(fixed: Message?, opportunistic: [Message], version: Int)>((nil, [], 0))
    
    var allMessages: Signal<(fixed: Message?, opportunistic: [Message], version: Int), NoError> {
        return allAdMessagesPromise.get()
    }


    init(context: any AccountContextProtocol, height: Signal<CGFloat, NoError>, peerId: PeerId) {
        self.context = context.engine.messages.adMessages(peerId: peerId)
        let signal = (combineLatest(self.context.state, height)
                      |> deliverOnMainQueue)
        
        disposable.set(signal.start(next: { [weak self] values in
            guard let `self` = self else {
                return
            }
            let (interPostInterval, messages, _, _) = values.0
            let height = values.1
            self.height = height
            
            if let interPostInterval = interPostInterval {
                self.pendingDynamicAdMessages = messages
                self.pendingDynamicAdMessageInterval = Int(interPostInterval)
                
                if self.remainingDynamicAdMessageInterval == nil {
                    self.remainingDynamicAdMessageInterval = Int(interPostInterval)
                }
                if self.remainingDynamicAdMessageDistance == nil {
                    self.remainingDynamicAdMessageDistance = height
                }
                
                self.resetAllAdMessages(messages.first)
            } else {
                var adPeerId: PeerId?
                adPeerId = messages.first?.author?.id
                
                if self.preloadAdPeerId != adPeerId {
                    self.preloadAdPeerId = adPeerId
                    if let adPeerId = adPeerId {
                        let combinedDisposable = DisposableSet()
                        self.preloadAdPeerDisposable.set(combinedDisposable)
                        combinedDisposable.add(context.account.viewTracker.polledChannel(peerId: adPeerId).start())
                        combinedDisposable.add(context.account.addAdditionalPreloadHistoryPeerId(peerId: adPeerId))
                    } else {
                        self.preloadAdPeerDisposable.set(nil)
                    }
                }
                
                self.resetAllAdMessages(messages.first)
            }
        }))

    }
    
    
    private func resetAllAdMessages(_ fixed: Message?) {
        if self.allAdMessages.fixed === fixed && self.allAdMessages.opportunistic.isEmpty && self.allAdMessages.version == 0 {
            return
        }
        self.allAdMessages = (fixed, [], 0)
    }
    
    private func maybeInsertPendingAdMessage(tableView: ChatHistoryViewport, position: ScrollPosition, toLaterRange: (Int, Int), toEarlierRange: (Int, Int)) {
        if self.pendingDynamicAdMessages.isEmpty {
            return
        }
        
        let currentPrefetchDirectionIsToLater = position.direction == .top

        let selectedRange: (Int, Int)
        let range:[Int]
        let reverse: Bool
        if currentPrefetchDirectionIsToLater {
            selectedRange = (toLaterRange.0, toLaterRange.1)
            reverse = true
        } else {
            selectedRange = (toEarlierRange.0, toEarlierRange.1)
            reverse = false
        }
        if selectedRange.0 <= selectedRange.1 {
            if reverse {
                range = (selectedRange.0 ... selectedRange.1).reversed()
            } else {
                range = Array((selectedRange.0 ... selectedRange.1))
            }
        } else {
            range = []
        }
        
        if !range.isEmpty {
            var insertionTimestamp: Int32?
            for i in range {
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
    }
    
    func update(items allVisibleAnchorMessageIds: [(MessageId, Int)], tableView: ChatHistoryViewport, position: ScrollPosition) {
        let visible = tableView.visibleRows()
        
        let toEarlierRange = (visible.upperBound + 1, tableView.count - 1)
        let toLaterRange = (0, visible.lowerBound)

        for (messageId, index) in allVisibleAnchorMessageIds {
            let itemHeight = tableView.item(at: index).height
            
            if self.seenMessageIds.insert(messageId).inserted, let remainingDynamicAdMessageIntervalValue = self.remainingDynamicAdMessageInterval, let remainingDynamicAdMessageDistanceValue = self.remainingDynamicAdMessageDistance {
                
                let remainingDynamicAdMessageInterval = remainingDynamicAdMessageIntervalValue - 1
                let remainingDynamicAdMessageDistance = remainingDynamicAdMessageDistanceValue - itemHeight
                if remainingDynamicAdMessageInterval <= 0 && remainingDynamicAdMessageDistance <= 0.0 {
                    self.remainingDynamicAdMessageInterval = self.pendingDynamicAdMessageInterval
                    self.remainingDynamicAdMessageDistance = self.height
                    self.maybeInsertPendingAdMessage(tableView: tableView, position: position, toLaterRange: toLaterRange, toEarlierRange: toEarlierRange)
                } else {
                    self.remainingDynamicAdMessageInterval = remainingDynamicAdMessageInterval
                    self.remainingDynamicAdMessageDistance = remainingDynamicAdMessageDistance
                }
            }
        }
    }
    
    func markAsSeen(opaqueId: Data) {
        for i in 0 ..< self.pendingDynamicAdMessages.count {
            if let pendingAttribute = self.pendingDynamicAdMessages[i].adAttribute, pendingAttribute.opaqueId == opaqueId {
                self.pendingDynamicAdMessages.remove(at: i)
                break
            }
        }
        self.context.markAsSeen(opaqueId: opaqueId)
    }

    func markAction(opaqueId: Data, media: Bool) {
        self.context.markAction(opaqueId: opaqueId, media: media, fullscreen: false)
    }
    
    func remove(opaqueId: Data) {
        self.context.remove(opaqueId: opaqueId)
    }
    
    deinit {
        disposable.dispose()
        preloadAdPeerDisposable.dispose()
    }
}

enum ChatPlayEffectTarget {
    case premiumSticker
    case animatedEmoji
    case effect
}
