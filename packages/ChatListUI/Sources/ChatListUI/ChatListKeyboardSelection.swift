import Foundation
import LoomUI

enum ChatListKeyboardSelection {
    static func move<Row>(
        rows: [String], selected: String?, direction: Int, wraps: Bool, in view: LoomView?, topInset: CGFloat, select: (String) -> Row?
    ) -> Row? {
        for key in target(rows: rows, selected: selected, direction: direction, wraps: wraps) {
            guard let row = select(key) else { continue }
            if let view { reveal(key, in: view, topInset: topInset) }
            return row
        }
        return nil
    }

    static func target(rows: [String], selected: String?, direction: Int, wraps: Bool) -> [String] {
        guard !rows.isEmpty, direction != 0 else { return [] }
        guard let selected, let index = rows.firstIndex(of: selected) else {
            if direction < 0, wraps { return [] }
            return direction > 0 ? rows : rows.reversed()
        }
        var result: [String] = []
        var next = index
        for _ in 1..<max(rows.count, 2) {
            next += direction
            if next < 0 || next >= rows.count {
                guard wraps, !(direction < 0 && next < 0) else { break }
                next = (next + rows.count) % rows.count
            }
            if next == index { break }
            result.append(rows[next])
        }
        return result
    }

    static func reveal(_ key: String, in view: LoomView, topInset: CGFloat, highlightDirection: Int? = nil, previous: String? = nil) {
        guard let scroll = view.firstScroll(),
              let rowTop = view.contentOffset(of: key, in: scroll),
              let row = view.element(id: key) else { return }

        let offset = scroll.scrollOffset.y
        let topOffset = rowTop - topInset
        let bottomOffset = rowTop + row.frame.height - (scroll.frame.height - scroll.contentInsetBottom)
        guard topOffset < offset || bottomOffset > offset else { return }
        if let direction = highlightDirection {
            let previousHeight = previous.flatMap { view.element(id: $0)?.frame.height } ?? 0
            view.scroll(scroll, toOffset: direction > 0 ? topOffset - previousHeight : bottomOffset + previousHeight, animated: false)
            return
        }
        if topOffset < offset {
            view.scroll(scroll, toOffset: topOffset, animated: false)
        } else {
            view.scroll(scroll, toOffset: min(topOffset, bottomOffset), animated: false)
        }
    }
}
