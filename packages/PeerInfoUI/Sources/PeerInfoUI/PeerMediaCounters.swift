import Foundation
import SwiftSignalKit
import TelegramCore
import Postbox
import TelegramContext
import ChatHistoryModel
import Localization
import TelegramLinks

func peerMediaCounters(context: any AccountContextProtocol, peerId: PeerId, threadInfo: ThreadInfo?, storyListContext: StoryListContext, archiveStoryListContext: StoryListContext?) -> Signal<[PeerMediaCollectionMode: Int32], NoError> {
    let storiesCount = storyListContext.state |> map { Int32($0.totalCount) }
    let commonGroupsCount = combineLatest(context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.CommonGroupCount(id: peerId)), visibleCommonGroupsCount(context: context, peerId: peerId)) |> map { serverCount, visibleCount in
        return visibleCount ?? Int32(serverCount ?? 0)
    }
    let similarChannelsCount = context.engine.peers.recommendedChannels(peerId: peerId) |> map { $0?.count ?? 0 }
    let similarBotsCount = context.engine.peers.recommendedBots(peerId: peerId) |> map { Int32($0?.bots.count ?? 0) }
    let savedMessagesCount: Signal<Int32, NoError> = context.engine.messages.savedMessagesPeersStats() |> map { Int32($0 ?? 0) }
    let savedCount = context.engine.data.subscribe(
        TelegramEngine.EngineData.Item.Messages.MessageCount(peerId: context.account.peerId, threadId: peerId.toInt64(), tag: [])
    ) |> map { Int32($0 ?? 0) }
    let archiveStoriesCount: Signal<Int32, NoError>
    if let archiveStoryListContext {
        archiveStoriesCount = archiveStoryListContext.state |> map { Int32($0.totalCount) }
    } else {
        archiveStoriesCount = .single(0)
    }
    let giftsCount: Signal<Int32, NoError> = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.StarGiftsCount(id: peerId)) |> map { $0 ?? 0 }

    let summaries: [MessageTags] = [.photo, .video, .gif, .file, .webPage, .voiceOrInstantVideo, .music]
    let mediaPeerId = threadInfo?.message.peerId ?? peerId
    let threadId = threadInfo?.message.threadId

    return combineLatest(context.engine.data.subscribe(EngineDataMap(
        summaries.map { TelegramEngine.EngineData.Item.Messages.MessageCount(peerId: mediaPeerId, threadId: threadId, tag: $0) }
    )), storiesCount, archiveStoriesCount, similarChannelsCount, similarBotsCount, commonGroupsCount, savedMessagesCount, savedCount, giftsCount)
    |> map { summaries, storiesCount, archiveStoriesCount, similarChannelsCount, similarBotsCount, commonGroupsCount, savedMessagesCount, savedCount, giftsCount -> [PeerMediaCollectionMode: Int32] in
        var result: [PeerMediaCollectionMode: Int32] = [:]
        var photoOrVideo: Int32 = 0
        for (key, count) in summaries {
            switch key.tag {
            case .photo, .video:
                photoOrVideo += count.flatMap(Int32.init) ?? 0
            case .gif:
                result[.gifs] = count.flatMap(Int32.init) ?? 0
            case .file:
                result[.file] = count.flatMap(Int32.init) ?? 0
            case .webPage:
                result[.webpage] = count.flatMap(Int32.init) ?? 0
            case .voiceOrInstantVideo:
                result[.voice] = count.flatMap(Int32.init) ?? 0
            case .music:
                result[.music] = count.flatMap(Int32.init) ?? 0
            default:
                break
            }
        }
        result[.stories] = storiesCount
        result[.archiveStories] = archiveStoriesCount
        result[.similarChannels] = similarChannelsCount
        result[.commonGroups] = commonGroupsCount
        result[.photoOrVideo] = photoOrVideo
        result[.savedMessages] = savedMessagesCount
        result[.saved] = savedCount
        result[.gifts] = giftsCount
        result[.similarBots] = similarBotsCount
        return result
    }
}

func peerMediaCounterText(_ mode: PeerMediaCollectionMode, count: Int, isBot: Bool) -> String? {
    switch mode {
    case .photoOrVideo:
        return L.sharedMedia.mediaCount(count)
    case .file:
        return L.sharedMedia.fileCount(count)
    case .voice:
        return L.sharedMedia.voiceCount(count)
    case .webpage:
        return L.sharedMedia.linkCount(count)
    case .music:
        return L.sharedMedia.musicCount(count)
    case .gifs:
        return L.sharedMedia.gifCount(count)
    case .archiveStories:
        return L.sharedMedia.archiveStoryCount(count)
    case .stories:
        return isBot ? L.sharedMedia.botPreviewCount(count) : L.sharedMedia.storyCount(count)
    case .commonGroups:
        return L.sharedMedia.commonGroupsCount(count)
    case .saved:
        return L.sharedMedia.savedCount(count)
    case .savedMessages:
        return L.sharedMedia.savedMessagesCount(count)
    case .similarChannels:
        return L.sharedMedia.similarCount(count)
    case .similarBots:
        return L.sharedMedia.similarBotsCount(count)
    case .members:
        return nil
    case .polls:
        return L.peerMedia.polls
    case .gifts:
        return L.sharedMedia.starGifts(count)
    }
}
