import InputDataUI
import Foundation
import LoomApp

extension ChatListKeyboardSelection {
    static func move<Row>(
        rows: [String], selected: String?, direction: Int, wraps: Bool, in view: (any LoomPageView)?, topInset: CGFloat, select: (String) -> Row?
    ) -> Row? {
        for key in target(rows: rows, selected: selected, direction: direction, wraps: wraps) {
            guard let row = select(key) else { continue }
            if let view { reveal(key, in: view, topInset: topInset) }
            return row
        }
        return nil
    }

    static func reveal(_ key: String, in view: any LoomPageView, topInset: CGFloat, highlightDirection: Int? = nil, previous: String? = nil) {
        view.revealRow(key, within: ChatListLoomBody.rowScope, topInset: topInset, direction: highlightDirection, previous: previous)
    }
}
