import HiddenChats
import LoomApp; import PlatformServices
import TelegramCore

public struct PeerPickerSettings: OptionSet {
    public var rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
    public static let remote = PeerPickerSettings(rawValue: 1 << 1)
    public static let contacts = PeerPickerSettings(rawValue: 1 << 2)
    public static let groups = PeerPickerSettings(rawValue: 1 << 3)
    public static let excludeBots = PeerPickerSettings(rawValue: 1 << 4)
    public static let channels = PeerPickerSettings(rawValue: 1 << 5)
    public static let bots = PeerPickerSettings(rawValue: 1 << 6)
    public static let checkInvite = PeerPickerSettings(rawValue: 1 << 7)
    public static let botAdminChannels = PeerPickerSettings(rawValue: 1 << 8)

    package enum ChatSource: Equatable {
        case recent(count: Int)
        case localChannels(count: Int)
        case search(String)
    }

    package func chatSource(for query: String) -> ChatSource {
        if !query.isEmpty { return .search(query.lowercased()) }
        return contains(.botAdminChannels) ? .localChannels(count: .max) : .recent(count: 100)
    }

    package func chatFilter(exclude: Set<EnginePeer.Id>) -> EngineChatListFilterPredicate {
        EngineChatListFilterPredicate(includePeerIds: [], excludePeerIds: exclude, pinnedPeerIds: [], messageCounterKind: nil, includeAdditionalPeerGroupIds: []) { peer, _, _, _, _ in
            peer is TelegramSecretChat ? contains(.contacts) : allows(peer, exclude: exclude)
        }
    }

    package func allows(_ peer: EngineRawPeer, exclude: Set<EnginePeer.Id>) -> Bool {
        if exclude.contains(peer.id) { return false }
        if contains(.botAdminChannels), let channel = peer as? TelegramChannel {
            return PickerPeerKind(channel).isBroadcast && channel.participationStatus == .member && channel.hasPermission(.addAdmins)
        }
        let kind = PickerPeerKind(peer)
        if kind.isGroupChat, contains(.groups) { return !contains(.checkInvite) || kind.canInviteUsers }
        if kind.isUser, !kind.isBot, contains(.contacts) { return true }
        if kind.isBroadcast, contains(.channels) { return !contains(.checkInvite) || kind.canInviteUsers }
        if kind.isBot, contains(.bots) { return true }
        return false
    }
}

public typealias PeerPickerBlock = (section: PeerPickerSection, peerIds: [EnginePeer.Id])

public enum PeerPickerSection: String {
    case you, birthdayToday, birthdayYesterday, birthdayTomorrow, userTypes, chats
    case frequent, contacts, globalPeers, memberContacts, memberGlobal, groupAdmins, groupMembers
}

package enum PeerPickerRow {
    case requirements(Value)
    case action(String, () -> Void)
    case searchEmpty
    case botRequestEmpty(Value, create: () -> Void)
    case section(PeerPickerSection)
    case peer(EngineRawPeer, presence: EngineRawPeerPresence?, enabled: Bool)
}

private struct PickerPeerKind {
    let peer: EngineRawPeer
    init(_ peer: EngineRawPeer) { self.peer = peer }
    private var channel: TelegramChannel? { peer as? TelegramChannel }
    var isUser: Bool { peer is TelegramUser }
    var isBot: Bool { (peer as? TelegramUser)?.botInfo != nil }
    var isBroadcast: Bool { if case .broadcast? = channel?.info { return true }; return false }
    var isBasicOrSupergroup: Bool {
        if case .group? = channel?.info { return true }
        return peer is TelegramGroup
    }
    var isGroupChat: Bool { isBasicOrSupergroup || channel?.flags.contains(.isGigagroup) == true }
    var isCreator: Bool {
        if let group = peer as? TelegramGroup, case .creator = group.role { return true }
        return channel?.flags.contains(.isCreator) == true
    }
    var canInviteUsers: Bool { AdminRight.inviteUsers.isAllowed(in: EnginePeer(peer)) }
    var worksWithGroups: Bool { (peer as? TelegramUser)?.botInfo.map { $0.flags.contains(.worksWithGroups) } ?? true }
}

public enum PeerPickerRules {
    package static func contactRows(contacts: [EngineRawPeer], account: EngineRawPeer, recent: [EngineRawPeer]?, blocks: [PeerPickerBlock], defaultSelected: [EnginePeer.Id], excluded: Set<EnginePeer.Id>, excludeBots: Bool, visibility: HiddenChatsVisibility, presence: (EnginePeer.Id) -> EngineRawPeerPresence?) -> [PeerPickerRow] {
        let ok: (EngineRawPeer) -> Bool = { !$0.isDeleted && (!excludeBots || !PickerPeerKind($0).isBot) }
        var rows: [PeerPickerRow] = [], seen: Set<EnginePeer.Id> = []
        var peers = contacts.filter { ok($0) && visibility.allowsActivity(from: $0.id) }.sorted(by: isPeerLess)
        let all = peers + [account]
        func add(_ peer: EngineRawPeer) {
            seen.insert(peer.id)
            rows.append(.peer(peer, presence: presence(peer.id), enabled: !excluded.contains(peer.id)))
        }
        for block in blocks {
            let ids = Set(block.peerIds)
            let found = all.filter { ids.contains($0.id) }
            guard !found.isEmpty else { continue }
            rows.append(.section(block.section))
            for peer in found where !seen.contains(peer.id) { add(peer) }
        }
        let preselected = Set(defaultSelected)
        for peer in peers where preselected.contains(peer.id) && !seen.contains(peer.id) { add(peer) }
        let frequent = (recent ?? []).filter { !seen.contains($0.id) && (!excludeBots || ok($0)) && visibility.allowsActivity(from: $0.id) }
        if !frequent.isEmpty {
            rows.append(.section(.frequent))
            for peer in frequent where !peer.isEqual(account) { add(peer) }
            peers = peers.filter { !seen.contains($0.id) }
            if !peers.isEmpty { rows.append(.section(.contacts)) }
        }
        for peer in peers where !peer.isEqual(account) && seen.insert(peer.id).inserted && PickerPeerKind(peer).worksWithGroups { add(peer) }
        return rows
    }

    package static func contactMatches(local: [EngineRawPeer], remote: [EngineRawPeer], query: String, settings: PeerPickerSettings, visibility: HiddenChatsVisibility, accountPeerId: EnginePeer.Id) -> (local: [EngineRawPeer], global: [EngineRawPeer]) {
        let ok: (EngineRawPeer) -> Bool = { peer in
            let kind = PickerPeerKind(peer)
            if peer.isDeleted || peer.id == accountPeerId || !kind.worksWithGroups { return false }
            if settings.contains(.excludeBots) && kind.isBot { return false }
            if kind.isBroadcast && !settings.contains(.channels) { return false }
            return settings.contains(.groups) || !kind.isBasicOrSupergroup
        }
        let local = local.filter { ok($0) && visibility.allowsActivity(from: $0.id) }
        let localIds = Set(local.map(\.id))
        return (local, remote.filter { ok($0) && (visibility.allowsActivity(from: $0.id) || visibility.showsAsStranger($0.id, addressName: $0.addressName, query: query)) && !localIds.contains($0.id) })
    }

    package static func contactMatchRows(_ matches: (local: [EngineRawPeer], global: [EngineRawPeer]), excluded: Set<EnginePeer.Id>, presences: [EnginePeer.Id: EngineRawPeerPresence]) -> [PeerPickerRow] {
        matches.local.map { .peer($0, presence: presences[$0.id], enabled: !excluded.contains($0.id)) }
            + sections([(.globalPeers, matches.global.map { .peer($0, presence: nil, enabled: !excluded.contains($0.id)) })])
    }

    private static func sections(_ found: [(PeerPickerSection, [PeerPickerRow])]) -> [PeerPickerRow] { found.flatMap { section, rows in rows.isEmpty ? [] : [.section(section)] + rows } }

    package static func communityChats(_ peers: [EngineRawPeer], query: String, excluded: Set<EnginePeer.Id>, title: (EngineRawPeer) -> String) -> [EngineRawPeer] {
        let lower = query.lowercased(), typed = TypedPeerName(query)
        return peers.filter { !excluded.contains($0.id) && (title($0).lowercased().contains(lower) || typed.matches($0, title: title($0))) }
    }

    public static func groupMembers(_ participants: [GroupParticipant], peers: [EnginePeer.Id: EngineRawPeer], query: String, accountPeerId: EnginePeer.Id, adminsOnly: Bool = false, title: (EngineRawPeer) -> String) -> [RenderedChannelParticipant]? {
        let owner = adminsOnly
            ? participants.last(where: { if case .creator = $0 { return peers[$0.peerId] != nil }; return false })
            : participants.first(where: { if case .creator = $0 { return true }; return false })
        guard let owner, let creator = peers[owner.peerId].map(EnginePeer.init) else { return nil }
        let typed = query.isEmpty ? nil : TypedPeerName(query)
        return participants.compactMap { part in
            if adminsOnly, case .member = part { return nil }
            guard let peer = peers[part.peerId], typed?.matches(peer, title: title(peer)) != false else { return nil }
            if case .creator = part { return RenderedChannelParticipant(participant: .creator(id: peer.id, adminInfo: nil, rank: nil), peer: .init(peer)) }
            var admin: ChannelParticipantAdminInfo?
            if case .admin = part { admin = ChannelParticipantAdminInfo(rights: TelegramChatAdminRights(rights: .internal_groupSpecific), promotedBy: creator.id, canBeEditedByAccountPeer: creator.id == accountPeerId) }
            return RenderedChannelParticipant(participant: .member(id: peer.id, invitedAt: 0, adminInfo: admin, banInfo: nil, rank: nil, subscriptionUntilDate: nil), peer: .init(peer), peers: [creator.id: creator, peer.id: .init(peer)])
        }
    }

    package static func memberMatches(local: [EngineRawPeer], remote: [EngineRawPeer], query: String, visibility: HiddenChatsVisibility, presences: [EnginePeer.Id: EngineRawPeerPresence]) -> (contacts: [(EngineRawPeer, EngineRawPeerPresence?)], global: [(EngineRawPeer, EngineRawPeerPresence?)]) {
        let ok: (EngineRawPeer) -> Bool = { PickerPeerKind($0).isUser }
        let contacts = local.filter { ok($0) && visibility.allowsActivity(from: $0.id) }.map { ($0, presences[$0.id]) }
        let global = (local.filter { visibility.showsAsStranger($0.id, addressName: $0.addressName, query: query) } + remote).filter(ok).map { ($0, visibility.allowsActivity(from: $0.id) ? presences[$0.id] : nil) }
        return (contacts, global)
    }

    package static func memberRows(_ members: [RenderedChannelParticipant], contacts: [(EngineRawPeer, EngineRawPeerPresence?)], global: [(EngineRawPeer, EngineRawPeerPresence?)], accountPeerId: EnginePeer.Id) -> [PeerPickerRow] {
        var seen: Set<EnginePeer.Id> = [accountPeerId]
        let rows = members.filter { seen.insert($0.peer.id).inserted }.map(row)
        return rows + sections([(PeerPickerSection.memberContacts, contacts), (.memberGlobal, global)].map { section, found in
            (section, found.filter { seen.insert($0.0.id).inserted }.map { .peer($0.0, presence: $0.1, enabled: true) })
        })
    }

    package static func ownerRows(admins: [RenderedChannelParticipant], members: [RenderedChannelParticipant], query: String, accountPeerId: EnginePeer.Id, title: (EngineRawPeer) -> String) -> [PeerPickerRow] {
        let typed = TypedPeerName(query), admins = admins.filter { typed.matches($0.peer._asPeer(), title: title($0.peer._asPeer())) }
        var seen: Set<EnginePeer.Id> = [accountPeerId]
        return sections([(PeerPickerSection.groupAdmins, admins), (.groupMembers, members)].map { section, list in
            (section, list.filter { !PickerPeerKind($0.peer._asPeer()).isBot && seen.insert($0.peer.id).inserted }.map(row))
        })
    }

    package static func row(_ participant: RenderedChannelParticipant) -> PeerPickerRow {
        .peer(participant.peer._asPeer(), presence: participant.presences[participant.peer.id], enabled: true)
    }

    package static func matchesBotRequest(_ peer: EngineRawPeer, _ request: ReplyMarkupButtonRequestPeerType) -> Bool {
        let kind = PickerPeerKind(peer)
        func matchesUsername(_ expected: Bool?) -> Bool {
            guard let expected else { return true }
            return ((peer.usernames.first(where: \.isActive)?.username ?? peer.addressName) != nil) == expected
        }
        func matchesRights(_ required: TelegramChatAdminRights?) -> Bool {
            guard let required else { return true }
            return required.rights.isSubset(of: AdminRight.held(by: EnginePeer(peer)))
        }
        switch request {
        case .createBot: return false
        case let .user(user):
            guard kind.isUser, !peer.isDeleted, kind.isBot == (user.isBot ?? false) else { return false }
            return user.isPremium.map { peer.isPremium == $0 } ?? true
        case let .group(group):
            guard kind.isGroupChat, !group.isCreator || kind.isCreator, matchesUsername(group.hasUsername), group.isForum.map({ peer.isForum == $0 }) ?? true, !group.botParticipant || kind.canInviteUsers else { return false }
            return matchesRights(group.userAdminRights)
        case let .channel(channel):
            return kind.isBroadcast && (!channel.isCreator || kind.isCreator) && matchesUsername(channel.hasUsername) && matchesRights(channel.userAdminRights)
        }
    }

    package static func botRequirements(_ request: ReplyMarkupButtonRequestPeerType, rightTitle: (TelegramChatAdminRightsFlags, _ isGroup: Bool) -> String) -> (record: Value, hasHeader: Bool) {
        let order: [TelegramChatAdminRightsFlags] = [
            .canChangeInfo, .canPostMessages, .canManageDirect, .canManageWelcomeMessages, .canEditMessages, .canDeleteMessages, .canPostStories, .canEditStories, .canDeleteStories,
            .canBanUsers, .canInviteUsers, .canPinMessages, .canAddAdmins, .canBeAnonymous, .canManageCalls, .canManageTopics
        ]
        func titles(_ rights: TelegramChatAdminRights?, isGroup: Bool) -> Value {
            .list(order.filter { rights?.rights.contains($0) == true }.map { .string(rightTitle($0, isGroup)) })
        }
        switch request {
        case .createBot: return (["kind": "createBot", "adminRights": .list([])], false)
        case let .user(user): return (["kind": "user", "isPremium": user.isPremium.map(Value.bool) ?? .null, "adminRights": .list([])], user.isPremium != nil)
        case let .group(group):
            let hasHeader = group.userAdminRights != nil || group.isForum != nil || group.isCreator || group.hasUsername != nil
            return (["kind": "group", "hasUsername": group.hasUsername.map(Value.bool) ?? .null, "isCreator": .bool(group.isCreator), "isForum": group.isForum.map(Value.bool) ?? .null, "adminRights": titles(group.userAdminRights, isGroup: true)], hasHeader)
        case let .channel(channel):
            let hasHeader = channel.userAdminRights != nil || channel.isCreator || channel.hasUsername != nil
            return (["kind": "channel", "hasUsername": channel.hasUsername.map(Value.bool) ?? .null, "isCreator": .bool(channel.isCreator), "adminRights": titles(channel.userAdminRights, isGroup: false)], hasHeader)
        }
    }

    private static func isPeerLess(_ lhs: EngineRawPeer, _ rhs: EngineRawPeer) -> Bool {
        switch (lhs.indexName, rhs.indexName) {
        case let (.title(a, _), .title(b, _)), let (.personName(_, a, _, _), .title(b, _)): return SystemLanguage.compare(a, b) == .orderedAscending
        case let (.title(a, _), .personName(_, b, _, _)): return SystemLanguage.compare(a, b) != .orderedDescending
        case let (.personName(af, al, _, _), .personName(bf, bl, _, _)):
            let order = SystemLanguage.compare(al, bl)
            if order != .orderedSame { return order == .orderedAscending }
            let a = af.first?.isLetter != false, b = bf.first?.isLetter != false
            return a == b ? SystemLanguage.compare(af, bf) == .orderedAscending : a
        }
    }
}
