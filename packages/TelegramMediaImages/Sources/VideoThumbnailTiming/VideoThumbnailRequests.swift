package struct VideoThumbnailRequests {
    package let ticks: [Int64]
    package let timescale: Int32
    package let count: Int
    private var pending: [Int64: Range<Int>]
    package var isComplete: Bool { pending.isEmpty }

    package init?(ticks: [Int64], timescale: Int32) {
        guard timescale > 0, let first = ticks.first, first >= 0, ticks.count <= VideoThumbnailSchedule.maximumCount else { return nil }
        var unique: [Int64] = []
        var slots: [Int64: Range<Int>] = [:]
        var start = 0
        while start < ticks.count {
            let tick = ticks[start]
            var end = start + 1
            while end < ticks.count, ticks[end] == tick { end += 1 }
            guard end == ticks.count || ticks[end] > tick else { return nil }
            unique.append(tick)
            slots[tick] = start ..< end
            start = end
        }
        self.ticks = unique
        self.timescale = timescale
        self.count = ticks.count
        self.pending = slots
    }

    package mutating func take(value: Int64, timescale: Int32, epoch: Int64) -> Range<Int>? {
        guard epoch == 0, value >= 0, timescale > 0 else { return nil }
        if timescale == self.timescale { return pending.removeValue(forKey: value) }
        let product = UInt64(value).multipliedFullWidth(by: UInt64(self.timescale))
        guard product.high < UInt64(timescale) else { return nil }
        let (tick, remainder) = UInt64(timescale).dividingFullWidth(product)
        guard remainder == 0, let exact = Int64(exactly: tick) else { return nil }
        return pending.removeValue(forKey: exact)
    }
}
