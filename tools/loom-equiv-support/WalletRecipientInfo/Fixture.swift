import LoomCore

struct EnginePeer {
    let addressName: String?
    let name: String

    func _asPeer() -> EnginePeer { self }
}

struct WalletUIEnvironment {
    func peerTitle(_ peer: EnginePeer, compact: Bool) -> String { peer.name }
}

struct FixtureColors {
    let isDark = false
}

let theme = (colors: FixtureColors(), name: "Day")

public func recipientInfoState(name: String?, username: String?, linksPeer: Bool) -> [String: Value] {
    let peer = name.map { EnginePeer(addressName: username, name: $0) }
    return walletRecipientInfoContent(environment: WalletUIEnvironment(), peer: peer, address: "EQ0123456789",
                                      linksPeer: linksPeer).state
}
