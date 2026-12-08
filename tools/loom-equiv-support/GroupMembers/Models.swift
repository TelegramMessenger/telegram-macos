import Foundation
import LoomCore

struct PeerId: Hashable {
    let id: Int64
    func toInt64() -> Int64 { id }
}

extension Int64 {
    func _internalGetInt64Value() -> Int64 { self }
}

struct Account {
    let peerId = PeerId(id: 1)
    let timeDifference = 0
}

class Peer {
    var groupAccess = Access()
    let id: PeerId
    let displayTitle: String
    var isScam: Bool { id.id == 2 }
    var isFake: Bool { id.id == 2 || id.id == 3 }
    var isVerified: Bool { id.id == 2 || id.id == 4 }
    var isPremium: Bool { id.id == 5 }
    var emojiStatus: Int? { id.id == 4 ? 1 : nil }
    var verificationIconFileId: Int64? { id.id == 3 || id.id == 6 ? 1 : nil }
    var rawDisplayTitle: String { displayTitle }
    init(_ id: PeerId, _ title: String) { self.id = id; displayTitle = title }
    func isEqual(_ other: Peer) -> Bool { self === other }
    func _asPeer() -> Peer { self }
}

final class TelegramUser: Peer {
    struct Bot {
        enum Flag { case hasAccessToChatHistory }
        let flags: Set<Flag>
    }
    var botInfo: Bot?
}
enum Presence: Comparable {
    case none, lastMonth, lastWeek, recently, present(until: Int32)
}
struct TelegramUserPresence: Equatable { let status: Presence }
struct ChatActivityPresentation {
    enum Animation: Int { case typing }
    let animation = Animation.typing
    let text: String
    static func resolve(_ peers: (PeerId, [(Peer, PeerInputActivity)])) -> Self? {
        peers.1.first.map { Self(text: $0.1) }
    }
}
typealias PeerInputActivity = String
typealias PeerStoryStats = Int
enum AdminBadgeType { case none, admin, owner }
struct Access { var highlightAdmins = true }

enum GroupParticipant {
    case member(PeerId, PeerId, Int32, String?)
    case admin(PeerId, PeerId, Int32, String?)
    case creator(PeerId, String?)
    var peerId: PeerId {
        switch self {
        case let .member(id, _, _, _), let .admin(id, _, _, _), let .creator(id, _): return id
        }
    }
    var invitedBy: PeerId {
        switch self {
        case let .member(_, by, _, _), let .admin(_, by, _, _), let .creator(by, _): return by
        }
    }
}
final class TelegramGroup: Peer {
    enum Role { case creator, admin, member }
    let role: Role = .admin
}
struct CachedGroupData {
    struct Participants { let participants: [GroupParticipant] }
    let participants: Participants?
}

struct Admin { let promotedBy: PeerId }
enum ChannelParticipant {
    case creator(PeerId, Int, String?)
    case member(PeerId, Int32, Admin?, Int?, String?, Bool)
    var peerId: PeerId {
        switch self {
        case let .creator(id, _, _), let .member(id, _, _, _, _, _): return id
        }
    }
}
struct RenderedChannelParticipant {
    let participant: ChannelParticipant
    let peer: Peer
    let presences: [PeerId: Any]
}
final class TelegramChannel: Peer {
    enum Flag { case isCreator }
    enum Permission { case editRank, manageRanks, addAdmins, banMembers }
    let flags: Set<Flag> = []
    var permissions: Set<Permission> = []
    var isAdmin = false
    func hasPermission(_ permission: Permission) -> Bool { permissions.contains(permission) }
}
struct CachedChannelData {
    struct Summary { let memberCount: Int32? }
    struct Hidden {
        struct State { let value: Bool }
        let knownValue: State?
    }
    let participantsSummary: Summary
    let membersHidden: Hidden
}
struct ChannelMemberListState {
    let list: [RenderedChannelParticipant]
    let peerStoryStats: [PeerId: PeerStoryStats]
}
struct PeerView {
    var group: Peer?
    var cachedData: Any?
    var peers: [PeerId: Peer] = [:]
    var peerPresences: [PeerId: Any] = [:]
}
func peerViewMainPeer(_ view: PeerView) -> Peer? { view.group }

struct NSColor: Equatable { let argb: UInt32 }
let premiumGradient = [NSColor(argb: 0xff445566), NSColor(argb: 0xff778899)]
struct Theme {
    struct Colors {
        let greenUI = NSColor(argb: 0xff00aa00)
        var listBackground = NSColor(argb: 0xffaaaaaa)
        let background = NSColor(argb: 0xffcccccc)
    }
    var colors = Colors()
}
private(set) var theme = Theme()
typealias Appearance = Int
struct PeerInfoRowTheme: Equatable {
    struct Card: Equatable {
        let maxWidth: CGFloat = 400
        let horizontalInset: CGFloat = 8
        let cornerRadius: CGFloat = 10
    }
    var cardLayout: Card?
    let backgroundColor = NSColor(argb: 0xff999999)
    let textColor = NSColor(argb: 0xff000000)
    let grayTextColor = NSColor(argb: 0xff888888)
    let accentColor = NSColor(argb: 0xffdd0022)
    let borderColor = NSColor(argb: 0xff333333)
    static func initialize(_ theme: Theme) -> Self { Self() }
}
struct UserPresenceColors {
    let grayTextColor: NSColor
    let accentColor: NSColor
}
func userPresenceText(_ presence: TelegramUserPresence, timeDifference: Int, relativeTo: Int32, customTheme: UserPresenceColors?) -> (String, Bool, NSColor) {
    ("Presence \(presence.status)", true, customTheme?.accentColor ?? theme.colors.greenUI)
}
enum LoomPeerAvatars {
    static func name(_ id: PeerId) -> String { "peer:\(id.id)" }
}
struct Avatars { func update(_ peers: [Peer]) {} }
public func groupMemberProjection(names: [String], kind: String, count: Int32?, hidden: Bool?, admin: Bool, editing: Bool,
                             highlight: Bool, remove: Bool, plain: Bool) -> () -> Value {
    theme = Theme()
    if plain { theme.colors.listBackground = theme.colors.background }
    var view = PeerView()
    let gid = PeerId(id: -100)
    let account = PeerId(id: 1)
    var basic: [GroupParticipant] = []
    var channel: [RenderedChannelParticipant] = []
    var stories: [PeerId: Int] = [:]
    var activities: [PeerId: String] = [:]
    let statuses: [Int: Presence] = [1: .lastMonth, 2: .lastMonth, 3: .present(until: 0), 6: .none, 7: .recently,
                                    8: .present(until: .min), 9: .lastWeek, 14: .present(until: .max)]
    for (index, title) in names.enumerated() {
        let largeId: Int64 = 1 << 54
        let id = PeerId(id: index >= 10 && index <= 13 ? largeId + Int64(index - 10) : Int64(index + 1))
        let peer = TelegramUser(id, title)
        view.peers[id] = peer
        if index == 3 || index == 12 { activities[id] = "Typing" }
        if index == 2 { stories[id] = 2 }
        if let status = statuses[index] { view.peerPresences[id] = TelegramUserPresence(status: status) }
        if [0, 2, 4].contains(index) { peer.botInfo = .init(flags: index == 2 ? [.hasAccessToChatHistory] : []) }
        let invited: Int32 = (10...13).contains(index) ? 0 : Int32(names.count - index)
        let rank: String? = index == 2 ? "Team" : (index == 1 && (editing || !highlight) ? "" : nil)
        basic.append(index == 0 ? .creator(id, nil) : (index == 1 ? .admin(id, account, invited, nil) : .member(id, account, invited, nil)))
        let participant: ChannelParticipant = index == 0 ? .creator(id, 0, nil) : .member(id, invited, index == 1 ? Admin(promotedBy: account) : nil, nil, rank, false)
        channel.append(.init(participant: participant, peer: peer, presences: view.peerPresences))
    }
    if kind == "basic" {
        let group = TelegramGroup(gid, "Group")
        group.groupAccess.highlightAdmins = highlight
        view.group = group
        view.cachedData = CachedGroupData(participants: .init(participants: basic.reversed()))
    } else if kind == "channel" {
        let group = TelegramChannel(gid, "Channel")
        group.isAdmin = admin
        group.groupAccess.highlightAdmins = highlight
        group.permissions = admin ? [.manageRanks, .editRank, .banMembers, .addAdmins] : []
        view.group = group
        view.cachedData = CachedChannelData(participantsSummary: .init(memberCount: count), membersHidden: .init(knownValue: hidden.map { .init(value: $0) }))
    }
    let input = PeerMediaGroupMembersLoomLibrary.Input(view: view, stories: stories, channelMembers: .init(list: channel.reversed(), peerStoryStats: stories),
                                                       activities: activities, editing: editing, profileTheme: editing ? PeerInfoRowTheme(cardLayout: .init()) : nil)
    return { PeerMediaGroupMembersLoomLibrary.Session().record(input, removing: remove ? [PeerId(id: 2)] : [], appearance: 1) }
}
