typealias PeerId = Int64

extension PeerId {
    func toInt64() -> Int64 { self }
}

struct Peer {
    var id: PeerId
    var displayTitle: String
}

enum LoomPeerAvatars {
    static func savedLookName(_ id: PeerId, accountPeerId: PeerId) -> String {
        id == accountPeerId ? "peerLook:saved" : "peer:\(id)"
    }
}
