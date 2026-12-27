import TelegramRust

struct IntentLedger {
    private(set) var highWater: UInt64 = 0
    private(set) var minted: UInt64 = 0

    mutating func mintIntent() -> IntentId {
        let input: [UInt64] = [highWater, minted, 0]
        var out: [UInt64] = [0, 0, 0]
        guard telegram_chat_position_ledger(0, input, input.count * 8, &out, out.count * 8) == TELEGRAM_RUST_DONE else {
            return IntentId(raw: 0)
        }
        highWater = out[0]
        minted = out[1]
        return IntentId(raw: out[2])
    }

    mutating func admit(_ intents: [Intent]) -> [Intent] {
        guard !intents.isEmpty else { return [] }
        var input: [UInt64] = []
        input.reserveCapacity(4 + intents.count)
        input.append(highWater)
        input.append(minted)
        input.append(1)
        input.append(UInt64(intents.count))
        for intent in intents { input.append(intent.id.raw) }
        var out = [UInt64](repeating: 0, count: 3 + intents.count)
        guard telegram_chat_position_ledger(0, input, input.count * 8, &out, out.count * 8) == TELEGRAM_RUST_DONE else {
            return []
        }
        highWater = out[0]
        minted = out[1]
        let count = Int(out[2])
        return (0..<count).map { intents[Int(out[3 + $0])] }
    }
}
