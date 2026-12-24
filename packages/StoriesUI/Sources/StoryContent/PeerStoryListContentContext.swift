import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

public final class PeerStoryListContentContextImpl: StoryContentContext {
    private let source: StoryContentSource
    
    public private(set) var stateValue: StoryContentContextState?
    public var state: Signal<StoryContentContextState, NoError> {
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

    public init(source: StoryContentSource, peerId: EnginePeer.Id, listContext: StoryListContext, initialId: Int32?, initialPeerId: EnginePeer.Id? = nil) {
        let initialStoryId = initialId.map { StoryId(peerId: initialPeerId ?? peerId, id: $0) }
        self.source = source
        
        source.account.viewTracker.refreshCanSendMessagesForPeerIds(peerIds: [peerId])

        self.storyDisposable = (combineLatest(queue: .mainQueue(),
            subscribeStoryPeer(source.engine.data, peerId: peerId),
            listContext.state,
            self.focusedIdUpdated.get(),
            source.prefersHighQuality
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
                    (preloadInfos, pollItems) = Self.mediaWindow(in: state.items, focusedIndex: focusedIndex, group: slice.peer, accountPeerId: source.account.peerId, preferHighQualityStories: preferHighQualityStories)
                } else {
                    preloadInfos = []
                    pollItems = []
                }

                self.preloadStoryResources.update(preloadInfos, preload: source.preload)

                self.storyMetadataRefresh.update(pollItems) { peerId, ids in
                    self.source.engine.messages.refreshStoryViews(peerId: peerId, ids: ids)
                }
            }
        })
    }
    
    deinit {
        self.storyDisposable?.dispose()
        self.preloadStoryResources.dispose()
        self.storyMetadataRefresh.dispose()
    }
    
    public func navigate(navigation: StoryContentContextNavigation) {
        if case let .item(direction) = navigation, self.focus.navigate(direction) {
            self.focusedIdUpdated.set(.single(Void()))
        }
    }

    public func markAsSeen(id: StoryId) {
        let _ = self.source.engine.messages.markStoryAsSeen(peerId: id.peerId, id: id.id, asPinned: true).startStandalone()
    }
}
