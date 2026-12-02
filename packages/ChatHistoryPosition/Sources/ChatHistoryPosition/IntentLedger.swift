import Foundation

struct IntentLedger {
    private(set) var highWater: UInt64 = 0
    private(set) var minted: UInt64 = 0
    private(set) var mintedLocks: UInt64 = 0

    mutating func mintIntent() -> IntentId {
        minted = max(minted, highWater) + 1
        return IntentId(raw: minted)
    }

    mutating func mintLock() -> LockId {
        mintedLocks += 1
        return LockId(raw: mintedLocks)
    }

    mutating func admit(_ intents: [Intent]) -> [Intent] {
        guard !intents.isEmpty else { return [] }
        var fresh: [Intent] = []
        for intent in intents.sorted(by: { $0.id < $1.id }) where intent.id.raw > highWater {
            if let last = fresh.last, last.id == intent.id { continue }
            fresh.append(intent)
        }
        if let last = fresh.last { highWater = last.id.raw }
        return fresh
    }

    func isConsumed(_ id: IntentId) -> Bool {
        id.raw <= highWater
    }
}
