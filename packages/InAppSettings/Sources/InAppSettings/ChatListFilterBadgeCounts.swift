import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramRust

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
        let batch = FolderBadgeBatch(rules, peers: additionalPeerIds, children: secretChatsByUserId, owners: userIdBySecretChatId)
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
        |> mapToSignal { view, badges -> Signal<(Int, [(ChatListFilter, Int, Bool)]), NoError> in
            guard let unreadCounts = view.views[unreadKey] as? EngineRawUnreadMessageCountsView else {
                return .single((0, []))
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

            guard let corrections = batch.corrections(unreadChats, count: rules.count) else { return .complete() }
            var index = 0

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
                    count += Int(corrections[index])
                    unmutedUnreadCount += Int(corrections[index + 1])
                    index += 2
                }
                result.append((filter, max(0, count), unmutedUnreadCount > 0))
            }

            return .single((0, result))
        }
    }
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

private let badgeTags = chatListFilterBadgeCategoryTags(.all)

private struct FolderBadgeBatch {
    let ids: [EnginePeer.Id]
    let words: [UInt32]

    init(_ rules: [ChatListFilterData], peers: Set<EnginePeer.Id>, children: [EnginePeer.Id: [EnginePeer.Id]], owners: [EnginePeer.Id: EnginePeer.Id]) {
        ids = Array(peers)
        let indices = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($1, UInt32(clamping: $0)) })
        var input = [UInt32](repeating: 0, count: ids.count)
        func append(_ list: [EnginePeer.Id]) {
            input.append(UInt32(clamping: list.count))
            for id in list { input.append(indices[id] ?? .max) }
        }
        for id in ids {
            input.append(owners[id].flatMap { indices[$0] } ?? .max)
            append(children[id] ?? [])
        }
        for data in rules {
            let tags = chatListFilterBadgeCategoryTags(data.categories)
            var flags: UInt32 = data.excludeMuted ? 32 : 0
            if data.excludeArchived { flags |= 64 }
            for (i, tag) in badgeTags.enumerated() where tags.contains(tag) { flags |= 1 << i }
            input.append(flags)
            append(data.includePeers.peers)
            append(data.includePeers.pinnedPeers)
            append(data.excludePeers)
        }
        words = input
    }

    func corrections(_ unread: [EnginePeer.Id: ChatListFilterBadgeChat], count: Int) -> [Int64]? {
        var input = words, output = [Int64](repeating: 0, count: count * 2)
        if ids.isEmpty { return output }
        for (i, id) in ids.enumerated() {
            guard let chat = unread[id] else { continue }
            let group = chat.groupId == .root ? 0 : chat.groupId == Namespaces.PeerGroup.archive ? 1 : 2
            let tag = badgeTags.firstIndex(of: chat.tag) ?? 5
            input[i] = UInt32(1 + tag + 6 * group) | (chat.isMuted ? 32 : 0) | (chat.isUnreadInGroupTotals ? 64 : 0)
        }
        guard telegram_folder_badges(UInt64(ids.count), input, input.count * 4, &output, count * 16) == TELEGRAM_RUST_DONE else { return nil }
        return output
    }
}

func chatListFilterBadgeCorrection(data: ChatListFilterData, unreadChats: [EnginePeer.Id: ChatListFilterBadgeChat], secretChatsByUserId: [EnginePeer.Id: [EnginePeer.Id]], userIdBySecretChatId: [EnginePeer.Id: EnginePeer.Id]) -> (count: Int, unmuted: Int) {
    let ids = Set(data.includePeers.peers + data.includePeers.pinnedPeers + data.excludePeers)
        .union(userIdBySecretChatId.keys).union(userIdBySecretChatId.values).union(secretChatsByUserId.values.joined())
    let batch = FolderBadgeBatch([data], peers: ids, children: secretChatsByUserId, owners: userIdBySecretChatId)
    guard let values = batch.corrections(unreadChats, count: 1) else { return (0, 0) }
    return (Int(values[0]), Int(values[1]))
}
