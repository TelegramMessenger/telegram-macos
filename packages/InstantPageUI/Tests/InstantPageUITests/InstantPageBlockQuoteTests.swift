import InstantPageRendering
import LoomCore
import Postbox
import TelegramCore
import XCTest
@testable import InstantPageUI

final class InstantPageBlockQuoteTests: XCTestCase {
    private func builtBlocks(quoting quoteBlocks: [InstantPageBlock]) -> [LoomRecord] {
        let page = InstantPage(blocks: [.blockQuote(blocks: quoteBlocks, caption: .empty, collapsed: nil)], media: [:], isComplete: true, rtl: false, url: "", views: nil)
        let source = InstantPageSource(page: page, webPage: TelegramMediaWebpage(webpageId: MediaId(namespace: 0, id: 0), content: .Pending(0, nil)))
        return source.blocks.compactMap { block in
            if case let .record(record) = block { return record }
            return nil
        }
    }

    func testListAndNestedQuoteInsideQuoteAreKept() {
        let blocks = builtBlocks(quoting: [
            .paragraph(.plain("Steps:")),
            .list(items: [.text(.plain("first"), nil, nil), .text(.plain("second"), nil, nil)], ordered: false),
            .blockQuote(blocks: [.paragraph(.plain("nested"))], caption: .empty, collapsed: nil)
        ])
        XCTAssertEqual(blocks.map { $0["kind"]?.asString }, ["text", "item", "item", "quote"])
        XCTAssertEqual(blocks.map { $0["path"]?.asList?.count }, [1, 1, 1, 1])
    }

    func testTextOnlyQuoteStaysOneBlock() {
        let blocks = builtBlocks(quoting: [.paragraph(.plain("one")), .paragraph(.plain("two"))])
        XCTAssertEqual(blocks.map { $0["kind"]?.asString }, ["quote"])
    }
}
