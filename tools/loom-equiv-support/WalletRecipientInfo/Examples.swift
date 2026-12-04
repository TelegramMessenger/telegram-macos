import WalletRecipientInfoFixture

func walletRecipientInfoExamples() -> [ScreenExample] {
    let peers: [(String?, String?)] = [(nil, nil), ("", nil), ("Alex", ""), ("Alex", "alex"), ("A %@ B", nil)]
    return peers.enumerated().flatMap { index, peer in
        [false, true].map { linksPeer in
            ScreenExample(name: "peer-\(index)-link-\(linksPeer)",
                          state: recipientInfoState(name: peer.0, username: peer.1, linksPeer: linksPeer),
                          events: ["primary": [], "openPeer": [], "copy": []])
        }
    }
}
