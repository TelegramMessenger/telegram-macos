import LoomCore
@testable import WalletRecipientFixture

func walletRecipientExamples() -> [ScreenExample] {
    let long = FixtureDomain.strings[2]
    let rtl = FixtureDomain.strings[3]
    let address = WalletContext.knownAddress
    let first = EnginePeer(9_007_199_254_740_993, long, username: "first")
    let second = EnginePeer(2, rtl, username: "")
    let duplicate = EnginePeer(first.id.value, "Later name", username: "later")
    let third = EnginePeer(3, "", username: nil)
    let gift = WalletRecipientMode.collectible(.init(kind: .gift, giftSlug: "Gift-1"))

    func example(_ name: String, _ model: WalletRecipientState = WalletRecipientState(), query: String? = nil,
                 input: String? = nil, expanded: Bool = false, mode: WalletRecipientMode = .transfer,
                 restricted: Bool = false, deposit: String? = nil) -> ScreenExample {
        var slots = recipientSlots(query ?? model.address, mode: mode, restricted: restricted)
        slots["showAll"] = .bool(expanded)
        var events: [String: [Value]] = ["continue": [], "primary": [], "close": [], "rightButton": []]
        if let input { events["input"] = ["address", .string(input)] }
        return ScreenExample(name: name, state: slots, events: events, observedSlots: ["address", "query", "amount", "comment", "button", "showAll"], presentationQueries: [
            "walletRecipient.filter", "walletRecipient.invalid", "walletRecipient.looksLikeAddress",
            "walletRecipient.canMoveToGifts", "walletRecipient.canDeposit",
            "walletRecipient.depositAddress", "walletRecipient.parseLink", "walletRecipient.lines",
            "walletRecipient.querySyntax", "walletRecipient.transferAddress",
        ]) { _ in recipientLibrary(model, mode: mode, restricted: restricted, deposit: deposit) }
    }

    let mixed = WalletRecipientState(address: "pe", resolveFailed: true, recentPeers: [third],
                                     localSearchResults: [first, first, second], remoteSearchResults: [duplicate, third],
                                     peerAddresses: [first.id: address, second.id: "abc"], resolvingPeerId: second.id)
    let many = (4...33).map { EnginePeer(Int64($0), "Peer \($0)") }
    let crowded = WalletRecipientState(recentPeers: [first, second, duplicate, third] + many,
                                       peerAddresses: [second.id: "", third.id: "👩🏽‍💻abcdef"])
    let local = (0..<100).map { EnginePeer(Int64($0 % 20), "Local \($0)") }
    let remote = (0..<100).map { EnginePeer(Int64($0 + 10), "Remote \($0)") }
    let fullSearch = WalletRecipientState(address: "peer", localSearchResults: local, remoteSearchResults: remote)
    var examples = [
        example("empty", input: "  Two\r\nNames\u{2028}Here  "),
        example("gift", mode: gift, deposit: ""),
        example("restricted-gift", mode: gift, restricted: true),
        example("missing-slug", mode: .collectible(.init(kind: .gift, giftSlug: nil))),
        example("empty-slug", mode: .collectible(.init(kind: .gift, giftSlug: ""))),
        example("non-gift", mode: .collectible(.init(kind: .other, giftSlug: "Other"))),
        example("one", WalletRecipientState(recentPeers: [first]), input: "TON://transfer/abc?amount=11&text=hello%20world"),
        example("five", WalletRecipientState(recentPeers: Array(many.prefix(5)))),
        example("thirty-collapsed", crowded, input: "  alice  "),
        example("thirty-expanded", crowded, expanded: true),
        example("full-local-and-remote", fullSearch, expanded: true),
        example("search-local-first", mixed, input: " pe ", expanded: true),
        example("editing-ahead-of-source", mixed, query: ""),
        example("failed-without-model-query", WalletRecipientState(address: " \n ", resolveFailed: true), query: rtl),
        example("pending-local", WalletRecipientState(address: "a", resolveFailed: true, isSearchingLocalPeers: true)),
        example("pending-remote", WalletRecipientState(address: "a", resolveFailed: true, isSearchingRemotePeers: true)),
        example("resolving-with-results", WalletRecipientState(address: "a", isResolving: true, localSearchResults: [first])),
        example("waiting-for-lookup", WalletRecipientState(address: "a")),
    ]
    for (index, query) in [rtl, address, String(repeating: "a", count: 48), "-1:x", "TON://x", "1 :x",
                           String(repeating: "0", count: 40) + ":x", "9223372036854775808:x",
                           "EQ" + String(repeating: "x", count: 31), "EQ" + String(repeating: "x", count: 30),
                           "@" + String(repeating: "x", count: 47), "EQ\u{a0}" + String(repeating: "x", count: 40)].enumerated() {
        examples.append(example("no-results-\(index)", WalletRecipientState(address: query, resolveFailed: true)))
    }
    for (index, name) in [nil, "", long, rtl].enumerated() {
        let model = WalletRecipientState(address: "lookup", resolved: .init(address: "a👩🏽‍💻b", displayName: name),
                                         recentPeers: [first], localSearchResults: [second])
        examples.append(example("recipient-\(index)", model, query: "ton://transfer/lookup?amount=9&text=note",
                                input: "ton://transfer/next?amount=9223372036854775808&text="))
    }
    for peer in [first, second] {
        let model = WalletRecipientState(address: address, resolved: .init(address: address, displayName: nil),
                                         owner: .init(peer: peer), resolvingPeerId: peer.id)
        examples.append(example("owner-\(peer.id.value)", model, input: address))
    }
    return examples
}
