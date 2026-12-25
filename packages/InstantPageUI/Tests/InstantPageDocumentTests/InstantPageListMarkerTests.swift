import XCTest
import LoomCore
import Postbox
import TelegramCore
@testable import InstantPageDocument

final class InstantPageListMarkerTests: XCTestCase {
    func testListItemHoldingBlocksKeepsItsMarker() {
        let page = InstantPage(blocks: [
            .list(items: [
                .text(.plain("one"), nil, nil),
                .blocks([.paragraph(.plain("two")), .list(items: [.text(.plain("nested"), nil, nil)], ordered: false)], nil, nil),
                .blocks([.preformatted(text: .plain("code"), language: nil)], nil, nil)
            ], ordered: true)
        ], media: [:], isComplete: true, rtl: false, url: "", views: nil)
        let source = InstantPageSource(page: page, webPage: TelegramMediaWebpage(webpageId: MediaId(namespace: 0, id: 0), content: .Pending(0, nil)))
        XCTAssertEqual(source.blocks.map { $0.asRecord?["kind"]?.asString }, ["item", "item", "item", "item", "code"])
        XCTAssertEqual(source.blocks.map { $0.asRecord?["list"] }, [0, 0, 1, 0, nil])
        XCTAssertEqual(source.blocks.map { $0.asRecord?["item"] }, [0, 1, 0, 2, nil])
        XCTAssertEqual(source.blocks.map { $0.asRecord?["continued"] }, [nil, true, nil, true, nil])
    }
}
