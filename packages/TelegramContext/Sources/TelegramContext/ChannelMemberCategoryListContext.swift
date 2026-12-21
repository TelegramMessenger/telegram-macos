import Foundation

import TelegramCore

import Postbox
import SwiftSignalKit

private let initialBatchSize: Int32 = 64
private let defaultEmptyTimeout: Double = 2.0 * 60.0
private let headUpdateTimeout: Double = 30.0
private let requestBatchSize: Int32 = 64

public enum ChannelMemberListLoadingState: Equatable {
    case loading(initial: Bool)
    case ready(hasMore: Bool)
}

extension ChannelParticipant {
    public var adminInfo: ChannelParticipantAdminInfo? {
        switch self {
        case .creator:
            return nil
        case let .member(_, _, adminInfo, _, _, _):
            return adminInfo
        }
    }
    
    public var banInfo: ChannelParticipantBannedInfo? {
        switch self {
        case .creator:
            return nil
        case let .member(_, _, _, banInfo, _, _):
            return banInfo
        }
    }
}

extension CachedChannelAdminRank {
    private init(participant: ChannelParticipant) {
        switch participant {
        case let .creator(_, _, rank):
            self = .owner(rank)
        case let .member(_, _, adminInfo, _, rank, _):
            if adminInfo != nil {
                self = .admin(rank)
            } else {
                self = .member(rank)
            }
        }
    }

    private static func ranks(for participants: [RenderedChannelParticipant]) -> [PeerId: CachedChannelAdminRank] {
        var ranks = [PeerId: CachedChannelAdminRank](minimumCapacity: participants.count)
        for rendered in participants {
            let participant = rendered.participant
            ranks[participant.peerId] = CachedChannelAdminRank(participant: participant)
        }
        return ranks
    }

    static func changes(from previous: [RenderedChannelParticipant], to updated: [RenderedChannelParticipant]) -> [PeerId: CachedChannelAdminRank]? {
        guard !updated.isEmpty else { return previous.isEmpty ? nil : [:] }
        if previous.count == updated.count {
            for index in updated.indices.reversed() {
                let old = previous[index].participant
                let new = updated[index].participant
                if old.peerId != new.peerId {
                    let snapshot = ranks(for: updated)
                    return snapshot == ranks(for: previous) ? nil : snapshot
                }
                if CachedChannelAdminRank(participant: old) != CachedChannelAdminRank(participant: new) {
                    let snapshot = ranks(for: updated)
                    if snapshot.count == previous.count { return snapshot }
                    return snapshot == ranks(for: previous) ? nil : snapshot
                }
            }
            return nil
        }
        let snapshot = ranks(for: updated)
        guard snapshot.count <= previous.count else { return snapshot }
        return snapshot == ranks(for: previous) ? nil : snapshot
    }
}

public struct ChannelMemberListState {
    public var list: [RenderedChannelParticipant]
    public var peerStoryStats: [EnginePeer.Id: PeerStoryStats]
    public var loadingState: ChannelMemberListLoadingState
    public init(list: [RenderedChannelParticipant], peerStoryStats: [EnginePeer.Id: PeerStoryStats], loadingState: ChannelMemberListLoadingState) {
        self.list = list
        self.peerStoryStats = peerStoryStats
        self.loadingState = loadingState
    }

    var memberIds: Set<PeerId> {
        guard !list.isEmpty else { return [] }
        var ids = Set<PeerId>(minimumCapacity: list.count)
        for item in list {
            ids.insert(item.peer.id)
        }
        return ids
    }

    static func combined(_ states: [ChannelMemberListState]) -> ChannelMemberListState {
        for state in states {
            if case .loading(initial: true) = state.loadingState, state.list.isEmpty {
                return ChannelMemberListState(list: [], peerStoryStats: [:], loadingState: state.loadingState)
            }
        }
        var result = ChannelMemberListState(list: [], peerStoryStats: [:], loadingState: .ready(hasMore: false))
        var seen = Set<PeerId>()
        for state in states {
            if !state.list.isEmpty {
                if result.list.isEmpty {
                    seen = state.memberIds
                    if seen.count == state.list.count {
                        result.list = state.list
                    } else {
                        seen.removeAll(keepingCapacity: true)
                        result.list = state.list.filter { seen.insert($0.peer.id).inserted }
                    }
                } else {
                    for member in state.list where seen.insert(member.peer.id).inserted {
                        result.list.append(member)
                    }
                }
            }
            if !state.peerStoryStats.isEmpty {
                if result.peerStoryStats.isEmpty {
                    result.peerStoryStats = state.peerStoryStats
                } else {
                    result.peerStoryStats.merge(state.peerStoryStats) { _, newer in newer }
                }
            }
            result.loadingState = state.loadingState
            if state.loadingState != .ready(hasMore: false) { break }
        }
        return result
    }
}

enum ChannelMemberListCategory {
    case recent
    case recentSearch(String)
    case mentions(MessageId?, String?)
    case admins(String?)
    case contacts(String?)
    case bots(String?)
    case restricted(String?)
    case banned(String?)

    private func includes(_ participant: ChannelParticipant, isMember: Bool?) -> Bool {
        switch self {
        case .admins:
            return participant.adminInfo != nil
        case .restricted:
            return participant.banInfo?.rights.flags.contains(.banReadMessages) == false
        case .banned:
            return participant.banInfo?.rights.flags.contains(.banReadMessages) == true
        case .recent, .recentSearch, .contacts, .bots:
            return isParticipantMember(participant, infoIsMember: isMember)
        case .mentions:
            return false
        }
    }

    private enum Update {
        case upsert
        case remove
        case checkPrevious
    }

    private func action(for updated: RenderedChannelParticipant, isMember: Bool?) -> Update {
        switch self {
        case let .admins(query):
            if let query, !updated.peer.indexName.matchesByTokens(query) {
                return .checkPrevious
            }
            if case .member(_, _, nil, _, _, _) = updated.participant {
                return .remove
            }
            return .upsert
        case let .recentSearch(query):
            return isParticipantMember(updated.participant, infoIsMember: isMember) && updated.peer.indexName.matchesByTokens(query) ? .upsert : .checkPrevious
        default:
            return includes(updated.participant, isMember: isMember) ? .upsert : .checkPrevious
        }
    }

    func replaying(_ updates: [(ChannelParticipant?, RenderedChannelParticipant?, Bool?)], on original: [RenderedChannelParticipant]) -> [RenderedChannelParticipant]? {
        let mayInsert: Bool
        switch self {
        case .mentions, .contacts(.some), .bots(.some):
            return nil
        case .contacts(nil), .bots(nil):
            mayInsert = false
        default:
            mayInsert = true
        }
        var list = original
        var changed = false
        for (prior, updated, isMember) in updates {
            if let updated {
                switch action(for: updated, isMember: isMember) {
                case .upsert:
                    let id = updated.peer.id
                    if let index = list.firstIndex(where: { $0.peer.id == id }) {
                        list[index] = updated
                        changed = true
                    } else if mayInsert {
                        list.insert(updated, at: 0)
                        changed = true
                    }
                    continue
                case .remove:
                    let id = updated.peer.id
                    if let index = list.firstIndex(where: { $0.peer.id == id }) {
                        list.remove(at: index)
                        changed = true
                    }
                    continue
                case .checkPrevious:
                    break
                }
            }

            guard let id = prior?.peerId ?? updated?.peer.id else { continue }
            let index = list.firstIndex(where: { $0.peer.id == id })
            guard let previous = index.map({ list[$0].participant }) ?? prior, includes(previous, isMember: nil) else { continue }
            let previousId = previous.peerId
            if let removal = previousId == id ? index : list.firstIndex(where: { $0.peer.id == previousId }) {
                list.remove(at: removal)
                changed = true
            }
            if case .admins = self, let updated, case .creator = updated.participant {
                list.insert(updated, at: 0)
                changed = true
            }
        }
        return changed ? list : nil
    }

}

protocol ChannelMemberCategoryListContext {
    var listState: Signal<ChannelMemberListState, NoError> { get }
    func loadMore()
    func reset(_ force: Bool)
    func replayUpdates(_ updates: [(ChannelParticipant?, RenderedChannelParticipant?, Bool?)])
    func forceUpdateHead()
}

private func isParticipantMember(_ participant: ChannelParticipant, infoIsMember: Bool?) -> Bool {
    if let banInfo = participant.banInfo {
        return !banInfo.rights.flags.contains(.banReadMessages) && banInfo.isMember
    } else if let infoIsMember = infoIsMember {
        return infoIsMember
    } else {
        return true
    }
}

protocol ChannelMemberListPaging: AnyObject {
    var listStateValue: ChannelMemberListState { get set }
    var loadingDisposable: Disposable? { get set }
    var pageRevision: Int { get set }
    func loadMoreSignal(count: Int32) -> Signal<[RenderedChannelParticipant], NoError>
    func checkUpdateHead()
}

extension ChannelMemberListPaging {
    func loadMore() {
        self.loadMoreInternal(initial: false)
    }

    fileprivate func loadMoreInternal(initial: Bool) {
        guard case .ready(true) = self.listStateValue.loadingState else {
            return
        }

        var state = listStateValue
        state.loadingState = .loading(initial: initial)
        publishPageState(state)
    }

    func reset(_ force: Bool) {
        var state = listStateValue
        if case .loading = state.loadingState, state.list.isEmpty {
            return
        }
        if !force && state.list.count > Int(initialBatchSize) {
            state.list = Array(state.list.prefix(Int(initialBatchSize)))
        }
        state.loadingState = .ready(hasMore: true)
        publishPageState(state)
    }

    fileprivate func publishPageState(_ state: ChannelMemberListState) {
        pageRevision &+= 1
        let revision = pageRevision
        let previous = loadingDisposable
        loadingDisposable = nil
        previous?.dispose()
        guard revision == pageRevision else { return }
        listStateValue = state
        guard case .loading = state.loadingState, revision == pageRevision else { return }
        let loadCount = state.list.isEmpty ? initialBatchSize : requestBatchSize
        let request = loadMoreSignal(count: loadCount).start(next: { [weak self] members in
            Queue.mainQueue().async { [weak self] in
                guard let self, self.pageRevision == revision else { return }
                self.appendMembersAndFinishLoading(members)
            }
        })
        if revision == pageRevision {
            loadingDisposable = request
        } else {
            request.dispose()
        }
    }

    private func mergedMembers(_ first: [RenderedChannelParticipant], followedBy second: [RenderedChannelParticipant]) -> [RenderedChannelParticipant] {
        guard !first.isEmpty else { return second }
        guard !second.isEmpty else { return first }
        var result = first
        var existingIds = Set<PeerId>(minimumCapacity: first.count)
        for member in first {
            existingIds.insert(member.peer.id)
        }
        for index in second.indices where !existingIds.contains(second[index].peer.id) {
            result.append(second[index])
        }
        return result
    }

    func updateHeadMembers(_ headMembers: [RenderedChannelParticipant]?) {
        if let headMembers = headMembers {
            var state = listStateValue
            state.list = mergedMembers(headMembers, followedBy: state.list)
            publishPageState(state)
        }
    }

    private func appendMembersAndFinishLoading(_ members: [RenderedChannelParticipant]) {
        var firstLoad = false
        if case .loading = self.listStateValue.loadingState, self.listStateValue.list.isEmpty {
            firstLoad = true
        }
        let list = mergedMembers(listStateValue.list, followedBy: members)
        var listStateValue = self.listStateValue
        listStateValue.list = list
        listStateValue.loadingState = .ready(hasMore: members.count >= requestBatchSize)
        self.listStateValue = listStateValue
        if firstLoad {
            self.checkUpdateHead()
        }
    }
}

private final class ChannelMemberSingleCategoryListContext: ChannelMemberCategoryListContext, ChannelMemberListPaging {
    private let engine: TelegramEngine
    private let account: Account
    private let peerId: PeerId
    private let category: ChannelMemberListCategory
    
    var listStateValue: ChannelMemberListState {
        didSet {
            self.listStatePromise.set(.single(self.listStateValue))
            if case .admins(nil) = self.category, case .ready = self.listStateValue.loadingState {
                if let ranks = CachedChannelAdminRank.changes(from: oldValue.list, to: self.listStateValue.list) {
                    let _ = updateCachedChannelAdminRanks(postbox: account.postbox, peerId: self.peerId, ranks: ranks).start()
                }
            }
        }
    }

    private var listStatePromise: Promise<ChannelMemberListState>
    var listState: Signal<ChannelMemberListState, NoError> {
        let postbox = self.account.postbox
        return self.listStatePromise.get()
        |> mapToSignal { state -> Signal<ChannelMemberListState, NoError> in
            let key: PostboxViewKey = .peerStoryStats(peerIds: state.memberIds)
            return postbox.combinedView(keys: [key])
            |> map { views -> ChannelMemberListState in
                var state = state
                if let view = views.views[key] as? PeerStoryStatsView {
                    state.peerStoryStats = view.storyStats
                }
                
                return state
            }
        }
    }

    
    var loadingDisposable: Disposable?
    var pageRevision = 0
    private let headUpdateDisposable = MetaDisposable()
    
    private var headUpdateTimer: SwiftSignalKit.Timer?
    
    init(engine: TelegramEngine, account: Account, peerId: PeerId, category: ChannelMemberListCategory) {
        self.engine = engine
        self.peerId = peerId
        self.category = category
        self.account = account
        self.listStateValue = ChannelMemberListState(list: [], peerStoryStats: [:], loadingState: .ready(hasMore: true))
        self.listStatePromise = Promise(self.listStateValue)
        self.loadMoreInternal(initial: true)
    }
    
    deinit {
        self.loadingDisposable?.dispose()
        self.headUpdateDisposable.dispose()
        self.headUpdateTimer?.invalidate()
    }
    
    private func loadSignal(offset: Int32, count: Int32, hash: Int64) -> Signal<[RenderedChannelParticipant]?, NoError> {
        let requestCategory: ChannelMembersCategory
        var adminQuery: String? = nil
        switch self.category {
        case .recent:
            requestCategory = .recent(.all)
        case let .recentSearch(query):
            requestCategory = .recent(.search(query))
        case let .mentions(threadId, query):
            if let query = query, !query.isEmpty {
                requestCategory = .mentions(threadId: threadId, filter: .search(query))
            } else {
                requestCategory = .mentions(threadId: threadId, filter: .all)
            }
        case let .admins(query):
            requestCategory = .admins
            adminQuery = query
        case let .contacts(query):
            requestCategory = .contacts(query.flatMap(ChannelMembersCategoryFilter.search) ?? .all)
        case let .bots(query):
            requestCategory = .bots(query.flatMap(ChannelMembersCategoryFilter.search) ?? .all)
        case let .restricted(query):
            requestCategory = .restricted(query.flatMap(ChannelMembersCategoryFilter.search) ?? .all)
        case let .banned(query):
            requestCategory = .banned(query.flatMap(ChannelMembersCategoryFilter.search) ?? .all)
        }
        return engine.peers.channelMembers(peerId: self.peerId, category: requestCategory, offset: offset, limit: count, hash: hash) |> map { members in
            switch requestCategory {
            case .admins:
                if let query = adminQuery {
                    return members?.filter({TelegramContextHooks.shared.peerTitle($0.peer._asPeer()).lowercased().components(separatedBy: " ").contains(where: {$0.hasPrefix(query.lowercased())})})
                }
            default:
                break
            }
            return members
        }
    }
    
    func loadMoreSignal(count: Int32) -> Signal<[RenderedChannelParticipant], NoError> {
        return self.loadSignal(offset: Int32(self.listStateValue.list.count), count: count, hash: 0)
            |> map { value -> [RenderedChannelParticipant] in
                return value ?? []
        }
    }
    
    func forceUpdateHead() {
        self.headUpdateTimer = nil
        self.checkUpdateHead()
    }
    
    func checkUpdateHead() {
        if self.listStateValue.list.isEmpty {
            return
        }
        
        if self.headUpdateTimer == nil {
            let headUpdateTimer = SwiftSignalKit.Timer(timeout: headUpdateTimeout, repeat: false, completion: { [weak self] in
                guard let strongSelf = self else {
                    return
                }
                
                var acc: UInt64 = 0
                                
                for i in 0 ..< min(strongSelf.listStateValue.list.count, Int(initialBatchSize)) {
                    let peerId = strongSelf.listStateValue.list[i].peer.id
                    combineInt64Hash(&acc, with: peerId)
                }
                let hashResult = finalizeInt64Hash(acc)

                strongSelf.headUpdateDisposable.set((strongSelf.loadSignal(offset: 0, count: initialBatchSize, hash: hashResult)
                    |> deliverOnMainQueue).start(next: { members in
                        self?.updateHeadMembers(members)
                    }))
                }, queue: Queue.mainQueue())
            self.headUpdateTimer = headUpdateTimer
            headUpdateTimer.start()
        }
    }
    
    fileprivate func replayUpdates(_ updates: [(ChannelParticipant?, RenderedChannelParticipant?, Bool?)]) {
        if let list = category.replaying(updates, on: listStateValue.list) {
            var listStateValue = self.listStateValue
            listStateValue.list = list
            self.listStateValue = listStateValue
        }
    }

}

private final class ChannelMemberMultiCategoryListContext: ChannelMemberCategoryListContext {
    private var contexts: [ChannelMemberSingleCategoryListContext] = []

    var listState: Signal<ChannelMemberListState, NoError> {
        let signals: [Signal<ChannelMemberListState, NoError>] = self.contexts.map { context in
            return context.listState
        }
        return combineLatest(signals) |> map { listStates -> ChannelMemberListState in
            return ChannelMemberListState.combined(listStates)
        }
    }

    init(engine: TelegramEngine, account: Account, peerId: PeerId, categories: [ChannelMemberListCategory]) {
        self.contexts = categories.map { category in
            return ChannelMemberSingleCategoryListContext(engine: engine, account: account, peerId: peerId, category: category)
        }
    }

    func loadMore() {
        loop: for context in self.contexts {
            switch context.listStateValue.loadingState {
            case .loading:
                break loop
            case let .ready(hasMore):
                if hasMore {
                    context.loadMore()
                }
            }
        }
    }

    func reset(_ force: Bool) {
        for context in self.contexts {
            context.reset(force)
        }
    }

    func forceUpdateHead() {
        for context in self.contexts {
            context.forceUpdateHead()
        }
    }

    func replayUpdates(_ updates: [(ChannelParticipant?, RenderedChannelParticipant?, Bool?)]) {
        for context in self.contexts {
            context.replayUpdates(updates)
        }
    }
}

public struct PeerChannelMemberCategoryControl {
    fileprivate let key: PeerChannelMemberContextKey
}

private let memberUpdateRevision = Atomic(value: 0)

func nextMemberUpdateRevision() -> Int {
    memberUpdateRevision.modify { $0 + 1 }
}

private final class PeerChannelMemberContextWithSubscribers {
    private final class Subscription: Disposable {
        private weak var owner: PeerChannelMemberContextWithSubscribers?
        private(set) var isDisposed = false

        init(_ owner: PeerChannelMemberContextWithSubscribers) {
            self.owner = owner
        }

        func dispose() {
            Queue.mainQueue().async { [self] in
                guard !isDisposed else { return }
                isDisposed = true
                owner?.remove(self)
            }
        }
    }

    let context: ChannelMemberCategoryListContext
    private let emptyTimeout: Double
    private var subscribers: [(token: Subscription, updated: (ChannelMemberListState) -> Void)] = []
    private var revision = 0
    private var disposable: Disposable?
    private let becameEmpty: () -> Void
    
    private var emptyTimer: SwiftSignalKit.Timer?
    private var currentValue: ChannelMemberListState?

    
    init(context: ChannelMemberCategoryListContext, emptyTimeout: Double, becameEmpty: @escaping () -> Void) {
        self.context = context
        self.emptyTimeout = emptyTimeout
        self.becameEmpty = becameEmpty
        self.disposable = context.listState.start(next: { [weak self] value in
            let revision = nextMemberUpdateRevision()
            if Queue.mainQueue().isCurrent() {
                self?.deliver(value, revision: revision)
            } else {
                DispatchQueue.main.async {
                    self?.deliver(value, revision: revision)
                }
            }
        })
    }
    
    deinit {
        self.disposable?.dispose()
        self.emptyTimer?.invalidate()
    }

    private func deliver(_ value: ChannelMemberListState, revision currentRevision: Int) {
        guard currentRevision > revision else { return }
        revision = currentRevision
        currentValue = value
        let readers = subscribers
        for index in readers.indices {
            guard revision == currentRevision else { break }
            if !readers[index].token.isDisposed {
                readers[index].updated(value)
            }
        }
    }
    
    private func resetAndBeginEmptyTimer() {
        self.context.reset(false)
        self.emptyTimer?.invalidate()
        let emptyTimer = SwiftSignalKit.Timer(timeout: self.emptyTimeout, repeat: false, completion: { [weak self] in
            if let strongSelf = self {
                if strongSelf.subscribers.isEmpty {
                    strongSelf.becameEmpty()
                }
            }
            }, queue: Queue.mainQueue())
        self.emptyTimer = emptyTimer
        emptyTimer.start()
    }
    
    func subscribe(requestUpdate: Bool, updated: @escaping (ChannelMemberListState) -> Void) -> Disposable {
        let wasEmpty = self.subscribers.isEmpty
        let subscription = Subscription(self)
        self.subscribers.append((subscription, updated))
        if let currentValue = self.currentValue {
            updated(currentValue)
        }

        if wasEmpty {
            self.emptyTimer?.invalidate()
            if requestUpdate {
                self.context.forceUpdateHead()
            }
        }
        return subscription
    }

    private func remove(_ subscription: Subscription) {
        guard let index = subscribers.firstIndex(where: { $0.token === subscription }) else { return }
        subscribers.remove(at: index)
        if subscribers.isEmpty {
            resetAndBeginEmptyTimer()
        }
    }
}

final class PeerChannelMemberCategoriesContext {
    private let becameEmpty: (PeerChannelMemberCategoriesContext) -> Void
    private var contexts: [PeerChannelMemberContextKey: PeerChannelMemberContextWithSubscribers] = [:]

    init(becameEmpty: @escaping (PeerChannelMemberCategoriesContext) -> Void) {
        self.becameEmpty = becameEmpty
    }

    func getContext(key: PeerChannelMemberContextKey, requestUpdate: Bool, updated: @escaping (ChannelMemberListState) -> Void, makeContext: () -> ChannelMemberCategoryListContext) -> (Disposable, PeerChannelMemberCategoryControl) {
        assert(Queue.mainQueue().isCurrent())
        if let current = self.contexts[key] {
            return (current.subscribe(requestUpdate: requestUpdate, updated: updated), PeerChannelMemberCategoryControl(key: key))
        }
        let emptyTimeout: Double
        switch key {
        case .admins(nil), .banned(nil), .restricted(nil), .restrictedAndBanned(nil), .recent:
            emptyTimeout = defaultEmptyTimeout
        default:
            emptyTimeout = 0.0
        }
        let context = makeContext()
        let contextWithSubscribers = PeerChannelMemberContextWithSubscribers(context: context, emptyTimeout: emptyTimeout, becameEmpty: { [weak self] in
            assert(Queue.mainQueue().isCurrent())
            guard let self, self.contexts.removeValue(forKey: key) != nil else { return }
            if self.contexts.isEmpty {
                self.becameEmpty(self)
            }
        })
        self.contexts[key] = contextWithSubscribers
        return (contextWithSubscribers.subscribe(requestUpdate: requestUpdate, updated: updated), PeerChannelMemberCategoryControl(key: key))
    }

    static func makeContext(engine: TelegramEngine, account: Account, peerId: PeerId, key: PeerChannelMemberContextKey) -> ChannelMemberCategoryListContext {
        switch key {
        case .recent, .recentSearch, .admins, .contacts, .bots, .mentions:
            let mappedCategory: ChannelMemberListCategory
            switch key {
            case .recent:
                mappedCategory = .recent
            case let .recentSearch(query):
                mappedCategory = .recentSearch(query)
            case let .admins(query):
                mappedCategory = .admins(query)
            case let .contacts(query):
                mappedCategory = .contacts(query)
            case let .bots(query):
                mappedCategory = .bots(query)
            case let .mentions(threadId, query):
                mappedCategory = .mentions(threadId, query)
            default:
                mappedCategory = .recent
            }
            return ChannelMemberSingleCategoryListContext(engine: engine, account: account, peerId: peerId, category: mappedCategory)
        case let .restrictedAndBanned(query):
            return ChannelMemberMultiCategoryListContext(engine: engine, account: account, peerId: peerId, categories: [.restricted(query), .banned(query)])
        case let .restricted(query):
            return ChannelMemberSingleCategoryListContext(engine: engine, account: account, peerId: peerId, category: .restricted(query))
        case let .banned(query):
            return ChannelMemberSingleCategoryListContext(engine: engine, account: account, peerId: peerId, category: .banned(query))
        }
    }

    func loadMore(_ control: PeerChannelMemberCategoryControl) {
        assert(Queue.mainQueue().isCurrent())
        if let context = self.contexts[control.key] {
            context.context.loadMore()
        }
    }
    
    func replayUpdates(_ updates: [(ChannelParticipant?, RenderedChannelParticipant?, Bool?)]) {
        for (_, context) in self.contexts {
            context.context.replayUpdates(updates)
        }
    }
}
