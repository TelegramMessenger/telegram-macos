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
    let seed = telegramPostboxSeedConfiguration
    let owners = engine.withStoredData { data in
        Dictionary(uniqueKeysWithValues: secretIds.compactMap { id in
            data.peer(id)?.associatedPeerId.map { (id, $0) }
        })
    }
    let associatedPeerIdsKey: EngineRawPostboxViewKey = .associatedPeerIds(peerIds: users)
    let associations = engine.combinedView(keys: [associatedPeerIdsKey])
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

        return engine.combinedView(keys: keys)
        |> filter { view -> Bool in
            let associatedPeerIds = (view.views[associatedPeerIdsKey] as? EngineRawAssociatedPeerIdsView)?.associatedPeerIds ?? [:]
            return associatedPeerIds == associations
        }
        |> mapToSignal { view in
            let threaded = additionalPeerIds.filter { id in
                guard let peer = (view.views[.basicPeer(id)] as? EngineRawBasicPeerView)?.peer else { return false }
                return seed.peerSummaryIsThreadBased(peer, nil).value
            }
            let badges: Signal<[EnginePeer.Id: Bool], NoError> = threaded.isEmpty ? .single([:]) : engine.withStoredData { data in
                var badges: [EnginePeer.Id: Bool] = [:]
                for id in threaded {
                    if data.displaysAsRegularChat(id) {
                        if data.readState(id)?.isUnread == true { badges[id] = true }
                    } else {
                        let topics = data.threadIndex(peerId: id, limit: 20)
                        for topic in topics where topic.info.summary.totalUnreadCount > 0 {
                            let ownMute = topic.info.summary.mutedUntil.map { PeerMuteRules.State.mutedUntil($0) } ?? .followDefault
                            badges[id] = badges[id] == true || !PeerMuteRules.isMuted(ownMute, inherited: false, serverNow: PeerMuteRules.serverNow())
                        }
                    }
                }
                return badges
            }
            return badges |> map { (view, $0) }
        }
        |> mapToSignal { view, badges -> Signal<(Int, [(ChatListFilter, Int, Bool)]), NoError> in
            guard let unreadCounts = view.views[unreadKey] as? EngineRawUnreadMessageCountsView else {
                return .single((0, []))
            }

            let preferences = view.views[globalNotificationsKey] as? EngineRawPreferencesView
            let settings = preferences?.values[PreferencesKeys.globalNotifications]?.get(GlobalNotificationSettings.self)
            let globalNotificationSettingsAccessor = (settings ?? .defaultSettings).postboxAccessor

            var snapshot = batch
            for entry in unreadCounts.entries {
                switch entry {
                case let .total(_, totals), let .totalInGroup(.root, totals):
                    snapshot.setTotals(totals, archived: false)
                case let .totalInGroup(_, totals):
                    snapshot.setTotals(totals, archived: true)
                case let .peer(peerId, state):
                    guard let peerView = view.views[.basicPeer(peerId)] as? EngineRawBasicPeerView, let peer = peerView.peer, let groupId = peerView.groupId else {
                        continue
                    }
                    let threaded = seed.peerSummaryIsThreadBased(peer, nil).value
                    guard threaded ? badges[peerId] != nil : state?.isUnread == true else { continue }
                    let settingsView = userIdBySecretChatId[peerId].flatMap { view.views[.basicPeer($0)] as? EngineRawBasicPeerView } ?? peerView
                    let tag = seed.peerSummaryCounterTags(peer, settingsView.isContact)
                    let isMutedByDefault = !globalNotificationSettingsAccessor.defaultIncludePeer(peer)
                    let notificationSettings = settingsView.notificationSettings as? TelegramPeerNotificationSettings
                    let isMuted = PeerMuteRules.isMuted(notificationSettings, byDefault: isMutedByDefault, serverNow: PeerMuteRules.serverNow())
                    snapshot.setUnread(peerId, tag: tag, groupId: groupId, muted: isMuted, inTotals: badges[peerId] ?? true)
                }
            }

            guard let counts = snapshot.counts(for: rules.count) else { return .complete() }
            var index = 0
            return .single((0, filters.map { filter in
                guard case .filter = filter else { return (filter, 0, false) }
                defer { index += 2 }
                return (filter, Int(counts[index]), counts[index + 1] != 0)
            }))
        }
    }
}

private let badgeTags: [(category: ChatListFilterPeerCategories, tag: EnginePeerSummaryCounterTags)] = [
    (.contacts, .contact), (.nonContacts, .nonContact), (.groups, .group), (.bots, .bot), (.channels, .channel)
]

private struct FolderBadgeBatch {
    private let indices: [EnginePeer.Id: UInt32]
    private var words: [UInt32]

    init(_ rules: [ChatListFilterData], peers: Set<EnginePeer.Id>, children: [EnginePeer.Id: [EnginePeer.Id]], owners: [EnginePeer.Id: EnginePeer.Id]) {
        let indices = Dictionary(uniqueKeysWithValues: peers.enumerated().map { ($1, UInt32(clamping: $0)) })
        self.indices = indices
        var input = [UInt32](repeating: 0, count: peers.count + 4 * badgeTags.count)
        func append(_ list: [EnginePeer.Id]) {
            input.append(UInt32(clamping: list.count))
            for id in list { input.append(indices[id] ?? .max) }
        }
        for id in peers {
            input.append(owners[id].flatMap { indices[$0] } ?? .max)
            append(children[id] ?? [])
        }
        for data in rules {
            var flags: UInt32 = data.excludeMuted ? 32 : 0
            if data.excludeArchived { flags |= 64 }
            for (i, pair) in badgeTags.enumerated() where data.categories.contains(pair.category) { flags |= 1 << i }
            input.append(flags)
            append(data.includePeers.peers)
            append(data.includePeers.pinnedPeers)
            append(data.excludePeers)
        }
        words = input
    }

    mutating func setTotals(_ state: EngineChatListTotalUnreadState, archived: Bool) {
        let start = indices.count + (archived ? badgeTags.count * 2 : 0)
        for (i, pair) in badgeTags.enumerated() {
            words[start + 2 * i] = UInt32(bitPattern: state.absoluteCounters[pair.tag]?.chatCount ?? 0)
            words[start + 2 * i + 1] = UInt32(bitPattern: state.filteredCounters[pair.tag]?.chatCount ?? 0)
        }
    }

    mutating func setUnread(_ id: EnginePeer.Id, tag: EnginePeerSummaryCounterTags, groupId: EnginePeerGroupId, muted: Bool, inTotals: Bool) {
        guard let index = indices[id] else { return }
        let group = groupId == .root ? 0 : groupId == Namespaces.PeerGroup.archive ? 1 : 2
        let category = badgeTags.firstIndex { $0.tag == tag } ?? badgeTags.count
        words[Int(index)] = UInt32(1 + category + 6 * group) | (muted ? 32 : 0) | (inTotals ? 64 : 0)
    }

    func counts(for count: Int) -> [Int64]? {
        if count == 0 { return [] }
        var output = [Int64](repeating: 0, count: count * 2)
        guard telegram_folder_badges(UInt64(indices.count), words, words.count * 4, &output, count * 16) == TELEGRAM_RUST_DONE else { return nil }
        return output
    }
}
