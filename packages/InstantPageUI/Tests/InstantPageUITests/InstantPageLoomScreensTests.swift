import XCTest
import InstantPageDocument
import LoomCore
import PlatformServices
import TelegramCore
@testable import InstantPageRendering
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
        let runtime = try LoomRustSession(document: Document(data: Data(contentsOf: url), limits: .bundled), environment: DefaultEnvironment(), initialState: ["doc": .record(doc)], lazy: false, trust: .app)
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

    func testFormulasInTextAndReadyColorsOfCodeReachTheDocument() {
        let helpers = HeadlessIsolatedHelpers(), platform = Platform.current, ready = expectation(description: "colors")
        helpers.handle("CodeHighlightService") { _, answer in answer(.reply(Data([2, 0, 0, 0, 3, 0, 0, 0, 25, 0, 0, 0]))) }
        Platform.install(Platform.headless(isolatedHelpers: helpers))
        defer { Platform.install(platform) }
        CodeSyntax.syntax(code: "a let", language: "swift", theme: SyntaxterTheme(colors: [:])) { _ in ready.fulfill() }
        wait(for: [ready], timeout: 3)
        let encoder = EnginePostboxEncoder(), id = EngineMedia.Id(namespace: 1, id: 1)
        encoder.encodeString("x^2", forKey: "latex")
        let formula = InstantPageFormulaMedia(decoder: EnginePostboxDecoder(buffer: EngineMemoryBuffer(data: encoder.makeData())))
        let blocks: [InstantPageBlock] = [
            .paragraph(.image(id: id, dimensions: PixelDimensions(width: 1, height: 1))),
            .preformatted(text: .plain("a let"), language: "Swift"),
        ]
        let page = InstantPage(blocks: blocks, media: [id: EngineMedia(formula)], isComplete: true, rtl: false, url: "", views: nil)
        let rows = InstantPageSource(page: page, webPage: TelegramMediaWebpage(webpageId: id, content: .Pending(0, nil))).blocks.map(\.asRecord)
        XCTAssertEqual(rows[0]?["runs"], .list([.record(["text": "x^2"])]))
        XCTAssertEqual(rows[1]?["syntax"], .list([.record(["offset": 2, "length": 3, "kind": "keyword"])]))
    }

    func testEveryCellOfALaidOutTableShowsItsOwnText() {
        func cell(_ text: String, _ rows: Int32) -> InstantPageTableCell {
            InstantPageTableCell(text: .plain(text), header: false, alignment: .left, verticalAlignment: .top, colspan: 1, rowspan: rows)
        }
        let rows = [InstantPageTableRow(cells: [cell("tall", 2), cell("first", 1)]), InstantPageTableRow(cells: [cell("last", 1)])]
        let table = InstantPageBlock.table(title: .empty, rows: rows, bordered: true, striped: false, compact: false)
        let page = InstantPage(blocks: [table], media: [:], isComplete: true, rtl: false, url: "", views: nil)
        let webPage = TelegramMediaWebpage(webpageId: EngineMedia.Id(namespace: 0, id: 0), content: .Pending(0, nil))
        let source = InstantPageSource(page: page, webPage: webPage)
        let theme = instantPageThemeForType(.light, settings: .defaultSettings)
        let layout = source.layout(.list([.record(["id": "block_0", "width": 320.0])]), theme: theme)
        let cells = layout.asRecord?["block_0"]?.asRecord?["cells"]?.asList?.map { $0.asRecord?["runs"] }
        XCTAssertEqual(cells, ["first", "tall", "last"].map { .list([.record(["text": .string($0)])]) })
    }
}
