import Foundation
import Strings
import TelegramCore
import SwiftSignalKit
import Postbox
import RangeSet
import InAppSettings
import TelegramContext
import TelegramUtils
import TelegramMediaImages
import TelegramMedia

import FeatureNavigation
import LoomCore

struct StoryKey: Hashable {
    let peerId: EnginePeer.Id
    let id: Int32
}

private func preferHighQualityStoriesSignal(
    context: any AccountContextProtocol,
    settingsSignal: Signal<BaseApplicationSettings, NoError>
) -> Signal<Bool, NoError> {
    let distinctFlag = settingsSignal |> map(\.highQualityStories) |> distinctUntilChanged
    let accountPeer = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
    return combineLatest(distinctFlag, accountPeer) |> map { $0 && ($1?.isPremium ?? false) } |> distinctUntilChanged
}

private func syncForwardInfoStories(
    _ stories: [StoryId: EngineStoryItem?],
    into promises: inout [StoryId: Promise<EngineStoryItem?>],
    context: any AccountContextProtocol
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
            promise.set(context.engine.messages.getStory(peerId: storyId.peerId, id: storyId.id))
        }
    }
}

private func storyPreloadInfos(_ items: [(EnginePeer, EngineStoryItem)], preferHighQualityStories: Bool) -> [StoryPreloadInfo] {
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

final class StoryMediaPreloadContext {
    private final class Entry {
        let info: StoryPreloadInfo
        let disposable = MetaDisposable()
        init(_ info: StoryPreloadInfo) { self.info = info }
        func matches(_ info: StoryPreloadInfo) -> Bool {
            return self.info.peer == info.peer && self.info.media == info.media
                && (self.info.reactions == info.reactions || Set(self.info.reactions) == Set(info.reactions))
        }
    }

    private var entries: [StoryKey: Entry] = [:]
    private var revision = 0
    private var isDisposed = false

    func update(_ infos: [StoryPreloadInfo], preload: (StoryPreloadInfo) -> Signal<Never, NoError>) {
        guard !self.isDisposed else { return }
        self.revision += 1
        let revision = self.revision
        let ordered = infos.sorted { $0.priority < $1.priority }
        var removed: [Entry] = []
        for (key, entry) in self.entries {
            if let info = ordered.first(where: { $0.storyId == key.id && $0.peer.id == key.peerId }), entry.matches(info) { continue }
            self.entries.removeValue(forKey: key)
            removed.append(entry)
        }
        for entry in removed { entry.disposable.dispose() }
        for info in ordered {
            guard !self.isDisposed, self.revision == revision else { return }
            let key = StoryKey(peerId: info.peer.id, id: info.storyId)
            guard self.entries[key] == nil else { continue }
            let entry = Entry(info)
            self.entries[key] = entry
            let signal = preload(info)
            guard !self.isDisposed, self.entries[key] === entry else { return }
            entry.disposable.set(signal.start())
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

private final class StoryMetadataRefreshContext {
    private final class Entry {
        let ids: [Int32]
        let disposable = MetaDisposable()
        var completedAt: Double?
        init(_ ids: [Int32]) { self.ids = ids }
    }

    private let now: () -> Double
    private var entries: [EnginePeer.Id: Entry] = [:]
    private var revision = 0
    private var isDisposed = false

    init(now: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime }) {
        self.now = now
    }

    func update(_ items: [StoryKey], refresh: (EnginePeer.Id, [Int32]) -> Signal<Never, NoError>) {
        guard !self.isDisposed else { return }
        self.revision += 1
        let revision = self.revision
        var keys = Set<StoryKey>()
        var desired: [EnginePeer.Id: [Int32]] = [:]
        var peerOrder: [EnginePeer.Id] = []
        for item in items {
            guard item.id > 0, keys.insert(item).inserted else { continue }
            if desired[item.peerId] == nil { peerOrder.append(item.peerId) }
            desired[item.peerId, default: []].append(item.id)
            if keys.count == 3 { break }
        }
        let now = self.now()
        var removed: [Entry] = []
        for (peerId, entry) in self.entries {
            if let ids = desired[peerId], entry.ids == ids {
                if entry.completedAt == nil || now - entry.completedAt! < 10.0 { continue }
            }
            self.entries.removeValue(forKey: peerId)
            removed.append(entry)
        }
        for entry in removed { entry.disposable.dispose() }
        for peerId in peerOrder {
            guard !self.isDisposed, self.revision == revision else { return }
            guard self.entries[peerId] == nil, let ids = desired[peerId] else { continue }
            let entry = Entry(ids)
            self.entries[peerId] = entry
            let signal = refresh(peerId, ids) |> deliverOnMainQueue
            guard !self.isDisposed, self.entries[peerId] === entry else { return }
            entry.disposable.set(signal.start(completed: { [weak self, weak entry] in
                guard let self, let entry, self.entries[peerId] === entry else { return }
                entry.completedAt = self.now()
                entry.disposable.dispose()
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
        let areVoiceMessagesAvailable: Bool
        let canViewStats: Bool
        let premiumRequired: Bool
        let preferHighQualityStories: Bool
        let slowModeTimeout: Int32?
        let slowModeValidUntilTimestamp: Int32?
        let canAvoidRestrictions: Bool
        let paidMessage: StarsAmount?

    }

    public final class FocusedSlice: ValueEquatable {
        public let peer: EnginePeer
        let additionalPeerData: AdditionalPeerData
        public let item: StoryContentItem
        let totalCount: Int
        let previousItemId: Int32?
        let nextItemId: Int32?
        let allItems: [StoryContentItem]
        let forwardInfoStories: [StoryId: Promise<EngineStoryItem?>]

        init(peer: EnginePeer, additionalPeerData: AdditionalPeerData, item: StoryContentItem, totalCount: Int, previousItemId: Int32?, nextItemId: Int32?, allItems: [StoryContentItem], forwardInfoStories: [StoryId: Promise<EngineStoryItem?>]) {
            self.peer = peer
            self.additionalPeerData = additionalPeerData
            self.item = item
            self.totalCount = totalCount
            self.previousItemId = previousItemId
            self.nextItemId = nextItemId
            self.allItems = allItems
            self.forwardInfoStories = forwardInfoStories
        }

        var mediaPeer: EnginePeer { item.itemPeer ?? peer }
        var mediaId: StoryId { StoryId(peerId: mediaPeer.id, id: item.storyItem.id) }

        public func isValueEqual(to rhs: FocusedSlice) -> Bool {
            peer == rhs.peer && additionalPeerData == rhs.additionalPeerData && item == rhs.item
                && allItems == rhs.allItems && totalCount == rhs.totalCount
                && previousItemId == rhs.previousItemId && nextItemId == rhs.nextItemId
        }
    }

    let slice: FocusedSlice?
    let previousSlice: FocusedSlice?
    let nextSlice: FocusedSlice?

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

protocol StoryContentContext: AnyObject {
    var stateValue: StoryContentContextState? { get }
    var state: Signal<StoryContentContextState, NoError> { get }
    
    func navigate(navigation: StoryContentContextNavigation)
    func markAsSeen(id: StoryId)
}


final class StorySubscriptionOrder {
    private let runtime = StoryStagePlacement.document.map { LoomRuntime(document: $0, trust: .app) }

    init(fixedSubscriptionOrder: [EnginePeer.Id]) {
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
    var peers: [PeerId: Peer] = [:]
    var cachedStories: [StoryId: EngineStoryItem?] = [:]

    @inline(__always)
    mutating func add(_ item: Stories.Item, transaction: Transaction) {
        if let views = item.views {
            for id in views.seenPeerIds {
                if let peer = transaction.getPeer(id) { peers[peer.id] = peer }
            }
        }
        if case let .known(peerId, id, _) = item.forwardInfo {
            if let peer = transaction.getPeer(peerId) { peers[peer.id] = peer }
            let storyId = StoryId(peerId: peerId, id: id)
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

final class StoryContentContextImpl: StoryContentContext {
    private final class PeerContext {
        private let context: any AccountContextProtocol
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
        
        private var currentForwardInfoStories: [StoryId: Promise<EngineStoryItem?>] = [:]
        
        init(context: any AccountContextProtocol, peerId: EnginePeer.Id, focusedId initialFocusedId: Int32?, loadIds: @escaping ([StoryKey]) -> Void) {
            self.context = context
            self.peerId = peerId
            
            self.currentFocusedId = initialFocusedId
            self.currentFocusedIdUpdatedPromise.set(.single(Void()))
            
            context.engine.account.viewTracker.refreshCanSendMessagesForPeerIds(peerIds: [peerId])
            
            let preferHighQualityStories = preferHighQualityStoriesSignal(
                context: context,
                settingsSignal: context.sharedContext.baseApplicationSettings
            )

            let inputKeys: [PostboxViewKey] = [
                PostboxViewKey.basicPeer(peerId),
                PostboxViewKey.cachedPeerData(peerId: peerId),
                PostboxViewKey.storiesState(key: .peer(peerId)),
                PostboxViewKey.storyItems(peerId: peerId),
                PostboxViewKey.storiesState(key: .local)
            ]
            let combinedViewSignal = context.account.postbox.combinedView(keys: inputKeys)
            let combinedInputs = combineLatest(
                queue: .mainQueue(),
                self.currentFocusedIdUpdatedPromise.get(),
                combinedViewSignal,
                preferHighQualityStories
            )
            let resolvedSignal: Signal<PeerContextUpdate, NoError> = combinedInputs |> mapToSignal { _, views, preferHighQualityStories -> Signal<PeerContextUpdate, NoError> in
                return Self.resolvePeerContextUpdate(
                    postbox: context.account.postbox,
                    peerId: peerId,
                    views: views,
                    preferHighQualityStories: preferHighQualityStories
                )
            }
            let mainSignal: Signal<PeerContextUpdate, NoError> = resolvedSignal |> deliverOnMainQueue
            self.disposable = mainSignal.startStrict(next: { [weak self] update in
                self?.applyPeerContextUpdate(update, context: context, peerId: peerId, loadIds: loadIds)
            })
        }

        private struct PeerContextUpdate {
            let views: CombinedView
            let peers: [PeerId: Peer]
            let pendingForwardsInfo: [Int64: EngineStoryItem.ForwardInfo]
            let forwardInfoStories: [StoryId: EngineStoryItem?]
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

        private func applyPeerContextUpdate(_ update: PeerContextUpdate, context: any AccountContextProtocol, peerId: EnginePeer.Id, loadIds: @escaping ([StoryKey]) -> Void) {
            let views = update.views
            guard let peerView = views.views[PostboxViewKey.basicPeer(peerId)] as? BasicPeerView,
                  let stateView = views.views[PostboxViewKey.storiesState(key: .peer(peerId))] as? StoryStatesView,
                  let peerStoryItemsView = views.views[PostboxViewKey.storyItems(peerId: peerId)] as? StoryItemsView,
                  let peer = peerView.peer.flatMap(EnginePeer.init) else { return }

            syncForwardInfoStories(update.forwardInfoStories, into: &currentForwardInfoStories, context: self.context)

            let cachedPeerData = (views.views[PostboxViewKey.cachedPeerData(peerId: peerId)] as? CachedPeerDataView)?.cachedPeerData
            let user = cachedPeerData as? CachedUserData
            let channel = cachedPeerData as? CachedChannelData
            let canAvoidRestrictions = channel.map { ch in ch.boostsToUnrestrict.map { $0 <= (ch.appliedBoosts ?? 0) } ?? false } ?? true
            let additionalPeerData = StoryContentContextState.AdditionalPeerData(
                areVoiceMessagesAvailable: user?.voiceMessagesAvailable ?? true,
                canViewStats: channel?.flags.contains(.canViewStats) ?? false,
                premiumRequired: user?.flags.contains(.premiumRequired) ?? false,
                preferHighQualityStories: update.preferHighQualityStories,
                slowModeTimeout: channel?.slowModeTimeout,
                slowModeValidUntilTimestamp: channel?.slowModeValidUntilTimestamp,
                canAvoidRestrictions: canAvoidRestrictions,
                paidMessage: channel == nil ? user?.sendPaidMessageStars : peer._asPeer().sendPaidMessageStars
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
                    case .myStories: matches = peerId == context.account.peerId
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
                       let updatedId = context.engine.messages.lookUpPendingStoryIdMapping(peerId: peerId, stableId: currentFocusedId) {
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
    
    private let context: any AccountContextProtocol
    
    private(set) var stateValue: StoryContentContextState?
    var state: Signal<StoryContentContextState, NoError> {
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
    
    init(
        context: any AccountContextProtocol,
        isHidden: Bool,
        focusedPeerId: EnginePeer.Id?,
        singlePeer: Bool,
        fixedOrder: [EnginePeer.Id] = []
    ) {
        self.context = context
        if let focusedPeerId = focusedPeerId {
            self.focusedItem = (focusedPeerId, nil)
        }
        self.subscriptionOrder = StorySubscriptionOrder(fixedSubscriptionOrder: fixedOrder)
        
        if singlePeer {
            guard let focusedPeerId = focusedPeerId else {
                assertionFailure()
                return
            }
            let singlePeerListContext = PeerExpiringStoryListContext(account: context.account, peerId: focusedPeerId)
            self.singlePeerListContext = singlePeerListContext
            
            self.storySubscriptionsDisposable = (combineLatest(
                context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: focusedPeerId)),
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
                    storySubscriptions, focusedPeerId: self.focusedItem?.peerId, accountPeerId: context.account.peerId,
                    singlePeer: true, isHidden: isHidden
                )
                self.updatePeerContexts()
            })
        } else {
            self.storySubscriptionsDisposable = (combineLatest(context.engine.messages.storySubscriptions(isHidden: isHidden, tempKeepNewlyArchived: true), FeatureHiddenChatsHooks.context(for: context.account).visibility)
            |> map { storySubscriptions, visibility in
                return visibility.apply(to: storySubscriptions)
            }
            |> deliverOnMainQueue).startStrict(next: { [weak self] storySubscriptions in
                guard let `self` = self else {
                    return
                }
                
                self.storySubscriptions = self.subscriptionOrder.update(
                    storySubscriptions, focusedPeerId: self.focusedItem?.peerId, accountPeerId: context.account.peerId,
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
                self.requestStoryDisposables.add(self.context.engine.messages.refreshStories(peerId: peerId, ids: group.map(\.id)).startStrict())
            }
        }

        let centralIndex = focusedItem.flatMap { focused in subscriptionItems.firstIndex(where: { $0.peer.id == focused.peerId }) }
            ?? (subscriptionItems.isEmpty ? nil : 0)
        guard let centralIndex else { return }
        func peerContext(at index: Int) -> PeerContext {
            let id = subscriptionItems[index].peer.id
            return currentState?.findPeerContext(id: id) ?? PeerContext(context: context, peerId: id, focusedId: nil, loadIds: loadIds)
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
            let isOwn = slice.peer.id == context.account.peerId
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
        preloadStoryResources.update(preloadInfos) { preloadStoryMedia(context: context, info: $0) }
        storyMetadataRefresh.update(pollItems) { self.context.engine.messages.refreshStoryViews(peerId: $0, ids: $1) }
    }

    func navigate(navigation: StoryContentContextNavigation) {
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
    
    func markAsSeen(id: StoryId) {
        let _ = self.context.engine.messages.markStoryAsSeen(peerId: id.peerId, id: id.id, asPinned: false).startStandalone()
    }
}

private typealias StoryPeerSnapshot = (EnginePeer?, Bool, Bool, Bool, Int32?, Int32?, Bool, StarsAmount?)

private func subscribeStoryPeer(_ data: TelegramEngine.EngineData, peerId: PeerId) -> Signal<StoryPeerSnapshot, NoError> {
    typealias Item = TelegramEngine.EngineData.Item
    return data.subscribe(
        Item.Peer.Peer(id: peerId),
        Item.Peer.AreVoiceMessagesAvailable(id: peerId),
        Item.Peer.CanViewStats(id: peerId),
        Item.Peer.IsPremiumRequiredForMessaging(id: peerId),
        Item.Peer.SlowmodeTimeout(id: peerId),
        Item.Peer.SlowmodeValidUntilTimeout(id: peerId),
        Item.Peer.CanAvoidGroupRestrictions(id: peerId),
        Item.Peer.SendPaidMessageStars(id: peerId)
    )
}

private func storyPeerData(_ snapshot: StoryPeerSnapshot, preferHighQualityStories: Bool, restrictPremium: Bool) -> (EnginePeer, StoryContentContextState.AdditionalPeerData)? {
    let (peer, voiceMessages, canViewStats, premiumRequired,
         slowmodeTimeout, slowmodeValidUntilTimeout, canAvoidGroupRestrictions, paidMessage) = snapshot
    guard let peer else { return nil }
    return (peer, .init(
        areVoiceMessagesAvailable: voiceMessages,
        canViewStats: canViewStats,
        premiumRequired: restrictPremium && premiumRequired,
        preferHighQualityStories: preferHighQualityStories,
        slowModeTimeout: slowmodeTimeout,
        slowModeValidUntilTimestamp: slowmodeValidUntilTimeout,
        canAvoidRestrictions: canAvoidGroupRestrictions,
        paidMessage: paidMessage
    ))
}

final class SingleStoryContentContextImpl: StoryContentContext {
    private let context: any AccountContextProtocol
    private let readGlobally: Bool
    
    private(set) var stateValue: StoryContentContextState?
    var state: Signal<StoryContentContextState, NoError> {
        return self.statePromise.get()
    }
    private let statePromise = Promise<StoryContentContextState>()
    
    private var storyDisposable: Disposable?
    
    private var requestedStoryKeys = Set<StoryKey>()
    private var requestStoryDisposables = DisposableSet()
    
    private var currentForwardInfoStories: [StoryId: Promise<EngineStoryItem?>] = [:]
    
    init(
        context: any AccountContextProtocol,
        storyId: StoryId,
        readGlobally: Bool
    ) {
        self.context = context
        self.readGlobally = readGlobally
        
        let key = PostboxViewKey.story(id: storyId)
        let item = context.account.postbox.combinedView(keys: [key])
        |> map { views -> Stories.StoredItem? in
            (views.views[key] as? StoryView)?.item?.get(Stories.StoredItem.self)
        }

        context.engine.account.viewTracker.refreshCanSendMessagesForPeerIds(peerIds: [storyId.peerId])
                
        let preferHighQualityStories = preferHighQualityStoriesSignal(
            context: context,
            settingsSignal: baseAppSettings(accountManager: context.sharedContext.accountManager)
        )
                

        
        self.storyDisposable = (combineLatest(queue: .mainQueue(),
            subscribeStoryPeer(context.engine.data, peerId: storyId.peerId),
            item |> mapToSignal { item -> Signal<(Stories.StoredItem?, StoryDependencies), NoError> in
                context.account.postbox.transaction { transaction in
                    var dependencies = StoryDependencies()
                    if case let .item(value)? = item { dependencies.add(value, transaction: transaction) }
                    return (item, dependencies)
                }
            }, preferHighQualityStories
        ) |> deliverOnMainQueue).startStrict(next: { [weak self] data, itemAndPeers, preferHighQualityStories in
            guard let self, let (peer, additionalPeerData) = storyPeerData(data, preferHighQualityStories: preferHighQualityStories, restrictPremium: false) else { return }
            let (item, dependencies) = itemAndPeers
            syncForwardInfoStories(dependencies.cachedStories, into: &self.currentForwardInfoStories, context: self.context)
            if item == nil, self.requestedStoryKeys.insert(StoryKey(peerId: storyId.peerId, id: storyId.id)).inserted {
                self.requestStoryDisposables.add(self.context.engine.messages.refreshStories(peerId: storyId.peerId, ids: [storyId.id]).startStrict())
            }
            let slice: StoryContentContextState.FocusedSlice?
            if case let .item(itemValue)? = item,
               let mappedItem = projectStoredStory(from: itemValue, peers: dependencies.peers, includeChannelReference: false) {
                let mainItem = StoryContentItem(position: 0, dayCounters: nil, peer: peer, storyItem: mappedItem, itemPeer: nil)
                slice = StoryContentContextState.FocusedSlice(peer: peer, additionalPeerData: additionalPeerData, item: mainItem, totalCount: 1, previousItemId: nil, nextItemId: nil, allItems: [mainItem], forwardInfoStories: self.currentForwardInfoStories)
            } else {
                slice = nil
            }
            let stateValue = StoryContentContextState(slice: slice, previousSlice: nil, nextSlice: nil)
            if self.stateValue == nil || self.stateValue?.slice != stateValue.slice {
                self.stateValue = stateValue
                self.statePromise.set(.single(stateValue))
            }
        })
    }

    deinit {
        storyDisposable?.dispose()
        requestStoryDisposables.dispose()
    }

    func navigate(navigation: StoryContentContextNavigation) {}

    func markAsSeen(id: StoryId) {
        if readGlobally {
            _ = context.engine.messages.markStoryAsSeen(peerId: id.peerId, id: id.id, asPinned: false).startStandalone()
        }
    }
}

final class PeerStoryListContentContextImpl: StoryContentContext {
    private let context: any AccountContextProtocol
    
    private(set) var stateValue: StoryContentContextState?
    var state: Signal<StoryContentContextState, NoError> {
        return self.statePromise.get()
    }
    private let statePromise = Promise<StoryContentContextState>()
    
    private var storyDisposable: Disposable?
    
    struct Focus {
        private var index: Int?
        private var items: [StoryListContext.State.Item] = []

        mutating func update(_ items: [StoryListContext.State.Item], initialId: StoryId?) -> Int? {
            index = resolve(in: items, initialId: initialId)
            self.items = items
            return index
        }

        private func resolve(in items: [StoryListContext.State.Item], initialId: StoryId?) -> Int? {
            guard !items.isEmpty else { return nil }
            guard let index else {
                guard let initialId else { return 0 }
                return items.firstIndex(where: { $0.id == initialId })
                    ?? items.firstIndex(where: { $0.id.peerId == initialId.peerId && $0.id.id <= initialId.id })
            }
            let current = self.items[index].id
            if items.indices.contains(index), items[index].id == current { return index }
            if let moved = items.firstIndex(where: { $0.id == current }) { return moved }
            for neighbor in [index + 1, index - 1] where self.items.indices.contains(neighbor) {
                let id = self.items[neighbor].id
                if let match = items.firstIndex(where: { $0.id == id }) { return match }
            }
            return items.firstIndex(where: { $0.id.peerId == current.peerId && $0.id.id <= current.id }) ?? 0
        }

        mutating func navigate(_ direction: StoryContentContextNavigation.ItemDirection) -> Bool {
            guard let index else { return false }
            let target: Int
            switch direction {
            case .next:
                target = index + 1
            case .previous:
                target = index - 1
            case let .id(id):
                guard let match = items.firstIndex(where: { $0.storyItem.id == id }) else { return false }
                target = match
            }
            guard target != index, items.indices.contains(target) else { return false }
            self.index = target
            return true
        }
    }

    private var focus = Focus()
    private var focusedIdUpdated = Promise<Void>(Void())
    
    private let preloadStoryResources = StoryMediaPreloadContext()
    private let storyMetadataRefresh = StoryMetadataRefreshContext()
    
    static func dayCounters<Day: Equatable>(in items: [StoryListContext.State.Item], focusedIndex: Int, localDay: (Int32) -> Day) -> StoryContentItem.DayCounters {
        let timestamp = items[focusedIndex].storyItem.timestamp
        let day = localDay(timestamp)
        let dayWithOffsetChanges: Int64 = 3 * 24 * 60 * 60
        var position = 0
        var total = 0
        for index in items.indices {
            let other = items[index].storyItem.timestamp
            if other != timestamp {
                guard abs(Int64(other) - Int64(timestamp)) < dayWithOffsetChanges, localDay(other) == day else { continue }
            }
            if index < focusedIndex { position += 1 }
            total += 1
        }
        return StoryContentItem.DayCounters(position: position, totalCount: total)
    }

    static func mediaWindow(in items: [StoryListContext.State.Item], focusedIndex: Int, group: EnginePeer, accountPeerId: EnginePeer.Id, preferHighQualityStories: Bool) -> (preloads: [StoryPreloadInfo], refresh: [StoryKey]) {
        guard items.indices.contains(focusedIndex) else { return ([], []) }
        let end = min(focusedIndex + 4, items.count)
        var possibleItems: [(EnginePeer, EngineStoryItem)] = []
        possibleItems.reserveCapacity(end - focusedIndex - 1)
        var refresh: [StoryKey] = []
        for index in focusedIndex ..< end {
            let item = items[index]
            let peer = item.peer ?? group
            guard peer.id == item.id.peerId else { continue }
            if index != focusedIndex {
                possibleItems.append((peer, item.storyItem))
            }
            if item.id.peerId == accountPeerId {
                refresh.append(StoryKey(peerId: accountPeerId, id: item.storyItem.id))
            }
        }
        return (storyPreloadInfos(possibleItems, preferHighQualityStories: preferHighQualityStories), refresh)
    }

    init(context: any AccountContextProtocol, peerId: EnginePeer.Id, listContext: StoryListContext, initialId: Int32?, initialPeerId: EnginePeer.Id? = nil) {
        let initialStoryId = initialId.map { StoryId(peerId: initialPeerId ?? peerId, id: $0) }
        self.context = context
        
        context.engine.account.viewTracker.refreshCanSendMessagesForPeerIds(peerIds: [peerId])
                
        let preferHighQualityStories = preferHighQualityStoriesSignal(
            context: context,
            settingsSignal: baseAppSettings(accountManager: context.sharedContext.accountManager)
        )

        
        self.storyDisposable = (combineLatest(queue: .mainQueue(),
            subscribeStoryPeer(context.engine.data, peerId: peerId),
            listContext.state,
            self.focusedIdUpdated.get(),
            preferHighQualityStories
        )
        |> deliverOnMainQueue).startStrict(next: { [weak self] data, state, _, preferHighQualityStories in
            guard let `self` = self else {
                return
            }
            
            guard let (peer, additionalPeerData) = storyPeerData(data, preferHighQualityStories: preferHighQualityStories, restrictPremium: true) else {
                return
            }
            
            let focusedIndex = self.focus.update(state.items, initialId: initialStoryId)

            struct DayIndex: Equatable {
                var year: Int32
                var day: Int32
                
                init(timestamp: Int32) {
                    var time: time_t = time_t(timestamp)
                    var timeinfo: tm = tm()
                    localtime_r(&time, &timeinfo)

                    self.year = timeinfo.tm_year
                    self.day = timeinfo.tm_yday
                }
            }
            
            let stateValue: StoryContentContextState
            if let focusedIndex = focusedIndex {
                let item = state.items[focusedIndex]
                
                var allItems: [StoryContentItem] = []
                allItems.reserveCapacity(state.items.count)
                for i in 0 ..< state.items.count {
                    let stateItem = state.items[i]
                    allItems.append(StoryContentItem(
                        position: i,
                        dayCounters: nil,
                        peer: peer,
                        storyItem: stateItem.storyItem,
                        itemPeer: stateItem.peer
                    ))
                }
                let dayCounters = Self.dayCounters(in: state.items, focusedIndex: focusedIndex, localDay: DayIndex.init(timestamp:))

                stateValue = StoryContentContextState(
                    slice: StoryContentContextState.FocusedSlice(
                        peer: peer,
                        additionalPeerData: additionalPeerData,
                        item: StoryContentItem(
                            position: focusedIndex,
                            dayCounters: dayCounters,
                            peer: item.peer ?? peer,
                            storyItem: item.storyItem,
                            itemPeer: item.peer
                        ),
                        totalCount: state.totalCount,
                        previousItemId: focusedIndex == 0 ? nil : state.items[focusedIndex - 1].storyItem.id,
                        nextItemId: (focusedIndex == state.items.count - 1) ? nil : state.items[focusedIndex + 1].storyItem.id,
                        allItems: allItems,
                        forwardInfoStories: [:]
                    ),
                    previousSlice: nil,
                    nextSlice: nil
                )
            } else {
                stateValue = StoryContentContextState(
                    slice: nil,
                    previousSlice: nil,
                    nextSlice: nil
                )
            }
            
            if self.stateValue == nil || self.stateValue?.slice != stateValue.slice {
                self.stateValue = stateValue
                self.statePromise.set(.single(stateValue))

                let preloadInfos: [StoryPreloadInfo]
                let pollItems: [StoryKey]
                if let focusedIndex, let slice = stateValue.slice {
                    (preloadInfos, pollItems) = Self.mediaWindow(in: state.items, focusedIndex: focusedIndex, group: slice.peer, accountPeerId: context.account.peerId, preferHighQualityStories: preferHighQualityStories)
                } else {
                    preloadInfos = []
                    pollItems = []
                }

                self.preloadStoryResources.update(preloadInfos) { info in
                    preloadStoryMedia(context: context, info: info)
                }

                self.storyMetadataRefresh.update(pollItems) { peerId, ids in
                    self.context.engine.messages.refreshStoryViews(peerId: peerId, ids: ids)
                }
            }
        })
    }
    
    deinit {
        self.storyDisposable?.dispose()
        self.preloadStoryResources.dispose()
        self.storyMetadataRefresh.dispose()
    }
    
    func navigate(navigation: StoryContentContextNavigation) {
        if case let .item(direction) = navigation, self.focus.navigate(direction) {
            self.focusedIdUpdated.set(.single(Void()))
        }
    }

    func markAsSeen(id: StoryId) {
        let _ = self.context.engine.messages.markStoryAsSeen(peerId: id.peerId, id: id.id, asPinned: true).startStandalone()
    }
}

private func storyVideoPreloadRange(_ file: TelegramMediaFile) -> (Range<Int64>, MediaBoxFetchPriority)? {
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

private func storyMediaPreload(status: Signal<Never, NoError>, fetch: Signal<Never, NoError>, priority: (() -> Disposable)? = nil, auxiliary: [Signal<Never, NoError>] = []) -> Signal<Never, NoError> {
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

func storyReactionPreloadSignals(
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

private func storyFetchSignal(mediaBox: MediaBox, peer: PeerReference, storyId: Int32, media: EngineMedia, resource: MediaResource, range: (Range<Int64>, MediaBoxFetchPriority)? = nil) -> Signal<Never, NoError> {
    fetchedMediaResource(mediaBox: mediaBox, userLocation: .peer(peer.id), userContentType: .story, reference: .media(media: .story(peer: peer, id: storyId, media: media._asMedia()), resource: resource), range: range)
        |> ignoreValues
        |> `catch` { _ -> Signal<Never, NoError> in .complete() }
}

private func preloadStoryReactions(context: any AccountContextProtocol, reactions: [MessageReaction.Reaction], priority: Int? = nil) -> [Signal<Never, NoError>] {
    guard !reactions.isEmpty else { return [] }
    return storyReactionPreloadSignals(reactions, available: { context.engine.stickers.availableReactions() },
                                       resolve: { context.engine.stickers.resolveInlineStickers(fileIds: $0) }) { file in
        let mediaBox = context.account.postbox.mediaBox
        let fetch = fetchedMediaResource(mediaBox: mediaBox, userLocation: .other, userContentType: .sticker, reference: .standalone(resource: file.resource))
            |> ignoreValues |> `catch` { _ -> Signal<Never, NoError> in .complete() }
        let status = mediaBox.resourceStatus(file.resource) |> filter { if case .Local = $0 { return true }; return false } |> take(1) |> ignoreValues
        let pushPriority = priority.map { p in { context.engine.resources.pushPriorityDownload(resourceId: file.resource.id.stringRepresentation, priority: p) } }
        return storyMediaPreload(status: status, fetch: fetch, priority: pushPriority)
    }
}

func preloadStoryMedia(context: any AccountContextProtocol, info: StoryPreloadInfo) -> Signal<Never, NoError> {
    guard !LockdownContentPolicy.restrictsAutomaticMedia(scope: .extended) else { return .complete() }
    var signals: [Signal<Never, NoError>] = []
    let mediaBox = context.account.postbox.mediaBox
    switch info.media {
    case let .image(image):
        if let representation = largestImageRepresentation(image.representations) {
            signals.append(storyFetchSignal(mediaBox: mediaBox, peer: info.peer, storyId: info.storyId, media: info.media, resource: representation.resource))
        }
    case let .file(file):
        signals.append(storyFetchSignal(mediaBox: mediaBox, peer: info.peer, storyId: info.storyId, media: info.media, resource: file.resource, range: storyVideoPreloadRange(file)))
        signals.append(mediaBox.cachedResourceRepresentation(file.resource, representation: CachedVideoFirstFrameRepresentation(), complete: true, fetch: true, attemptSynchronously: false) |> ignoreValues)
    default:
        break
    }
    signals += preloadStoryReactions(context: context, reactions: info.reactions)
    return combineLatest(signals) |> ignoreValues
}

func waitUntilStoryMediaPreloaded(context: any AccountContextProtocol, peerId: EnginePeer.Id, storyItem: EngineStoryItem) -> Signal<Never, NoError> {
    let preferHighQualityStories = preferHighQualityStoriesSignal(context: context, settingsSignal: context.sharedContext.baseApplicationSettings) |> take(1)
    let peerSignal = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
    return combineLatest(peerSignal, preferHighQualityStories) |> mapToSignal { peerValue, preferHighQualityStories -> Signal<Never, NoError> in
        guard let peerValue, let peer = PeerReference(peerValue._asPeer()) else { return .complete() }
        var statusSignals: [Signal<Never, NoError>] = []
        let mediaBox = context.account.postbox.mediaBox
        let selectedMedia: EngineMedia = (!preferHighQualityStories ? storyItem.alternativeMediaList.first : nil) ?? storyItem.media

        switch selectedMedia {
        case let .image(image):
            if let rep = largestImageRepresentation(image.representations) {
                let status = mediaBox.resourceData(rep.resource) |> filter(\.complete) |> take(1) |> ignoreValues
                let fetch = storyFetchSignal(mediaBox: mediaBox, peer: peer, storyId: storyItem.id, media: selectedMedia, resource: rep.resource)
                statusSignals.append(storyMediaPreload(status: status, fetch: fetch, priority: {
                    context.engine.resources.pushPriorityDownload(resourceId: rep.resource.id.stringRepresentation, priority: 2)
                }))
            }
        case let .file(file):
            let fetchRange = storyVideoPreloadRange(file)
            let status = mediaBox.resourceRangesStatus(file.resource) |> filter { ranges in fetchRange.map { ranges.isSuperset(of: RangeSet($0.0)) } ?? true } |> take(1) |> ignoreValues
            let fetch = storyFetchSignal(mediaBox: mediaBox, peer: peer, storyId: storyItem.id, media: selectedMedia, resource: file.resource, range: fetchRange)
            let firstFrame = mediaBox.cachedResourceRepresentation(file.resource, representation: CachedVideoFirstFrameRepresentation(), complete: true, fetch: true, attemptSynchronously: false) |> take(1) |> ignoreValues
            statusSignals.append(storyMediaPreload(status: status, fetch: fetch, priority: {
                context.engine.resources.pushPriorityDownload(resourceId: file.resource.id.stringRepresentation, priority: 2)
            }, auxiliary: [firstFrame]))
        default:
            break
        }

        let reactions = storyItem.mediaAreas.compactMap { area -> MessageReaction.Reaction? in
            if case let .reaction(_, reaction, _) = area { return reaction }
            return nil
        }
        statusSignals += preloadStoryReactions(context: context, reactions: reactions, priority: 1)
        return combineLatest(statusSignals) |> ignoreValues
    }
}

func projectStoredStory(from item: Stories.Item, peers: [PeerId: Peer], includeChannelReference: Bool) -> EngineStoryItem? {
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
private func projectStoredStory(from item: Stories.Item, media: Media, resolveForward: () -> EngineStoryItem.ForwardInfo?, peer: (PeerId) -> Peer?) -> EngineStoryItem {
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

private func getCachedStory(storyId: StoryId, transaction: Transaction) -> EngineStoryItem? {
    guard let entry = transaction.getStory(id: storyId)?.get(Stories.StoredItem.self),
          case let .item(item) = entry, let media = item.media else { return nil }
    return projectStoredStory(from: item, media: media, resolveForward: {
        item.forwardInfo.flatMap { EngineStoryItem.ForwardInfo($0, transaction: transaction) }
    }, peer: transaction.getPeer)
}
