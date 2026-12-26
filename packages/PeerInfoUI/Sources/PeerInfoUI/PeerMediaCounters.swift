import TelegramEngineBackend
import SwiftSignalKit
import TelegramCore
import Postbox
import TelegramContext
import ChatHistoryModel
import PeerInfoRules
import TelegramLinks

func peerMediaCounters(sources: LoomAppDataAccountBackend.ProfileMediaSources, context: any AccountContextProtocol, peerId: PeerId, threadInfo: ThreadInfo?, owner: PeerMediaOwner, storyListContext: StoryListContext, archiveStoryListContext: StoryListContext?, splitMedia: Bool) -> Signal<[Int32: Int32], NoError> {
    let plan = owner.queryPlan()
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

    let summariesSignal: Signal<[Int32: Int32], NoError> = plan.needsTaggedHistory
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

func taggedMediaCounts(_ sources: LoomAppDataAccountBackend.ProfileMediaSources, _ peer: PeerId, _ thread: Int64?, _ split: Bool) -> Signal<[Int32: Int32], NoError> {
    let tags: [MessageTags] = [.photo, .video, .gif, .file, .webPage, .voiceOrInstantVideo, .music] + (split ? [.polls] : [])
    return sources.summaries(peer, thread, tags) |> map { counts in
        peerMediaTaggedCounts(photos: counts[.photo] ?? 0, videos: counts[.video] ?? 0, split: split) { (mode: PeerMediaCollectionMode) in counts[mode.tagsValue] }
    }
}
