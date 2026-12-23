import InstantPageRendering
import LoomCore
import LoomUI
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

    func testQuoteBarLeavesOutTheSpaceAroundTheQuote() throws {
        let page = InstantPage(blocks: [
            .paragraph(.plain("before")),
            .blockQuote(blocks: [
                .paragraph(.plain("quoted")),
                .blockQuote(blocks: [
                    .paragraph(.plain("nested")),
                    .list(items: [.text(.plain("item"), nil, nil)], ordered: false)
                ], caption: .empty, collapsed: nil)
            ], caption: .empty, collapsed: nil)
        ], media: [:], isComplete: true, rtl: false, url: "", views: nil)
        let source = InstantPageSource(page: page, webPage: TelegramMediaWebpage(webpageId: MediaId(namespace: 0, id: 0), content: .Pending(0, nil)))
        let doc = source.document(theme: instantPageThemeForType(.light, settings: .defaultSettings), ring: .black)
        let url = try XCTUnwrap(Bundle.module.url(forResource: "instantPage.article", withExtension: "loomb", subdirectory: "Loom"))
        let view = try LoomView(document: Document(data: Data(contentsOf: url), limits: .bundled), environment: DefaultEnvironment(), initialState: ["doc": .record(LoomRecord(doc))], frame: NSRect(x: 0, y: 0, width: 600, height: 800), trust: .app)
        view.updateNow()
        let ids = source.blocks.compactMap { $0.asRecord?["id"]?.asString }
        XCTAssertEqual(ids.count, 4)
        let rows = try ids.dropFirst().map { try view.absoluteFrame(XCTUnwrap(view.element(id: $0))) }
        let bars = try ids.dropFirst().map { try view.absoluteFrame(XCTUnwrap(view.element(id: "\($0)_bar"))) }
        XCTAssertNil(view.element(id: "\(ids[0])_bar"))
        XCTAssertEqual(bars.map(\.minY), [rows[0].minY + 27, rows[1].minY, rows[2].minY])
        XCTAssertEqual(bars.map(\.maxY), [rows[0].maxY, rows[1].maxY, rows[2].maxY - 25])
        XCTAssertEqual(bars[0].maxY, bars[1].minY)
        XCTAssertEqual(bars[1].maxY, bars[2].minY)
    }
}
