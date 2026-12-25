import Foundation
import LoomCore
import Postbox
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

    package func allows(_ peer: Peer, exclude: Set<PeerId>) -> Bool {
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

public struct PeerPickerBlock {
    public let separator: String
    public let peerIds: [PeerId]
    public init(separator: String, peerIds: [PeerId]) {
        self.separator = separator
        self.peerIds = peerIds
    }
}

public struct PeerPickerVisibility {
    public let isPrivate: Bool
    public let hiddenPeerIds: Set<PeerId>
    public let allowsActivity: (PeerId) -> Bool
    public let showsAsStranger: (Peer, String) -> Bool
    public init(isPrivate: Bool = false, hiddenPeerIds: Set<PeerId> = [], allowsActivity: @escaping (PeerId) -> Bool = { _ in true }, showsAsStranger: @escaping (Peer, String) -> Bool = { _, _ in false }) {
        self.isPrivate = isPrivate
        self.hiddenPeerIds = hiddenPeerIds
        self.allowsActivity = allowsActivity
        self.showsAsStranger = showsAsStranger
    }
    package func allows(_ peer: Peer, query: String) -> Bool {
        guard isPrivate || !hiddenPeerIds.isEmpty else { return true }
        return allowsActivity(peer.id) || showsAsStranger(peer, query)
    }
}

package enum PeerPickerSection: Equatable {
    case block(String)
    case frequent, contacts, globalPeers, memberContacts, memberGlobal, groupAdmins, groupMembers
}

package enum PeerPickerRow {
    case section(PeerPickerSection)
    case peer(Peer, presence: PeerPresence?, enabled: Bool)
}

private struct PickerPeerKind {
    let peer: Peer
    init(_ peer: Peer) { self.peer = peer }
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
    var canInviteUsers: Bool {
        if let group = peer as? TelegramGroup { return !group.hasBannedPermission(.banAddMembers) }
        return channel?.hasPermission(.inviteMembers) == true
    }
    var canAddMembers: Bool {
        if let group = peer as? TelegramGroup {
            if case .member = group.role { return !group.hasBannedPermission(.banAddMembers) }
            return true
        }
        return canInviteUsers || isCreator || channel?.adminRights?.rights.contains(.canInviteUsers) == true
    }
    var worksWithGroups: Bool { (peer as? TelegramUser)?.botInfo.map { $0.flags.contains(.worksWithGroups) } ?? true }
}

package enum PeerPickerRules {
    package static func contactRows(contacts: [Peer], account: Peer, recent: [Peer]?, blocks: [PeerPickerBlock], defaultSelected: [PeerId], excluded: Set<PeerId>, excludeBots: Bool, visibility: PeerPickerVisibility, presence: (PeerId) -> PeerPresence?) -> [PeerPickerRow] {
        let ok: (Peer) -> Bool = { !$0.isDeleted && (!excludeBots || !PickerPeerKind($0).isBot) }
        var rows: [PeerPickerRow] = [], seen: Set<PeerId> = []
        var peers = contacts.filter { ok($0) && visibility.allowsActivity($0.id) }.sorted(by: isPeerLess)
        let all = peers + [account]
        func add(_ peer: Peer) {
            seen.insert(peer.id)
            rows.append(.peer(peer, presence: presence(peer.id), enabled: !excluded.contains(peer.id)))
        }
        for block in blocks {
            let ids = Set(block.peerIds)
            let found = all.filter { ids.contains($0.id) }
            guard !found.isEmpty else { continue }
            rows.append(.section(.block(block.separator)))
            for peer in found where !seen.contains(peer.id) { add(peer) }
        }
        let preselected = Set(defaultSelected)
        for peer in peers where preselected.contains(peer.id) && !seen.contains(peer.id) { add(peer) }
        let frequent = (recent ?? []).filter { !seen.contains($0.id) && (!excludeBots || ok($0)) && visibility.allowsActivity($0.id) }
        if !frequent.isEmpty {
            rows.append(.section(.frequent))
            for peer in frequent where !peer.isEqual(account) { add(peer) }
            peers = peers.filter { !seen.contains($0.id) }
            if !peers.isEmpty { rows.append(.section(.contacts)) }
        }
        for peer in peers where !peer.isEqual(account) && !seen.contains(peer.id) {
            seen.insert(peer.id)
            if PickerPeerKind(peer).worksWithGroups { add(peer) }
        }
        return rows
    }

    package static func contactMatches(local: [Peer], remote: [Peer], query: String, settings: PeerPickerSettings, visibility: PeerPickerVisibility, accountPeerId: PeerId) -> (local: [Peer], global: [Peer]) {
        let ok: (Peer) -> Bool = { peer in
            let kind = PickerPeerKind(peer)
            if peer.isDeleted || peer.id == accountPeerId || !kind.worksWithGroups { return false }
            if settings.contains(.excludeBots) && kind.isBot { return false }
            if kind.isBroadcast && !settings.contains(.channels) { return false }
            return settings.contains(.groups) || !kind.isBasicOrSupergroup
        }
        let local = local.filter { ok($0) && visibility.allowsActivity($0.id) }
        let localIds = Set(local.map(\.id))
        return (local, remote.filter { ok($0) && visibility.allows($0, query: query) && !localIds.contains($0.id) })
    }

    package static func contactMatchRows(_ matches: (local: [Peer], global: [Peer]), excluded: Set<PeerId>, presences: [PeerId: PeerPresence]) -> [PeerPickerRow] {
        var rows: [PeerPickerRow] = matches.local.map { .peer($0, presence: presences[$0.id], enabled: !excluded.contains($0.id)) }
        if !matches.global.isEmpty {
            rows.append(.section(.globalPeers))
            rows += matches.global.map { .peer($0, presence: nil, enabled: !excluded.contains($0.id)) }
        }
        return rows
    }

    package static func communityChats(_ peers: [Peer], query: String, excluded: Set<PeerId>, title: (Peer) -> String) -> [Peer] {
        let lower = query.lowercased()
        return peers.filter { !excluded.contains($0.id) && (lower.isEmpty || title($0).lowercased().contains(lower)) }
    }

    package static func groupMembers(_ participants: [GroupParticipant], peers: [PeerId: Peer], query: String, accountPeerId: PeerId, title: (Peer) -> String) -> [RenderedChannelParticipant]? {
        guard let creator = participants.first(where: { if case .creator = $0 { return true }; return false }).flatMap({ peers[$0.peerId] }) else { return nil }
        return participants.compactMap { part in
            guard let peer = peers[part.peerId], matchesWord(title(peer), query) else { return nil }
            if case .creator = part { return RenderedChannelParticipant(participant: .creator(id: peer.id, adminInfo: nil, rank: nil), peer: .init(peer)) }
            var admin: ChannelParticipantAdminInfo?
            if case .admin = part { admin = ChannelParticipantAdminInfo(rights: TelegramChatAdminRights(rights: .internal_groupSpecific), promotedBy: creator.id, canBeEditedByAccountPeer: creator.id == accountPeerId) }
            return RenderedChannelParticipant(participant: .member(id: peer.id, invitedAt: 0, adminInfo: admin, banInfo: nil, rank: nil, subscriptionUntilDate: nil), peer: .init(peer), peers: [creator.id: .init(creator), peer.id: .init(peer)])
        }
    }

    package static func memberMatches(local: [Peer], remote: [Peer], query: String, visibility: PeerPickerVisibility, presences: [PeerId: PeerPresence]) -> (contacts: [(Peer, PeerPresence?)], global: [(Peer, PeerPresence?)]) {
        let ok: (Peer) -> Bool = { PickerPeerKind($0).isUser }
        let contacts = local.filter { ok($0) && visibility.allowsActivity($0.id) }.map { ($0, presences[$0.id]) }
        let global = (local.filter { visibility.showsAsStranger($0, query) } + remote).filter(ok).map { ($0, visibility.allowsActivity($0.id) ? presences[$0.id] : nil) }
        return (contacts, global)
    }

    package static func memberRows(_ members: [RenderedChannelParticipant], contacts: [(Peer, PeerPresence?)], global: [(Peer, PeerPresence?)], accountPeerId: PeerId) -> [PeerPickerRow] {
        var seen: Set<PeerId> = [accountPeerId]
        var rows = members.filter { seen.insert($0.peer.id).inserted }.map(row)
        for (section, found) in [(PeerPickerSection.memberContacts, contacts), (.memberGlobal, global)] {
            let added = found.filter { seen.insert($0.0.id).inserted }
            guard !added.isEmpty else { continue }
            rows.append(.section(section))
            rows += added.map { .peer($0.0, presence: $0.1, enabled: true) }
        }
        return rows
    }

    private static func matchesWord(_ title: String, _ query: String) -> Bool {
        let lower = query.lowercased()
        return lower.isEmpty || title.lowercased().components(separatedBy: " ").contains { $0.hasPrefix(lower) }
    }

    package static func ownerRows(admins: [RenderedChannelParticipant], members: [RenderedChannelParticipant], query: String, accountPeerId: PeerId, title: (Peer) -> String) -> [PeerPickerRow] {
        let admins = admins.filter { matchesWord(title($0.peer._asPeer()), query) }
        var seen: Set<PeerId> = [accountPeerId], rows: [PeerPickerRow] = []
        for (section, list) in [(PeerPickerSection.groupAdmins, admins), (.groupMembers, members)] {
            let added = list.filter { !PickerPeerKind($0.peer._asPeer()).isBot && seen.insert($0.peer.id).inserted }
            guard !added.isEmpty else { continue }
            rows.append(.section(section))
            rows += added.map(row)
        }
        return rows
    }

    package static func row(_ participant: RenderedChannelParticipant) -> PeerPickerRow {
        .peer(participant.peer._asPeer(), presence: participant.presences[participant.peer.id], enabled: true)
    }

    package static func matchesBotRequest(_ peer: Peer, _ request: ReplyMarkupButtonRequestPeerType) -> Bool {
        let kind = PickerPeerKind(peer)
        func matchesUsername(_ expected: Bool?) -> Bool {
            guard let expected else { return true }
            return ((peer.usernames.first(where: \.isActive)?.username ?? peer.addressName) != nil) == expected
        }
        func matchesRights(_ required: TelegramChatAdminRights?) -> Bool {
            guard let required else { return true }
            guard let channel = peer as? TelegramChannel else { return false }
            return required.rights.intersection(channel.adminRights?.rights ?? []) == required.rights
        }
        switch request {
        case .createBot: return false
        case let .user(user):
            guard kind.isUser, !peer.isDeleted, kind.isBot == (user.isBot ?? false) else { return false }
            return user.isPremium.map { peer.isPremium == $0 } ?? true
        case let .group(group):
            guard kind.isGroupChat, !group.isCreator || kind.isCreator, matchesUsername(group.hasUsername), group.isForum.map({ peer.isForum == $0 }) ?? true, !group.botParticipant || kind.canAddMembers else { return false }
            return matchesRights(group.userAdminRights)
        case let .channel(channel):
            return kind.isBroadcast && (!channel.isCreator || kind.isCreator) && matchesUsername(channel.hasUsername) && matchesRights(channel.userAdminRights)
        }
    }

    package static func botRequirements(_ request: ReplyMarkupButtonRequestPeerType, rightTitle: (TelegramChatAdminRightsFlags) -> String) -> (record: Value, hasHeader: Bool) {
        let messages: [TelegramChatAdminRightsFlags] = [.canChangeInfo, .canPostMessages, .canManageDirect, .canEditMessages, .canDeleteMessages]
        let stories: [TelegramChatAdminRightsFlags] = [.canPostStories, .canEditStories, .canDeleteStories]
        let members: [TelegramChatAdminRightsFlags] = [.canBanUsers, .canInviteUsers, .canPinMessages, .canAddAdmins, .canBeAnonymous, .canManageCalls, .canManageTopics]
        func titles(_ rights: TelegramChatAdminRights?, _ order: [TelegramChatAdminRightsFlags]) -> Value {
            .list(order.filter { rights?.rights.contains($0) == true }.map { .string(rightTitle($0)) })
        }
        switch request {
        case .createBot: return (["kind": "createBot", "adminRights": .list([])], false)
        case let .user(user): return (["kind": "user", "isPremium": user.isPremium.map(Value.bool) ?? .null, "adminRights": .list([])], user.isPremium != nil)
        case let .group(group):
            let hasHeader = group.userAdminRights != nil || group.isForum != nil || group.isCreator || group.hasUsername != nil
            return (["kind": "group", "hasUsername": group.hasUsername.map(Value.bool) ?? .null, "isCreator": .bool(group.isCreator), "isForum": group.isForum.map(Value.bool) ?? .null, "adminRights": titles(group.userAdminRights, messages + stories + members)], hasHeader)
        case let .channel(channel):
            let hasHeader = channel.userAdminRights != nil || channel.isCreator || channel.hasUsername != nil
            return (["kind": "channel", "hasUsername": channel.hasUsername.map(Value.bool) ?? .null, "isCreator": .bool(channel.isCreator), "adminRights": titles(hasHeader ? channel.botAdminRights : nil, messages + members)], hasHeader)
        }
    }

    private static func isPeerLess(_ lhs: Peer, _ rhs: Peer) -> Bool {
        let cmp: ComparisonResult
        switch (lhs.indexName, rhs.indexName) {
        case let (.title(a, _), .title(b, _)): cmp = a.compare(b)
        case let (.title(a, _), .personName(_, b, _, _)): let r = a.compare(b); cmp = r == .orderedSame ? .orderedAscending : r
        case let (.personName(a, _, _, _), .title(b, _)): let r = a.compare(b); cmp = r == .orderedSame ? .orderedDescending : r
        case let (.personName(af, al, _, _), .personName(bf, bl, _, _)):
            let r = al.compare(bl)
            if r != .orderedSame { cmp = r }
            else if let c = af.first, let s = String(c).unicodeScalars.first, !CharacterSet.letters.contains(s) { cmp = .orderedDescending }
            else { cmp = af.compare(bf) }
        }
        return cmp == .orderedAscending
    }
}
