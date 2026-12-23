import LottieRenderCore

package struct LottieInstances<Entry> {
    private var entries: [Int64: Entry] = [:]
    private var opening = 0

    package init() {}

    package var count: Int { entries.count }

    package subscript(id: Int64) -> Entry? { entries[id] }

    package mutating func beginOpen() -> Bool {
        guard entries.count + opening < LottieRenderLimits.maximumInstances else { return false }
        opening += 1
        return true
    }

    package mutating func finishOpen(_ entry: Entry?) -> Int64? {
        opening -= 1
        guard let entry else { return nil }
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
}
