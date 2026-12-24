import Foundation

package struct NewsListViewport {
    private static let keepScreens: CGFloat = 2
    private static let evictScreens: CGFloat = 4
    private static let dormantScreens: CGFloat = 1
    private static let prefetchLead: CGFloat = 0.35

    package let top: CGFloat
    package let height: CGFloat
    private let velocity: CGFloat

    package init(top: CGFloat, height: CGFloat, velocity: CGFloat) {
        self.top = top
        self.height = height
        self.velocity = velocity
    }

    package var bottom: CGFloat { top + height }
    package var visible: Range<CGFloat>? { height > 0 ? top ..< bottom : nil }
    package var build: Range<CGFloat>? { height > 0 ? (top - height / 2) ..< (top + height * 1.5) : nil }

    package func kept(dormant: Bool) -> Range<CGFloat>? {
        guard height > 0 else { return nil }
        let screens = dormant ? Self.dormantScreens : Self.evictScreens
        return band(from: top - height * screens, to: top + height * (1 + screens), velocity: dormant ? 0 : velocity)
    }

    private func band(from start: CGFloat, to end: CGFloat, velocity: CGFloat) -> Range<CGFloat> {
        let lead = abs(velocity) * Self.prefetchLead
        return velocity >= 0 ? start ..< end + lead : start - lead ..< end
    }

    private func distance(top rowTop: CGFloat, bottom rowBottom: CGFloat) -> CGFloat {
        let down = velocity >= 0
        if rowBottom <= top { return down ? (top - rowBottom) * 4 : top - rowBottom }
        if rowTop >= bottom { return down ? rowTop - bottom : (rowTop - bottom) * 4 }
        return -1
    }

    package func isNear(top rowTop: CGFloat, bottom rowBottom: CGFloat) -> Bool {
        rowTop < top + height * 2 && rowBottom > top - height
    }

    package func prefetchOrder(_ rows: NewsListRows, wants: (NewsRow) -> Bool) -> [NewsRow] {
        let band = band(from: top - height * Self.keepScreens, to: bottom + height * Self.keepScreens, velocity: velocity)
        var candidates: [(row: NewsRow, distance: CGFloat)] = []
        for index in rows.range(from: band.lowerBound, to: band.upperBound) where wants(rows.items[index]) {
            let row = rows.items[index]
            candidates.append((row, distance(top: rows.offsets[index], bottom: rows.offsets[index] + row.height)))
        }
        candidates.sort { $0.distance < $1.distance }
        return candidates.map(\.row)
    }

    package func fillOrder(lazy: Set<Int>, stubbed: Set<Int>, place: (Int) -> (top: CGFloat, bottom: CGFloat)?, waits: (Int) -> Bool) -> [Int] {
        var scored: [(key: Int, distance: CGFloat)] = []
        scored.reserveCapacity(stubbed.count)
        for key in lazy {
            guard let row = place(key), row.bottom > top - height, row.top < bottom + height else { continue }
            scored.append((key, max(-1, velocity >= 0 ? row.top - bottom : top - row.bottom)))
        }
        for key in stubbed {
            guard let row = place(key), row.bottom > top - height * Self.keepScreens, row.top < bottom + height * Self.keepScreens, !waits(key) else { continue }
            scored.append((key, distance(top: row.top, bottom: row.bottom)))
        }
        scored.sort { $0.distance < $1.distance }
        return scored.map(\.key)
    }
}

package struct NewsRowReach {
    private static let preparedKeep: TimeInterval = 10

    package var build: Range<CGFloat>?
    package var visible: Range<CGFloat>?
    package var kept: Range<CGFloat>?
    package var headHeight: CGFloat = 0
    package var leadsDown = true
    private var prepared: (range: Range<CGFloat>, until: TimeInterval)?

    package init() {}

    package mutating func prepare(_ range: Range<CGFloat>, at now: TimeInterval) { prepared = (range, now + Self.preparedKeep) }

    package func evicts(top: CGFloat, height: CGFloat, at now: TimeInterval) -> Bool {
        guard let kept, top >= headHeight else { return false }
        if let prepared, now < prepared.until, top + height > prepared.range.lowerBound, top < prepared.range.upperBound { return false }
        return top + height < kept.lowerBound || top > kept.upperBound
    }

    package func isVisible(top: CGFloat, height: CGFloat) -> Bool {
        visible.map { top < $0.upperBound && top + height > $0.lowerBound } ?? false
    }

    package func isOutsideBuild(top: CGFloat, height: CGFloat) -> Bool {
        build.map { top + height < $0.lowerBound || top > $0.upperBound } ?? false
    }

    package func buildDistance(top: CGFloat, height: CGFloat) -> CGFloat {
        guard let build else { return 0 }
        let below = top > build.upperBound
        let gap = below ? top - build.upperBound : build.lowerBound - (top + height)
        return below == leadsDown ? gap : gap * 4
    }
}
