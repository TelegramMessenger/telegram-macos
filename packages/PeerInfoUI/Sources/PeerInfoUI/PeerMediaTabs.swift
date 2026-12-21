import SwiftSignalKit
import TelegramCore
import TelegramTheme
import Postbox
import TelegramContext
import FeatureNavigation
import ChatHistoryModel
import TelegramLinks

typealias PeerMediaTabAvailability = (tag: PeerMediaCollectionMode, exists: Bool, hasLoaded: Bool)

struct PeerMediaTabQueryPlan: Equatable {
    let needsGifts: Bool
    let needsMembers: Bool
    let needsCommonGroups: Bool
    let needsStories: Bool
    let needsSimilarChannels: Bool
    let needsSimilarBots: Bool
    let needsSavedMessages: Bool
    let needsSaved: Bool
    let needsPolls: Bool
    let needsTaggedHistory: Bool
}

func peerMediaTabQueryPlan(
    peerId: PeerId,
    accountPeerId: PeerId,
    isThread: Bool,
    isProfileIntended: Bool,
    isBot: Bool,
    hasMembersPage: Bool,
    hasCommonGroups: Bool,
    hasSimilarChannels: Bool,
    hasSimilarBots: Bool,
    hasSaved: Bool,
    opensWithoutHistory: Bool
) -> PeerMediaTabQueryPlan {
    let isOwnPeer = peerId == accountPeerId
    let isOwnProfile = isProfileIntended && isOwnPeer
    let isCloudUser = peerId.namespace == Namespaces.Peer.CloudUser
    let isCloudChannel = peerId.namespace == Namespaces.Peer.CloudChannel
    let isSecretChat = peerId.namespace == Namespaces.Peer.SecretChat
    return PeerMediaTabQueryPlan(
        needsGifts: isProfileIntended ? peerMediaProfileHasGifts(namespace: peerId.namespace, isBot: isBot) : isCloudUser || isCloudChannel,
        needsMembers: hasMembersPage && !isThread && !isCloudUser && !isSecretChat,
        needsCommonGroups: hasCommonGroups && !isThread && !opensWithoutHistory && isCloudUser && !isOwnPeer,
        needsStories: !isThread && (isCloudUser || isCloudChannel),
        needsSimilarChannels: hasSimilarChannels && !isThread && isCloudChannel,
        needsSimilarBots: hasSimilarBots && !isThread && isCloudUser && isBot,
        needsSavedMessages: !isThread && isOwnPeer && !isProfileIntended && !opensWithoutHistory,
        needsSaved: hasSaved && !isOwnPeer && !isThread && !opensWithoutHistory,
        needsPolls: !isOwnPeer && !opensWithoutHistory,
        needsTaggedHistory: !isOwnProfile && !opensWithoutHistory
    )
}

func peerMediaAvailableTabs(sources: PeerInfoMediaSources, context: any AccountContextProtocol, peerId: PeerId, threadInfo: ThreadInfo?, isProfileIntended: Bool, isBot: Bool, hasMembersPage: Bool, hasCommonGroups: Bool, hasSimilarChannels: Bool, hasSimilarBots: Bool, hasSaved: Bool, storyListContext: StoryListContext, archiveStoryListContext: StoryListContext?, tagsList: [PeerMediaCollectionMode]) -> Signal<[PeerMediaTabAvailability], NoError> {
    let opensWithoutHistory = FeatureHiddenChatsHooks.context(for: context.account).current.opensWithoutHistory(peerId)
    let plan = peerMediaTabQueryPlan(peerId: peerId, accountPeerId: context.peerId, isThread: threadInfo != nil, isProfileIntended: isProfileIntended,
                                     isBot: isBot, hasMembersPage: hasMembersPage, hasCommonGroups: hasCommonGroups, hasSimilarChannels: hasSimilarChannels,
                                     hasSimilarBots: hasSimilarBots, hasSaved: hasSaved, opensWithoutHistory: opensWithoutHistory)
    func absent(_ mode: PeerMediaCollectionMode) -> Signal<PeerMediaTabAvailability, NoError> {
        .single((mode, false, true))
    }
    func watch<T>(_ mode: PeerMediaCollectionMode, _ signal: Signal<T, NoError>, exists: @escaping (T) -> Bool) -> Signal<PeerMediaTabAvailability, NoError> {
        signal |> map { (mode, exists($0), true) }
    }
    func watchStories(_ mode: PeerMediaCollectionMode, _ context: StoryListContext) -> Signal<PeerMediaTabAvailability, NoError> {
        watch(mode, context.state |> filter { $0.isCacheRead }) { $0.totalCount > 0 }
    }

    func historyTab(_ mode: PeerMediaCollectionMode, location: ChatLocationInput, tag: HistoryViewInputTag?) -> Signal<PeerMediaTabAvailability, NoError> {
        sources.history(location, tag) |> map { exists, loading in (mode, exists, exists || !loading) }
    }

    let gifts: Signal<(tab: PeerMediaTabAvailability, channel: Bool), NoError> = plan.needsGifts ? sources.peer |> map { view in
        let user = view.cachedData as? CachedUserData
        let channel = view.cachedData as? CachedChannelData
        let exists = (user?.starGiftsCount ?? channel?.starGiftsCount ?? 0) > 0 && channel?.isNotAccessible != true
        return ((.gifts, exists, true), peerViewMainPeer(view)?.isChannel == true)
    } : .single(((.gifts, false, true), false))
    let members = plan.needsMembers ? watch(.members, sources.peer) { view in
        if view.cachedData is CachedGroupData { return true }
        guard let data = view.cachedData as? CachedChannelData, let peer = peerViewMainPeer(view),
              peer.isSupergroup || peer.isGigagroup, !peer.isMonoForum else { return false }
        return !data.isNotAccessible
    } : absent(.members)
    let commonGroups: Signal<PeerMediaTabAvailability, NoError>
    if plan.needsCommonGroups {
        commonGroups = combineLatest(sources.peer, visibleCommonGroupsCount(context: context, peerId: peerId)) |> map { view, visibleCount in
            let data = view.cachedData as? CachedUserData
            return (.commonGroups, data.map { (visibleCount ?? $0.commonGroupCount) > 0 } ?? false, true)
        }
    } else {
        commonGroups = absent(.commonGroups)
    }

    let stories = plan.needsStories ? watchStories(.stories, storyListContext) : absent(.stories)
    let archive = archiveStoryListContext.map { watchStories(.archiveStories, $0) } ?? absent(.archiveStories)
    let similarChannels = plan.needsSimilarChannels ? watch(.similarChannels, sources.channels) { $0.0 } : absent(.similarChannels)
    let similarBots = plan.needsSimilarBots ? watch(.similarBots, sources.bots) { $0 > 0 } : absent(.similarBots)
    let savedMessages = plan.needsSavedMessages ? watch(.savedMessages, sources.hasSaved) { $0 } : absent(.savedMessages)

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
    let mainTab = sources.mainTab
    return combineLatest(members, combineLatest(general), commonGroups, stories, archive, similarChannels, similarBots,
                         savedMessages, saved, gifts, polls, mainTab) |> map { members, general, commonGroups, stories, archive,
                                                                             similarChannels, similarBots, savedMessages, saved, gifts, polls, mainTab in
        orderPeerMediaTabs(general: general, saved: saved, first: [savedMessages, stories, gifts.tab, archive, members],
                           last: [polls, commonGroups, similarChannels, similarBots], mainTab: mainTab, opensWithoutHistory: opensWithoutHistory, channel: gifts.channel)
    }
}

func orderPeerMediaTabs(general: [PeerMediaTabAvailability], saved: PeerMediaTabAvailability, first: [PeerMediaTabAvailability],
                        last: [PeerMediaTabAvailability], mainTab: TelegramProfileTab?, opensWithoutHistory: Bool, channel: Bool = false) -> [PeerMediaTabAvailability] {
    var general = general
    general.insert(saved, at: general.contains { $0.tag == .photoOrVideo && $0.exists } ? 1 : 0)
    var tabs = first + general + last
    if channel, let index = tabs.firstIndex(where: { $0.tag == .gifts }) {
        let gift = tabs.remove(at: index)
        let before: [PeerMediaCollectionMode] = [.stories, .photoOrVideo, .saved, .file]
        tabs.insert(gift, at: (tabs.lastIndex { $0.exists && before.contains($0.tag) } ?? -1) + 1)
    }
    if let mainTab, let index = tabs.firstIndex(where: { $0.tag.profileTab == mainTab }) {
        tabs.move(at: index, to: 0)
    }
    guard opensWithoutHistory else { return tabs }
    return tabs.map { tab in
        switch tab.tag {
        case .photoOrVideo, .saved, .savedMessages, .file, .webpage, .music, .voice, .gifs, .commonGroups, .polls:
            return (tab.tag, false, tab.hasLoaded)
        default:
            return tab
        }
    }
}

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
