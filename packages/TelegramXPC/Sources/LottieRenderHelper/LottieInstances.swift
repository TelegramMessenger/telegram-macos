import LottieRenderCore

package struct LottieInstances<Entry> {
    private var entries: [Int64: Entry] = [:]
    private var opening = 0
    private var generation: UInt64 = 0

    package init() {}

    package var count: Int { entries.count }

    package subscript(id: Int64) -> Entry? { entries[id] }

    package mutating func beginOpen() -> UInt64? {
        guard entries.count + opening < LottieRenderLimits.maximumInstancesPerConnection else { return nil }
        opening += 1
        return generation
    }

    package mutating func finishOpen(_ token: UInt64, makeEntry: () -> Entry?) -> Int64? {
        opening -= 1
        guard token == generation, let entry = makeEntry() else { return nil }
        var id: Int64
        repeat {
            id = Int64.random(in: 1 ... Int64.max)
        } while entries[id] != nil
        entries[id] = entry
        return id
    }

    package mutating func close(_ id: Int64) -> Entry? {
        entries.removeValue(forKey: id)
    }

    package mutating func closeAll() -> [Entry] {
        generation &+= 1
        defer { entries.removeAll() }
        return Array(entries.values)
    }
}
