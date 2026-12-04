import LoomCore
import WalletSendFixture

func walletSendExamples() -> [ScreenExample] {
    func example(_ name: String, _ record: Value) -> ScreenExample {
        ScreenExample(name: name, functions: ["walletSend.state": record, "motion.reduced": true],
                      events: ["primary": [], "rightButton": [], "close": []], observedSlots: ["button", "amountText"])
    }
    let amounts: [Int64] = [0, 1_000_000_000, 1_987_654_321, 1]
    let balances: [Int64?] = [0, nil, 1_000_000_000, 50_123_456_789]
    let combinations = amounts.enumerated().flatMap { index, amount in
        [true, false].flatMap { peer in
            [true, false].map { sending in
                example("amount-\(index)-peer-\(peer)-sending-\(sending)",
                        sendRecord(peer: peer, sending: sending, amount: amount, balance: balances[index],
                                   fiat: index.isMultiple(of: 2), fee: index == 0 ? nil : amount))
            }
        }
    }
    let longName = String(repeating: "Long recipient name ", count: 7)
    let rtl = "\u{05D0}\u{05D1}\u{05D2}"
    return combinations + [
        example("no-recipient", sendRecord(peer: false, amount: 0, balance: nil, resolved: false, wallet: false)),
        example("unresolved-peer-loading", sendRecord(resolved: false, resolving: true, loading: true)),
        example("unresolved-peer-failed", sendRecord(resolved: false)),
        example("unresolved-peer-gasless", sendRecord(resolved: false, resolving: true, loading: true, gasless: true)),
        example("unknown-policy", sendRecord(gasless: nil)),
        example("free-transfer", sendRecord(gasless: true)),
        example("self-transfer", sendRecord(gasless: true, selfTransfer: true)),
        example("estimated-zero", sendRecord(fee: 0)),
        example("awaiting-estimate", sendRecord(estimated: false)),
        example("failed-estimate", sendRecord(fee: nil)),
        example("stale-failure", sendRecord(stale: true, fee: nil)),
        example("stale-value", sendRecord(stale: true)),
        example("no-request-loading", sendRecord(loading: true, wallet: false)),
        example("no-request-unavailable", sendRecord(wallet: false)),
        example("restoring", sendRecord(restoring: true)),
        example("precision-exact", sendRecord(amount: .max, balance: .max)),
        example("precision-insufficient", sendRecord(amount: .max, balance: .max - 1)),
        example("precision-loading", sendRecord(amount: .max, balance: .max - 1, loading: true)),
        example("negative-balance", sendRecord(amount: 1, balance: .min)),
        example("whitespace-comment", sendRecord(amount: 0, comment: " \t\n ")),
        example("address-comment", sendRecord(peer: false, amount: 0, comment: "Transfer link")),
        example("long-name-rtl-comment", sendRecord(fiat: true, comment: " \n" + rtl + " " + longName + "\t", name: longName + rtl)),
        example("rtl-name", sendRecord(name: rtl)),
        example("whole-gram", sendRecord(balance: 1_000_000_000, fee: 1_000_000_000)),
        example("grouped-fiat", sendRecord(amount: 25_123_400_000_000, balance: .max, fiat: true, rate: 1.25)),
        example("unknown-rate", sendRecord(fiat: true, rate: nil)),
    ]
}
