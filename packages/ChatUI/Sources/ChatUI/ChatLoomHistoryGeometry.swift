import Cocoa
import TGUIKit
import LoomCore
import LoomUI

struct ChatLoomHistoryRows {
    let offsets: [CGFloat]
    let heights: [CGFloat]
    let listTop: CGFloat
    let scrollOffset: CGFloat
    let viewportHeight: CGFloat
    let maxScrollOffset: CGFloat

    var count: Int { offsets.count }

    var total: CGFloat {
        guard let offset = offsets.last, let height = heights.last else { return 0 }
        return offset + height
    }

    func loomRow(newest index: Int) -> Int { count - 1 - index }

    func newestIndex(loomRow row: Int) -> Int { count - 1 - row }

    func contentTop(loomRow row: Int) -> CGFloat {
        listTop + offsets[row]
    }

    func top(loomRow row: Int) -> CGFloat {
        contentTop(loomRow: row) - scrollOffset
    }

    func top(newest index: Int) -> CGFloat {
        top(loomRow: loomRow(newest: index))
    }

    func height(newest index: Int) -> CGFloat {
        heights[loomRow(newest: index)]
    }

    var bottom: CGFloat {
        listTop + total - scrollOffset
    }

    func visibleBand(insetHeight: CGFloat, topInset: CGFloat) -> ClosedRange<CGFloat> {
        let lower = insetHeight == 0 ? max(0, topInset) : -insetHeight
        let upper = viewportHeight + insetHeight
        return min(lower, upper) ... upper
    }

    func newestRange(intersecting band: ClosedRange<CGFloat>) -> NSRange {
        guard count > 0 else { return NSMakeRange(0, 0) }
        let lo = band.lowerBound + scrollOffset - listTop
        let hi = band.upperBound + scrollOffset - listTop
        var a = 0
        var b = count
        while a < b {
            let m = (a + b) / 2
            if offsets[m] + heights[m] <= lo { a = m + 1 } else { b = m }
        }
        var last = a - 1
        var i = a
        while i < count, offsets[i] < hi {
            if heights[i] > 0 { last = i }
            i += 1
        }
        guard a < count, last >= a else { return NSMakeRange(0, 0) }
        return NSMakeRange(newestIndex(loomRow: last), last - a + 1)
    }

    func visibleNewestRows(insetHeight: CGFloat, topInset: CGFloat) -> NSRange {
        newestRange(intersecting: visibleBand(insetHeight: insetHeight, topInset: topInset))
    }

    func newestIndex(atViewportY y: CGFloat) -> Int? {
        guard count > 0 else { return nil }
        let target = y + scrollOffset - listTop
        guard target >= 0, target < total else { return nil }
        var a = 0
        var b = count
        while a < b {
            let m = (a + b) / 2
            if offsets[m] + heights[m] <= target { a = m + 1 } else { b = m }
        }
        guard a < count, offsets[a] <= target else { return nil }
        return newestIndex(loomRow: a)
    }

    func offsetRevealing(newest index: Int, top topInset: CGFloat, bottom bottomInset: CGFloat) -> CGFloat? {
        guard index >= 0, index < count else { return nil }
        let rowTop = top(newest: index)
        let rowBottom = rowTop + height(newest: index)
        let lower = topInset
        let upper = viewportHeight - bottomInset
        let delta: CGFloat
        if rowTop < lower {
            delta = rowTop - lower
        } else if rowBottom > upper {
            delta = min(rowBottom - upper, rowTop - lower)
        } else {
            return nil
        }
        return min(max(0, scrollOffset + delta), maxScrollOffset)
    }
}

extension ChatLoomHistoryList {
    static func listTop(of rows: Element, in scroll: Element) -> CGFloat? {
        guard let list = rows.layoutParent, list.kind != .hlist else { return nil }
        var y = list.style.padding.top
        var node = list
        while true {
            y += node.frame.minY
            guard let parent = node.layoutParent else { return nil }
            if parent === scroll { return y }
            if parent.kind == .scroll || parent.kind == .hscroll { return nil }
            node = parent
        }
    }

    var historyRows: ChatLoomHistoryRows? {
        guard let loomView, let scroll = scrollElement, let rows = loomView.runtime.lazyForEaches.first, rows.offsetsLaidOut else { return nil }
        let offsets = rows.rowOffsets
        let heights = rows.rowHeightList
        guard offsets.count == order.count, heights.count == order.count,
              let top = ChatLoomHistoryList.listTop(of: rows, in: scroll) else { return nil }
        return ChatLoomHistoryRows(offsets: offsets, heights: heights, listTop: top, scrollOffset: scroll.scrollOffset.y,
                                   viewportHeight: scroll.frame.height, maxScrollOffset: scroll.maxScrollOffset)
    }
}
