import ChatPermissions
import Foundation
import LoomCore
import Postbox
import RangeSet
import Strings
import SwiftSignalKit
import TelegramCore

package enum StoryPreviewMedia {
    case photo(ImageMediaReference, PixelDimensions?)
    case video(FileMediaReference, PixelDimensions?)

    package init?(peer: PeerReference, storyId: Int32, media: EngineMedia) {
        switch media {
        case let .image(image):
            self = .photo(.story(peer: peer, id: storyId, media: image), image.representations.first?.dimensions)
        case let .file(file):
            self = .video(.story(peer: peer, id: storyId, media: file), file.dimensions)
        default:
            return nil
        }
    }
}

struct StoryKey: Hashable {
    let peerId: EnginePeer.Id
    let id: Int32
}

public struct StoryContentSource {
    let account: Account
    let engine: TelegramEngine
    let prefersHighQuality: Signal<Bool, NoError>
    let subscriptions: (_ isHidden: Bool) -> Signal<EngineStorySubscriptions, NoError>
    let refresh: (_ peerId: EnginePeer.Id, _ ids: [Int32]) -> Signal<Never, NoError>
    let preload: (StoryPreloadInfo) -> Signal<Never, NoError>

    public init(
        account: Account, engine: TelegramEngine, prefersHighQuality: Signal<Bool, NoError>,
        subscriptions: @escaping (_ isHidden: Bool) -> Signal<EngineStorySubscriptions, NoError>,
        refresh: @escaping (_ peerId: EnginePeer.Id, _ ids: [Int32]) -> Signal<Never, NoError>,
        preload: @escaping (StoryPreloadInfo) -> Signal<Never, NoError>
    ) {
        self.account = account
        self.engine = engine
        self.prefersHighQuality = prefersHighQuality
        self.subscriptions = subscriptions
        self.refresh = refresh
        self.preload = preload
    }
}

func syncForwardInfoStories(
    _ stories: [EngineStoryId: EngineStoryItem?],
    into promises: inout [EngineStoryId: Promise<EngineStoryItem?>],
    engine: TelegramEngine
) {
    for (storyId, story) in stories {
        let added = promises[storyId] == nil
        let promise = promises[storyId] ?? {
            let p = Promise<EngineStoryItem?>()
            promises[storyId] = p
            return p
        }()
        if let story {
            promise.set(.single(story))
        } else if added {
            promise.set(engine.messages.getStory(peerId: storyId.peerId, id: storyId.id))
        }
    }
}

func storyPreloadInfos(_ items: [(EnginePeer, EngineStoryItem)], preferHighQualityStories: Bool) -> [StoryPreloadInfo] {
    let limit = min(items.count, 3)
    var result: [StoryPreloadInfo] = []
    result.reserveCapacity(limit)
    var keys = Set<StoryKey>(minimumCapacity: limit)
    for (peer, item) in items.prefix(limit) {
        guard let peerReference = PeerReference(peer._asPeer()) else { continue }
        let selectedMedia = !preferHighQualityStories ? (item.alternativeMediaList.first ?? item.media) : item.media
        guard selectedMedia.id != nil else { continue }
        let key = StoryKey(peerId: peer.id, id: item.id)
        guard keys.insert(key).inserted else { continue }
        var reactions: [MessageReaction.Reaction] = []
        for mediaArea in item.mediaAreas {
            if case let .reaction(_, reaction, _) = mediaArea, !reactions.contains(reaction) {
                reactions.append(reaction)
            }
        }
        result.append(StoryPreloadInfo(peer: peerReference, storyId: item.id, media: selectedMedia, reactions: reactions, priority: .top(position: result.count)))
    }
    return result
}

private final class StoryRequests<Key: Hashable, Value> {
    final class Entry {
        var value: Value
        let disposable = MetaDisposable()
        init(_ value: Value) { self.value = value }
    }

    private var entries: [Key: Entry] = [:]
    private var revision = 0
    private var isDisposed = false

    func beginUpdate() -> Int? {
        guard !self.isDisposed else { return nil }
        self.revision += 1
        return self.revision
    }

    func update(
        _ items: [Value], revision: Int, key: (Value) -> Key, matches: (Value, Value) -> Bool,
        signal: (Value) -> Signal<Never, NoError>, completed: ((Entry) -> Void)? = nil
    ) {
        var removed: [Entry] = []
        for (id, entry) in self.entries {
            if let item = items.first(where: { key($0) == id }), matches(entry.value, item) { continue }
            self.entries.removeValue(forKey: id)
            removed.append(entry)
        }
        for entry in removed { entry.disposable.dispose() }
        for item in items {
            guard !self.isDisposed, self.revision == revision else { return }
            let id = key(item)
            guard self.entries[id] == nil else { continue }
            let entry = Entry(item)
            self.entries[id] = entry
            let request = signal(item)
            guard !self.isDisposed, self.entries[id] === entry else { return }
            entry.disposable.set(request.start(completed: completed.map { finish in
                { [weak self, weak entry] in
                    guard let self, let entry, self.entries[id] === entry else { return }
                    finish(entry)
                }
            }))
        }
    }

    func dispose() {
        guard !self.isDisposed else { return }
        self.isDisposed = true
        self.revision += 1
        let entries = self.entries
        self.entries.removeAll()
        for entry in entries.values { entry.disposable.dispose() }
    }

    deinit { self.dispose() }
}

final class StoryMediaPreloadContext {
    private let requests = StoryRequests<StoryKey, StoryPreloadInfo>()

    func update(_ infos: [StoryPreloadInfo], preload: (StoryPreloadInfo) -> Signal<Never, NoError>) {
        guard let revision = self.requests.beginUpdate() else { return }
        let ordered = infos.sorted { $0.priority < $1.priority }
        self.requests.update(ordered, revision: revision, key: { StoryKey(peerId: $0.peer.id, id: $0.storyId) }, matches: { current, next in
            current.peer == next.peer && current.media == next.media
                && (current.reactions == next.reactions || Set(current.reactions) == Set(next.reactions))
        }, signal: preload)
    }

    func dispose() { self.requests.dispose() }
}

final class StoryMetadataRefreshContext {
    private struct Refresh {
        let peerId: EnginePeer.Id
        var ids: [Int32]
        var completedAt: Double?
    }

    private let now: () -> Double
    private let requests = StoryRequests<EnginePeer.Id, Refresh>()

    init(now: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime }) {
        self.now = now
    }

    func update(_ items: [StoryKey], refresh: (EnginePeer.Id, [Int32]) -> Signal<Never, NoError>) {
        guard let revision = self.requests.beginUpdate() else { return }
        var desired: [Refresh] = []
        var storyCount = 0
        for item in items where item.id > 0 {
            if let index = desired.firstIndex(where: { $0.peerId == item.peerId }) {
                guard !desired[index].ids.contains(item.id) else { continue }
                desired[index].ids.append(item.id)
            } else {
                desired.append(Refresh(peerId: item.peerId, ids: [item.id]))
            }
            storyCount += 1
            if storyCount == 3 { break }
        }
        let now = self.now()
        self.requests.update(desired, revision: revision, key: { $0.peerId }, matches: { current, next in
            current.ids == next.ids && (current.completedAt == nil || now - current.completedAt! < 10.0)
        }, signal: { refresh($0.peerId, $0.ids) |> deliverOnMainQueue }, completed: { [weak self] entry in
            guard let self else { return }
            entry.value.completedAt = self.now()
            entry.disposable.dispose()
        })
    }

    func dispose() { self.requests.dispose() }
}

public final class StoryContentItem: ValueEquatable {
    public struct DayCounters: Equatable {
        public var position: Int
        public var totalCount: Int
        public init(position: Int, totalCount: Int) { self.position = position; self.totalCount = totalCount }
    }

    public let position: Int?
    public let dayCounters: DayCounters?
    public let peer: EnginePeer?
    public let storyItem: EngineStoryItem
    public let itemPeer: EnginePeer?

    public func isValueEqual(to rhs: StoryContentItem) -> Bool {
        position == rhs.position && dayCounters == rhs.dayCounters && peer == rhs.peer
            && storyItem == rhs.storyItem && itemPeer == rhs.itemPeer
    }

    public var peerId: EnginePeer.Id? { peer?.id }
    public var sharable: Bool { storyItem.isPublic && !storyItem.isForwardingDisabled }
    public var canCopyLink: Bool { peer?.addressName != nil && storyItem.isPublic }

    public init(position: Int?, dayCounters: DayCounters?, peer: EnginePeer?, storyItem: EngineStoryItem, itemPeer: EnginePeer?) {
        self.position = position
        self.dayCounters = dayCounters
        self.peer = peer
        self.storyItem = storyItem
        self.itemPeer = itemPeer
    }
}

public final class StoryContentContextState {
    public struct AdditionalPeerData: Equatable {
        public let areVoiceMessagesAvailable: Bool
        public let canViewStats: Bool
        public let premiumRequired: Bool
        public let preferHighQualityStories: Bool
        public let slowModeTimeout: Int32?
        public let slowModeValidUntilTimestamp: Int32?
        public let canAvoidRestrictions: Bool
        public let paidMessage: StarsAmount?

    }

    public final class FocusedSlice: ValueEquatable {
        public let peer: EnginePeer
        public let additionalPeerData: AdditionalPeerData
        public let item: StoryContentItem
        public let totalCount: Int
        public let previousItemId: Int32?
        public let nextItemId: Int32?
        let allItems: [StoryContentItem]
        public let forwardInfoStories: [EngineStoryId: Promise<EngineStoryItem?>]

        init(peer: EnginePeer, additionalPeerData: AdditionalPeerData, item: StoryContentItem, totalCount: Int, previousItemId: Int32?, nextItemId: Int32?, allItems: [StoryContentItem], forwardInfoStories: [EngineStoryId: Promise<EngineStoryItem?>]) {
            self.peer = peer
            self.additionalPeerData = additionalPeerData
            self.item = item
            self.totalCount = totalCount
            self.previousItemId = previousItemId
            self.nextItemId = nextItemId
            self.allItems = allItems
            self.forwardInfoStories = forwardInfoStories
        }

        public var mediaPeer: EnginePeer { item.itemPeer ?? peer }
        public var mediaId: EngineStoryId { EngineStoryId(peerId: mediaPeer.id, id: item.storyItem.id) }

        public func isValueEqual(to rhs: FocusedSlice) -> Bool {
            peer == rhs.peer && additionalPeerData == rhs.additionalPeerData && item == rhs.item
                && allItems == rhs.allItems && totalCount == rhs.totalCount
                && previousItemId == rhs.previousItemId && nextItemId == rhs.nextItemId
        }
    }

    public let slice: FocusedSlice?
    public let previousSlice: FocusedSlice?
    public let nextSlice: FocusedSlice?

    init(slice: FocusedSlice?, previousSlice: FocusedSlice?, nextSlice: FocusedSlice?) {
        self.slice = slice
        self.previousSlice = previousSlice
        self.nextSlice = nextSlice
    }
}

public enum StoryContentContextNavigation {
    public enum ItemDirection {
        case previous
        case next
        case id(Int32)
    }
    
    public enum PeerDirection {
        case previous
        case next
    }
    
    case item(ItemDirection)
    case peer(PeerDirection)
}

public protocol StoryContentContext: AnyObject {
    var stateValue: StoryContentContextState? { get }
    var state: Signal<StoryContentContextState, NoError> { get }
    
    func navigate(navigation: StoryContentContextNavigation)
    func markAsSeen(id: EngineStoryId)
}

public extension StoryContentContext {
    func firstSlice(within seconds: Double) -> Signal<StoryContentContextState.FocusedSlice?, NoError> {
        state |> map(\.slice) |> filter { $0 != nil } |> take(1) |> timeout(seconds, queue: .mainQueue(), alternate: .single(nil))
    }
}

public final class StorySubscriptionOrder {
    private let runtime: LoomRule?

    public init(document: Document?, fixedSubscriptionOrder: [EnginePeer.Id]) {
        runtime = document.map { LoomRule(document: $0, trust: .app) }
        runtime?.set("previousPeers", .list(fixedSubscriptionOrder.map { .string(String($0.toInt64())) }))
    }

    func update(_ subscriptions: EngineStorySubscriptions, focusedPeerId: EnginePeer.Id?, accountPeerId: EnginePeer.Id, singlePeer: Bool, isHidden: Bool) -> EngineStorySubscriptions {
        func record(_ item: EngineStorySubscriptions.Item, _ index: Int) -> Value {
            .record(["index": .int(index), "id": .string(String(item.peer.id.toInt64())), "unseen": .bool(item.hasUnseen), "pending": .bool(item.hasPending)])
        }
        let items = subscriptions.items
        let account = subscriptions.accountItem
        guard let runtime, runtime.handle("orderSubscriptions", [
            .list(items.enumerated().map { record($0.element, $0.offset) }), account.map { record($0, -1) } ?? .null,
            focusedPeerId.map { .string(String($0.toInt64())) } ?? .null, .string(String(accountPeerId.toInt64())), .bool(singlePeer), .bool(isHidden)
        ]), let indices = runtime.value(of: "subscriptionIndices")?.asList else { return subscriptions }
        let ordered = indices.compactMap { value -> EngineStorySubscriptions.Item? in
            guard let index = value.asInt else { return nil }
            return index == -1 ? account : items.indices.contains(index) ? items[index] : nil
        }
        return .init(accountItem: account, items: ordered, hasMoreToken: subscriptions.hasMoreToken)
    }
}

struct StoryDependencies {
    var peers: [EnginePeer.Id: Peer] = [:]
    var cachedStories: [EngineStoryId: EngineStoryItem?] = [:]

    @inline(__always)
    mutating func add(_ item: Stories.Item, transaction: Transaction) {
        if let views = item.views {
            for id in views.seenPeerIds {
                if let peer = transaction.getPeer(id) { peers[peer.id] = peer }
            }
        }
        if case let .known(peerId, id, _) = item.forwardInfo {
            if let peer = transaction.getPeer(peerId) { peers[peer.id] = peer }
            let storyId = EngineStoryId(peerId: peerId, id: id)
            cachedStories[storyId] = .some(getCachedStory(storyId: storyId, transaction: transaction))
        }
        if let id = item.authorId, let peer = transaction.getPeer(id) { peers[peer.id] = peer }
        for area in item.mediaAreas {
            if case let .channelMessage(_, message) = area, let peer = transaction.getPeer(message.peerId) {
                peers[peer.id] = peer
            }
        }
    }
}

public final class StoryContentContextImpl: StoryContentContext {
    private final class PeerContext {
        private let source: StoryContentSource
        let peerId: EnginePeer.Id
        
        private(set) var sliceValue: StoryContentContextState.FocusedSlice?
        fileprivate var nextItems: [EngineStoryItem] = []
        
        let updated = Promise<Void>()
        
        private(set) var isReady: Bool = false
        
        private var disposable: Disposable?
        
        private let currentFocusedIdUpdatedPromise = Promise<Void>()
        private var storedFocusedId: Int32?
        private var currentMappedItems: [EngineStoryItem]?
        var currentFocusedId: Int32? {
            didSet {
                if self.currentFocusedId != self.storedFocusedId {
                    self.storedFocusedId = self.currentFocusedId
                    self.currentFocusedIdUpdatedPromise.set(.single(Void()))
                }
            }
        }
        
        private var currentForwardInfoStories: [EngineStoryId: Promise<EngineStoryItem?>] = [:]
        
        init(source: StoryContentSource, peerId: EnginePeer.Id, focusedId initialFocusedId: Int32?, loadIds: @escaping ([StoryKey]) -> Void) {
            self.source = source
            self.peerId = peerId
            
            self.currentFocusedId = initialFocusedId
            self.currentFocusedIdUpdatedPromise.set(.single(Void()))
            
            source.account.viewTracker.refreshCanSendMessagesForPeerIds(peerIds: [peerId])
            
            let inputKeys: [PostboxViewKey] = [
                PostboxViewKey.basicPeer(peerId),
                PostboxViewKey.cachedPeerData(peerId: peerId),
                PostboxViewKey.storiesState(key: .peer(peerId)),
                PostboxViewKey.storyItems(peerId: peerId),
                PostboxViewKey.storiesState(key: .local)
            ]
            let combinedViewSignal = source.account.postbox.combinedView(keys: inputKeys)
            let combinedInputs = combineLatest(
                queue: .mainQueue(),
                self.currentFocusedIdUpdatedPromise.get(),
                combinedViewSignal,
                source.prefersHighQuality
            )
            let resolvedSignal: Signal<PeerContextUpdate, NoError> = combinedInputs |> mapToSignal { _, views, preferHighQualityStories -> Signal<PeerContextUpdate, NoError> in
                return Self.resolvePeerContextUpdate(
                    postbox: source.account.postbox,
                    peerId: peerId,
                    views: views,
                    preferHighQualityStories: preferHighQualityStories
                )
            }
            let mainSignal: Signal<PeerContextUpdate, NoError> = resolvedSignal |> deliverOnMainQueue
            self.disposable = mainSignal.startStrict(next: { [weak self] update in
                self?.applyPeerContextUpdate(update, peerId: peerId, loadIds: loadIds)
            })
        }

        private struct PeerContextUpdate {
            let views: CombinedView
            let peers: [EnginePeer.Id: Peer]
            let pendingForwardsInfo: [Int64: EngineStoryItem.ForwardInfo]
            let forwardInfoStories: [EngineStoryId: EngineStoryItem?]
            let preferHighQualityStories: Bool
        }

        private static func resolvePeerContextUpdate(
            postbox: Postbox,
            peerId: EnginePeer.Id,
            views: CombinedView,
            preferHighQualityStories: Bool
        ) -> Signal<PeerContextUpdate, NoError> {
            return postbox.transaction { transaction -> PeerContextUpdate in
                var dependencies = StoryDependencies()
                if let itemsView = views.views[PostboxViewKey.storyItems(peerId: peerId)] as? StoryItemsView {
                    for item in itemsView.items {
                        if case let .item(value)? = item.value.get(Stories.StoredItem.self) {
                            dependencies.add(value, transaction: transaction)
                        }
                    }
                }

                var pendingForwardsInfo: [Int64: EngineStoryItem.ForwardInfo] = [:]
                if let stateView = views.views[PostboxViewKey.storiesState(key: .local)] as? StoryStatesView, let localState = stateView.value?.get(Stories.LocalState.self) {
                    for item in localState.items {
                        if let forwardInfo = item.forwardInfo, let peer = transaction.getPeer(forwardInfo.peerId) {
                            pendingForwardsInfo[item.randomId] = .known(peer: EnginePeer(peer), storyId: forwardInfo.storyId, isModified: forwardInfo.isModified)
                        }
                    }
                }

                return PeerContextUpdate(
                    views: views,
                    peers: dependencies.peers,
                    pendingForwardsInfo: pendingForwardsInfo,
                    forwardInfoStories: dependencies.cachedStories,
                    preferHighQualityStories: preferHighQualityStories
                )
            }
        }

        private func applyPeerContextUpdate(_ update: PeerContextUpdate, peerId: EnginePeer.Id, loadIds: @escaping ([StoryKey]) -> Void) {
            let views = update.views
            guard let peerView = views.views[PostboxViewKey.basicPeer(peerId)] as? BasicPeerView,
                  let stateView = views.views[PostboxViewKey.storiesState(key: .peer(peerId))] as? StoryStatesView,
                  let peerStoryItemsView = views.views[PostboxViewKey.storyItems(peerId: peerId)] as? StoryItemsView,
                  let peer = peerView.peer.flatMap(EnginePeer.init) else { return }

            syncForwardInfoStories(update.forwardInfoStories, into: &currentForwardInfoStories, engine: source.engine)

            let cachedPeerData = (views.views[PostboxViewKey.cachedPeerData(peerId: peerId)] as? CachedPeerDataView)?.cachedPeerData
            let user = cachedPeerData as? CachedUserData
            let channel = cachedPeerData as? CachedChannelData
            let additionalPeerData = StoryContentContextState.AdditionalPeerData(
                areVoiceMessagesAvailable: user?.voiceMessagesAvailable ?? true,
                canViewStats: channel?.flags.contains(.canViewStats) ?? false,
                premiumRequired: user?.flags.contains(.premiumRequired) ?? false,
                preferHighQualityStories: update.preferHighQualityStories,
                slowModeTimeout: channel?.slowModeTimeout,
                slowModeValidUntilTimestamp: channel?.slowModeValidUntilTimestamp,
                canAvoidRestrictions: canBypassChatRestrictions(channel),
                paidMessage: channel == nil ? user?.sendPaidMessageStars : (peer._asPeer() as? TelegramChannel)?.sendPaidMessageStars
            )
            let state = stateView.value?.get(Stories.PeerState.self)

            var mappedItems: [EngineStoryItem] = peerStoryItemsView.items.compactMap { item in
                guard case let .item(value) = item.value.get(Stories.StoredItem.self) else { return nil }
                return projectStoredStory(from: value, peers: update.peers, includeChannelReference: true)
            }
            var totalCount = peerStoryItemsView.items.count
            if let localState = (views.views[PostboxViewKey.storiesState(key: .local)] as? StoryStatesView)?.value?.get(Stories.LocalState.self) {
                for item in localState.items {
                    let matches: Bool
                    switch item.target {
                    case .myStories: matches = peerId == source.account.peerId
                    case .peer(peerId): matches = true
                    default: matches = false
                    }
                    guard matches else { continue }
                    mappedItems.append(EngineStoryItem(
                        id: item.stableId, timestamp: item.timestamp, expirationTimestamp: Int32.max, media: EngineMedia(item.media),
                        alternativeMediaList: [], mediaAreas: item.mediaAreas, text: item.text, entities: item.entities, views: nil,
                        privacy: item.privacy, isPinned: item.pin, isExpired: false, isPublic: item.privacy.base == .everyone,
                        isPending: true, isCloseFriends: item.privacy.base == .closeFriends, isContacts: item.privacy.base == .contacts,
                        isSelectedContacts: item.privacy.base == .nobody, isForwardingDisabled: false, isEdited: false, isMy: true,
                        myReaction: nil, forwardInfo: update.pendingForwardsInfo[item.randomId], music: item.music.flatMap(EngineMedia.init),
                        author: nil, folderIds: nil
                    ))
                    totalCount += 1
                }
            }

            var focusedIndex: Int?
            if let currentFocusedId = storedFocusedId {
                focusedIndex = mappedItems.firstIndex(where: { $0.id == currentFocusedId })
                if focusedIndex == nil, let currentMappedItems,
                   let previousIndex = currentMappedItems.firstIndex(where: { $0.id == currentFocusedId }) {
                    if currentMappedItems[previousIndex].isPending,
                       let updatedId = source.engine.messages.lookUpPendingStoryIdMapping(peerId: peerId, stableId: currentFocusedId) {
                        focusedIndex = mappedItems.firstIndex(where: { $0.id == updatedId })
                    }
                    if focusedIndex == nil, previousIndex != 0 {
                        focusedIndex = (0 ..< previousIndex).reversed().lazy.compactMap { idx in
                            mappedItems.firstIndex(where: { $0.id == currentMappedItems[idx].id })
                        }.first
                    }
                }
            }
            if focusedIndex == nil, let state {
                if let storedFocusedId {
                    focusedIndex = mappedItems.firstIndex(where: { $0.id >= storedFocusedId })
                } else {
                    focusedIndex = mappedItems.firstIndex(where: \.isPending) ?? mappedItems.firstIndex(where: { $0.id > state.maxReadId })
                }
            }
            if focusedIndex == nil, !mappedItems.isEmpty { focusedIndex = 0 }

            currentMappedItems = mappedItems
            if let focusedIndex {
                let mappedItem = mappedItems[focusedIndex]
                storedFocusedId = mappedItem.id
                let mappedFocusedIndex = peerStoryItemsView.items.firstIndex(where: { $0.id == mappedItem.id })
                if let mappedFocusedIndex {
                    let lo = max(0, mappedFocusedIndex - 2)
                    let hi = min(peerStoryItemsView.items.count - 1, mappedFocusedIndex + 2)
                    let loadKeys: [StoryKey] = (lo ... hi).compactMap { index in
                        guard let item = peerStoryItemsView.items[index].value.get(Stories.StoredItem.self), case .placeholder = item else { return nil }
                        return StoryKey(peerId: peerId, id: item.id)
                    }
                    if !loadKeys.isEmpty { loadIds(loadKeys) }
                }

                let allItems = mappedItems.map {
                    StoryContentItem(position: nil, dayCounters: nil, peer: peer, storyItem: $0, itemPeer: nil)
                }
                nextItems = Array(mappedItems[(focusedIndex + 1) ..< min(focusedIndex + 4, mappedItems.count)])
                sliceValue = StoryContentContextState.FocusedSlice(
                    peer: peer,
                    additionalPeerData: additionalPeerData,
                    item: StoryContentItem(position: mappedFocusedIndex ?? focusedIndex, dayCounters: nil, peer: peer, storyItem: mappedItem, itemPeer: nil),
                    totalCount: totalCount,
                    previousItemId: focusedIndex > 0 ? mappedItems[focusedIndex - 1].id : nil,
                    nextItemId: focusedIndex < mappedItems.count - 1 ? mappedItems[focusedIndex + 1].id : nil,
                    allItems: allItems,
                    forwardInfoStories: currentForwardInfoStories
                )
            }
            isReady = true
            updated.set(.single(Void()))
        }

        deinit { disposable?.dispose() }
    }

    private final class StateContext {
        let centralPeerContext: PeerContext
        let previousPeerContext: PeerContext?
        let nextPeerContext: PeerContext?
        let updated = Promise<Void>()
        var isReady: Bool { centralPeerContext.isReady }
        private let disposables = DisposableSet()

        init(centralPeerContext: PeerContext, previousPeerContext: PeerContext?, nextPeerContext: PeerContext?) {
            self.centralPeerContext = centralPeerContext
            self.previousPeerContext = previousPeerContext
            self.nextPeerContext = nextPeerContext
            for peerContext in [centralPeerContext, previousPeerContext, nextPeerContext].compactMap({ $0 }) {
                disposables.add((peerContext.updated.get() |> deliverOnMainQueue).startStrict(next: { [weak self] _ in
                    self?.updated.set(.single(Void()))
                }))
            }
        }

        deinit { disposables.dispose() }

        func findPeerContext(id: EnginePeer.Id) -> PeerContext? {
            [centralPeerContext, previousPeerContext, nextPeerContext].compactMap { $0 }.first { $0.sliceValue?.peer.id == id }
        }
    }
    
    private let source: StoryContentSource
    
    public private(set) var stateValue: StoryContentContextState?
    public var state: Signal<StoryContentContextState, NoError> {
        return self.statePromise.get()
    }
    private let statePromise = Promise<StoryContentContextState>()
    
    private var focusedItem: (peerId: EnginePeer.Id, storyId: Int32?)?
    
    private var currentState: StateContext?
    private var currentStateUpdatedDisposable: Disposable?
    
    private var pendingState: StateContext?
    private var pendingStateReadyDisposable: Disposable?
    
    private var storySubscriptions: EngineStorySubscriptions?
    private let subscriptionOrder: StorySubscriptionOrder
    private var storySubscriptionsDisposable: Disposable?
    
    private var requestedStoryKeys = Set<StoryKey>()
    private var requestStoryDisposables = DisposableSet()
    
    private let preloadStoryResources = StoryMediaPreloadContext()
    private let storyMetadataRefresh = StoryMetadataRefreshContext()
    
    private var singlePeerListContext: PeerExpiringStoryListContext?
    
    public init(
        source: StoryContentSource,
        order: StorySubscriptionOrder,
        isHidden: Bool,
        focusedPeerId: EnginePeer.Id?,
        singlePeer: Bool
    ) {
        self.source = source
        if let focusedPeerId = focusedPeerId {
            self.focusedItem = (focusedPeerId, nil)
        }
        self.subscriptionOrder = order
        
        if singlePeer {
            guard let focusedPeerId = focusedPeerId else {
                assertionFailure()
                return
            }
            let singlePeerListContext = PeerExpiringStoryListContext(account: source.account, peerId: focusedPeerId)
            self.singlePeerListContext = singlePeerListContext
            
            self.storySubscriptionsDisposable = (combineLatest(
                source.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: focusedPeerId)),
                singlePeerListContext.state
            )
            |> deliverOnMainQueue).startStrict(next: { [weak self] peer, state in
                guard let `self` = self, let peer = peer else {
                    return
                }
                
                if state.isLoading {
                    return
                }
                
                let storySubscriptions = EngineStorySubscriptions(
                    accountItem: nil,
                    items: [EngineStorySubscriptions.Item(
                        peer: peer,
                        hasUnseen: state.hasUnseen,
                        hasUnseenCloseFriends: state.hasUnseenCloseFriends,
                        hasLiveItems: state.hasLiveItems,
                        hasPending: false,
                        storyCount: state.items.count,
                        unseenCount: 0,
                        lastTimestamp: state.items.last?.timestamp ?? 0
                    )],
                    hasMoreToken: nil
                )
                
                self.storySubscriptions = self.subscriptionOrder.update(
                    storySubscriptions, focusedPeerId: self.focusedItem?.peerId, accountPeerId: source.account.peerId,
                    singlePeer: true, isHidden: isHidden
                )
                self.updatePeerContexts()
            })
        } else {
            self.storySubscriptionsDisposable = (source.subscriptions(isHidden) |> deliverOnMainQueue).startStrict(next: { [weak self] storySubscriptions in
                guard let `self` = self else {
                    return
                }
                
                self.storySubscriptions = self.subscriptionOrder.update(
                    storySubscriptions, focusedPeerId: self.focusedItem?.peerId, accountPeerId: source.account.peerId,
                    singlePeer: false, isHidden: isHidden
                )
                self.updatePeerContexts()
            })
        }
    }
    
    deinit {
        storySubscriptionsDisposable?.dispose()
        requestStoryDisposables.dispose()
        preloadStoryResources.dispose()
        storyMetadataRefresh.dispose()
        currentStateUpdatedDisposable?.dispose()
        pendingStateReadyDisposable?.dispose()
    }

    private func updatePeerContexts() {
        if let currentState, let storySubscriptions, !storySubscriptions.items.contains(where: { $0.peer.id == currentState.centralPeerContext.peerId }) {
            self.currentState = nil
        }
        if currentState == nil { switchToFocusedPeerId() }
    }

    static func claimMissingStoryKeys(_ keys: [StoryKey], requested: inout Set<StoryKey>) -> Set<StoryKey> {
        let missingKeys = Set(keys).subtracting(requested)
        if !missingKeys.isEmpty { requested.formUnion(missingKeys) }
        return missingKeys
    }

    private func switchToFocusedPeerId() {
        guard let currentStorySubscriptions = storySubscriptions else { updateState(); return }
        guard pendingState == nil else { return }
        let subscriptionItems = currentStorySubscriptions.items
        let loadIds: ([StoryKey]) -> Void = { [weak self] keys in
            guard let self else { return }
            let missingKeys = StoryContentContextImpl.claimMissingStoryKeys(keys, requested: &self.requestedStoryKeys)
            for (peerId, group) in Dictionary(grouping: missingKeys, by: \.peerId) {
                self.requestStoryDisposables.add(self.source.refresh(peerId, group.map(\.id)).startStrict())
            }
        }

        let centralIndex = focusedItem.flatMap { focused in subscriptionItems.firstIndex(where: { $0.peer.id == focused.peerId }) }
            ?? (subscriptionItems.isEmpty ? nil : 0)
        guard let centralIndex else { return }
        func peerContext(at index: Int) -> PeerContext {
            let id = subscriptionItems[index].peer.id
            return currentState?.findPeerContext(id: id) ?? PeerContext(source: source, peerId: id, focusedId: nil, loadIds: loadIds)
        }

        let pendingState = StateContext(
            centralPeerContext: peerContext(at: centralIndex),
            previousPeerContext: centralIndex > 0 ? peerContext(at: centralIndex - 1) : nil,
            nextPeerContext: centralIndex < subscriptionItems.count - 1 ? peerContext(at: centralIndex + 1) : nil
        )
        self.pendingState = pendingState
        pendingStateReadyDisposable = (pendingState.updated.get() |> deliverOnMainQueue).startStrict(next: { [weak self, weak pendingState] _ in
            guard let self, let pendingState, self.pendingState === pendingState, pendingState.isReady else { return }
            self.pendingState = nil
            self.pendingStateReadyDisposable?.dispose()
            self.pendingStateReadyDisposable = nil
            self.currentState = pendingState
            self.updateState()
            self.currentStateUpdatedDisposable?.dispose()
            self.currentStateUpdatedDisposable = (pendingState.updated.get() |> deliverOnMainQueue).startStrict(next: { [weak self, weak pendingState] _ in
                guard let self, let pendingState, self.currentState === pendingState else { return }
                self.updateState()
            })
        })
    }

    private func updateState() {
        guard let currentState else { return }
        let stateValue = StoryContentContextState(
            slice: currentState.centralPeerContext.sliceValue,
            previousSlice: currentState.previousPeerContext?.sliceValue,
            nextSlice: currentState.nextPeerContext?.sliceValue
        )
        self.stateValue = stateValue
        statePromise.set(.single(stateValue))

        var possibleItems: [(EnginePeer, EngineStoryItem)] = []
        var pollItems: [StoryKey] = []
        if let slice = currentState.centralPeerContext.sliceValue {
            let isOwn = slice.peer.id == source.account.peerId
            if isOwn { pollItems.append(StoryKey(peerId: slice.peer.id, id: slice.item.storyItem.id)) }
            for item in currentState.centralPeerContext.nextItems {
                possibleItems.append((slice.peer, item))
                if isOwn { pollItems.append(StoryKey(peerId: slice.peer.id, id: item.id)) }
            }
        }
        if let nextPeerContext = currentState.nextPeerContext, let slice = nextPeerContext.sliceValue {
            possibleItems.append((slice.peer, slice.item.storyItem))
            possibleItems.append(contentsOf: nextPeerContext.nextItems.map { (slice.peer, $0) })
        }

        let preloadInfos = storyPreloadInfos(possibleItems, preferHighQualityStories: stateValue.slice?.additionalPeerData.preferHighQualityStories ?? false)
        preloadStoryResources.update(preloadInfos, preload: source.preload)
        storyMetadataRefresh.update(pollItems) { self.source.engine.messages.refreshStoryViews(peerId: $0, ids: $1) }
    }

    public func navigate(navigation: StoryContentContextNavigation) {
        guard let currentState else { return }
        switch navigation {
        case let .peer(direction):
            let target = direction == .previous ? currentState.previousPeerContext : currentState.nextPeerContext
            if let slice = target?.sliceValue {
                pendingStateReadyDisposable?.dispose()
                pendingState = nil
                focusedItem = (slice.peer.id, nil)
                switchToFocusedPeerId()
            }
        case let .item(direction):
            guard let slice = currentState.centralPeerContext.sliceValue else { return }
            switch direction {
            case .previous: if let id = slice.previousItemId { currentState.centralPeerContext.currentFocusedId = id }
            case .next: if let id = slice.nextItemId { currentState.centralPeerContext.currentFocusedId = id }
            case let .id(id): if slice.allItems.contains(where: { $0.storyItem.id == id }) { currentState.centralPeerContext.currentFocusedId = id }
            }
        }
    }
    
    public func markAsSeen(id: EngineStoryId) {
        let _ = self.source.engine.messages.markStoryAsSeen(peerId: id.peerId, id: id.id, asPinned: false).startStandalone()
    }
}

func projectStoredStory(from item: Stories.Item, peers: [EnginePeer.Id: Peer], includeChannelReference: Bool) -> EngineStoryItem? {
    guard let media = item.media else { return nil }
    var forward = item.forwardInfo.flatMap { EngineStoryItem.ForwardInfo($0, peers: peers) }
    if includeChannelReference, forward == nil {
        for area in item.mediaAreas {
            if case let .channelMessage(_, messageId) = area, let peer = peers[messageId.peerId] {
                forward = .known(peer: EnginePeer(peer), storyId: 0, isModified: false)
                break
            }
        }
    }
    return projectStoredStory(from: item, media: media, resolveForward: { forward }, peer: { peers[$0] })
}

@inline(__always)
private func projectStoredStory(from item: Stories.Item, media: Media, resolveForward: () -> EngineStoryItem.ForwardInfo?, peer: (EnginePeer.Id) -> Peer?) -> EngineStoryItem {
    return EngineStoryItem(
        id: item.id,
        timestamp: item.timestamp,
        expirationTimestamp: item.expirationTimestamp,
        media: EngineMedia(media),
        alternativeMediaList: item.alternativeMediaList.compactMap(EngineMedia.init),
        mediaAreas: item.mediaAreas,
        text: item.text,
        entities: item.entities,
        views: item.views.flatMap { views in
            return EngineStoryItem.Views(
                seenCount: views.seenCount,
                reactedCount: views.reactedCount,
                forwardCount: views.forwardCount,
                seenPeers: views.seenPeerIds.compactMap { id -> EnginePeer? in
                    return peer(id).flatMap(EnginePeer.init)
                },
                reactions: views.reactions,
                hasList: views.hasList
            )
        },
        privacy: item.privacy.flatMap(EngineStoryPrivacy.init),
        isPinned: item.isPinned,
        isExpired: item.isExpired,
        isPublic: item.isPublic,
        isPending: false,
        isCloseFriends: item.isCloseFriends,
        isContacts: item.isContacts,
        isSelectedContacts: item.isSelectedContacts,
        isForwardingDisabled: item.isForwardingDisabled,
        isEdited: item.isEdited,
        isMy: item.isMy,
        myReaction: item.myReaction,
        forwardInfo: resolveForward(),
        music: item.music.flatMap(EngineMedia.init),
        author: item.authorId.flatMap { peer($0).flatMap(EnginePeer.init) },
        folderIds: item.folderIds
    )
}

private func getCachedStory(storyId: EngineStoryId, transaction: Transaction) -> EngineStoryItem? {
    guard let entry = transaction.getStory(id: storyId)?.get(Stories.StoredItem.self),
          case let .item(item) = entry, let media = item.media else { return nil }
    return projectStoredStory(from: item, media: media, resolveForward: {
        item.forwardInfo.flatMap { EngineStoryItem.ForwardInfo($0, transaction: transaction) }
    }, peer: transaction.getPeer)
}

public func storyVideoPreloadRange(_ file: TelegramMediaFile) -> (Range<Int64>, EngineMediaBoxFetchPriority)? {
    for attribute in file.attributes {
        if case let .Video(_, _, _, preloadSize, _, _, _) = attribute {
            guard let preloadSize else { return nil }
            var length = max(0, Int64(preloadSize))
            if let size = file.size {
                length = min(length, max(0, size))
            }
            return (0 ..< length, .default)
        }
    }
    return nil
}

public func storyFetchSignal(resources: TelegramEngine.Resources, peer: PeerReference, storyId: Int32, media: EngineMedia, resource: TelegramMediaResource, range: (Range<Int64>, EngineMediaBoxFetchPriority)? = nil) -> Signal<Never, NoError> {
    resources.fetch(reference: .media(media: .story(peer: peer, id: storyId, media: media._asMedia()), resource: resource), userLocation: .peer(peer.id), userContentType: .story, range: range)
        |> ignoreValues
        |> `catch` { _ -> Signal<Never, NoError> in .complete() }
}

public func storyMediaFetch(_ info: StoryPreloadInfo, resources: TelegramEngine.Resources) -> Signal<Never, NoError> {
    switch info.media {
    case let .image(image):
        guard let representation = largestImageRepresentation(image.representations) else { return .complete() }
        return storyFetchSignal(resources: resources, peer: info.peer, storyId: info.storyId, media: info.media, resource: representation.resource)
    case let .file(file):
        return storyFetchSignal(resources: resources, peer: info.peer, storyId: info.storyId, media: info.media, resource: file.resource, range: storyVideoPreloadRange(file))
    default: return .complete()
    }
}

public func storyMediaStatus(_ media: EngineMedia, resources: TelegramEngine.Resources) -> Signal<Never, NoError> {
    switch media {
    case let .image(image):
        guard let representation = largestImageRepresentation(image.representations) else { return .complete() }
        return resources.data(resource: EngineMediaResource(representation.resource)) |> filter(\.isComplete) |> take(1) |> ignoreValues
    case let .file(file):
        let fetchRange = storyVideoPreloadRange(file)
        return resources.resourceRangesStatus(resource: EngineMediaResource(file.resource)) |> filter { ranges in fetchRange.map { ranges.isSuperset(of: RangeSet($0.0)) } ?? true } |> take(1) |> ignoreValues
    default: return .complete()
    }
}

public func storyMediaPreload(status: Signal<Never, NoError>, fetch: Signal<Never, NoError>, priority: (() -> Disposable)? = nil, auxiliary: [Signal<Never, NoError>] = []) -> Signal<Never, NoError> {
    return Signal { subscriber in
        let finished = Atomic(value: false)
        let disposables = DisposableSet()
        let finish = {
            if !finished.swap(true) {
                disposables.dispose()
                subscriber.putCompletion()
            }
        }
        let statusDisposable = MetaDisposable()
        disposables.add(statusDisposable)
        statusDisposable.set(status.start(completed: finish))
        if !finished.with({ $0 }), let priority {
            disposables.add(priority())
        }
        if !finished.with({ $0 }) {
            let fetchDisposable = MetaDisposable()
            disposables.add(fetchDisposable)
            fetchDisposable.set(fetch.start(completed: finish))
        }
        for signal in auxiliary {
            if finished.with({ $0 }) { break }
            let disposable = MetaDisposable()
            disposables.add(disposable)
            disposable.set(signal.start())
        }
        return ActionDisposable {
            let _ = finished.swap(true)
            disposables.dispose()
        }
    }
}

public func storyReactionPreloadSignals(
    _ reactions: [MessageReaction.Reaction],
    available: () -> Signal<AvailableReactions?, NoError>,
    resolve: ([Int64]) -> Signal<[Int64: TelegramMediaFile], NoError>,
    preload: @escaping (TelegramMediaFile) -> Signal<Never, NoError>
) -> [Signal<Never, NoError>] {
    var signals: [Signal<Never, NoError>] = []
    var builtinReactions: [String] = []
    var customReactions: [Int64] = []
    for reaction in reactions {
        switch reaction {
        case let .builtin(value): if !builtinReactions.contains(value) { builtinReactions.append(value) }
        case let .custom(fileId): if !customReactions.contains(fileId) { customReactions.append(fileId) }
        case .stars: break
        }
    }
    if !builtinReactions.isEmpty {
        signals.append(available() |> take(1) |> mapToSignal { availableReactions -> Signal<Never, NoError> in
            guard let availableReactions else { return .complete() }
            let files = availableReactions.reactions.flatMap { reaction in
                builtinReactions.compactMap { value -> TelegramMediaFile? in
                    if case .builtin(value) = reaction.value { return reaction.selectAnimation._parse() }
                    return nil
                }
            }
            return combineLatest(files.map(preload)) |> ignoreValues
        })
    }
    if !customReactions.isEmpty {
        signals.append(resolve(customReactions) |> take(1) |> mapToSignal { resolvedFiles -> Signal<Never, NoError> in
            let files = resolvedFiles.values.filter { customReactions.contains($0.fileId.id) }
            return combineLatest(files.map(preload)) |> ignoreValues
        })
    }
    return signals
}
