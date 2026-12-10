import Foundation
import SwiftSignalKit
import TelegramCore
import Postbox
import TelegramContext
import HiddenChatHooks
import InputDataUI
import ChatHistoryModel
import TelegramLinks

func peerMediaAvailableTabs(context: any AccountContextProtocol, peerId: PeerId, threadInfo: ThreadInfo?, isProfileIntended: Bool, hasMembersPage: Bool, hasCommonGroups: Bool, hasSimilarChannels: Bool, hasSimilarBots: Bool, hasSaved: Bool, storyListContext: StoryListContext, archiveStoryListContext: StoryListContext?, tagsList: [PeerMediaCollectionMode]) -> Signal<[(tag: PeerMediaCollectionMode, exists: Bool, hasLoaded: Bool)], NoError> {
        let membersTab:Signal<(tag: PeerMediaCollectionMode, exists: Bool, hasLoaded: Bool), NoError>
        let storiesTab:Signal<(tag: PeerMediaCollectionMode, exists: Bool, hasLoaded: Bool), NoError>
        let archiveStoriesTab:Signal<(tag: PeerMediaCollectionMode, exists: Bool, hasLoaded: Bool), NoError>
        let commonGroupsTab:Signal<(tag: PeerMediaCollectionMode, exists: Bool, hasLoaded: Bool), NoError>
        let similarChannels:Signal<(tag: PeerMediaCollectionMode, exists: Bool, hasLoaded: Bool), NoError>
        let similarBots:Signal<(tag: PeerMediaCollectionMode, exists: Bool, hasLoaded: Bool), NoError>
        let savedMessagesTab:Signal<(tag: PeerMediaCollectionMode, exists: Bool, hasLoaded: Bool), NoError>
        let giftsTab:Signal<(tag: PeerMediaCollectionMode, exists: Bool, hasLoaded: Bool), NoError>
        let savedTab:Signal<(tag: PeerMediaCollectionMode, exists: Bool, hasLoaded: Bool), NoError>
        let pollsTab:Signal<(tag: PeerMediaCollectionMode, exists: Bool, hasLoaded: Bool), NoError>

        
        giftsTab = context.account.postbox.peerView(id: peerId) |> map { view -> (exist: Bool, loaded: Bool) in
            if let cachedData = view.cachedData as? CachedUserData {
                if let starGiftsCount = cachedData.starGiftsCount, starGiftsCount > 0 {
                    return (exist: true, loaded: true)
                }
            }
            if let cachedData = view.cachedData as? CachedChannelData {
                if let starGiftsCount = cachedData.starGiftsCount, starGiftsCount > 0 {
                    return (exist: !cachedData.isNotAccessible, loaded: true)
                }
            }
            return (exist: false, loaded: true)
        } |> map { data -> (tag: PeerMediaCollectionMode, exists: Bool, hasLoaded: Bool) in
            return (tag: .gifts, exists: data.exist, hasLoaded: data.loaded)
        }

        
        membersTab = context.account.postbox.peerView(id: peerId) |> map { view -> (exist: Bool, loaded: Bool) in
            if threadInfo != nil || !hasMembersPage {
                return (exist: false, loaded: true)
            }
            if (view.cachedData as? CachedGroupData) != nil {
                return (exist: true, loaded: true)
            } else if let cachedData = view.cachedData as? CachedChannelData {
                if let peer = peerViewMainPeer(view), peer.isSupergroup || peer.isGigagroup, !peer.isMonoForum {
                    return (exist: !cachedData.isNotAccessible, loaded: true)
                } else {
                    return (exist: false, loaded: true)
                }
            } else {
                return (exist: false, loaded: true)
            }
        } |> map { data -> (tag: PeerMediaCollectionMode, exists: Bool, hasLoaded: Bool) in
            return (tag: .members, exists: data.exist, hasLoaded: data.loaded)
        }
        
        if !hasCommonGroups {
            commonGroupsTab = .single((tag: .commonGroups, exists: false, hasLoaded: true))
        } else {
            commonGroupsTab = combineLatest(context.account.postbox.peerView(id: peerId), visibleCommonGroupsCount(context: context, peerId: peerId)) |> map { view, visibleCount -> (exist: Bool, loaded: Bool) in
                if threadInfo != nil {
                    return (exist: false, loaded: true)
                }
                if view.peerId.namespace == Namespaces.Peer.SecretChat {
                    return (exist: false, loaded: false)
                }
                if let cachedData = view.cachedData as? CachedUserData {
                    return (exist: (visibleCount ?? cachedData.commonGroupCount) > 0, loaded: true)
                } else {
                    return (exist: false, loaded: true)
                }
            } |> map { data -> (tag: PeerMediaCollectionMode, exists: Bool, hasLoaded: Bool) in
                return (tag: .commonGroups, exists: data.exist, hasLoaded: data.loaded)
            }
        }

        if threadInfo == nil, peerId.namespace == Namespaces.Peer.CloudUser || peerId.namespace == Namespaces.Peer.CloudChannel {
            storiesTab = storyListContext.state |> filter { $0.isCacheRead } |> map { state -> (exist: Bool, loaded: Bool) in
                return (exist: state.totalCount > 0, loaded: true)
            } |> map { data -> (tag: PeerMediaCollectionMode, exists: Bool, hasLoaded: Bool) in
                return (tag: .stories, exists: data.exist, hasLoaded: data.loaded)
            }
        } else {
            storiesTab = .single((tag: .stories, exists: false, hasLoaded: true))
        }
        
        if let archiveStoryListContext {
            archiveStoriesTab = archiveStoryListContext.state |> filter { $0.isCacheRead } |> map { state -> (exist: Bool, loaded: Bool) in
                return (exist: state.totalCount > 0, loaded: true)
            } |> map { data -> (tag: PeerMediaCollectionMode, exists: Bool, hasLoaded: Bool) in
                return (tag: .archiveStories, exists: data.exist, hasLoaded: data.loaded)
            }
        } else {
            archiveStoriesTab = .single((tag: .archiveStories, exists: false, hasLoaded: true))
        }
        
        
        if hasSimilarChannels, threadInfo == nil, peerId.namespace == Namespaces.Peer.CloudChannel {
            similarChannels = context.engine.peers.recommendedChannels(peerId: peerId) |> map { channels -> (exist: Bool, loaded: Bool) in
                return (exist: (channels?.channels.count ?? 0) > 0, loaded: true)
            } |> map { data -> (tag: PeerMediaCollectionMode, exists: Bool, hasLoaded: Bool) in
                return (tag: .similarChannels, exists: data.exist, hasLoaded: data.loaded)
            }
        } else {
            similarChannels = .single((tag: .similarChannels, exists: false, hasLoaded: true))
        }
        
        if hasSimilarBots, threadInfo == nil, peerId.namespace == Namespaces.Peer.CloudUser {
            similarBots = context.engine.peers.recommendedBots(peerId: peerId) |> map { bots -> (exist: Bool, loaded: Bool) in
                return (exist: (bots?.bots.count ?? 0) > 0, loaded: true)
            } |> map { data -> (tag: PeerMediaCollectionMode, exists: Bool, hasLoaded: Bool) in
                return (tag: .similarBots, exists: data.exist, hasLoaded: data.loaded)
            }
        } else {
            similarBots = .single((tag: .similarBots, exists: false, hasLoaded: true))
        }
        
        if threadInfo == nil, peerId == context.peerId, !isProfileIntended {
            let savedKeyId = PostboxViewKey.savedMessagesIndex(peerId: context.peerId)
            let viewSignal: Signal<Int, NoError> = context.account.postbox.combinedView(keys: [savedKeyId]) |> map {
                return ($0.views[savedKeyId] as? MessageHistorySavedMessagesIndexView)?.items.count ?? 0
            }

            savedMessagesTab = viewSignal |> map { state -> (exist: Bool, loaded: Bool) in
                return (exist: state > 0, loaded: true)
            } |> map { data -> (tag: PeerMediaCollectionMode, exists: Bool, hasLoaded: Bool) in
                return (tag: .savedMessages, exists: data.exist, hasLoaded: data.loaded)
            }
        } else {
            savedMessagesTab = .single((tag: .savedMessages, exists: false, hasLoaded: true))
        }
        
        if hasSaved, peerId != context.peerId, threadInfo == nil {
            savedTab = context.account.viewTracker.aroundMessageOfInterestHistoryViewForLocation(.peer(peerId: context.peerId, threadId: peerId.toInt64()), count: 3, tag: nil)
            |> map { (view, _, _) -> (tag: PeerMediaCollectionMode, exists: Bool, hasLoaded: Bool) in
                let hasLoaded = view.entries.count >= 1 || (!view.isLoading)
                return (tag: .saved, exists: !view.entries.isEmpty, hasLoaded: hasLoaded)
            }
        } else {
            savedTab = .single((tag: .saved, exists: false, hasLoaded: true))
        }
        
        if peerId != context.peerId {
            pollsTab = context.account.viewTracker.aroundMessageOfInterestHistoryViewForLocation(.peer(peerId: peerId, threadId: nil), count: 3, tag: .tag(.polls))
            |> map { (view, _, _) -> (tag: PeerMediaCollectionMode, exists: Bool, hasLoaded: Bool) in
                let hasLoaded = view.entries.count >= 1 || (!view.isLoading)
                return (tag: .polls, exists: !view.entries.isEmpty, hasLoaded: hasLoaded)
            }
        } else {
            pollsTab = .single((tag: .polls, exists: false, hasLoaded: true))
        }
        
       

        let location: ChatLocationInput
        if let threadInfo = threadInfo {
            location = context.chatLocationInput(for: .thread(threadInfo.message), contextHolder: threadInfo.contextHolder)
        } else {
            location = .peer(peerId: peerId, threadId: nil)
        }
        
        let tabItems: [Signal<(tag: PeerMediaCollectionMode, exists: Bool, hasLoaded: Bool), NoError>] = tagsList.filter { !$0.tagsValue.isEmpty }.map { tags -> Signal<(tag: PeerMediaCollectionMode, exists: Bool, hasLoaded: Bool), NoError> in
            return context.account.viewTracker.aroundMessageOfInterestHistoryViewForLocation(location, count: 3, tag: .tag(tags.tagsValue))
            |> map { (view, _, _) -> (tag: PeerMediaCollectionMode, exists: Bool, hasLoaded: Bool) in
                let hasLoaded = view.entries.count >= 1 || (!view.isLoading)
                return (tag: tags, exists: !view.entries.isEmpty && (!isProfileIntended || (context.peerId != peerId)), hasLoaded: hasLoaded)
            }
        }
        
        let mainTab = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.ProfileMainTab(id: peerId))
        
        let opensWithoutHistory = FeatureHiddenChatsHooks.context(for: context.account).current.opensWithoutHistory(peerId)
        return combineLatest(membersTab, combineLatest(tabItems), commonGroupsTab, storiesTab, archiveStoriesTab, similarChannels, similarBots, savedMessagesTab, savedTab, giftsTab, pollsTab, mainTab) |> map { members, general, commonGroups, stories, archiveStories, similarChannels, similarBots, savedMessagesTab, savedTab, giftsTab, pollsTab, mainTab -> [(tag: PeerMediaCollectionMode, exists: Bool, hasLoaded: Bool)] in
            var general = general
            var bestIndex: Int = 0
            for general in general {
                if general.tag == .photoOrVideo && general.exists {
                    bestIndex += 1
                    break
                }
            }
            general.insert(savedTab, at: bestIndex)
            general.append(pollsTab)
            general.insert(members, at: 0)
            general.append(commonGroups)
            general.insert(archiveStories, at: 0)
            general.insert(giftsTab, at: 0)
            general.insert(stories, at: 0)
            general.append(similarChannels)
            general.append(similarBots)
            general.insert(savedMessagesTab, at: 0)
            
            if let mainTab {
                if let firstIndex = general.firstIndex(where: { $0.tag.profileTab == mainTab }) {
                    general.move(at: firstIndex, to: 0)
                }
            }
            if opensWithoutHistory {
                general = general.map { tab in
                    switch tab.tag {
                    case .photoOrVideo, .saved, .savedMessages, .file, .webpage, .music, .voice, .gifs, .commonGroups, .polls:
                        return (tag: tab.tag, exists: false, hasLoaded: tab.hasLoaded)
                    default:
                        return tab
                    }
                }
            }
            
            return general
        }
}

extension PeerMediaCollectionMode {
    var profileTab: TelegramProfileTab? {
        switch self {
        case .saved:
            return nil
        case .file:
            return .files
        case .webpage:
            return .links
        case .music:
            return .music
        case .voice:
            return .voice
        case .gifs:
            return .gifs
        case .commonGroups:
            return nil
        case .similarChannels:
            return nil
        case .similarBots:
            return nil
        case .stories:
            return .posts
        case .gifts:
            return .gifts
        case .savedMessages:
            return nil
        case .members:
            return nil
        case .archiveStories:
            return nil
        case .photoOrVideo:
            return .media
        case .polls:
            return nil
        }
    }
}
