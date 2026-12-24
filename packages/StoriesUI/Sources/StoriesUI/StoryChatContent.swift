import Foundation
import Strings
import TelegramCore
import SwiftSignalKit
import Postbox
import InAppSettings
import TelegramContext
import TelegramUtils
import TelegramMediaImages
import TelegramMedia

import FeatureNavigation
import LoomCore

private func preferHighQualityStoriesSignal(
    context: any AccountContextProtocol,
    settingsSignal: Signal<BaseApplicationSettings, NoError>
) -> Signal<Bool, NoError> {
    let distinctFlag = settingsSignal |> map(\.highQualityStories) |> distinctUntilChanged
    let accountPeer = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
    return combineLatest(distinctFlag, accountPeer) |> map { $0 && ($1?.isPremium ?? false) } |> distinctUntilChanged
}

extension StoryContentSource {
    init(_ context: any AccountContextProtocol) {
        self.init(
            account: context.account, engine: context.engine,
            prefersHighQuality: preferHighQualityStoriesSignal(context: context, settingsSignal: context.sharedContext.baseApplicationSettings),
            subscriptions: { isHidden in
                combineLatest(context.engine.messages.storySubscriptions(isHidden: isHidden, tempKeepNewlyArchived: true), FeatureHiddenChatsHooks.context(for: context.account).visibility)
                    |> map { storySubscriptions, visibility in visibility.apply(to: storySubscriptions) }
            },
            refresh: { context.engine.messages.refreshStories(peerId: $0, ids: $1) },
            preload: { preloadStoryMedia(context: context, info: $0) }
        )
    }
}

extension StorySubscriptionOrder {
    convenience init(fixedSubscriptionOrder: [EnginePeer.Id]) {
        self.init(document: StoryStagePlacement.document, fixedSubscriptionOrder: fixedSubscriptionOrder)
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
            syncForwardInfoStories(dependencies.cachedStories, into: &self.currentForwardInfoStories, engine: self.context.engine)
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
    let mediaBox = context.account.postbox.mediaBox
    var signals = [storyMediaFetch(info, mediaBox: mediaBox)]
    if case let .file(file) = info.media {
        signals.append(mediaBox.cachedResourceRepresentation(file.resource, representation: CachedVideoFirstFrameRepresentation(), complete: true, fetch: true, attemptSynchronously: false) |> ignoreValues)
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
                let status = storyMediaStatus(selectedMedia, mediaBox: mediaBox)
                let fetch = storyFetchSignal(mediaBox: mediaBox, peer: peer, storyId: storyItem.id, media: selectedMedia, resource: rep.resource)
                statusSignals.append(storyMediaPreload(status: status, fetch: fetch, priority: {
                    context.engine.resources.pushPriorityDownload(resourceId: rep.resource.id.stringRepresentation, priority: 2)
                }))
            }
        case let .file(file):
            let fetchRange = storyVideoPreloadRange(file)
            let status = storyMediaStatus(selectedMedia, mediaBox: mediaBox)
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
