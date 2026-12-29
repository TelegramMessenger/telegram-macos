import Postbox
import SwiftSignalKit
import TelegramCore

public final class SingleStoryContentContextImpl: StoryContentContext {
    private let source: StoryContentSource
    private let readGlobally: Bool
    
    public private(set) var stateValue: StoryContentContextState?
    public var state: Signal<StoryContentContextState, NoError> {
        return self.statePromise.get()
    }
    private let statePromise = Promise<StoryContentContextState>()
    
    private var storyDisposable: Disposable?
    
    private var requestedStoryKeys = Set<StoryKey>()
    private var requestStoryDisposables = DisposableSet()
    
    private var currentForwardInfoStories: [EngineStoryId: Promise<EngineStoryItem?>] = [:]
    
    public init(
        source: StoryContentSource,
        storyId: EngineStoryId,
        readGlobally: Bool
    ) {
        self.source = source
        self.readGlobally = readGlobally
        
        let key = PostboxViewKey.story(id: storyId)
        let item = source.account.postbox.combinedView(keys: [key])
        |> map { views -> Stories.StoredItem? in
            (views.views[key] as? StoryView)?.item?.get(Stories.StoredItem.self)
        }

        source.account.viewTracker.refreshCanSendMessagesForPeerIds(peerIds: [storyId.peerId])

        self.storyDisposable = (combineLatest(queue: .mainQueue(),
            subscribeStoryPeer(source.engine.data, peerId: storyId.peerId),
            item |> mapToSignal { item -> Signal<(Stories.StoredItem?, StoryDependencies), NoError> in
                source.account.postbox.transaction { transaction in
                    var dependencies = StoryDependencies()
                    if case let .item(value)? = item { dependencies.add(value, transaction: transaction) }
                    return (item, dependencies)
                }
            }, source.prefersHighQuality
        ) |> deliverOnMainQueue).startStrict(next: { [weak self] data, itemAndPeers, preferHighQualityStories in
            guard let self, let (peer, additionalPeerData) = storyPeerData(data, preferHighQualityStories: preferHighQualityStories, restrictPremium: false) else { return }
            let (item, dependencies) = itemAndPeers
            syncForwardInfoStories(dependencies.cachedStories, into: &self.currentForwardInfoStories, engine: self.source.engine)
            if item == nil, self.requestedStoryKeys.insert(StoryKey(peerId: storyId.peerId, id: storyId.id)).inserted {
                self.requestStoryDisposables.add(self.source.refresh(storyId.peerId, [storyId.id]).startStrict())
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

    public func navigate(navigation: StoryContentContextNavigation) {}

    public func markAsSeen(id: EngineStoryId) {
        if readGlobally {
            _ = source.engine.messages.markStoryAsSeen(peerId: id.peerId, id: id.id, asPinned: false).startStandalone()
        }
    }
}
