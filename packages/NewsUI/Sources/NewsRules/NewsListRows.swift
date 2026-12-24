import Foundation

package struct NewsListFrame {
    package let height: CGFloat
    package let topInset: CGFloat
    package let bottomInset: CGFloat

    package init(height: CGFloat, topInset: CGFloat, bottomInset: CGFloat) {
        self.height = height
        self.topInset = topInset
        self.bottomInset = bottomInset
    }

    var readingLine: CGFloat { topInset + max(0, height - topInset) / 3 }
}

package struct NewsListRows {
    package private(set) var items: [NewsRow] = []
    package private(set) var offsets: [CGFloat] = []
    package private(set) var totalHeight: CGFloat = 0
    package private(set) var revision = 0
    private var indices: [AnyHashable: Int] = [:]

    package init() {}

    package var isPlaced: Bool { offsets.count == items.count }

    package mutating func removeAll() {
        items = []
        offsets = []
        indices = [:]
        totalHeight = 0
        revision &+= 1
    }

    package mutating func apply(_ update: NewsFeedUpdate) {
        for index in update.deleted.sorted(by: >) where index < items.count { items.remove(at: index) }
        for (index, item) in update.inserted.sorted(by: { $0.0 < $1.0 }) { items.insert(item, at: min(index, items.count)) }
        for (index, item) in update.updated where index < items.count { items[index] = item }
        revision &+= 1
        indices = [:]
        for (index, item) in items.enumerated() {
            item.index = index
            indices[item.stableId] = index
        }
    }

    package mutating func place() -> Bool {
        var y: CGFloat = 0
        var changed = !isPlaced
        if !changed {
            for index in items.indices {
                if offsets[index] != y { changed = true; offsets[index] = y }
                y += items[index].height
            }
            if totalHeight != y { changed = true }
        } else {
            offsets.removeAll(keepingCapacity: true)
            offsets.reserveCapacity(items.count)
            for item in items {
                offsets.append(y)
                y += item.height
            }
        }
        totalHeight = y
        if changed { revision &+= 1 }
        return changed
    }

    package func item(stableId: AnyHashable) -> NewsRow? { indices[stableId].map { items[$0] } }
    package func index(of item: NewsRow) -> Int? { indices[item.stableId].flatMap { items[$0] === item ? $0 : nil } }
    package func top(stableId: AnyHashable) -> CGFloat? { place(stableId: stableId)?.top }
    func place(stableId: AnyHashable) -> (index: Int, top: CGFloat)? { indices[stableId].flatMap { $0 < offsets.count ? ($0, offsets[$0]) : nil } }

    package func firstRow(endingAfter y: CGFloat) -> Int {
        newsPartitionIndex(count: min(offsets.count, items.count)) { offsets[$0] + items[$0].height <= y }
    }

    package func range(from top: CGFloat, to bottom: CGFloat) -> Range<Int> {
        let start = firstRow(endingAfter: top)
        var end = start
        while end < items.count, offsets[end] < bottom { end += 1 }
        return start ..< end
    }

    package func overlapping(_ span: Range<CGFloat>) -> [NewsRow] {
        zip(items, offsets).compactMap { row, top in top < span.upperBound && top + row.height > span.lowerBound ? row : nil }
    }

    package func visible(from top: CGFloat, to bottom: CGFloat) -> NSRange {
        guard isPlaced else { return NSMakeRange(NSNotFound, 0) }
        let shown = range(from: top, to: bottom)
        return shown.isEmpty ? NSMakeRange(NSNotFound, 0) : NSRange(shown)
    }

    func firstRow(below line: CGFloat) -> Int? {
        offsets.indices.first { $0 < items.count && offsets[$0] + items[$0].height > line }
    }

    package func runs(of stableIds: [AnyHashable], startingBefore bottom: CGFloat?) -> [[NewsRow]] {
        var runs: [[Int]] = []
        for index in Set(stableIds.compactMap { indices[$0] }).sorted() where bottom.map({ offsets[index] < $0 }) ?? true {
            if let last = runs.last?.last, last + 1 == index { runs[runs.count - 1].append(index) } else { runs.append([index]) }
        }
        return runs.map { $0.map { items[$0] } }
    }

    package func changesHeights(_ update: NewsFeedUpdate) -> Bool {
        !update.onlyUpdates || update.updated.contains { $0.0 >= items.count || resizes($0) }
    }

    package func touches(_ update: NewsFeedUpdate, shown: NSRange) -> Bool {
        guard shown.location != NSNotFound else { return false }
        let last = shown.location + shown.length
        return update.deleted.contains { $0 < last } || update.inserted.contains { $0.0 < last }
            || update.updated.contains { $0.0 < last && $0.0 < items.count && resizes($0) }
    }

    private func resizes(_ change: (Int, NewsRow)) -> Bool { abs(items[change.0].height - change.1.height) > 0.5 }

    private func scrollLimit(in frame: NewsListFrame) -> CGFloat { max(0, frame.topInset + totalHeight + frame.bottomInset - frame.height) }

    package func scrollOffset(showing top: CGFloat, at screenTop: CGFloat, in frame: NewsListFrame) -> CGFloat {
        min(max(0, top - screenTop + frame.topInset), scrollLimit(in: frame))
    }

    package func documentOffset(showing top: CGFloat, at screenTop: CGFloat, in frame: NewsListFrame) -> CGFloat {
        min(max(top - screenTop, -frame.topInset), scrollLimit(in: frame) - frame.topInset)
    }

    package func landingTop(_ scroll: NewsFeedScroll, held: (stableId: AnyHashable, offset: CGFloat)?, viewportTop: CGFloat, in frame: NewsListFrame) -> CGFloat {
        if let held, let index = items.firstIndex(where: { $0.stableId == held.stableId }) {
            return items.prefix(index).reduce(0) { $0 + $1.height } - held.offset + frame.topInset
        }
        switch scroll {
        case .top: return 0
        case let .bottom(id):
            guard let index = items.firstIndex(where: { $0.stableId == id }) else { return viewportTop }
            return items.prefix(index + 1).reduce(0) { $0 + $1.height } - frame.height + frame.topInset
        case .keep, .saveVisible: return viewportTop
        }
    }
}
