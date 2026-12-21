import SwiftSignalKit
import TelegramCore
import Postbox
import TelegramContext
import ChatHistoryModel
import TelegramLinks

struct PeerMediaCounterQueryPlan: Equatable {
    let needsStories: Bool
    let needsArchiveStories: Bool
    let needsCommonGroups: Bool
    let needsSimilarChannels: Bool
    let needsSimilarBots: Bool
    let needsSavedMessages: Bool
    let needsSaved: Bool
    let needsGifts: Bool
    let needsTaggedSummaries: Bool
}

func peerMediaCounterQueryPlan(peerId: PeerId, accountPeerId: PeerId, isThread: Bool, isProfileIntended: Bool,
                               isBot: Bool, hasArchiveStories: Bool) -> PeerMediaCounterQueryPlan {
    let isOwnPeer = peerId == accountPeerId
    let isCloudUser = peerId.namespace == Namespaces.Peer.CloudUser
    let isCloudChannel = peerId.namespace == Namespaces.Peer.CloudChannel
    return PeerMediaCounterQueryPlan(
        needsStories: !isThread && (isCloudUser || isCloudChannel),
        needsArchiveStories: hasArchiveStories,
        needsCommonGroups: !isThread && isCloudUser && !isOwnPeer,
        needsSimilarChannels: !isThread && isCloudChannel,
        needsSimilarBots: !isThread && isCloudUser && isBot,
        needsSavedMessages: !isThread && isOwnPeer && !isProfileIntended,
        needsSaved: !isThread && !isOwnPeer,
        needsGifts: isProfileIntended ? peerMediaProfileHasGifts(namespace: peerId.namespace, isBot: isBot) : isCloudUser || isCloudChannel,
        needsTaggedSummaries: !(isProfileIntended && isOwnPeer)
    )
}

func peerMediaCounters(sources: PeerInfoMediaSources, context: any AccountContextProtocol, peerId: PeerId, threadInfo: ThreadInfo?, isProfileIntended: Bool, isBot: Bool, storyListContext: StoryListContext, archiveStoryListContext: StoryListContext?, splitMedia: Bool) -> Signal<[Int32: Int32], NoError> {
    let plan = peerMediaCounterQueryPlan(peerId: peerId, accountPeerId: context.peerId, isThread: threadInfo != nil,
                                         isProfileIntended: isProfileIntended, isBot: isBot, hasArchiveStories: archiveStoryListContext != nil)
    func total(_ list: StoryListContext?) -> Signal<Int32, NoError> {
        guard let list else { return .single(0) }
        return list.state |> map { Int32($0.totalCount) }
    }
    let storiesCount = total(plan.needsStories ? storyListContext : nil)
    let archiveStoriesCount = total(archiveStoryListContext)
    let commonGroupsCount: Signal<Int32, NoError> = plan.needsCommonGroups
        ? (combineLatest(sources.commonGroups, visibleCommonGroupsCount(context: context, peerId: peerId)) |> map { $1 ?? $0 })
        : .single(0)
    let similarChannelsCount: Signal<Int32, NoError> = plan.needsSimilarChannels ? (sources.channels |> map { $0.1 }) : .single(0)
    let similarBotsCount = plan.needsSimilarBots ? sources.bots : .single(0)
    let savedMessagesCount = plan.needsSavedMessages ? sources.savedMessages : .single(0)
    let savedCount = plan.needsSaved ? sources.saved : .single(0)
    let giftsCount = plan.needsGifts ? sources.gifts : .single(0)

    let summariesSignal: Signal<[Int32: Int32], NoError> = plan.needsTaggedSummaries
        ? taggedMediaCounts(sources, threadInfo?.message.peerId ?? peerId, threadInfo?.message.threadId, splitMedia)
        : .single([PeerMediaCollectionMode.photoOrVideo.rawValue: 0])
    return combineLatest(summariesSignal, storiesCount, archiveStoriesCount, similarChannelsCount, similarBotsCount, commonGroupsCount, savedMessagesCount, savedCount, giftsCount)
    |> map { summaries, storiesCount, archiveStoriesCount, similarChannelsCount, similarBotsCount, commonGroupsCount, savedMessagesCount, savedCount, giftsCount -> [Int32: Int32] in
        let totals: [PeerMediaCollectionMode: Int32] = [.stories: storiesCount, .archiveStories: archiveStoriesCount, .similarChannels: similarChannelsCount,
            .commonGroups: commonGroupsCount, .savedMessages: savedMessagesCount, .saved: savedCount, .gifts: giftsCount, .similarBots: similarBotsCount]
        var result = summaries
        for (mode, total) in totals { result[mode.rawValue] = total }
        return result
    }
}

func taggedMediaCounts(_ sources: PeerInfoMediaSources, _ peer: PeerId, _ thread: Int64?, _ split: Bool) -> Signal<[Int32: Int32], NoError> {
    let tags: [MessageTags] = [.photo, .video, .gif, .file, .webPage, .voiceOrInstantVideo, .music] + (split ? [.polls] : [])
    return sources.summaries(peer, thread, tags) |> map { counts in
        let modes: [PeerMediaCollectionMode] = [.gifs, .file, .webpage, .voice, .music, .polls]
        let photos = counts[.photo] ?? 0, videos = counts[.video] ?? 0
        var result = [PeerMediaCollectionMode.photoOrVideo.rawValue: photos + videos]
        for mode in modes { result[mode.rawValue] = counts[mode.tagsValue] }
        if split { result[10] = photos; result[11] = videos }
        return result
    }
}
