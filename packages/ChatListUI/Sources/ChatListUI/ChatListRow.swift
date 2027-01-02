import Foundation

public class ChatListRow {
    public let entryId: UIChatListEntryId
    private let rowHeight: CGFloat

    init(stableId: UIChatListEntryId, height: CGFloat = 60) {
        self.entryId = stableId
        self.rowHeight = height
    }

    public var height: CGFloat {
        return rowHeight
    }

    final func makeSize(_: CGFloat) {}
}
