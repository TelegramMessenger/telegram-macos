import Foundation

package enum NewsGlide {
    package static func delta(times: [Double], offsets: [CGFloat], begin: Double, duration: Double, at time: Double) -> CGFloat? {
        guard duration > 0, duration.isFinite, begin.isFinite, time.isFinite else { return nil }
        return offset(times: times, offsets: offsets, at: min(max((time - begin) / duration, 0), 1))
    }

    package static func offset(times: [Double], offsets: [CGFloat], at time: Double) -> CGFloat? {
        guard !offsets.isEmpty, times.count >= offsets.count else { return nil }
        var lo = 0, hi = offsets.count
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if times[mid] <= time { lo = mid } else { hi = mid }
        }
        return offsets[lo]
    }
}
