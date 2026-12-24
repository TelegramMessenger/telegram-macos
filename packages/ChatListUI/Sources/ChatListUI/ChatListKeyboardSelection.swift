import Foundation
import LoomUI

extension ChatListKeyboardSelection {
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
