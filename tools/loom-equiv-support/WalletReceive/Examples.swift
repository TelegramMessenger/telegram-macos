import LoomCore
import WalletReceiveFixture

func walletReceiveExamples() -> [ScreenExample] {
    let addresses = [
        ("empty", ""),
        ("one-character", "a"),
        ("one-group", "aBcD"),
        ("partial-group", "a1b2c"),
        ("full-row", "aBcD0123_e-F"),
        ("partial-second-row", "abcd1234wxyzß"),
        ("wallet", "UQAR" + String(repeating: "ERER", count: 10) + "EbvW"),
        ("long", String(repeating: "aB3_", count: 32) + "z"),
        ("mixed-direction-graphemes", "\u{5d0}\u{5d1}e\u{301}👩🏽‍💻ab\u{5d2}"),
        ("opaque-address", " a&?/#- "),
    ]
    let replies = ["ready", "unavailable", "failed", "unknown"]
    var examples: [ScreenExample] = []
    for (index, (name, address)) in addresses.enumerated() {
        for own in [true, false] {
            for reduced in [false, true] {
                for copied in [false, true] {
                    var state = receiveInitialState(address: address, isOwnWallet: own)
                    if copied { state["displaysAddress"] = true }
                    examples.append(ScreenExample(
                        name: "\(name)-\(own ? "own" : "peer")-\(reduced ? "reduced" : "motion")-\(copied ? "copied" : "initial")",
                        state: state,
                        functions: ["motion.reduced": .bool(reduced)],
                        events: ["buyResult": [.string(replies[index % replies.count])]],
                        observedSlots: ["displaysAddress"],
                        presentationQueries: ["walletReceive.artwork"]
                    ) { log in
                        receiveArtworkFixture(address: address) { ring, qr in
                            log.effect("nativeArtworkAtDismissal", [ring.map(Value.string) ?? .null, qr.map(Value.string) ?? .null])
                        }
                    })
                }
            }
        }
    }
    return examples
}
