import TelegramCore
import XCTest
@testable import InstantPageDocument

final class InstantPageBlockQuoteTests: XCTestCase {
    private func builtBlocks(quoting quoteBlocks: [InstantPageBlock]) -> InstantPageSource {
        let page = InstantPage(blocks: [.blockQuote(blocks: quoteBlocks, caption: .empty, collapsed: nil)], media: [:], isComplete: true, rtl: false, url: "", views: nil)
        return InstantPageSource(page: page, webPage: TelegramMediaWebpage(webpageId: EngineMedia.Id(namespace: 0, id: 0), content: .Pending(0, nil)))
    }

    func testListAndNestedQuoteInsideQuoteAreKept() {
        let blocks = builtBlocks(quoting: [
            .paragraph(.plain("Steps:")),
            .list(items: [.text(.plain("first"), nil, nil), .text(.plain("second"), nil, nil)], ordered: false),
            .blockQuote(blocks: [.paragraph(.plain("nested"))], caption: .empty, collapsed: nil)
        ]).blocks.compactMap(\.asRecord)
        XCTAssertEqual(blocks.map { $0["kind"]?.asString }, ["text", "item", "item", "quote"])
        XCTAssertEqual(blocks.map { $0["path"]?.asList?.count }, [1, 1, 1, 1])
    }

    func testTextOnlyQuoteStaysOneBlock() {
        let blocks = builtBlocks(quoting: [.paragraph(.plain("one")), .paragraph(.plain("two"))]).blocks.compactMap(\.asRecord)
        XCTAssertEqual(blocks.map { $0["kind"]?.asString }, ["quote"])
    }
}
