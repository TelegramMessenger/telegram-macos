package struct VideoThumbnailSchedule: Equatable {
    package static let maximumCount = 4096

    package let ticks: [Int64]
    package let timescale: Int32

    package init?(durationTicks: Int64, timescale: Int32, count: Int) {
        guard durationTicks > 0, timescale > 0, count > 0, count <= Self.maximumCount else { return nil }
        let count = Int64(count)
        let denominator = Int64(timescale) * count
        let divisor = Self.greatestCommonDivisor(durationTicks, denominator)
        let step = durationTicks / divisor
        if let exactTimescale = Int32(exactly: denominator / divisor), !step.multipliedReportingOverflow(by: count - 1).overflow {
            self.ticks = (0 ..< count).map { step * $0 }
            self.timescale = exactTimescale
        } else {
            self.ticks = (0 ..< count).map { count.dividingFullWidth(durationTicks.multipliedFullWidth(by: $0)).quotient }
            self.timescale = timescale
        }
    }

    private static func greatestCommonDivisor(_ lhs: Int64, _ rhs: Int64) -> Int64 {
        var (a, b) = (lhs, rhs)
        while b != 0 {
            (a, b) = (b, a % b)
        }
        return a
    }
}

package func filledVideoThumbnails<Frame>(_ frames: [Frame?], placeholder: (Frame) -> Frame?) -> [Frame] {
    let available = frames.indices.filter { frames[$0] != nil }
    guard let first = available.first, let fallback = frames[first] else { return [] }
    if available.count < frames.count, let fill = placeholder(fallback) { return frames.map { $0 ?? fill } }
    var nearest = 0
    return frames.indices.map { slot in
        while nearest + 1 < available.count, slot - available[nearest] > available[nearest + 1] - slot {
            nearest += 1
        }
        return frames[available[nearest]] ?? fallback
    }
}
