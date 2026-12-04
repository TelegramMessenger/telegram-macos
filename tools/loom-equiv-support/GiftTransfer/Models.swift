import Foundation

typealias PeerId = Int64

extension PeerId {
    func toInt64() -> Int64 { self }
}

struct GiftPeer {
    let id: PeerId
    let displayTitle: String
    var addressName: String?
    var botInfo: Bool?
    var isDeleted = false
    var info = ChannelKind.broadcast

    enum ChannelKind { case broadcast, group }
}

enum EnginePeer {
    case user(GiftPeer)
    case channel(GiftPeer)
    case group(GiftPeer)

    func _asPeer() -> GiftPeer {
        switch self {
        case let .user(peer), let .channel(peer), let .group(peer): return peer
        }
    }
    var id: PeerId { _asPeer().id }
    var isDeleted: Bool { _asPeer().isDeleted }
    var addressName: String? { _asPeer().addressName }

    struct Presence {
        let text: String
        let accent: Bool
        func _asPresence() -> Self { self }
    }
}

struct LoomPeerAvatars {
    func update(_ peers: [GiftPeer]) {}
    static func name(_ id: PeerId) -> String { "peer:" + String(id) }
}

protocol AccountContextProtocol {
    var peerId: PeerId { get }
    var timeDifference: Int { get }
}

struct GiftAccount: AccountContextProtocol {
    let peerId: PeerId = 0
    let timeDifference = 0
}

struct FixtureTheme {
    struct Colors { let accent = true }
    let colors = Colors()
}

let theme = FixtureTheme()

func userPresenceText(_ presence: EnginePeer.Presence, timeDifference: Int, relativeTo: Int32) -> (String, Bool, Bool) {
    (presence.text, false, presence.accent)
}

struct GiftTransferInput {
    let context = GiftAccount()
    var contacts: (peers: [EnginePeer], presences: [PeerId: EnginePeer.Presence]) = ([], [:])
    var frequent: ([EnginePeer], [PeerId: EnginePeer.Presence]) = ([], [:])
    var birthdays = Set<PeerId>()
    var localReady = true
    var local: [EnginePeer] = []
    var remote: ([EnginePeer], Bool) = ([], true)
    var hidden = Set<PeerId>()

    func isVisible(_ id: PeerId) -> Bool { !hidden.contains(id) }
}
