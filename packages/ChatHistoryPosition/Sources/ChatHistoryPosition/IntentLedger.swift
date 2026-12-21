struct IntentLedger {
    private(set) var highWater: UInt64 = 0
    private(set) var minted: UInt64 = 0

    mutating func mintIntent() -> IntentId {
        minted = max(minted, highWater) + 1
        return IntentId(raw: minted)
    }

    mutating func admit(_ intents: [Intent]) -> [Intent] {
        guard !intents.isEmpty else { return [] }
        if intents.count == 1 {
            let id = intents[0].id.raw
            guard id > highWater else { return [] }
            highWater = id
            return intents
        }
        var fresh: [Intent] = []
        for intent in intents.sorted(by: { $0.id < $1.id }) where intent.id.raw > highWater {
            if let last = fresh.last, last.id == intent.id { continue }
            fresh.append(intent)
        }
        if let last = fresh.last { highWater = last.id.raw }
        return fresh
    }
}
