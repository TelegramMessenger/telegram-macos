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
