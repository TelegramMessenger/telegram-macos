import Colors
import DocumentXPC
import Foundation
import InstantPageCore
import TelegramCore
import TelegramMediaResources
import XCTest
@testable import InstantPageRendering

@available(macOS 12.0, *)
final class MarkdownArticleTests: XCTestCase {
    private typealias Component = DocumentMarkdownText.Component
    private typealias Part = (text: String, components: [Component], inline: DocumentMarkdownText.InlineStyle, link: String?, image: String?, alternate: String?)

    private let url = URL(fileURLWithPath: "/tmp/guide.md")
    private let paragraph = Component(identity: 1, kind: 0)

    private func part(_ text: String, _ components: [Component], _ inline: DocumentMarkdownText.InlineStyle = [], link: String? = nil, image: String? = nil, alternate: String? = nil) -> Part {
        (text, components, inline, link, image, alternate)
    }

    private func markdown(_ parts: [Part]) -> DocumentMarkdownText {
        var location = 0
        let runs = parts.map { part -> DocumentMarkdownText.Run in
            defer { location += part.text.utf16.count }
            return .init(location: location, length: part.text.utf16.count, components: part.components, inline: part.inline.rawValue, link: part.link, image: part.image, alternate: part.alternate)
        }
        return DocumentMarkdownText(text: parts.map(\.text).joined(), runs: runs)
    }

    private func read(_ markdown: DocumentMarkdownText, formulas: [DocumentPreparedMarkdown.Formula] = [], link: ((String) -> String?)? = nil) -> MarkdownArticle? {
        DocumentWire.encode(DocumentPreparedMarkdown(markdown: markdown, formulas: formulas)).flatMap { DocumentMarkdownArticle(message: $0) }
            .flatMap { MarkdownArticle.read($0, documentURL: url, link: link) }
    }

    private func article(_ parts: [Part], formulas: [DocumentPreparedMarkdown.Formula] = [], link: ((String) -> String?)? = nil) -> InstantPage? {
        read(markdown(parts), formulas: formulas, link: link)?.page
    }

    private func blocks(_ parts: [Part]) -> [InstantPageBlock]? { article(parts)?.blocks }

    private func formula(_ index: Int, block: Bool = false, size: CGSize?) -> DocumentPreparedMarkdown.Formula {
        let raster = size.map { DocumentFormulaRaster(image: DocumentImagePreview(data: Data(repeating: UInt8(index), count: 8 * index), width: 2, height: index, size: $0), fontSize: 20, ascent: 3, descent: 1) }
        return .init(placeholder: "TGMDMATH\(index)TGMD", latex: "x^\(index)", block: block, raster: raster)
    }

    private func cell(_ text: RichText, header: Bool = false, _ alignment: TableHorizontalAlignment = .left) -> InstantPageTableCell {
        InstantPageTableCell(text: text, header: header, alignment: alignment, verticalAlignment: .top, colspan: 1, rowspan: 1)
    }

    func testHeadingsKeepTheirLevelAndGetAnchors() {
        let parts = (1 ... 6).map { part("Part \($0)", [Component(identity: $0, kind: 1, value: $0)]) }
        XCTAssertEqual(blocks(parts), [
            .anchor("part-1"), .title(.plain("Part 1")), .anchor("part-2"), .header(.plain("Part 2")),
            .anchor("part-3"), .heading(text: .plain("Part 3"), level: 3), .anchor("part-4"), .heading(text: .plain("Part 4"), level: 4),
            .anchor("part-5"), .heading(text: .plain("Part 5"), level: 5), .anchor("part-6"), .heading(text: .plain("Part 6"), level: 6),
        ])
    }

    func testInlineStylesNestInOneOrder() {
        XCTAssertEqual(blocks([
            part("a", [paragraph], [.stronglyEmphasized, .emphasized]), part("b", [paragraph], .strikethrough), part("c", [paragraph], .code),
            part(" ", [paragraph], .softBreak), part("x", [paragraph], .lineBreak), part("d", [paragraph]),
        ]), [.paragraph(.concat([.italic(.bold(.plain("a"))), .strikethrough(.plain("b")), .fixed(.plain("c")), .plain(" \nd")]))])
    }

    func testAllowedTagsStyleTheTextAndABreakSwallowsTheSoftBreak() {
        XCTAssertEqual(blocks([
            part("<mark>", [paragraph], .inlineHTML), part("a", [paragraph]), part("<SUB>", [paragraph], .inlineHTML), part("b", [paragraph]),
            part("</mark>", [paragraph], .inlineHTML), part("c", [paragraph]), part("</sub>", [paragraph], .inlineHTML),
            part("<br>", [paragraph], .inlineHTML), part(" ", [paragraph], .softBreak), part("d", [paragraph]), part("<i>", [paragraph], .inlineHTML),
        ]), [.paragraph(.concat([.marked(.plain("a")), .subscript(.marked(.plain("b"))), .subscript(.plain("c")), .plain("\nd<i>")]))])
    }

    func testEveryAllowedTagHasItsOwnStyleAndEveryFormOfABreakIsOneLine() {
        func styled(_ tag: String) -> [InstantPageBlock]? { blocks([part("<\(tag)>", [paragraph], .inlineHTML), part("a", [paragraph]), part("</\(tag)>", [paragraph], .inlineHTML), part("b", [paragraph])]) }
        for (tag, style) in [("u", RichText.underline), ("sub", RichText.subscript), ("sup", RichText.superscript), ("mark", RichText.marked)] as [(String, (RichText) -> RichText)] {
            XCTAssertEqual(styled(tag), [.paragraph(.concat([style(.plain("a")), .plain("b")]))], tag)
        }
        for tag in ["<br>", "<br/>", "<br />", " <BR/> "] {
            XCTAssertEqual(blocks([part("a", [paragraph]), part(tag, [paragraph], .inlineHTML), part(" ", [paragraph], .softBreak), part("b", [paragraph])]), [.paragraph(.plain("a\nb"))], tag)
        }
    }

    func testTheLastNewlineOfCodeIsDroppedEvenWhenTwoRunsHoldIt() {
        let code = Component(identity: 1, kind: 5)
        func text(_ runs: [String]) -> [InstantPageBlock]? { blocks(runs.enumerated().map { part($1, [code], $0 == 0 ? [] : .code) } + [part("end", [Component(identity: 2, kind: 0)])]) }
        let end = InstantPageBlock.paragraph(.plain("end"))
        XCTAssertEqual(text(["a\r", "\n"]), [.preformatted(text: .plain("a"), language: nil), end])
        XCTAssertEqual(text(["a\r\r", "\n"]), [.preformatted(text: .plain("a\r"), language: nil), end])
        XCTAssertEqual(text(["a", "\n"]), [.preformatted(text: .plain("a"), language: nil), end])
        XCTAssertEqual(text(["a\r", "b\n"]), [.preformatted(text: .concat([.plain("a\r"), .fixed(.plain("b"))]), language: nil), end])
        XCTAssertEqual(text(["\r", "\n"]), [end])
    }

    func testListsKeepNumbersNestingAndTasks() {
        func item(_ list: Int, _ kind: Int, _ id: Int, _ ordinal: Int) -> [Component] { [Component(identity: id + 100, kind: 0), Component(identity: id, kind: 4, value: ordinal), Component(identity: list, kind: kind)] }
        let nested = [Component(identity: 120, kind: 0), Component(identity: 21, kind: 4, value: 1), Component(identity: 20, kind: 3)]
        XCTAssertEqual(blocks([part("three", item(1, 2, 2, 3)), part("four", item(1, 2, 3, 4)), part("inner", nested + item(1, 2, 3, 4).dropFirst())]), [
            .list(items: [.text(.plain("three"), "3", nil), .blocks([.paragraph(.plain("four")), .list(items: [.text(.plain("inner"), nil, nil)], ordered: false)], "4", nil)], ordered: true),
        ])
        XCTAssertEqual(blocks([part("[ ] open", item(1, 3, 2, 1)), part("[X] done", item(1, 3, 3, 2)), part("[ ]", item(1, 3, 4, 3)), part("[]byte", item(1, 3, 5, 4))]), [
            .list(items: [.text(.plain("open"), markdownTaskListUncheckedNumber, false), .text(.plain("done"), markdownTaskListCheckedNumber, true),
                          .text(.plain(" "), markdownTaskListUncheckedNumber, false), .text(.plain("[]byte"), nil, nil)], ordered: false),
        ])
    }

    func testQuotesRulesAndCode() {
        let quote = Component(identity: 1, kind: 6)
        XCTAssertEqual(blocks([
            part("said", [Component(identity: 2, kind: 0), quote]), part("-", [Component(identity: 3, kind: 7)]),
            part("let a\r\n", [Component(identity: 4, kind: 5, hint: " Swift ")]), part("\n", [Component(identity: 5, kind: 5)]), part("b\n\n", [Component(identity: 6, kind: 5, hint: " ")]),
        ]), [
            .blockQuote(blocks: [.paragraph(.plain("said"))], caption: .empty, collapsed: nil), .divider,
            .preformatted(text: .plain("let a"), language: "swift"), .preformatted(text: .plain("b\n"), language: nil),
        ])
    }

    func testTablesFillMissingCellsAndKeepAlignment() {
        let table = Component(identity: 1, kind: 8, columns: [0, 1, 2])
        func row(_ id: Int, _ column: Int, header: Bool = false) -> [Component] { [Component(identity: id * 10 + column, kind: 11, value: column), Component(identity: id, kind: header ? 9 : 10, value: header ? 0 : id), table] }
        XCTAssertEqual(blocks([part("h", row(2, 0, header: true)), part("i", row(2, 2, header: true)), part("[x] a", row(3, 1))]), [
            .table(title: .empty, rows: [
                InstantPageTableRow(cells: [cell(.plain("h"), header: true), cell(.empty, header: true, .center), cell(.plain("i"), header: true, .right)]),
                InstantPageTableRow(cells: [cell(.empty), cell(.plain("\u{2611} a"), .center), cell(.empty, .right)]),
            ], bordered: true, striped: false, compact: false),
        ])
    }

    func testLinksPassTheFilterAndRefusedOnesBecomeWords() {
        let parts = [part("a", [paragraph], link: "https://example.com/a"), part("b", [paragraph], link: "tg://resolve?domain=b"), part("c", [paragraph], link: "https://blocked.example"), part("d", [paragraph])]
        XCTAssertEqual(article(parts, link: { $0.contains("blocked") ? nil : $0 == "https://example.com/a" ? "shown" : $0 })?.blocks, [.paragraph(.concat([
            .url(text: .plain("a"), url: "shown", webpageId: nil), .url(text: .plain("b"), url: "tg://resolve?domain=b", webpageId: nil), .plain("cd"),
        ]))])
        XCTAssertEqual(article(parts, link: { _ in nil })?.blocks, [.paragraph(.plain("abcd"))])
        XCTAssertNil(article([part("b", [paragraph], link: "file:///tmp/guide.md#intro")]))
    }

    func testDocumentsWithPicturesAreRefused() {
        for image in ["https://example.com/a.png", "data:image/png;base64,aGVsbG8="] { XCTAssertNil(article([part("a", [paragraph]), part("\u{fffc}", [paragraph], image: image)])) }
    }

    func testFormulasAreDrawnOnceAndFallBackToTheirText() throws {
        let id = EngineMedia.Id(namespace: Namespaces.Media.LocalImage, id: 1), second = EngineMedia.Id(namespace: Namespaces.Media.LocalImage, id: 2)
        let inline = RichText.image(id: id, dimensions: PixelDimensions(width: 11, height: 5))
        let page = try XCTUnwrap(article([
            part("🦆 TGMDMATH1TGMD, TGMDMATH1TGMD TGMDMATH9TGMD", [paragraph]), part("TGMDMATH2TGMD", [Component(identity: 2, kind: 0)]), part("TGMDMATH3TGMD", [Component(identity: 3, kind: 0)]),
        ], formulas: [formula(1, size: CGSize(width: 10.2, height: 5)), formula(2, block: true, size: CGSize(width: 20, height: 5)), formula(3, block: true, size: nil), formula(4, size: CGSize(width: 1, height: 5))]))
        XCTAssertEqual(page.blocks, [
            .paragraph(.concat([.plain("🦆 "), inline, .plain(", "), inline, .plain(" TGMDMATH9TGMD")])),
            .image(id: second, caption: InstantPageCaption(text: .empty, credit: .empty), url: nil, webpageId: nil, spoiler: false), .paragraph(.plain("x^3")),
        ])
        XCTAssertEqual(page.media.count, 2)
        for (id, latex, width) in [(id, "x^1", 10.2), (second, "x^2", 20)] {
            let media = try XCTUnwrap(page.media[id]?._asMedia() as? InstantPageFormulaMedia)
            XCTAssertEqual(media.latex, latex)
            XCTAssertEqual(try XCTUnwrap(media.attachment(fontSize: 20, textColor: PlatformColor(red: 0, green: 0, blue: 0))).rendered.size.width, width * 1.12, accuracy: 0.001)
        }
    }

    func testLimitsRefuseTheWholeArticle() {
        func listed(_ depth: Int) -> [Component] { [Component(identity: 1, kind: 0)] + (0 ..< depth).flatMap { [Component(identity: $0 * 2 + 2, kind: 4, value: 1), Component(identity: $0 * 2 + 3, kind: 3)] } }
        XCTAssertNotNil(blocks([part("a", listed(42))]))
        XCTAssertNil(blocks([part("a", listed(43))]))
        let drawn = { (count: Int) in self.article((1 ... count).map { self.part("TGMDMATH\($0)TGMD", [Component(identity: $0, kind: 0)]) }, formulas: (1 ... count).map { self.formula($0, size: CGSize(width: 1, height: 5)) }) }
        XCTAssertEqual(drawn(100)?.media.count, 100)
        XCTAssertNil(drawn(101))
        let tags = { (count: Int) in (0 ..< count).map { _ in self.part("<u>", [self.paragraph], .inlineHTML) } + [self.part("a", [self.paragraph])] }
        XCTAssertNotNil(article(tags(32)))
        XCTAssertNil(article(tags(33)))
        let paragraphs = { (count: Int) in (0 ..< count).map { self.part("a", [Component(identity: $0 + 1, kind: 0)]) } }
        XCTAssertEqual(article(paragraphs(5000))?.blocks.count, 5000)
        XCTAssertNil(article(paragraphs(5001)))
        XCTAssertNil(article([]))
        XCTAssertNil(article([part("a", [Component(identity: 1, kind: 99)])]))
    }

    func testRightToLeftTextKeepsItsOrderAroundLinksAndNumbers() {
        XCTAssertEqual(blocks([
            part("\u{645}\u{631}\u{62d}\u{628}\u{627} ", [paragraph]), part("\u{628}\u{643}", [paragraph], .stronglyEmphasized, link: "https://example.com/%D9%85"), part(" 42!", [paragraph]),
            part("\u{5e9}\u{5dc}\u{5d5}\u{5dd} \u{5e2}\u{5d5}\u{5dc}\u{5dd}", [Component(identity: 2, kind: 1, value: 2)]),
        ]), [
            .paragraph(.concat([.plain("\u{645}\u{631}\u{62d}\u{628}\u{627} "), .url(text: .bold(.plain("\u{628}\u{643}")), url: "https://example.com/%D9%85", webpageId: nil), .plain(" 42!")])),
            .anchor("\u{5e9}\u{5dc}\u{5d5}\u{5dd}-\u{5e2}\u{5d5}\u{5dc}\u{5dd}"), .header(.plain("\u{5e9}\u{5dc}\u{5d5}\u{5dd} \u{5e2}\u{5d5}\u{5dc}\u{5dd}")),
        ])
    }

    func testLargeTablesStopAtTheLimits() {
        func table(rows: Int, columns: Int) -> [Part] {
            let table = Component(identity: 1, kind: 8, columns: Array(repeating: 0, count: columns))
            return (0 ..< rows).flatMap { row in (0 ..< columns).map { column in
                self.part("a", [Component(identity: 1000 + row * columns + column, kind: 11, value: column), Component(identity: 2 + row, kind: row == 0 ? 9 : 10, value: row), table])
            } }
        }
        guard case let .table(_, rows, _, _, _)? = blocks(table(rows: 62, columns: 32))?.first else { return XCTFail("no table") }
        XCTAssertEqual(rows.map(\.cells.count), Array(repeating: 32, count: 62))
        XCTAssertNil(blocks(table(rows: 63, columns: 32)))
        XCTAssertNotNil(blocks(table(rows: 200, columns: 10)))
        XCTAssertNil(blocks(table(rows: 201, columns: 10)))
    }

    func testRecordsWithBrokenRangesAreRefused() {
        func page(_ text: String, _ ranges: [(Int, Int)]) -> InstantPage? {
            let runs = ranges.map { DocumentMarkdownText.Run(location: $0.0, length: $0.1, components: [paragraph], inline: 0, link: nil, image: nil, alternate: nil) }
            return read(DocumentMarkdownText(text: text, runs: runs))?.page
        }
        XCTAssertEqual(page("ab", [(0, 1), (1, 1)])?.blocks, [.paragraph(.plain("ab"))])
        for ranges in [[(0, 1)], [(0, 3)], [(1, 1)], [(0, 2), (1, 1)], [(0, Int.max)], [(0, -1), (0, 2)]] { XCTAssertNil(page("ab", ranges)) }
        XCTAssertNil(page("\u{1f986}", [(0, 1), (1, 1)]))
    }

    func testTheWebpageTakesItsTitleFromTheHeadingOrTheFile() throws {
        func webpage(_ parts: [Part], _ name: String?) throws -> TelegramMediaWebpageLoadedContent? {
            let file = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: 7), partialReference: nil, resource: LocalFileMediaResource(fileId: 1), previewRepresentations: [], videoThumbnails: [],
                                         immediateThumbnailData: nil, mimeType: "text/markdown", size: nil, attributes: name.map { [.FileName(fileName: $0)] } ?? [], alternativeRepresentations: [])
            let page = try XCTUnwrap(read(markdown(parts))).webpage(file: file, fileURL: url)
            XCTAssertEqual(page.webpageId, EngineMedia.Id(namespace: Namespaces.Media.LocalWebpage, id: file.fileId.id))
            guard case let .Loaded(content) = page.content else { return nil }
            return content
        }
        let list = [Component(identity: 5, kind: 0), Component(identity: 4, kind: 4, value: 1), Component(identity: 3, kind: 3)]
        let titled = try webpage([part("Title", [Component(identity: 1, kind: 1, value: 1)]), part("item", list)], "notes.md")
        XCTAssertEqual([titled?.title, titled?.text, titled?.url], ["Title", "item", url.absoluteString])
        XCTAssertEqual(try webpage([part("text", [paragraph])], "notes.md")?.title, "notes")
        XCTAssertEqual(try webpage([part("text", [paragraph])], nil)?.title, "guide")
    }

    func testEachMarkdownFileHasItsOwnPageId() {
        let ids = [1, 2, 1].map { MarkdownArticle.webpageId(fileId: EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: $0)) }
        XCTAssertNotEqual(ids[0], ids[1])
        XCTAssertEqual(ids[0], ids[2])
        XCTAssertEqual(ids[0].namespace, Namespaces.Media.LocalWebpage)
    }

    private func anchors(_ headings: [String]) -> [String] {
        (blocks(headings.enumerated().map { part($1, [Component(identity: $0 + 1, kind: 1, value: 2)]) }) ?? []).compactMap { if case let .anchor(name) = $0 { return name } else { return nil } }
    }

    func testAnchorsKeepTheLettersOfTheHeading() {
        XCTAssertEqual(anchors(["Настройка", "Ёлка", "Café", "Über uns", "日本語", "हिन्दी"]).map { Array($0.unicodeScalars) },
                       ["настройка", "ёлка", "café", "über-uns", "日本語", "हिन्दी"].map { Array($0.unicodeScalars) })
    }

    func testAnchorsReplaceEverySpaceAndDropPunctuation() {
        XCTAssertEqual(anchors(["Build & Run", "my_function()", "Q&A", "What's new?", "v1.2 — beta", "pre-release", "C++"]),
                       ["build--run", "my_function", "qa", "whats-new", "v12--beta", "pre-release", "c"])
        XCTAssertEqual(anchors(["🚀 Getting started", "🚀", "..."]), ["-getting-started"])
    }

    func testRepeatedHeadingsStayUnique() {
        XCTAssertEqual(anchors(["Usage", "Usage", "Usage"]), ["usage", "usage-1", "usage-2"])
        XCTAssertEqual(anchors(["Step", "Step 1", "Step", "Step"]), ["step", "step-1", "step-2", "step-3"])
        XCTAssertEqual(anchors(["Step", "Step", "Step 1"]), ["step", "step-1", "step-1-1"])
    }

    func testACheckboxReplacesOnlyAStandaloneMarker() {
        let place = [Component(identity: 3, kind: 11), Component(identity: 2, kind: 10, value: 1), Component(identity: 1, kind: 8, columns: [0])]
        func words(_ runs: [(String, DocumentMarkdownText.InlineStyle)], link: String? = nil) -> RichText? {
            guard case let .table(_, rows, _, _, _)? = article(runs.map { part($0.0, place, $0.1, link: link) }, link: { _ in nil })?.blocks.first else { return nil }
            return rows.first?.cells.first?.text
        }
        XCTAssertEqual(words([("[]", [])]), .plain("\u{2610}"))
        XCTAssertEqual(words([("[x] done", [])]), .plain("\u{2611} done"))
        XCTAssertEqual(words([("[x] done", [])], link: "https://blocked.example"), .plain("\u{2611} done"))
        XCTAssertEqual(words([("[ ] ", []), ("todo", .stronglyEmphasized)]), .concat([.plain("\u{2610} "), .bold(.plain("todo"))]))
        XCTAssertEqual(words([("[]byte", [])]), .plain("[]byte"))
        XCTAssertEqual(words([("[X]-axis", [])]), .plain("[X]-axis"))
        XCTAssertEqual(words([("[]", []), ("Node", .emphasized)]), .concat([.plain("[]"), .italic(.plain("Node"))]))
    }

    func testAMarkerLeavesTheStyleOfTheRestOfTheItem() {
        let item = [Component(identity: 3, kind: 0), Component(identity: 2, kind: 4, value: 1), Component(identity: 1, kind: 3)]
        XCTAssertEqual(blocks([part("[ ] one", item, .stronglyEmphasized, link: "https://example.com")]), [
            .list(items: [.text(.url(text: .bold(.plain("one")), url: "https://example.com", webpageId: nil), markdownTaskListUncheckedNumber, false)], ordered: false),
        ])
    }
}
