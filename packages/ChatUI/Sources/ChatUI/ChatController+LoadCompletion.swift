import InputDataUI
import Foundation
import LoomAppKit; import FoundationUtils
import TelegramCore
import TelegramContext
import Postbox
import SwiftSignalKit
import TelegramTheme

func visibleMessageCounterThreads(for location: ChatLocation) -> [(peerId: PeerId, threadId: Int64?)] {
    switch location {
    case let .peer(peerId):
        return [(peerId, nil)]
    case let .thread(topic):
        guard topic.isForumPost, topic.threadId != Message.newTopicThreadId else { return [] }
        return [(topic.peerId, nil), (topic.peerId, topic.threadId)]
    }
}

extension ChatController {
    func completeViewLoad(threadId64: @escaping ()->Int64?) {
        let context = self.context
        let peerId: PeerId = self.chatInteraction.peerId
        let mode = self.mode
        let chatLocationContextHolder = self.chatLocationContextHolder
        let chatLocationValue = self.chatLocationValue |> distinctUntilChanged
        presentationDisposable.add((botCallbackAlertMessage.get()
            |> deliverOnMainQueue).start(next: { [weak self] (message, isAlert) in
               
                if let strongSelf = self, let message = message {
                    if message.isEmpty {
                        strongSelf.chatInteraction.removeToaster()
                    } else if isAlert {
                        LoomAppUI.info(message, for: context.window)
                    } else {
                        strongSelf.chatInteraction.showToaster(message.fixed)
                    }
                }
                
            }))

        switch mode {

        case .history, .thread:
            
            let unreadCount = chatLocationValue |> mapToSignal { location in
                return context.chatLocationUnreadCount(for: location, contextHolder: chatLocationContextHolder)
            } |> deliverOnMainQueue

            let viewTracker: AccountViewTracker = context.account.viewTracker
            let messageCounterContext = ObjectIdentifier(self).hashValue
            viewTracker.updateMessageCounterContextShown(context: messageCounterContext, isShown: false)
            let unseenPersonalMessages = chatLocationValue
            |> deliverOnMainQueue
            |> mapToSignal { location in
                viewTracker.updateVisibleMessageCounters(context: messageCounterContext, threads: visibleMessageCounterThreads(for: location))
                return viewTracker.unseenPersonalMessagesAndReactionCount(peerId: location.peerId, threadId: location.threadId)
            }
    
            var previousCounts: (mentions: Int32, reactions: Int32, pollVotes: Int32, scroller: Int32)?
            weak var previousCountsTheme: TelegramPresentationTheme?
            let hidesCounters = self.chatInteraction.hiddenChatsFloor != nil
            self.chatUnreadMentionCountDisposable.set(combineLatest(queue: .mainQueue(), unseenPersonalMessages, unreadCount).start(next: { [weak self] count, unreadCount in
                let counts: (mentions: Int32, reactions: Int32, pollVotes: Int32, scroller: Int32) = hidesCounters ? (mentions: 0, reactions: 0, pollVotes: 0, scroller: 0) : (mentions: count.mentionCount, reactions: count.reactionCount, pollVotes: count.pollVoteCount, scroller: Int32(unreadCount))
                if let previous = previousCounts, previous == counts, previousCountsTheme === theme {
                    return
                }
                previousCounts = counts
                previousCountsTheme = theme
                self?.genericView.updateMentionsCount(mentionsCount: counts.mentions, reactionsCount: counts.reactions, pollVotesCount: counts.pollVotes, scrollerCount: counts.scroller, animated: true)
            }))

        default:
            self.chatUnreadMentionCountDisposable.set(nil)
        }

        let previousPeerCache = Atomic<[PeerId: Peer]>(value: [:])

        let hidesTyping = self.chatInteraction.hiddenChatsFloor != nil && (peerId.namespace == Namespaces.Peer.CloudUser || peerId.namespace == Namespaces.Peer.SecretChat)

        let peerInputActivities = chatLocationValue |> mapToSignal { location -> Signal<[(PeerId, PeerInputActivity)], NoError> in
            if hidesTyping {
                return .single([])
            }
            return context.account.peerInputActivities(peerId: .init(peerId: peerId, category: mode.activityCategory(location.threadId)))
        }

        self.presentationDisposable.add((peerInputActivities
            |> mapToSignal { activities -> Signal<[(Peer, PeerInputActivity)], NoError> in
                func resolve(_ peers: [PeerId: Peer]) -> [(Peer, PeerInputActivity)] {
                    activities.compactMap { id, activity in peers[id].map { ($0, activity) } }
                }
                let cached = previousPeerCache.with(resolve)
                if cached.count == activities.count { return .single(cached) }
                let items = activities.map { TelegramEngine.EngineData.Item.Peer.Peer(id: $0.0) }
                return context.engine.data.get(EngineDataMap(items)) |> map { result in
                    let peers = result.compactMapValues { $0?._asPeer() }
                    _ = previousPeerCache.swap(peers)
                    return resolve(peers)
                }
            }
            |> deliverOnMainQueue).start(next: { [weak self] activities in
                if let strongSelf = self, strongSelf.chatInteraction.peerId != strongSelf.context.peerId, strongSelf.mode.customChatContents == nil {
                    strongSelf.genericView.bubblesView.inputActivities = (strongSelf.chatInteraction.peerId, activities)
                    
                    for activity in activities {
                        guard case let .interactingWithEmoji(emoticon, messageId, interaction: interaction) = activity.1,
                              let item = strongSelf.genericView.findItem(by: messageId) as? ChatHistoryMessageRow else { continue }
                        let mirror = item.isIncoming && item.renderType == .bubble
                        for animation in interaction?.animations ?? [] {
                            delay(Double(animation.timeOffset), closure: { [weak strongSelf] in
                                guard let strongSelf = strongSelf else {
                                    return
                                }
                                strongSelf.emojiEffects.addAnimation(emoticon.fixed, mirror: mirror, isIncoming: true, messageId: messageId, animationSize: NSMakeSize(350, 350), viewFrame: context.window.bounds, for: context.window.contentView!)
                            })
                        }
                    }
                }
            }))

        installScrollHandling()

        genericView.history.addScroll(listener: TableScrollListener { [weak self] position in
            self?.scheduleHeavyScroll(position)
        })

        switch self.mode {

        case .history, .thread:
            let hidesScheduled = self.chatInteraction.hiddenChatsFloor != nil
            let hasScheduledMessages = combineLatest(peerView.get() |> take(1), chatLocationValue |> map { $0.threadId } |> distinctUntilChanged)
            |> mapToSignal { view, threadId -> Signal<Bool, NoError> in
                let channel = peerViewMainPeer(view) as? TelegramChannel
                if hidesScheduled || channel?.hasPermission(.sendSomething) == false {
                    return .single(false)
                }
                return context.account.viewTracker.scheduledMessagesViewForLocation(.peer(peerId: peerId, threadId: threadId))
                    |> map { view, _, _ in
                        return !view.entries.isEmpty
                }
            } |> deliverOnMainQueue
            
            presentationDisposable.add(hasScheduledMessages.start(next: { [weak self] hasScheduledMessages in
                self?.chatInteraction.update({
                    $0.withUpdatedHasScheduled(hasScheduledMessages)
                })
            }))

        default:
            break
        }

        let discussion: Signal<Void, NoError> = peerView.get()
            |> deliverOnMainQueue
            |> map { view -> PeerId? in
                if let threadId = threadId64() {
                    return PeerId(threadId)
                }
                if let value = view.cachedData as? CachedChannelData, case let .known(peerId) = value.linkedDiscussionPeerId {
                    return peerId
                }
                return nil
        } |> distinctUntilChanged |> mapToSignal { peerId in
            if let peerId = peerId {
                return context.account.viewTracker.polledChannel(peerId: peerId)
            }
            return .single(Void())
        }

        presentationDisposable.add(discussion.start())

        let personalChannelSignal: Signal<Void, NoError>

        if peerId.namespace == Namespaces.Peer.CloudUser {
            personalChannelSignal = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.PersonalChannel(id: peerId)) |> mapToSignal { value in
                guard case let .known(channel?) = value else {
                    return .single(Void())
                }
                return context.account.viewTracker.aroundMessageHistoryViewForLocation(.peer(peerId: channel.peerId, threadId: nil), index: .upperBound, anchorIndex: .upperBound, count: 10, fixedCombinedReadStates: nil) |> map { _ in }
            }
        } else {
            personalChannelSignal = .single(Void())
        }

        presentationDisposable.add(personalChannelSignal.start())

        self.presentationDisposable.add(((self.context.engine.peers.isPremiumRequiredToContact([peerId]) |> then(.complete() |> suspendAwareDelay(60.0, queue: Queue.concurrentDefaultQueue()))) |> restart).startStandalone())
    }
}
