import Foundation
import InputDataUI
import LoomCore

private enum ChatOpeningRows {
    static let document = try? LoomScreenSource.bundled(id: "chat.history.opening-rows", bundle: .module).bundledDocument()

    static func start(_ handler: String, _ arguments: [Value]) -> LoomRuntime? {
        guard let document else { return nil }
        let runtime = LoomRuntime(document: document, trust: .app)
        return runtime.handle(handler, arguments) ? runtime : nil
    }
}

func chatInitialCenteredRows<Item>(count: Int, anchor: Int, viewportHeight: CGFloat, hasInnerId: Bool, focusesWholeRow: Bool, relativeOffset: CGFloat,
                                   makeItem: (Int) -> Item, height: (Item) -> CGFloat) -> (range: Range<Int>, items: [Item]) {
    precondition(anchor >= 0 && anchor < count)
    let anchorItem = makeItem(anchor)
    let anchorHeight = height(anchorItem)
    let focus: Value = .record(["inner": .bool(hasInnerId), "whole": .bool(focusesWholeRow), "offset": .double(Double(relativeOffset))])
    guard let selection = ChatOpeningRows.start("center", [.int(count), .int(anchor), .double(Double(viewportHeight)), .double(Double(anchorHeight)), focus]) else {
        return (anchor ..< anchor + 1, [anchorItem])
    }

    var lower = anchor
    var upper = anchor + 1
    var before: [Item] = []
    var after: [Item] = []
    while let index = selection.value(of: "nextRow")?.asInt, index >= 0, index < count,
          index == lower - 1 || index == upper {
        let item = makeItem(index)
        if index < anchor {
            before.append(item)
            lower = index
        } else {
            after.append(item)
            upper = index + 1
        }
        guard selection.handle("centeredRow", [.double(Double(height(item)))]) else { break }
    }
    return (lower ..< upper, before.reversed() + [anchorItem] + after)
}

func chatUnreadOpeningAnchorIndex(divider: Int, previous: Int, available: CGFloat, height: (Int) -> CGFloat) -> Int {
    guard let selection = ChatOpeningRows.start("unread", [.int(divider), .int(previous), .double(Double(available))]) else { return divider }
    var expected = divider
    while let index = selection.value(of: "nextRow")?.asInt, index >= 0, index == expected {
        guard selection.handle("unreadRow", [.double(Double(height(index)))]) else { break }
        expected -= 1
    }
    return selection.value(of: "openingAnchor")?.asInt ?? divider
}
