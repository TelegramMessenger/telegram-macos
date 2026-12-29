import XCTest
import InputDataUI
import InstantPageDocument
import InstantPageRendering
import LoomCore
import TelegramCore
@testable import InstantPageUI

extension Value {
    var asRecord: LoomRecord? { if case let .record(record) = self { record } else { nil } }
}

final class InstantPageLoomScreensTests: XCTestCase {
    func testRawBlocksKeepTheirPlaceAndTheDocumentDerivesTheArticle() throws {
        let none = InstantPageCaption(text: .empty, credit: .empty)
        let page = InstantPage(blocks: [
            .title(.plain("Title")),
            .image(id: EngineMedia.Id(namespace: 0, id: 9), caption: none, url: nil, webpageId: nil, spoiler: false),
            .paragraph(.url(text: .plain("رابط"), url: "https://example.com/rtl", webpageId: EngineMedia.Id(namespace: 1, id: 7))),
            .details(title: .plain("Open"), blocks: [
                .details(title: .plain("Shut"), blocks: [.paragraph(.anchor(text: .plain("Hidden"), name: "deep"))], expanded: false),
                .list(items: [.text(.plain("Row"), nil, nil), .blocks([.blockQuote(blocks: [.paragraph(.plain("Quote"))], caption: .plain("Caption"), collapsed: nil)], nil, nil)], ordered: true),
            ], expanded: true),
        ], media: [:], isComplete: true, rtl: false, url: "https://example.com", views: nil)
        let source = InstantPageSource(page: page, webPage: TelegramMediaWebpage(webpageId: EngineMedia.Id(namespace: 0, id: 0), content: .Pending(0, nil)))
        XCTAssertEqual(source.blocks.map { $0.asRecord?["kind"]?.asString }, ["text", "text", "details", "details", "text", "item", "item", "quote"])
        XCTAssertEqual(source.blocks[1].asRecord?["upper"], "title")
        XCTAssertEqual(source.links["https://example.com/rtl"], "1:7")
        XCTAssertEqual(source.anchors["deep"], .record(["block": "block_4", "empty": false]))
        XCTAssertEqual(source.blocks[4].asRecord?["path"]?.asList?.map { $0.asRecord?["details"] }, [0, 1])

        let url = try XCTUnwrap(Bundle.module.url(forResource: "instantPage.article", withExtension: "loomb", subdirectory: "Loom"))
        let doc = source.document(theme: instantPageThemeForType(.light, settings: .defaultSettings), ring: .black)
        XCTAssertEqual(doc["partial"], true)
        let runtime = try LoomRustSession(document: Document(data: Data(contentsOf: url), limits: .bundled), environment: DefaultEnvironment(), initialState: ["doc": .record(LoomRecord(doc))], lazy: false, trust: .app)
        func texts() -> [String] {
            _ = runtime.flush()
            var result: [String] = []
            runtime.root.forEachDescendant { if $0.kind == .text { result.append(LoomSpans.plainText($0.style.spans)) } }
            return result.filter { !$0.isEmpty }
        }
        XCTAssertEqual(texts(), ["Title", "رابط", "Open", "Shut", "Row", " ", "Quote", "Caption"])
        runtime.handle("toggleDetails", [1, false])
        XCTAssertTrue(texts().contains("Hidden"))
        runtime.handle("toggleDetails", [0, true])
        XCTAssertEqual(texts(), ["Title", "رابط", "Open"])
    }
}
