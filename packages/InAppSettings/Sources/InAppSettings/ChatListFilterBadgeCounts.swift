import Postbox
import SwiftSignalKit
import TelegramCore

public func chatListFilterBadgeCounts(engine: TelegramEngine, filters: [ChatListFilter]) -> Signal<(Int, [(ChatListFilter, Int, Bool)]), NoError> {
    let rules = filters.compactMap { filter -> ChatListFilterData? in
        guard case let .filter(_, _, _, data) = filter else { return nil }
        return data
    }
    let listed = Set(rules.flatMap { $0.includePeers.peers + $0.includePeers.pinnedPeers + $0.excludePeers })
    let users = listed.filter { $0.namespace == Namespaces.Peer.CloudUser }
    let secretIds = listed.filter { $0.namespace == Namespaces.Peer.SecretChat }
    let postbox = engine.account.postbox
    let owners = postbox.transaction { transaction in
        Dictionary(uniqueKeysWithValues: secretIds.compactMap { id in
            transaction.getPeer(id)?.associatedPeerId.map { (id, $0) }
        })
    }
    let associatedPeerIdsKey: EngineRawPostboxViewKey = .associatedPeerIds(peerIds: users)
    let associations = postbox.combinedView(keys: [associatedPeerIdsKey])
    |> map { ($0.views[associatedPeerIdsKey] as? EngineRawAssociatedPeerIdsView)?.associatedPeerIds ?? [:] }
    |> distinctUntilChanged
    return combineLatest(owners, associations)
    |> mapToSignal { owners, associations -> Signal<(Int, [(ChatListFilter, Int, Bool)]), NoError> in
        let secretChatsByUserId = associations.mapValues { ids in
            ids.filter { $0.namespace == Namespaces.Peer.SecretChat }.sorted()
        }
        var userIdBySecretChatId = owners
        for (user, chats) in secretChatsByUserId {
            for chat in chats { userIdBySecretChatId[chat] = user }
        }

        let additionalPeerIds = listed.union(userIdBySecretChatId.keys).union(userIdBySecretChatId.values)
        var unreadCountItems: [EngineRawUnreadMessageCountsItem] = [.totalInGroup(.root)]
        if rules.contains(where: { !$0.excludeArchived }) { unreadCountItems.append(.totalInGroup(Namespaces.PeerGroup.archive)) }
        unreadCountItems += additionalPeerIds.map { .peer(id: $0, handleThreads: true) }

        let globalNotificationsKey: EngineRawPostboxViewKey = .preferences(keys: Set([PreferencesKeys.globalNotifications]))
        let unreadKey: EngineRawPostboxViewKey = .unreadCounts(items: unreadCountItems)
        var keys = [globalNotificationsKey, unreadKey, associatedPeerIdsKey]
        for id in additionalPeerIds {
            keys.append(.basicPeer(id))
            if id.namespace == Namespaces.Peer.CloudChannel {
                keys.append(.cachedPeerData(peerId: id))
                keys.append(.combinedReadState(peerId: id, handleThreads: false))
            }
        }

        return postbox.combinedView(keys: keys)
        |> filter { view -> Bool in
            let associatedPeerIds = (view.views[associatedPeerIdsKey] as? EngineRawAssociatedPeerIdsView)?.associatedPeerIds ?? [:]
            return associatedPeerIds == associations
        }
        |> mapToSignal { view -> Signal<(CombinedView, [EnginePeer.Id: Bool]), NoError> in
            let seed = postbox.seedConfiguration
            let threaded = additionalPeerIds.filter { id in
                guard let peer = (view.views[.basicPeer(id)] as? EngineRawBasicPeerView)?.peer else { return false }
                return seed.peerSummaryIsThreadBased(peer, nil).value
            }
            guard !threaded.isEmpty else { return .single((view, [:])) }
            return postbox.transaction { transaction in
                var badges: [EnginePeer.Id: Bool] = [:]
                for id in threaded {
                    if transaction.getPeerCachedData(peerId: id).map(seed.decodeDisplayPeerAsRegularChat) == true {
                        if transaction.getCombinedPeerReadState(id)?.isUnread == true { badges[id] = true }
                    } else {
                        let topics = transaction.getMessageHistoryThreadIndex(peerId: id, limit: 20)
                        for topic in topics where topic.info.summary.totalUnreadCount > 0 {
                            let ownMute = topic.info.summary.mutedUntil.map { PeerMuteRules.State.mutedUntil($0) } ?? .followDefault
                            badges[id] = badges[id] == true || !PeerMuteRules.isMuted(ownMute, inherited: false, serverNow: PeerMuteRules.serverNow())
                        }
                    }
                }
                return (view, badges)
            }
        }
        |> map { view, badges -> (Int, [(ChatListFilter, Int, Bool)]) in
            guard let unreadCounts = view.views[unreadKey] as? EngineRawUnreadMessageCountsView else {
                return (0, [])
            }

            let preferences = view.views[globalNotificationsKey] as? EngineRawPreferencesView
            let settings = preferences?.values[PreferencesKeys.globalNotifications]?.get(GlobalNotificationSettings.self)
            let globalNotificationSettingsAccessor = (settings ?? .defaultSettings).postboxAccessor

            var result: [(ChatListFilter, Int, Bool)] = []

            var unreadChats: [EnginePeer.Id: ChatListFilterBadgeChat] = [:]

            var totalStates: [EnginePeerGroupId: EngineChatListTotalUnreadState] = [:]
            for entry in unreadCounts.entries {
                switch entry {
                case let .total(_, state):
                    totalStates[.root] = state
                case let .totalInGroup(groupId, state):
                    totalStates[groupId] = state
                case .peer:
                    break
                }
            }

            for case let .peer(peerId, state) in unreadCounts.entries {
                guard let peerView = view.views[.basicPeer(peerId)] as? EngineRawBasicPeerView, let peer = peerView.peer, let groupId = peerView.groupId else {
                    continue
                }
                let threaded = postbox.seedConfiguration.peerSummaryIsThreadBased(peer, nil).value
                guard threaded ? badges[peerId] != nil : state?.isUnread == true else { continue }
                let settingsView = userIdBySecretChatId[peerId].flatMap { view.views[.basicPeer($0)] as? EngineRawBasicPeerView } ?? peerView
                let tag = postbox.seedConfiguration.peerSummaryCounterTags(peer, settingsView.isContact)
                let isMutedByDefault = !globalNotificationSettingsAccessor.defaultIncludePeer(peer)
                let notificationSettings = settingsView.notificationSettings as? TelegramPeerNotificationSettings
                let isMuted = PeerMuteRules.isMuted(notificationSettings, byDefault: isMutedByDefault, serverNow: PeerMuteRules.serverNow())
                unreadChats[peerId] = ChatListFilterBadgeChat(tag: tag, groupId: groupId, isMuted: isMuted, isUnreadInGroupTotals: badges[peerId] ?? true)
            }

            let totalBadge = 0

            for filter in filters {
                var count = 0
                var unmutedUnreadCount = 0
                if case let .filter(_, _, _, data) = filter {
                    let tags = chatListFilterBadgeCategoryTags(data.categories)

                    for (id, totals) in totalStates where id == .root || !data.excludeArchived {
                        for tag in tags {
                            let unmuted = Int(totals.filteredCounters[tag]?.chatCount ?? 0)
                            count += data.excludeMuted ? unmuted : Int(totals.absoluteCounters[tag]?.chatCount ?? 0)
                            unmutedUnreadCount += unmuted
                        }
                    }
                    let correction = chatListFilterBadgeCorrection(data: data, unreadChats: unreadChats, secretChatsByUserId: secretChatsByUserId, userIdBySecretChatId: userIdBySecretChatId)
                    count += correction.count
                    unmutedUnreadCount += correction.unmuted
                }
                result.append((filter, max(0, count), unmutedUnreadCount > 0))
            }

            return (totalBadge, result)
        }
    }
}


func chatListFilterBadgePeerIds(_ peerIds: [EnginePeer.Id], secretChatsByUserId: [EnginePeer.Id: [EnginePeer.Id]]) -> [EnginePeer.Id] {
    var result: [EnginePeer.Id] = []
    var seen = Set<EnginePeer.Id>()
    for peerId in peerIds {
        if seen.insert(peerId).inserted {
            result.append(peerId)
        }
        for secretChatId in secretChatsByUserId[peerId] ?? [] {
            if seen.insert(secretChatId).inserted {
                result.append(secretChatId)
            }
        }
    }
    return result
}

struct ChatListFilterBadgeChat: Equatable {
    var tag: EnginePeerSummaryCounterTags
    var groupId: EnginePeerGroupId
    var isMuted: Bool
    var isUnreadInGroupTotals: Bool = true
}

func chatListFilterBadgeCategoryTags(_ categories: ChatListFilterPeerCategories) -> [EnginePeerSummaryCounterTags] {
    var tags: [EnginePeerSummaryCounterTags] = []
    if categories.contains(.contacts) { tags.append(.contact) }
    if categories.contains(.nonContacts) { tags.append(.nonContact) }
    if categories.contains(.groups) { tags.append(.group) }
    if categories.contains(.bots) { tags.append(.bot) }
    if categories.contains(.channels) { tags.append(.channel) }
    return tags
}

func chatListFilterBadgeCorrection(data: ChatListFilterData, unreadChats: [EnginePeer.Id: ChatListFilterBadgeChat], secretChatsByUserId: [EnginePeer.Id: [EnginePeer.Id]], userIdBySecretChatId: [EnginePeer.Id: EnginePeer.Id]) -> (count: Int, unmuted: Int) {
    let tags = chatListFilterBadgeCategoryTags(data.categories)
    let pinnedPeerIds = Set(data.includePeers.pinnedPeers)
    let includePeerIds = Set(data.includePeers.peers).subtracting(pinnedPeerIds)
    let excludePeerIds = Set(data.excludePeers).subtracting(pinnedPeerIds)

    var count = 0
    var unmuted = 0
    for peerId in chatListFilterBadgePeerIds(data.includePeers.peers + data.includePeers.pinnedPeers + data.excludePeers, secretChatsByUserId: secretChatsByUserId) {
        guard let chat = unreadChats[peerId] else {
            continue
        }
        let isGroupListed: Bool
        switch chat.groupId {
        case .root:
            isGroupListed = true
        case .group:
            isGroupListed = chat.groupId == Namespaces.PeerGroup.archive && !data.excludeArchived
        }
        let isInCategories = isGroupListed && tags.contains(chat.tag)
        let hasUnmutedUnread = chat.isUnreadInGroupTotals && !chat.isMuted
        let isCountedByTotals = isInCategories && chat.isUnreadInGroupTotals && !(chat.isMuted && data.excludeMuted)
        let isCountedByUnmutedTotals = isInCategories && hasUnmutedUnread

        let identity = userIdBySecretChatId[peerId] ?? peerId
        let isShown: Bool
        if pinnedPeerIds.contains(peerId) {
            isShown = true
        } else if !isGroupListed || excludePeerIds.contains(identity) {
            isShown = false
        } else if includePeerIds.contains(identity) {
            isShown = true
        } else {
            isShown = isCountedByTotals
        }

        count += (isShown ? 1 : 0) - (isCountedByTotals ? 1 : 0)
        unmuted += (isShown && hasUnmutedUnread ? 1 : 0) - (isCountedByUnmutedTotals ? 1 : 0)
    }
    return (count, unmuted)
}
