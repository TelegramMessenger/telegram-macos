struct PeerId: Hashable {
    let value: Int64
    func toInt64() -> Int64 { value }
}

struct EnginePeer: Equatable {
    let id: PeerId
    let displayTitle: String
    let addressName: String?

    init(_ id: Int64, _ title: String, username: String? = nil) {
        self.id = PeerId(value: id)
        self.displayTitle = title
        self.addressName = username
    }

    func _asPeer() -> EnginePeer { self }
}

struct WalletAddressOwner: Equatable {
    let peer: EnginePeer
}

struct LoomPeerAvatars {
    func update(_ peers: [EnginePeer]) {}
}

enum WalletContext {
    struct ResolvedTransferRecipient: Equatable {
        let address: String
        let displayName: String?
    }

    struct Collectible: Equatable {
        enum Kind: Int32 { case gift, username, anonymousNumber, other }
        let kind: Kind
        let giftSlug: String?
    }

    static let knownAddress = "UQAREREREREREREREREREREREREREREREREREREREREREbvW"

    static func transferAddress(from value: String) -> String? {
        value == knownAddress ? value : nil
    }
}
