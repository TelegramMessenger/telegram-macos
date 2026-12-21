import Foundation
import Postbox
import TelegramCore

import SwiftSignalKit

enum PeerChannelMemberContextKey: Equatable, Hashable {
    case recent
    case recentSearch(String)
    case mentions(threadId: MessageId?, query: String?)
    case admins(String?)
    case contacts(String?)
    case bots(String?)
    case restrictedAndBanned(String?)
    case restricted(String?)
    case banned(String?)
    
}


enum SmallChannelPresence {
    static func peerIds(_ list: [RenderedChannelParticipant]) -> Set<PeerId> {
        let members = list.prefix(200)
        var ids = Set<PeerId>(minimumCapacity: members.count)
        for member in members {
            ids.insert(member.peer.id)
        }
        return ids
    }

    static func onlineCount(_ presences: [PeerId: PeerPresence], timestamp: TimeInterval, globalTime: () -> TimeInterval) -> Int32 {
        guard !presences.isEmpty else {
            return 0
        }
        let serverTime = globalTime()
        let difference = serverTime > 0 ? serverTime - timestamp : 0
        let now = timestamp.rounded(.towardZero) + difference.rounded(.towardZero)
        let recentCutoff = now - TimeInterval(recentPresenceDuration)
        var count: Int32 = 0
        for case let presence as TelegramUserPresence in presences.values {
            switch presence.status {
            case let .present(until):
                if TimeInterval(until) > now { count += 1 }
            case .recently:
                if TimeInterval(presence.lastActivity) > recentCutoff { count += 1 }
            case .none, .lastWeek, .lastMonth:
                break
            }
        }
        return count
    }
}

private struct PeerParticipantKey: Hashable {
    let peerId: Int64
    let participantId: Int64

    init(peerId: PeerId, participantId: PeerId) {
        self.peerId = peerId.toInt64()
        self.participantId = participantId.toInt64()
    }
}

final class PeerChannelMemberCategoriesContextsManagerImpl {
    private var contexts: [PeerId: PeerChannelMemberCategoriesContext] = [:]
    private lazy var onlineContexts = PeerChannelMembersOnlineContexts()
    private var cachedParticipants: [PeerParticipantKey: RenderedChannelParticipant] = [:]

    subscript(peerId: PeerId, participantId: PeerId) -> RenderedChannelParticipant? {
        get {
            cachedParticipants[PeerParticipantKey(peerId: peerId, participantId: participantId)]
        }
        set {
            cachedParticipants[PeerParticipantKey(peerId: peerId, participantId: participantId)] = newValue
        }
    }

    func replayRank(peerId: PeerId, memberId: PeerId, previous: ChannelParticipant, updated: RenderedChannelParticipant) {
        self[peerId, memberId] = updated
        contexts[peerId]?.replayUpdates([(previous, updated, nil)])
    }

    func replayUpdates(peerId: PeerId, _ makeUpdates: @autoclosure () -> [(ChannelParticipant?, RenderedChannelParticipant?, Bool?)]) {
        let context = contexts[peerId]
        guard context != nil || !cachedParticipants.isEmpty else {
            return
        }
        let updates = makeUpdates()
        if !cachedParticipants.isEmpty {
            for (previous, updated, isMember) in updates {
                guard let id = updated?.participant.peerId ?? previous?.peerId,
                      let index = cachedParticipants.index(forKey: PeerParticipantKey(peerId: peerId, participantId: id)) else {
                    continue
                }
                if let updated, isMember != false {
                    cachedParticipants.values[index] = updated
                } else {
                    cachedParticipants.remove(at: index)
                }
            }
        }
        context?.replayUpdates(updates)
    }

    func getContext(peerId: PeerId, key: PeerChannelMemberContextKey, requestUpdate: Bool, updated: @escaping (ChannelMemberListState) -> Void, makeContext: () -> ChannelMemberCategoryListContext) -> (Disposable, PeerChannelMemberCategoryControl) {
        let context: PeerChannelMemberCategoriesContext
        if let current = self.contexts[peerId] {
            context = current
        } else {
            context = PeerChannelMemberCategoriesContext { [weak self] empty in
                assert(Queue.mainQueue().isCurrent())
                if let self, self.contexts[peerId] === empty {
                    self.contexts.removeValue(forKey: peerId)
                }
            }
            self.contexts[peerId] = context
        }
        return context.getContext(key: key, requestUpdate: requestUpdate, updated: updated, makeContext: makeContext)
    }

    func recentOnline(engine: TelegramEngine, peerId: PeerId, updated: @escaping (Int32) -> Void) -> Disposable {
        return onlineContexts.subscribe(peerId: peerId, request: engine.peers.chatOnlineMembers(peerId: peerId), updated: updated)
    }

    func loadMore(peerId: PeerId, control: PeerChannelMemberCategoryControl) {
        if let context = self.contexts[peerId] {
            context.loadMore(control)
        }
    }
}

public final class PeerChannelMemberCategoriesContextsManager {
    private let impl: QueueLocalObject<PeerChannelMemberCategoriesContextsManagerImpl>
    
    private let engine: TelegramEngine
    private let account: Account
    public init(_ engine: TelegramEngine, account: Account) {
        self.engine = engine
        self.account = account
        self.impl = QueueLocalObject(queue: Queue.mainQueue(), generate: {
            return PeerChannelMemberCategoriesContextsManagerImpl()
        })
    }

    public func loadMore(peerId: PeerId, control: PeerChannelMemberCategoryControl?) {
        if let control = control {
            self.impl.with { impl in
                impl.loadMore(peerId: peerId, control: control)
            }
        }
    }
    
    private func getContext(peerId: PeerId, key: PeerChannelMemberContextKey, requestUpdate: Bool, updated: @escaping (ChannelMemberListState) -> Void) -> (Disposable, PeerChannelMemberCategoryControl?) {
        assert(Queue.mainQueue().isCurrent())
        
        return self.impl.syncWith({ impl in
            return impl.getContext(peerId: peerId, key: key, requestUpdate: requestUpdate, updated: updated) {
                PeerChannelMemberCategoriesContext.makeContext(engine: self.engine, account: self.account, peerId: peerId, key: key)
            }
        })

    }
    
    public func transferOwnership(peerId: PeerId, memberId: PeerId, password: String) -> Signal<Void, ChatOwnershipTransferError> {
        return engine.peers.updateChatOwnership(peerId: peerId, memberId: memberId, password: password)
            |> map(Optional.init)
            |> deliverOnMainQueue
            |> beforeNext { [weak self] results in
                if let strongSelf = self, let results = results {
                    strongSelf.impl.with { impl in
                        impl.replayUpdates(peerId: peerId, results.map { ($0.0, $0.1, nil) })
                    }
                }
            }
            |> mapToSignal { _ -> Signal<Void, ChatOwnershipTransferError> in
                return .complete()
        }
    }

    
    public func fetchParticipant(peerId: PeerId, participantId: PeerId) -> Signal<RenderedChannelParticipant?, NoError> {
        let cached: RenderedChannelParticipant? = self.impl.syncWith { impl in
            return impl[peerId, participantId]
        }
        if let cached = cached {
            return .single(cached)
        }
        let engine = self.engine
        let account = self.account
        return engine.peers.fetchChannelParticipant(peerId: peerId, participantId: participantId)
            |> mapToSignal { participant -> Signal<RenderedChannelParticipant?, NoError> in
                guard let participant = participant else { return .single(nil) }
                return account.postbox.loadedPeerWithId(participantId) |> map { peer in
                    return RenderedChannelParticipant(participant: participant, peer: .init(peer))
                }
            }
            |> take(1)
            |> deliverOnMainQueue
            |> beforeNext { [weak self] rendered in
                if let rendered = rendered {
                    self?.impl.with { impl in
                        impl[peerId, participantId] = rendered
                    }
                }
            }
    }

    public func externallyAdded(peerId: PeerId, participant: RenderedChannelParticipant) {
        self.impl.with { impl in
            impl.replayUpdates(peerId: peerId, [(nil, participant, nil)])
        }
    }
    
    public func mentions(peerId: PeerId, threadMessageId: MessageId?, searchQuery: String? = nil, requestUpdate: Bool = true, updated: @escaping (ChannelMemberListState) -> Void) -> (Disposable, PeerChannelMemberCategoryControl?) {
        let key: PeerChannelMemberContextKey = .mentions(threadId: threadMessageId, query: searchQuery)
        return self.getContext(peerId: peerId, key: key, requestUpdate: requestUpdate, updated: updated)
    }
    
    public func recent(peerId: PeerId, searchQuery: String? = nil, requestUpdate: Bool = true, updated: @escaping (ChannelMemberListState) -> Void) -> (Disposable, PeerChannelMemberCategoryControl?) {
        let key: PeerChannelMemberContextKey
        if let searchQuery = searchQuery {
            key = .recentSearch(searchQuery)
        } else {
            key = .recent
        }
        return self.getContext(peerId: peerId, key: key, requestUpdate: requestUpdate, updated: updated)
    }
    
    public func recentOnline(peerId: PeerId) -> Signal<Int32, NoError> {
        return Signal { [weak self] subscriber in
            guard let strongSelf = self else {
                subscriber.putNext(0)
                subscriber.putCompletion()
                return EmptyDisposable
            }
            let disposable = strongSelf.impl.syncWith({ impl -> Disposable in
                return impl.recentOnline(engine: strongSelf.engine, peerId: peerId, updated: { value in
                    subscriber.putNext(value)
                })
            })
            return disposable
            }
            |> runOn(Queue.mainQueue())
    }

    
    public func recentOnlineSmall(peerId: PeerId) -> Signal<Int32, NoError> {
        return recentOnlineSmallCounts(peerId: peerId) |> map { $0.recent } |> distinctUntilChanged
    }

    public func recentOnlineSmallCounts(peerId: PeerId) -> Signal<(total: Int32, recent: Int32), NoError> {
        observeSmallChannelCounts(peerId: peerId)
    }

    public func admins(peerId: PeerId, searchQuery: String? = nil, updated: @escaping (ChannelMemberListState) -> Void) -> (Disposable, PeerChannelMemberCategoryControl?) {
        return self.getContext(peerId: peerId, key: .admins(searchQuery), requestUpdate: true, updated: updated)
    }
    
    public func restricted(peerId: PeerId, searchQuery: String? = nil, updated: @escaping (ChannelMemberListState) -> Void) -> (Disposable, PeerChannelMemberCategoryControl?) {
        return self.getContext(peerId: peerId, key: .restricted(searchQuery), requestUpdate: true, updated: updated)
    }
    
    public func contacts(peerId: PeerId, searchQuery: String? = nil, updated: @escaping (ChannelMemberListState) -> Void) -> (Disposable, PeerChannelMemberCategoryControl?) {
        return self.getContext(peerId: peerId, key: .contacts(searchQuery), requestUpdate: true, updated: updated)
    }
    
    public func banned(peerId: PeerId, searchQuery: String? = nil, updated: @escaping (ChannelMemberListState) -> Void) -> (Disposable, PeerChannelMemberCategoryControl?) {
        return self.getContext(peerId: peerId, key: .banned(searchQuery), requestUpdate: true, updated: updated)
    }
    
    public func restrictedAndBanned(peerId: PeerId, searchQuery: String? = nil, updated: @escaping (ChannelMemberListState) -> Void) -> (Disposable, PeerChannelMemberCategoryControl?) {
        return self.getContext(peerId: peerId, key: .restrictedAndBanned(searchQuery), requestUpdate: true, updated: updated)
    }
    
    public func updateMemberBannedRights(peerId: PeerId, memberId: PeerId, bannedRights: TelegramChatBannedRights?) -> Signal<Void, NoError> {
        return engine.peers.updateChannelMemberBannedRights(peerId: peerId, memberId: memberId, rights: bannedRights)
            |> deliverOnMainQueue
            |> beforeNext { [weak self] (previous, updated, isMember) in
                if let strongSelf = self {
                    strongSelf.impl.with { impl in
                        impl.replayUpdates(peerId: peerId, [(previous, updated, isMember)])
                    }
                }
            }
            |> mapToSignal { _ -> Signal<Void, NoError> in
                return .complete()
        }
    }
    
    public func updateMemberAdminRights(peerId: PeerId, memberId: PeerId, adminRights: TelegramChatAdminRights?, rank: String?, guardBotId: PeerId? = nil) -> Signal<PeerId, UpdateChannelAdminRightsError> {
        let engine = self.engine
        return engine.peers.updateChannelAdminRights(peerId: peerId, adminId: memberId, rights: adminRights, rank: rank)
            |> deliverOnMainQueue
            |> beforeNext { [weak self] result in
                if let strongSelf = self {
                    let (previous, updated) = result
                    strongSelf.impl.with { impl in
                        impl.replayUpdates(peerId: peerId, [(previous, updated, nil)])
                    }
                }
            }
            |> mapToSignal { _ -> Signal<PeerId, UpdateChannelAdminRightsError> in
                if let guardBotId {
                    return engine.peers.toggleChannelJoinRequest(peerId: peerId, enabled: true, guardBotId: guardBotId)
                        |> `catch` { _ -> Signal<Never, NoError> in .complete() }
                        |> castError(UpdateChannelAdminRightsError.self)
                        |> map { _ -> PeerId in return memberId }
                        |> then(.single(memberId))
                }
                return .single(memberId)
        }
    }
    
    public func updateChatRank(peerId: PeerId, memberId: PeerId, rank: String?, participant: RenderedChannelParticipant) -> Signal<Void, UpdateChatRankError> {
        let account = self.account
        return Signal { [weak self] subscriber in
            guard let strongSelf = self else {
                subscriber.putCompletion()
                return EmptyDisposable
            }
            return strongSelf.engine.peers.updateChatRank(peerId: peerId, userId: memberId, rank: rank).start(error: { error in
                subscriber.putError(error)
            }, completed: { [weak self] in
                Queue.mainQueue().async {
                    let updatedParticipant: ChannelParticipant
                    switch participant.participant {
                    case let .creator(id, adminInfo, _):
                        updatedParticipant = .creator(id: id, adminInfo: adminInfo, rank: rank)
                    case let .member(id, invitedAt, adminInfo, banInfo, _, subscriptionUntilDate):
                        updatedParticipant = .member(id: id, invitedAt: invitedAt, adminInfo: adminInfo, banInfo: banInfo, rank: rank, subscriptionUntilDate: subscriptionUntilDate)
                    }
                    let updated = RenderedChannelParticipant(participant: updatedParticipant, peer: participant.peer, peers: participant.peers, presences: participant.presences)
                    if let strongSelf = self {
                        strongSelf.impl.with { impl in
                            impl.replayRank(peerId: peerId, memberId: memberId, previous: participant.participant, updated: updated)
                        }
                    }
                    let _ = (account.postbox.transaction { transaction in
                        let entryId = cachedChannelAdminRanksEntryId(peerId: peerId)
                        var ranks: [PeerId: CachedChannelAdminRank] = [:]
                        if let data = transaction.retrieveItemCacheEntry(id: entryId)?.get(CachedChannelAdminRanks.self) {
                            ranks = data.ranks
                        }
                        if let existingRank = ranks[memberId] {
                            switch existingRank {
                            case .owner:
                                ranks[memberId] = .owner(rank)
                            case .admin:
                                ranks[memberId] = .admin(rank)
                            case .member:
                                ranks[memberId] = .member(rank)
                            }
                        } else {
                            switch updatedParticipant {
                            case .creator:
                                ranks[memberId] = .owner(rank)
                            case let .member(_, _, adminInfo, _, _, _):
                                if adminInfo != nil {
                                    ranks[memberId] = .admin(rank)
                                } else {
                                    ranks[memberId] = .member(rank)
                                }
                            }
                        }
                        if let entry = CodableEntry(CachedChannelAdminRanks(ranks: ranks)) {
                            transaction.putItemCacheEntry(id: entryId, entry: entry)
                        }
                    }).start()
                    subscriber.putCompletion()
                }
            })
        }
    }

    public func addMember(peerId: PeerId, memberId: PeerId) -> Signal<Void, NoError> {
        return engine.peers.addChannelMember(peerId: peerId, memberId: memberId)
            |> map(Optional.init)
            |> `catch` { _ -> Signal<(ChannelParticipant?, RenderedChannelParticipant)?, NoError> in
                return .single(nil)
            }
            |> deliverOnMainQueue
            |> beforeNext { [weak self] result in
                if let strongSelf = self, let (previous, updated) = result {
                    strongSelf.impl.with { impl in
                        impl.replayUpdates(peerId: peerId, [(previous, updated, nil)])
                    }
                }
            }
            |> mapToSignal { _ -> Signal<Void, NoError> in
                return .complete()
        }
    }
    
    public func addMembersAllowPartial(peerId: PeerId, memberIds: [PeerId]) -> Signal<[(PeerId, AddChannelMemberError)], NoError> {
        let signals: [Signal<((ChannelParticipant?, RenderedChannelParticipant)?, PeerId, AddChannelMemberError?), NoError>] = memberIds.map({ memberId in
            return engine.peers.addChannelMember(peerId: peerId, memberId: memberId)
            |> map { result -> ((ChannelParticipant?, RenderedChannelParticipant)?, PeerId, AddChannelMemberError?) in
                return (result, memberId, nil)
            }
            |> `catch` { error -> Signal<((ChannelParticipant?, RenderedChannelParticipant)?, PeerId, AddChannelMemberError?), NoError> in
                return .single((nil, memberId, error))
            }
        })
        return combineLatest(signals)
        |> deliverOnMainQueue
        |> beforeNext { [weak self] results in
            if let strongSelf = self {
                strongSelf.impl.with { impl in
                    for (result, _, _) in results {
                        if let (previous, updated) = result {
                            impl.replayUpdates(peerId: peerId, [(previous, updated, nil)])
                        }
                    }
                }
            }
        }
        |> map { results -> [(PeerId, AddChannelMemberError)] in
            var failedIds: [(PeerId, AddChannelMemberError)] = []
            
            for (_, memberId, error) in results {
                if let error = error {
                    failedIds.append((memberId, error))
                }
            }
            
            return failedIds
        }
    }

    
    public func addMembers(peerId: PeerId, memberIds: [PeerId]) -> Signal<[PeerId], AddChannelMemberError> {
        let signals: [Signal<(ChannelParticipant?, RenderedChannelParticipant)?, AddChannelMemberError>] = memberIds.map({ memberId in
            return engine.peers.addChannelMember(peerId: peerId, memberId: memberId)
                |> map(Optional.init)
                |> `catch` { error -> Signal<(ChannelParticipant?, RenderedChannelParticipant)?, AddChannelMemberError> in
                    if memberIds.count == 1 {
                        return .fail(error)
                    } else {
                        return .single(nil)
                    }
            }
        })
        return combineLatest(signals)
            |> deliverOnMainQueue
            |> beforeNext { [weak self] results in
                if let strongSelf = self {
                    strongSelf.impl.with { impl in
                        for result in results {
                            if let (previous, updated) = result {
                                impl.replayUpdates(peerId: peerId, [(previous, updated, nil)])
                            }
                        }
                    }
                }
            }
            |> mapToSignal { values -> Signal<[PeerId], AddChannelMemberError> in
                return .single(values.compactMap { $0?.1.peer.id })
            }
    }
}

protocol SmallChannelPresenceSource: AnyObject {
    func observeRecentMembers(peerId: PeerId, updated: @escaping (ChannelMemberListState) -> Void) -> Disposable
    func memberPresenceCounts(for ids: Set<PeerId>) -> Signal<Int32, NoError>
}

extension PeerChannelMemberCategoriesContextsManager: SmallChannelPresenceSource {
    func observeRecentMembers(peerId: PeerId, updated: @escaping (ChannelMemberListState) -> Void) -> Disposable {
        recent(peerId: peerId, updated: updated).0
    }

    func memberPresenceCounts(for ids: Set<PeerId>) -> Signal<Int32, NoError> {
        let account = self.account
        let key: PostboxViewKey = .peerPresences(peerIds: ids)
        return account.postbox.combinedView(keys: [key])
        |> map { view -> Int32 in
            guard let presences = (view.views[key] as? PeerPresencesView)?.presences else {
                return 0
            }
            let timestamp = CFAbsoluteTimeGetCurrent() + NSTimeIntervalSince1970
            return SmallChannelPresence.onlineCount(presences, timestamp: timestamp) {
                account.network.globalTime
            }
        }
    }
}

private final class SmallChannelPresenceObservation {
    var ids: Set<PeerId>?
    var revision = 0
    let statuses = MetaDisposable()

    deinit {
        statuses.dispose()
    }
}

extension SmallChannelPresenceSource {
    func observeSmallChannelCounts(peerId: PeerId) -> Signal<(total: Int32, recent: Int32), NoError> {
        return Signal { [weak self] subscriber in
            guard let self else { return EmptyDisposable }
            let observation = SmallChannelPresenceObservation()
            let members = self.observeRecentMembers(peerId: peerId) { [weak self, observation] state in
                guard let self else { return }
                let ids = SmallChannelPresence.peerIds(state.list)
                guard observation.ids != ids else { return }
                observation.ids = ids
                observation.revision += 1
                let revision = observation.revision
                let total = Int32(ids.count)
                let previous = Atomic<Int32?>(value: nil)
                let subscription = self.memberPresenceCounts(for: ids).start(next: { [weak observation] count in
                    guard previous.swap(count) != count else { return }
                    Queue.mainQueue().async {
                        guard observation?.revision == revision else { return }
                        subscriber.putNext((total, count))
                    }
                })
                if observation.revision == revision {
                    observation.statuses.set(subscription)
                } else {
                    subscription.dispose()
                }
            }
            return ActionDisposable { [weak observation] in
                members.dispose()
                observation?.statuses.dispose()
            }
        }
        |> runOn(.mainQueue())
    }
}
