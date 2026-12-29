import TelegramEngineBackend
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import TelegramContext
import HiddenChats
import ChatHistoryModel
import PeerInfoRules
import TelegramLinks

typealias PeerMediaTabAvailability = PeerMediaTabEntry<PeerMediaCollectionMode>

func peerMediaAvailableTabs(context: any AccountContextProtocol, peerId: EnginePeer.Id, threadInfo: ThreadInfo?, owner: PeerMediaOwner, hasLoom: Bool, hasCommonGroupsPage: Bool, storyListContext: @autoclosure () -> StoryListContext, archiveStoryListContext: StoryListContext?, tagsList: [PeerMediaCollectionMode]) -> Signal<[PeerMediaTabAvailability], NoError> {
    let engine = context.engine, cachedDataId: Signal<EnginePeer.Id, NoError> = peerId.namespace == Namespaces.Peer.SecretChat ? engine.data.subscribe(EngineItem.Peer.MainPeer(id: peerId)) |> map { $0?.id ?? peerId } |> distinctUntilChanged : .single(peerId)
    let peerView = cachedDataId |> map { engine.data.subscribe(EngineItem.Peer.MainPeer(id: peerId), EngineItem.Peer.CachedData(id: $0)) } |> switchToLatest
    let opensWithoutHistory = HiddenChatsContext.context(for: context.account).current.opensWithoutHistory(peerId)
    let plan = owner.queryPlan(hasLoom: hasLoom, hasCommonGroupsPage: hasCommonGroupsPage, opensWithoutHistory: opensWithoutHistory)
    func absent(_ mode: PeerMediaCollectionMode) -> Signal<PeerMediaTabAvailability, NoError> {
        .single((mode, false, true))
    }
    func watch<T>(_ mode: PeerMediaCollectionMode, _ signal: Signal<T, NoError>, exists: @escaping (T) -> Bool) -> Signal<PeerMediaTabAvailability, NoError> {
        signal |> map { (mode, exists($0), true) }
    }
    func watchStories(_ mode: PeerMediaCollectionMode, _ context: StoryListContext) -> Signal<PeerMediaTabAvailability, NoError> {
        watch(mode, context.state |> filter { $0.isCacheRead }) { $0.totalCount > 0 }
    }

    func historyTab(_ mode: PeerMediaCollectionMode, location: EngineChatLocationInput, tag: EngineHistoryViewInputTag?) -> Signal<PeerMediaTabAvailability, NoError> {
        engine.hasMediaHistory(location: location, tag: tag) |> map { exists, loading in (mode, exists, exists || !loading) }
    }

    let gifts: Signal<(tab: PeerMediaTabAvailability, channel: Bool), NoError> = plan.needsGifts ? peerView |> map { peer, cachedData in
        let user = cachedData as? CachedUserData
        let channel = cachedData as? CachedChannelData
        let exists = (user?.starGiftsCount ?? channel?.starGiftsCount ?? 0) > 0 && channel?.isNotAccessible != true
        return ((.gifts, exists, true), peer?._asPeer().isChannel == true)
    } : .single(((.gifts, false, true), false))
    let members = plan.needsMembers ? watch(.members, peerView) { peer, cachedData in
        if cachedData is CachedGroupData { return true }
        guard let data = cachedData as? CachedChannelData, let peer = peer?._asPeer(), peer.isSupergroup || peer.isGigagroup, !peer.isMonoForum else { return false }
        return !data.isNotAccessible
    } : absent(.members)
    let commonGroups: Signal<PeerMediaTabAvailability, NoError>
    if plan.needsCommonGroups {
        commonGroups = combineLatest(peerView, visibleCommonGroupsCount(context: context, peerId: peerId)) |> map { view, visibleCount in
            let data = view.1 as? CachedUserData
            return (.commonGroups, data.map { (visibleCount ?? $0.commonGroupCount) > 0 } ?? false, true)
        }
    } else {
        commonGroups = absent(.commonGroups)
    }

    let stories = plan.needsStories ? watchStories(.stories, storyListContext()) : absent(.stories)
    let archive = archiveStoryListContext.map { watchStories(.archiveStories, $0) } ?? absent(.archiveStories)
    let similarChannels = plan.needsSimilarChannels ? watch(.similarChannels, engine.peers.recommendedChannels(peerId: peerId)) { $0?.channels.isEmpty == false } : absent(.similarChannels)
    let similarBots = plan.needsSimilarBots ? watch(.similarBots, engine.peers.recommendedBots(peerId: peerId)) { ($0?.bots.count ?? 0) > 0 } : absent(.similarBots)
    let savedMessages = plan.needsSavedMessages ? watch(.savedMessages, engine.hasSavedMessages()) { $0 } : absent(.savedMessages)

    let saved = plan.needsSaved
        ? historyTab(.saved, location: .peer(peerId: context.peerId, threadId: peerId.toInt64()), tag: nil)
        : absent(.saved)
    let polls = plan.needsPolls
        ? historyTab(.polls, location: .peer(peerId: peerId, threadId: nil), tag: .tag(.polls))
        : absent(.polls)
    let location = threadInfo.map { context.chatLocationInput(for: .thread($0.message), contextHolder: $0.contextHolder) }
        ?? .peer(peerId: peerId, threadId: nil)
    let general = tagsList.filter { !$0.tagsValue.isEmpty }.map { mode in
        plan.needsTaggedHistory ? historyTab(mode, location: location, tag: .tag(mode.tagsValue)) : absent(mode)
    }
    let mainTab = engine.data.subscribe(EngineItem.Peer.ProfileMainTab(id: peerId))
    return combineLatest(members, combineLatest(general), commonGroups, stories, archive, similarChannels, similarBots,
                         savedMessages, saved, gifts, polls, mainTab) |> map { members, general, commonGroups, stories, archive,
                                                                             similarChannels, similarBots, savedMessages, saved, gifts, polls, mainTab in
        orderPeerMediaTabs(general: general, saved: saved, first: [savedMessages, stories, gifts.tab, archive, members],
                           last: [polls, commonGroups, similarChannels, similarBots], isMain: { mainTab != nil && $0.profileTab == mainTab }, opensWithoutHistory: opensWithoutHistory, channel: gifts.channel)
    }
}

extension PeerMediaOwner {
    init(_ peerId: EnginePeer.Id, account: EnginePeer.Id, isBot: Bool, isThread: Bool, isProfile: Bool) {
        let kinds: [EnginePeer.Id.Namespace: Kind] = [Namespaces.Peer.CloudUser: .user, Namespaces.Peer.CloudGroup: .group, Namespaces.Peer.CloudChannel: .channel, Namespaces.Peer.SecretChat: .secretChat]
        self.init(kinds[peerId.namespace] ?? .other, isOwn: peerId == account, isBot: isBot, isThread: isThread, isProfile: isProfile)
    }
}

extension PeerMediaCollectionMode: PeerMediaTab {}

extension PeerMediaCollectionMode {
    var profileTab: TelegramProfileTab? {
        switch self {
        case .file: return .files
        case .webpage: return .links
        case .music: return .music
        case .voice: return .voice
        case .gifs: return .gifs
        case .stories: return .posts
        case .gifts: return .gifts
        case .photoOrVideo: return .media
        case .saved, .commonGroups, .similarChannels, .similarBots, .savedMessages, .members, .archiveStories, .polls:
            return nil
        }
    }
}
