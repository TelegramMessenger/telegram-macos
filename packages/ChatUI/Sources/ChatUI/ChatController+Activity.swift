import ChatModeTypes
import Foundation
import InAppSettings
import LoomTelegram
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils
import TelegramHelpers

struct ChatUnreadCounts: Equatable, LoomEncodableRecord {
    var messages: Int32 = 0
    var mentions: Int32 = 0
    var reactions: Int32 = 0
    var pollVotes: Int32 = 0
}

func visibleMessageCounterThreads(for location: ChatLocation) -> [(peerId: EnginePeer.Id, threadId: Int64?)] {
    guard case let .thread(topic) = location else { return [(location.peerId, nil)] }
    guard topic.isForumPost, topic.threadId != EngineMessage.newTopicThreadId else { return [] }
    return [(topic.peerId, nil), (topic.peerId, topic.threadId)]
}

extension ChatController {
    func show<Value>(_ values: Signal<Value, NoError>, _ apply: @escaping (ChatController, Value) -> Void) {
        presentationDisposable.add((values |> deliverOnMainQueue).start(next: { [weak self] value in
            if let self { apply(self, value) }
        }))
    }

    func followActivity() {
        show(connection) { $0.genericView.bubblesView.connectionStatus = $1 }
        if chatInteraction.peerId != context.peerId, mode.customChatContents == nil { show(typing) { $0.show(typing: $1) } }
        let peerId = chatInteraction.peerId
        show(context.account.pendingMessageManager.pendingMessageCount |> map { $0[peerId] != nil } |> distinctUntilChanged) { $0.chatInteraction.setSending($1) }
        switch mode {
        case .history, .thread:
            show(unread |> distinctUntilChanged) { chat, counts in
                if chat.genericView.history.liveScrolling { chat.unreadAfterScroll = counts }
                else { chat.genericView.show(unread: counts) }
            }
        default: break
        }
        for updates in polls { presentationDisposable.add(updates.start()) }
    }

    private var connection: Signal<ConnectionStatus, NoError> {
        let network = context.account.network.connectionStatus |> mapToSignal { status -> Signal<ConnectionStatus, NoError> in
            if case .online = status { return .single(status) }
            return .single(status) |> delay(1, queue: .mainQueue())
        }
        let updating = context.account.stateManager.isUpdating |> mapToSignal { $0 ? .single(true) |> delay(1, queue: .mainQueue()) : .single(false) }
        return combineLatest(queue: .mainQueue(), network, updating) |> map { status, isUpdating in
            guard isUpdating, case let .online(proxyAddress) = status else { return status }
            return .updating(proxyAddress: proxyAddress)
        }
    }

    private var typing: Signal<[(EnginePeer, PeerInputActivity)], NoError> {
        let account = context.account, engine = context.engine, mode = self.mode, peerId = chatInteraction.peerId
        let isPrivate = peerId.namespace == Namespaces.Peer.CloudUser || peerId.namespace == Namespaces.Peer.SecretChat
        guard chatInteraction.hiddenChatsFloor == nil || !isPrivate else { return .single([]) }
        return chatLocationValue |> mapToSignal { location -> Signal<[(EnginePeer.Id, PeerInputActivity)], NoError> in
            #if DEBUG || SAMPLE_ACCOUNT
            if let activities = OfflineAccountSeed.stressActivities(peerId) { return activities }
            #endif
            return account.peerInputActivities(peerId: .init(peerId: peerId, category: mode.activityCategory(location.threadId)))
        }
        |> mapToSignal { activities in
            guard !activities.isEmpty else { return .single([]) }
            return engine.data.get(EngineDataMap(activities.map { TelegramEngine.EngineData.Item.Peer.Peer(id: $0.0) })) |> map { peers in
                activities.compactMap { id, activity in (peers[id] ?? nil).map { ($0, activity) } }
            }
        }
    }

    private func show(typing activities: [(EnginePeer, PeerInputActivity)]) {
        genericView.bubblesView.show(activities: activities)
        for case let (_, .interactingWithEmoji(emoji, messageId, interaction)) in activities {
            guard let row = genericView.findItem(by: messageId) as? ChatHistoryMessageRow, let message = row.message else { continue }
            let mirror = row.isIncoming && row.renderType == .bubble
            for animation in interaction?.animations ?? [] {
                Queue.mainQueue().after(Double(animation.timeOffset)) { [weak self] in self?.chatInteraction.runEmojiScreenEffect(emoji, message, mirror, true) }
            }
        }
    }

    private var unread: Signal<ChatUnreadCounts, NoError> {
        let context = self.context, holder = chatLocationContextHolder, isHidden = chatInteraction.hiddenChatsFloor != nil
        let tracker: AccountViewTracker = context.account.viewTracker, counterContext = ObjectIdentifier(self).hashValue
        tracker.updateMessageCounterContextShown(context: counterContext, isShown: false)
        return chatLocationValue |> deliverOnMainQueue |> mapToSignal { location -> Signal<ChatUnreadCounts, NoError> in
            tracker.updateVisibleMessageCounters(context: counterContext, threads: visibleMessageCounterThreads(for: location))
            guard !isHidden else { return .single(.init()) }
            let messages = context.chatLocationUnreadCount(for: location, contextHolder: holder)
            let unseen = tracker.unseenPersonalMessagesAndReactionCount(peerId: location.peerId, threadId: location.threadId)
            return combineLatest(messages, unseen) |> map { messages, unseen in
                .init(messages: Int32(messages), mentions: unseen.mentionCount, reactions: unseen.reactionCount, pollVotes: unseen.pollVoteCount)
            }
        }
    }

    private var polls: [Signal<Void, NoError>] {
        let context = self.context, peerId = chatInteraction.peerId, isSavedChat = mode.isSavedMessagesThread
        let tracker: AccountViewTracker = context.account.viewTracker
        let channel = combineLatest(peerView.get(), chatLocationValue) |> map { view, location -> EnginePeer.Id? in
            guard let threadId = location.threadId else { return (view.cachedData as? CachedChannelData)?.linkedDiscussionPeerId.peerId }
            return isSavedChat ? EnginePeer.Id(threadId) : nil
        } |> distinctUntilChanged |> mapToSignal { $0.map { tracker.polledChannel(peerId: $0) } ?? .complete() }
        guard peerId.namespace == Namespaces.Peer.CloudUser else { return [channel] }
        let personal = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.PersonalChannel(id: peerId))
        let history = personal |> mapToSignal { value -> Signal<Void, NoError> in
            guard case let .known(channel?) = value else { return .complete() }
            return tracker.aroundMessageHistoryViewForLocation(.peer(peerId: channel.peerId, threadId: nil), index: .upperBound, anchorIndex: .upperBound,
                                                               count: 10, fixedCombinedReadStates: nil) |> map { _ in }
        }
        guard peerId != context.peerId else { return [channel, history] }
        let requirement = context.engine.peers.isPremiumRequiredToContact([peerId]) |> then(.complete() |> suspendAwareDelay(60, queue: .concurrentDefaultQueue()))
        return [channel, requirement |> restart |> map { _ in }, history]
    }
}
