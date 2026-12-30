import Foundation
import TelegramCore

import SwiftSignalKit

enum PeerChannelMemberContextKey: Equatable, Hashable {
    case recent
    case recentSearch(String)
    case mentions(threadId: EngineMessage.Id?, query: String?)
    case admins
    case contacts(String?)
    case bots(String?)
    case restrictedAndBanned(String?)
    case restricted(String?)
    case banned(String?)
    
}


enum SmallChannelPresence {
    static func peerIds(_ list: [RenderedChannelParticipant]) -> Set<EnginePeer.Id> {
        let members = list.prefix(200)
        var ids = Set<EnginePeer.Id>(minimumCapacity: members.count)
        for member in members {
            ids.insert(member.peer.id)
        }
        return ids
    }

    static func onlineCount(_ presences: [EnginePeer.Id: EngineRawPeerPresence], timestamp: TimeInterval, globalTime: () -> TimeInterval) -> Int32 {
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

    init(peerId: EnginePeer.Id, participantId: EnginePeer.Id) {
        self.peerId = peerId.toInt64()
        self.participantId = participantId.toInt64()
    }
}

final class PeerChannelMemberCategoriesContextsManagerImpl {
    private var contexts: [EnginePeer.Id: PeerChannelMemberCategoriesContext] = [:]
    private lazy var onlineContexts = PeerChannelMembersOnlineContexts()
    private var cachedParticipants: [PeerParticipantKey: RenderedChannelParticipant] = [:]

    subscript(peerId: EnginePeer.Id, participantId: EnginePeer.Id) -> RenderedChannelParticipant? {
        get {
            cachedParticipants[PeerParticipantKey(peerId: peerId, participantId: participantId)]
        }
        set {
            cachedParticipants[PeerParticipantKey(peerId: peerId, participantId: participantId)] = newValue
        }
    }

    func replayRank(peerId: EnginePeer.Id, memberId: EnginePeer.Id, previous: ChannelParticipant, updated: RenderedChannelParticipant) {
        self[peerId, memberId] = updated
        contexts[peerId]?.replayUpdates([(previous, updated, nil)])
    }

    func replayUpdates(peerId: EnginePeer.Id, _ makeUpdates: @autoclosure () -> [(ChannelParticipant?, RenderedChannelParticipant?, Bool?)]) {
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

    func replayAdded(peerId: EnginePeer.Id, _ results: [(ChannelParticipant?, RenderedChannelParticipant)?]) {
        replayUpdates(peerId: peerId, results.compactMap { $0.map { ($0.0, $0.1, nil) } })
    }

    func getContext(peerId: EnginePeer.Id, key: PeerChannelMemberContextKey, requestUpdate: Bool, updated: @escaping (ChannelMemberListState) -> Void, makeContext: () -> ChannelMemberCategoryListContext) -> (Disposable, PeerChannelMemberCategoryControl) {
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

    func recentOnline(engine: TelegramEngine, peerId: EnginePeer.Id, updated: @escaping (Int32) -> Void) -> Disposable {
        return onlineContexts.subscribe(peerId: peerId, request: engine.peers.chatOnlineMembers(peerId: peerId), updated: updated)
    }

    func loadMore(peerId: EnginePeer.Id, control: PeerChannelMemberCategoryControl) {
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

    public func loadMore(peerId: EnginePeer.Id, control: PeerChannelMemberCategoryControl?) {
        if let control = control {
            self.impl.with { impl in
                impl.loadMore(peerId: peerId, control: control)
            }
        }
    }
    
    private func getContext(peerId: EnginePeer.Id, key: PeerChannelMemberContextKey, requestUpdate: Bool, updated: @escaping (ChannelMemberListState) -> Void) -> (Disposable, PeerChannelMemberCategoryControl?) {
        assert(Queue.mainQueue().isCurrent())
        
        return self.impl.syncWith({ impl in
            return impl.getContext(peerId: peerId, key: key, requestUpdate: requestUpdate, updated: updated) {
                PeerChannelMemberCategoriesContext.makeContext(engine: self.engine, peerId: peerId, key: key)
            }
        })

    }
    
    private func replay<Value, E>(_ signal: Signal<Value, E>, peerId: EnginePeer.Id, _ updates: @escaping (Value) -> [(ChannelParticipant?, RenderedChannelParticipant?, Bool?)]) -> Signal<Value, E> {
        signal |> deliverOnMainQueue |> beforeNext { [weak self] value in
            self?.impl.with { $0.replayUpdates(peerId: peerId, updates(value)) }
        }
    }

    public func transferOwnership(peerId: EnginePeer.Id, memberId: EnginePeer.Id, password: String) -> Signal<Void, ChatOwnershipTransferError> {
        replay(engine.peers.updateChatOwnership(peerId: peerId, memberId: memberId, password: password), peerId: peerId) {
            $0.map { ($0.0, $0.1, nil) }
        } |> mapToSignal { _ in .complete() }
    }

    
    public func fetchParticipant(peerId: EnginePeer.Id, participantId: EnginePeer.Id) -> Signal<RenderedChannelParticipant?, NoError> {
        let cached: RenderedChannelParticipant? = self.impl.syncWith { impl in
            return impl[peerId, participantId]
        }
        if let cached = cached {
            return .single(cached)
        }
        let engine = self.engine
        return engine.peers.fetchChannelParticipant(peerId: peerId, participantId: participantId)
            |> mapToSignal { participant -> Signal<RenderedChannelParticipant?, NoError> in
                guard let participant = participant else { return .single(nil) }
                return engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: participantId)) |> mapToSignal { peer -> Signal<RenderedChannelParticipant?, NoError> in
                    guard let peer else { return .never() }
                    return .single(RenderedChannelParticipant(participant: participant, peer: peer))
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

    public func externallyAdded(peerId: EnginePeer.Id, participant: RenderedChannelParticipant) {
        self.impl.with { impl in
            impl.replayUpdates(peerId: peerId, [(nil, participant, nil)])
        }
    }
    
    public func mentions(peerId: EnginePeer.Id, threadMessageId: EngineMessage.Id?, searchQuery: String? = nil, requestUpdate: Bool = true, updated: @escaping (ChannelMemberListState) -> Void) -> (Disposable, PeerChannelMemberCategoryControl?) {
        let key: PeerChannelMemberContextKey = .mentions(threadId: threadMessageId, query: searchQuery)
        return self.getContext(peerId: peerId, key: key, requestUpdate: requestUpdate, updated: updated)
    }
    
    public func recent(peerId: EnginePeer.Id, searchQuery: String? = nil, requestUpdate: Bool = true, updated: @escaping (ChannelMemberListState) -> Void) -> (Disposable, PeerChannelMemberCategoryControl?) {
        let key: PeerChannelMemberContextKey
        if let searchQuery = searchQuery {
            key = .recentSearch(searchQuery)
        } else {
            key = .recent
        }
        return self.getContext(peerId: peerId, key: key, requestUpdate: requestUpdate, updated: updated)
    }
    
    public func recentOnline(peerId: EnginePeer.Id) -> Signal<Int32, NoError> {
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

    
    public func recentOnlineSmall(peerId: EnginePeer.Id) -> Signal<Int32, NoError> {
        return recentOnlineSmallCounts(peerId: peerId) |> map { $0.recent } |> distinctUntilChanged
    }

    public func recentOnlineSmallCounts(peerId: EnginePeer.Id) -> Signal<(total: Int32, recent: Int32), NoError> {
        observeSmallChannelCounts(peerId: peerId)
    }

    public func admins(peerId: EnginePeer.Id, updated: @escaping (ChannelMemberListState) -> Void) -> (Disposable, PeerChannelMemberCategoryControl?) {
        return self.getContext(peerId: peerId, key: .admins, requestUpdate: true, updated: updated)
    }
    
    public func restricted(peerId: EnginePeer.Id, searchQuery: String? = nil, updated: @escaping (ChannelMemberListState) -> Void) -> (Disposable, PeerChannelMemberCategoryControl?) {
        return self.getContext(peerId: peerId, key: .restricted(searchQuery), requestUpdate: true, updated: updated)
    }
    
    public func contacts(peerId: EnginePeer.Id, searchQuery: String? = nil, updated: @escaping (ChannelMemberListState) -> Void) -> (Disposable, PeerChannelMemberCategoryControl?) {
        return self.getContext(peerId: peerId, key: .contacts(searchQuery), requestUpdate: true, updated: updated)
    }
    
    public func banned(peerId: EnginePeer.Id, searchQuery: String? = nil, updated: @escaping (ChannelMemberListState) -> Void) -> (Disposable, PeerChannelMemberCategoryControl?) {
        return self.getContext(peerId: peerId, key: .banned(searchQuery), requestUpdate: true, updated: updated)
    }
    
    public func restrictedAndBanned(peerId: EnginePeer.Id, searchQuery: String? = nil, updated: @escaping (ChannelMemberListState) -> Void) -> (Disposable, PeerChannelMemberCategoryControl?) {
        return self.getContext(peerId: peerId, key: .restrictedAndBanned(searchQuery), requestUpdate: true, updated: updated)
    }
    
    public func updateMemberBannedRights(peerId: EnginePeer.Id, memberId: EnginePeer.Id, bannedRights: TelegramChatBannedRights?) -> Signal<Void, RemovePeerMemberError> {
        replay(engine.peers.removeChannelMember(peerId: peerId, memberId: memberId, rights: bannedRights ?? TelegramChatBannedRights(flags: [], untilDate: 0)), peerId: peerId) {
            [($0.0, $0.1, $0.2)]
        } |> mapToSignal { _ in .complete() }
    }

    public func updateMemberAdminRights(peerId: EnginePeer.Id, memberId: EnginePeer.Id, adminRights: TelegramChatAdminRights?, rank: String?, guardBotId: EnginePeer.Id? = nil) -> Signal<EnginePeer.Id, UpdateChannelAdminRightsError> {
        let engine = self.engine
        return replay(engine.peers.updateChannelAdminRights(peerId: peerId, adminId: memberId, rights: adminRights, rank: rank), peerId: peerId) {
            [($0.0, $0.1, nil)]
        } |> mapToSignal { _ -> Signal<EnginePeer.Id, UpdateChannelAdminRightsError> in
            if let guardBotId {
                return engine.peers.toggleChannelJoinRequest(peerId: peerId, enabled: true, guardBotId: guardBotId)
                    |> `catch` { _ -> Signal<Never, NoError> in .complete() }
                    |> castError(UpdateChannelAdminRightsError.self)
                    |> map { _ in memberId }
                    |> then(.single(memberId))
            }
            return .single(memberId)
        }
    }

    public func updateChatRank(peerId: EnginePeer.Id, memberId: EnginePeer.Id, rank: String?, participant: RenderedChannelParticipant) -> Signal<Void, UpdateChatRankError> {
        let engine = self.engine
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
                    self?.impl.with { $0.replayRank(peerId: peerId, memberId: memberId, previous: participant.participant, updated: updated) }
                    let _ = engine.itemCache.update(collectionId: 100, id: CachedChannelAdminRanks.cacheKey(peerId: peerId)) { (current: CachedChannelAdminRanks?) -> CachedChannelAdminRanks? in
                        var ranks = current?.ranks ?? [:]
                        switch ranks[memberId] {
                        case .owner: ranks[memberId] = .owner(rank)
                        case .admin: ranks[memberId] = .admin(rank)
                        case .member: ranks[memberId] = .member(rank)
                        case nil: ranks[memberId] = CachedChannelAdminRank(participant: updatedParticipant)
                        }
                        return CachedChannelAdminRanks(ranks: ranks)
                    }.start()
                    subscriber.putCompletion()
                }
            })
        }
    }

    public func addMember(peerId: EnginePeer.Id, memberId: EnginePeer.Id) -> Signal<Void, NoError> {
        let added = engine.peers.addChannelMember(peerId: peerId, memberId: memberId)
            |> map(Optional.init)
            |> `catch` { _ -> Signal<(ChannelParticipant?, RenderedChannelParticipant)?, NoError> in .single(nil) }
        return replay(added, peerId: peerId) { $0.map { [($0.0, $0.1, nil)] } ?? [] }
            |> mapToSignal { _ in .complete() }
    }

    public func addMembersAllowPartial(peerId: EnginePeer.Id, memberIds: [EnginePeer.Id]) -> Signal<[(EnginePeer.Id, AddChannelMemberError)], NoError> {
        let signals: [Signal<((ChannelParticipant?, RenderedChannelParticipant)?, EnginePeer.Id, AddChannelMemberError?), NoError>] = memberIds.map { memberId in
            engine.peers.addChannelMember(peerId: peerId, memberId: memberId)
                |> map { ($0, memberId, nil) }
                |> `catch` { .single((nil, memberId, $0)) }
        }
        return combineLatest(signals) |> deliverOnMainQueue |> beforeNext { [weak self] results in
            self?.impl.with { $0.replayAdded(peerId: peerId, results.map { $0.0 }) }
        } |> map { results in
            results.compactMap { _, memberId, error in error.map { (memberId, $0) } }
        }
    }

    public func addMembers(peerId: EnginePeer.Id, memberIds: [EnginePeer.Id]) -> Signal<[EnginePeer.Id], AddChannelMemberError> {
        let signals: [Signal<(ChannelParticipant?, RenderedChannelParticipant)?, AddChannelMemberError>] = memberIds.map { memberId in
            engine.peers.addChannelMember(peerId: peerId, memberId: memberId)
                |> map(Optional.init)
                |> `catch` { memberIds.count == 1 ? .fail($0) : .single(nil) }
        }
        return combineLatest(signals) |> deliverOnMainQueue |> beforeNext { [weak self] results in
            self?.impl.with { $0.replayAdded(peerId: peerId, results) }
        } |> map { values in
            values.compactMap { $0?.1.peer.id }
        }
    }
}

protocol SmallChannelPresenceSource: AnyObject {
    func observeRecentMembers(peerId: EnginePeer.Id, updated: @escaping (ChannelMemberListState) -> Void) -> Disposable
    func memberPresenceCounts(for ids: Set<EnginePeer.Id>) -> Signal<Int32, NoError>
}

extension PeerChannelMemberCategoriesContextsManager: SmallChannelPresenceSource {
    func observeRecentMembers(peerId: EnginePeer.Id, updated: @escaping (ChannelMemberListState) -> Void) -> Disposable {
        recent(peerId: peerId, updated: updated).0
    }

    func memberPresenceCounts(for ids: Set<EnginePeer.Id>) -> Signal<Int32, NoError> {
        let account = self.account
        return self.engine.peers.presences(peerIds: ids)
        |> map { presences -> Int32 in
            let timestamp = Date().timeIntervalSince1970
            return SmallChannelPresence.onlineCount(presences, timestamp: timestamp) {
                account.network.globalTime
            }
        }
    }
}

private final class SmallChannelPresenceObservation {
    var ids: Set<EnginePeer.Id>?
    var revision = 0
    let statuses = MetaDisposable()

    deinit {
        statuses.dispose()
    }
}

extension SmallChannelPresenceSource {
    func observeSmallChannelCounts(peerId: EnginePeer.Id) -> Signal<(total: Int32, recent: Int32), NoError> {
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
