import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import AlertsUI
import TelegramTheme

extension ChatController {
    func completeViewLoad(threadId64: @escaping ()->Int64?) {
        let context = self.context
        let peerId: PeerId = self.chatInteraction.peerId
        let mode = self.mode
        let chatLocationContextHolder = self.chatLocationContextHolder
        let chatLocationValue = self.chatLocationValue |> distinctUntilChanged
        botCallbackAlertMessageDisposable = (self.botCallbackAlertMessage.get()
            |> deliverOnMainQueue).start(next: { [weak self] (message, isAlert) in
               
                if let strongSelf = self, let message = message {
                    if !message.isEmpty {
                        if isAlert {
                            alert(for: context.window, info: message)
                        } else {
                            strongSelf.chatInteraction.showToaster(.initialize(string: message.fixed, color: theme.colors.text, font: .normal(.text)))
                        }
                    } else {
                        strongSelf.chatInteraction.removeToaster()
                    }
                }
                
            })

        switch mode {

        case .history, .thread:
            
            let unreadCount = chatLocationValue |> mapToSignal { location in
                return context.chatLocationUnreadCount(for: location, contextHolder: chatLocationContextHolder)
            } |> deliverOnMainQueue
            
            let hidesCounters = self.chatInteraction.hiddenChatsFloor != nil
            let counterContext = self.messageCounterContext
            let unseenPersonalMessages = chatLocationValue |> mapToSignal { location in
                var threads: [(peerId: PeerId, threadId: Int64?)] = []
                if !hidesCounters {
                    threads.append((location.peerId, nil))
                    if case let .thread(thread) = location, thread.isForumPost {
                        threads.append((location.peerId, thread.threadId))
                    }
                }
                context.account.viewTracker.updateVisibleMessageCounters(context: counterContext, threads: threads)
                return context.account.viewTracker.unseenPersonalMessagesAndReactionCount(peerId: location.peerId, threadId: location.threadId)
                |> map { (location.threadId, $0) }
            } |> deliverOnMainQueue
    
            var previousCounts: (mentions: Int32, reactions: Int32, pollVotes: Int32, scroller: Int32)?
            weak var previousCountsTheme: TelegramPresentationTheme?
            self.chatUnreadMentionCountDisposable.set(combineLatest(queue: .mainQueue(), unseenPersonalMessages, unreadCount).start(next: { [weak self] result, unreadCount in
                guard let self else { return }
                let (threadId, count) = result
                guard threadId == self.chatLocation.threadId else { return }
                let counts: (mentions: Int32, reactions: Int32, pollVotes: Int32, scroller: Int32) = hidesCounters ? (mentions: 0, reactions: 0, pollVotes: 0, scroller: 0) : (mentions: count.mentionCount, reactions: count.reactionCount, pollVotes: count.pollVoteCount, scroller: Int32(unreadCount))
                self.unreadReactionRefresh.update(threadId: threadId, count: counts.reactions)
                if self.unreadReactionRefresh.pending {
                    self.scheduleHeavyScroll(self.genericView.scroll)
                }
                if let previous = previousCounts, previous == counts, previousCountsTheme === theme {
                    return
                }
                previousCounts = counts
                previousCountsTheme = theme
                self.genericView.updateMentionsCount(mentionsCount: counts.mentions, reactionsCount: counts.reactions, pollVotesCount: counts.pollVotes, scrollerCount: counts.scroller, animated: true)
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

        self.peerInputActivitiesDisposable.set((peerInputActivities
            |> mapToSignal { activities -> Signal<[(Peer, PeerInputActivity)], NoError> in
                var foundAllPeers = true
                var cachedResult: [(Peer, PeerInputActivity)] = []
                previousPeerCache.with { dict -> Void in
                    for (peerId, activity) in activities {
                        if let peer = dict[peerId] {
                            cachedResult.append((peer, activity))
                        } else {
                            foundAllPeers = false
                            break
                        }
                    }
                }
                if foundAllPeers {
                    return .single(cachedResult)
                } else {
                    return context.account.postbox.transaction { transaction -> [(Peer, PeerInputActivity)] in
                        var result: [(Peer, PeerInputActivity)] = []
                        var peerCache: [PeerId: Peer] = [:]
                        for (peerId, activity) in activities {
                            if let peer = transaction.getPeer(peerId) {
                                result.append((peer, activity))
                                peerCache[peerId] = peer
                            }
                        }
                        _ = previousPeerCache.swap(peerCache)
                        return result
                    }
                }
            }
            |> deliverOnMainQueue).start(next: { [weak self] activities in
                if let strongSelf = self, strongSelf.chatInteraction.peerId != strongSelf.context.peerId, strongSelf.mode.customChatContents == nil {
                    strongSelf.genericView.bubblesView.inputActivities = (strongSelf.chatInteraction.peerId, activities)
                    
                    for activity in activities {
                        switch activity.1 {
                        case let .interactingWithEmoji(emoticon, messageId, interaction: interaction):
                            
                            let animations = interaction?.animations ?? []
                            
                            let item = strongSelf.genericView.findItem(by: messageId) as? ChatHistoryMessageRow
                            
                            if let item = item {
                                let mirror = item.isIncoming && item.renderType == .bubble
                                for animation in animations {
                                    delay(Double(animation.timeOffset), closure: { [weak strongSelf] in
                                        guard let strongSelf = strongSelf else {
                                            return
                                        }
                                        strongSelf.emojiEffects.addAnimation(emoticon.fixed, index: animation.index, mirror: mirror, isIncoming: true, messageId: messageId, animationSize: NSMakeSize(350, 350), viewFrame: context.window.bounds, for: context.window.contentView!)
                                    })
                                }
                            }
                            
                            break
                        default:
                            break
                        }
                    }
                }
            }))
        
        
        
        
        
       // var beginHistoryTime:CFAbsoluteTime?

        installScrollHandling()

        genericView.history.addScroll(listener: TableScrollListener { [weak self] position in
            self?.scheduleHeavyScroll(position)
        })

        switch self.mode {

        case .history, .thread:
            let hidesScheduled = self.chatInteraction.hiddenChatsFloor != nil
            let hasScheduledMessages = combineLatest(peerView.get() |> take(1), chatLocationValue |> map { $0.threadId } |> distinctUntilChanged)
            |> mapToSignal { view, threadId -> Signal<Bool, NoError> in
                if hidesScheduled {
                    return .single(false)
                } else if let view = view as? PeerView, let peer = peerViewMainPeer(view) as? TelegramChannel, !peer.hasPermission(.sendSomething) {
                    return .single(false)
                } else {
                    return context.account.viewTracker.scheduledMessagesViewForLocation(.peer(peerId: peerId, threadId: threadId))
                        |> map { view, _, _ in
                            return !view.entries.isEmpty
                    }
                }
            } |> deliverOnMainQueue
            
            hasScheduledMessagesDisposable.set(hasScheduledMessages.start(next: { [weak self] hasScheduledMessages in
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
                if let value = (view as? PeerView)?.cachedData as? CachedChannelData, case let .known(peerId) = value.linkedDiscussionPeerId {
                    return peerId
                }
                return nil
        } |> distinctUntilChanged |> mapToSignal { peerId in
            if let peerId = peerId {
                return context.account.viewTracker.polledChannel(peerId: peerId)
            }
            return .single(Void())
        }

        pollChannelDiscussionDisposable.set(discussion.start())

        let personalChannelSignal: Signal<Void, NoError>

        if peerId.namespace == Namespaces.Peer.CloudUser {
            personalChannelSignal = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.PersonalChannel(id: peerId)) |> mapToSignal { value in
                switch value {
                case let .known(channel):
                    if let channel = channel {
                        return context.account.viewTracker.aroundMessageHistoryViewForLocation(.peer(peerId: channel.peerId, threadId: nil), index: .upperBound, anchorIndex: .upperBound, count: 10, fixedCombinedReadStates: nil) |> map { _ in }
                    } else {
                        return .single(Void())
                    }
                case .unknown:
                    return .single(Void())
                }
            }
        } else {
            personalChannelSignal = .single(Void())
        }

        preloadPersonalChannel.set(personalChannelSignal.start())

        self.premiumOrStarsRequiredDisposable.set(((self.context.engine.peers.isPremiumRequiredToContact([peerId]) |> then(.complete() |> suspendAwareDelay(60.0, queue: Queue.concurrentDefaultQueue()))) |> restart).startStandalone())
    }
}
