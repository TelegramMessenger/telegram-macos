import InstantPageRendering
import LoomCore
import Postbox
import TelegramCore
import XCTest
@testable import InstantPageUI

final class InstantPageTaskListTests: XCTestCase {
    private func built(ordered: Bool) -> InstantPageSource {
        let items: [InstantPageListItem] = [
            .text(.plain("shipped"), "\u{001f}tg-md-task:checked", true),
            .text(.plain("pending"), "\u{001f}tg-md-task:unchecked", nil)
        ]
        let page = InstantPage(blocks: [.list(items: items, ordered: ordered)], media: [:], isComplete: true, rtl: false, url: "", views: nil)
        return InstantPageSource(page: page, webPage: TelegramMediaWebpage(webpageId: MediaId(namespace: 0, id: 0), content: .Pending(0, nil)))
    }

    func testTaskItemsKeepTheirStateInsteadOfAMarker() {
        for ordered in [false, true] {
            let source = built(ordered: ordered)
            let checked: [Value?] = source.blocks.map { block in
                if case let .record(record) = block { return record["checked"] }
                return nil
            }
            XCTAssertEqual(checked, [.bool(true), .bool(false)])
            XCTAssertEqual(source.lists, [.list(ordered ? [.null, .null] : [])])
        }
    }
}
