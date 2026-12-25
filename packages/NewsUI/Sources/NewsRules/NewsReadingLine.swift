import Foundation

package struct NewsReadingHold {
    fileprivate let anchor: CGFloat
    fileprivate let shift: CGFloat

    package func shift(at offset: CGFloat) -> CGFloat {
        let span = abs(shift)
        let travelled = abs(offset - anchor)
        return span > 0 && travelled < span ? shift * (1 - travelled / span) : 0
    }

    package func isPassed(at offset: CGFloat) -> Bool { abs(offset - anchor) >= abs(shift) }
}

package struct NewsReadingLine {
    private let height: CGFloat
    private let topInset: CGFloat

    package init(height: CGFloat, topInset: CGFloat) {
        self.height = height
        self.topInset = topInset
    }

    package func line(at offset: CGFloat) -> CGFloat { min(max(0, height - topInset) / 3, max(0, offset)) }
    package func probe(at offset: CGFloat, hold: NewsReadingHold?) -> CGFloat { offset + line(at: offset) + (hold?.shift(at: offset) ?? 0) }

    package func hold(on rect: CGRect, at offset: CGFloat) -> NewsReadingHold? {
        let natural = offset + line(at: offset)
        return rect.size.height > 0 && (natural < rect.origin.y || natural >= rect.origin.y + rect.size.height) ? NewsReadingHold(anchor: offset, shift: rect.origin.y + 1 - natural) : nil
    }

    package static func fraction(of probe: CGFloat, in rect: CGRect) -> Double {
        rect.size.height > 0 ? Double(min(1, max(0, (probe - rect.origin.y) / rect.size.height))) : 0
    }
}

package struct NewsReadingLead {
    private static let share: Double = 0.5
    private var last: (offset: CGFloat, time: TimeInterval)?

    package init() {}

    package mutating func rest(at offset: CGFloat, now: TimeInterval) { last = (offset, now) }

    package mutating func offset(shown: CGFloat, model: CGFloat, now: TimeInterval, target: TimeInterval) -> CGFloat {
        defer { last = (shown, now) }
        guard target > now, let last, now - last.time > 0.002, now - last.time < 0.05 else { return shown }
        let velocity = (shown - last.offset) / CGFloat(now - last.time)
        let offset = shown + velocity * CGFloat((target - now) * Self.share)
        return (model - shown) * (model - offset) < 0 ? model : offset
    }
}
