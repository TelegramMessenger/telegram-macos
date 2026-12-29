import TelegramEngineBackend
import SwiftSignalKit
import TelegramCore
import TelegramContext
import ChatHistoryModel
import PeerInfoRules
import TelegramLinks

func peerMediaCounters(context: any AccountContextProtocol, peerId: EnginePeer.Id, threadInfo: ThreadInfo?, owner: PeerMediaOwner, storyListContext: @autoclosure () -> StoryListContext, archiveStoryListContext: StoryListContext?, splitMedia: Bool) -> Signal<[Int32: Int32], NoError> {
    let plan = owner.queryPlan(), engine = context.engine
    func total(_ list: StoryListContext?) -> Signal<Int32, NoError> {
        guard let list else { return .single(0) }
        return list.state |> map { Int32($0.totalCount) }
    }
    let storiesCount = total(plan.needsStories ? storyListContext() : nil)
    let archiveStoriesCount = total(archiveStoryListContext)
    let commonGroupsCount: Signal<Int32, NoError> = plan.needsCommonGroups
        ? (combineLatest(engine.data.subscribe(EngineItem.Peer.CommonGroupCount(id: peerId)) |> map { Int32($0 ?? 0) }, visibleCommonGroupsCount(context: context, peerId: peerId)) |> map { $1 ?? $0 })
        : .single(0)
    let similarChannelsCount: Signal<Int32, NoError> = plan.needsSimilarChannels ? (engine.peers.recommendedChannels(peerId: peerId) |> map { $0?.count ?? 0 }) : .single(0)
    let similarBotsCount = plan.needsSimilarBots ? (engine.peers.recommendedBots(peerId: peerId) |> map { Int32($0?.bots.count ?? 0) }) : .single(0)
    let savedMessagesCount = plan.needsSavedMessages ? (engine.messages.savedMessagesPeersStats() |> map { Int32($0 ?? 0) }) : .single(0)
    let savedCount = plan.needsSaved ? (engine.data.subscribe(EngineItem.Messages.MessageCount(peerId: context.peerId, threadId: peerId.toInt64(), tag: [])) |> map { Int32($0 ?? 0) }) : .single(0)
    let giftsCount = plan.needsGifts ? (engine.data.subscribe(EngineItem.Peer.StarGiftsCount(id: peerId)) |> map { $0 ?? 0 }) : .single(0)

    let summariesSignal: Signal<[Int32: Int32], NoError> = plan.needsTaggedHistory
        ? taggedMediaCounts(engine, threadInfo?.message.peerId ?? peerId, threadInfo?.message.threadId, splitMedia)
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

func taggedMediaCounts(_ engine: TelegramEngine, _ peer: EnginePeer.Id, _ thread: Int64?, _ split: Bool) -> Signal<[Int32: Int32], NoError> {
    let tags: [EngineMessage.Tags] = [.photo, .video, .gif, .file, .webPage, .voiceOrInstantVideo, .music, .polls]
    return engine.peerMediaSummaries(peerId: peer, threadId: thread, tags: tags) |> map { counts in
        peerMediaTaggedCounts(photos: counts[.photo] ?? 0, videos: counts[.video] ?? 0, split: split) { (mode: PeerMediaCollectionMode) in counts[mode.tagsValue] }
    }
}
