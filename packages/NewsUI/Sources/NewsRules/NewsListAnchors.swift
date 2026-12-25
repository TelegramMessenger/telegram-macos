import Foundation

package typealias NewsKeyedOffset = (key: Int, offset: CGFloat)

package struct NewsFeedModeAnchor {
    package let stableId: AnyHashable
    package let screenTop: CGFloat?
    package let line: CGFloat
    package let fraction: CGFloat

    package init(stableId: AnyHashable, screenTop: CGFloat?, line: CGFloat, fraction: CGFloat) {
        self.stableId = stableId
        self.screenTop = screenTop
        self.line = line
        self.fraction = fraction
    }

    package func top(height: CGFloat) -> CGFloat { screenTop ?? line - fraction * height }

    package func moved(by dy: CGFloat) -> NewsFeedModeAnchor {
        NewsFeedModeAnchor(stableId: stableId, screenTop: screenTop.map { $0 + dy }, line: line + dy, fraction: fraction)
    }
}

package enum NewsListHold {
    package static func holds(_ scroll: NewsFeedScroll, scrollOffset: CGFloat) -> Bool {
        switch scroll {
        case .saveVisible: return true
        case .keep: return scrollOffset > 0.5
        case .top, .bottom: return false
        }
    }

    package static func readingRow(from first: Int, shownAt offset: CGFloat, offsets: [CGFloat], heights: [CGFloat], in frame: NewsListFrame) -> (index: Int, offset: CGFloat)? {
        guard first < offsets.count, offsets.count == heights.count else { return nil }
        var index = first
        while index + 1 < offsets.count, offset + offsets[index] - offsets[first] + heights[index] <= frame.readingLine { index += 1 }
        return index == first ? nil : (index, offset + offsets[index] - offsets[first])
    }

    package static func ends(wanted: CGFloat, placed: CGFloat?, rowTop: CGFloat?, isGone: Bool, scrollOffset: CGFloat, maxOffset: CGFloat) -> Bool {
        let isPlaced = placed.map { abs($0 - wanted) < 0.5 } ?? false
        let isNearTop = rowTop.map { abs($0 - wanted) < 1 } ?? false
        return isPlaced || isNearTop || isGone || (maxOffset > 0 && scrollOffset >= maxOffset - 0.5)
    }
}

package extension NewsListRows {
    func screenTop(stableId: AnyHashable, documentOffset: CGFloat) -> CGFloat? { top(stableId: stableId).map { $0 - documentOffset } }

    func modeAnchor(stableId: AnyHashable, line: CGFloat, shown: CGFloat, keepsTop: Bool, documentOffset: CGFloat) -> NewsFeedModeAnchor? {
        guard let top = screenTop(stableId: stableId, documentOffset: documentOffset), let item = item(stableId: stableId) else { return nil }
        return NewsFeedModeAnchor(stableId: stableId, screenTop: keepsTop ? top : nil, line: line + shown, fraction: Self.fraction(of: line + shown, top: top, height: item.height))
    }

    func anchor(through changes: [NewsFeedUpdate], line: CGFloat?, documentOffset: CGFloat, topInset: CGFloat, key: (NewsRow) -> Int?) -> NewsKeyedOffset? {
        guard documentOffset > 0.5 else { return nil }
        if let line, let index = firstRow(below: documentOffset + line), let key = key(items[index]), !changes.contains(where: { $0.deleted.contains(index) }) {
            let item = items[index]
            let height = changes.flatMap(\.updated).last { $0.1.stableId == item.stableId }?.1.height ?? item.height
            return (key, line - Self.fraction(of: line, top: offsets[index] - documentOffset, height: item.height) * height)
        }
        return topRow(documentOffset: documentOffset, topInset: topInset).flatMap { row in key(row.item).map { ($0, row.screenTop) } }
    }

    internal func topRow(documentOffset: CGFloat, topInset: CGFloat) -> (item: NewsRow, screenTop: CGFloat)? {
        firstRow(below: documentOffset + topInset + 0.5).map { (items[$0], offsets[$0] - documentOffset) }
    }

    private static func fraction(of line: CGFloat, top: CGFloat, height: CGFloat) -> CGFloat {
        min(1, max(0, (line - top) / max(1, height)))
    }
}

package struct NewsParkedUpdates {
    package private(set) var count = 0
    private var landing: NewsFeedScroll?
    private var anchor: (stableId: AnyHashable, offset: CGFloat)?

    package init() {}

    package mutating func add(_ scroll: NewsFeedScroll, rows: NewsListRows, documentOffset: CGFloat, topInset: CGFloat) {
        if count == 0, NewsListHold.holds(.keep, scrollOffset: documentOffset + topInset), rows.isPlaced, let row = rows.topRow(documentOffset: documentOffset, topInset: topInset) {
            anchor = (row.item.stableId, row.screenTop)
        }
        if !scroll.keepsPosition {
            landing = scroll
            anchor = nil
        }
        count += 1
    }

    package mutating func take() -> (count: Int, scroll: NewsFeedScroll, anchor: (stableId: AnyHashable, offset: CGFloat)?) {
        defer { self = NewsParkedUpdates() }
        return (count, landing ?? .keep, anchor)
    }
}

package struct NewsWaitingUpdates {
    private static let touchedWait: TimeInterval = 3
    private var updates: [NewsFeedUpdate] = []
    private var since: TimeInterval = 0

    package init() {}

    package var count: Int { updates.count }

    package func holds(_ update: NewsFeedUpdate, moves: @autoclosure () -> Bool, touches: @autoclosure () -> Bool) -> Bool {
        update.scroll.keepsPosition && (!updates.isEmpty || (moves() && touches()))
    }

    package mutating func add(_ update: NewsFeedUpdate, at now: TimeInterval) {
        if updates.isEmpty { since = now }
        updates.append(update)
    }

    package func isTouched(scrolledAt: TimeInterval?, at now: TimeInterval) -> Bool {
        now - max(scrolledAt ?? 0, since) < Self.touchedWait
    }

    package mutating func take() -> [NewsFeedUpdate] {
        defer { updates = [] }
        return updates
    }
}

package struct NewsModeSwitch {
    private let tops: [CGFloat]
    private let heights: [CGFloat]
    private let documentOffset: CGFloat

    package init(_ rows: NewsListRows, documentOffset: CGFloat) {
        tops = rows.offsets
        heights = rows.items.map(\.height)
        self.documentOffset = documentOffset
    }

    package func landing(_ rows: NewsListRows, anchor: NewsFeedModeAnchor?, in frame: NewsListFrame, key: (NewsRow) -> Int?) -> (position: NewsKeyedOffset?, top: CGFloat, build: Range<CGFloat>) {
        var position: NewsKeyedOffset?
        var top = documentOffset + frame.topInset
        var pivot = tops.indices.first { tops[$0] + heights[$0] > documentOffset } ?? 0
        if let anchor, let place = rows.place(stableId: anchor.stableId), let key = key(rows.items[place.index]) {
            let screenTop = anchor.top(height: rows.items[place.index].height)
            position = (key, screenTop)
            top = rows.scrollOffset(showing: place.top, at: screenTop, in: frame)
            pivot = place.index
        }
        return (position, top, movedRows(rows, pivot: pivot, to: top - frame.topInset, height: frame.height) ?? top ..< top + frame.height)
    }

    private func movedRows(_ rows: NewsListRows, pivot: Int, to newOffset: CGFloat, height: CGFloat) -> Range<CGFloat>? {
        let count = min(tops.count, rows.items.count, rows.offsets.count)
        guard pivot < count else { return nil }
        let oldPivot = tops[pivot] - documentOffset
        let newPivot = rows.offsets[pivot] - newOffset
        let above = oldPivot - newPivot
        let below = oldPivot + heights[pivot] - newPivot - rows.items[pivot].height
        var lower = CGFloat.greatestFiniteMagnitude
        var upper = -CGFloat.greatestFiniteMagnitude
        for index in 0 ..< count {
            let newTop = rows.offsets[index] - newOffset
            let newHeight = rows.items[index].height
            let startTop = index == pivot ? oldPivot : newTop + (index < pivot ? above : below)
            let startHeight = index == pivot ? heights[index] : newHeight
            guard min(startTop, newTop) < height, max(startTop + startHeight, newTop + newHeight) > 0 else { continue }
            lower = min(lower, rows.offsets[index])
            upper = max(upper, rows.offsets[index] + newHeight)
        }
        return lower > upper ? nil : lower ..< upper
    }
}
