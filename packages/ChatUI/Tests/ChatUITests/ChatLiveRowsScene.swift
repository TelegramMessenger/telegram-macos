import InputDataUI
import LoomTelegram
@testable import ChatUI

final class ChatLiveRowsScene: LoomListHost {
    let root: any LoomPageView
    init(_ view: any LoomPageView) { root = view }
    func rowLocation(key: Int) -> (index: Int, count: Int, id: String)? {
        let rows = root.renderedRows()
        return rows.first { $0.key == .int(key) }.map { ($0.index, rows.count, "m\(key)") }
    }

    static func document() throws -> Document {
        try LoomScreenSource.bundled(id: "chat.history.list.drawn", bundle: LoomChatRows.bundle).bundledDocument()
    }
}
