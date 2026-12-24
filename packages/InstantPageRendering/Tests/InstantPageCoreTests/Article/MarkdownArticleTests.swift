import DocumentRecords
import Foundation
import Postbox
import TelegramCore
import TelegramMediaResources
import XCTest
@testable import InstantPageCore

final class MarkdownArticleTests: XCTestCase {
    private typealias Component = DocumentMarkdownText.Component
    private typealias Part = (text: String, components: [Component], inline: DocumentMarkdownText.InlineStyle, link: String?, image: String?, alternate: String?)

    private let url = URL(fileURLWithPath: "/tmp/guide.md")
    private let paragraph = Component(identity: 1, kind: 0)
    private let drawn = TelegramMediaImage(imageId: MediaId(namespace: 0, id: 0), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])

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

    private func article(_ parts: [Part], formulas: [MarkdownFormulaDescriptor] = [], stored: @escaping (Data) -> Void = { _ in }, size: @escaping (Data) -> CGSize? = { _ in nil }, link: ((String) -> String?)? = nil) -> InstantPage? {
        markdownArticle(from: markdown(parts), formulas: formulas, documentURL: url, images: MarkdownArticleImages(store: { stored($1) }, size: size), link: link)
    }

    private func blocks(_ parts: [Part]) -> [InstantPageBlock]? { article(parts)?.blocks }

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

    func testALinkedImageInsideTextKeepsItsLink() {
        let image = RichText.image(id: MediaId(namespace: Namespaces.Media.CloudImage, id: 1), dimensions: PixelDimensions(width: 18, height: 18))
        XCTAssertEqual(blocks([part("see ", [paragraph]), part("\u{fffc}", [paragraph], link: "https://example.com", image: "https://example.com/a.png")]), [
            .paragraph(.concat([.plain("see "), .url(text: image, url: "https://example.com", webpageId: nil)])),
        ])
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

    func testLinksPassTheFilterAndAnchorsStayInTheDocument() {
        let parts = [part("a", [paragraph], link: "https://example.com/a"), part("b", [paragraph], link: "file:///tmp/guide.md#intro"), part("c", [paragraph], link: "https://blocked.example")]
        XCTAssertEqual(article(parts, link: { $0.contains("blocked") ? nil : $0 })?.blocks, [.paragraph(.concat([
            .url(text: .plain("a"), url: "https://example.com/a", webpageId: nil), .url(text: .plain("b"), url: "#intro", webpageId: nil), .plain("c"),
        ]))])
        XCTAssertEqual(article([parts[1]], link: { $0 == "#intro" ? nil : $0 })?.blocks, [.paragraph(.plain("b"))])
        XCTAssertEqual(article([parts[0]], link: { _ in "shown" })?.blocks, [.paragraph(.url(text: .plain("a"), url: "shown", webpageId: nil))])
    }

    func testImagesStandAloneOrInsideText() throws {
        let page = try XCTUnwrap(article([
            part("\u{fffc}", [paragraph], link: "https://example.com", image: "//example.com/a.png", alternate: "cat"),
            part("see ", [Component(identity: 2, kind: 0)]), part("\u{fffc}", [Component(identity: 2, kind: 0)], image: "https://example.com/b.png"),
            part("\u{fffc}", [Component(identity: 3, kind: 0)], image: "ftp://example.com/c.png"),
        ]))
        let first = MediaId(namespace: Namespaces.Media.CloudImage, id: 1), second = MediaId(namespace: Namespaces.Media.CloudImage, id: 2)
        XCTAssertEqual(page.blocks, [
            .image(id: first, caption: InstantPageCaption(text: .plain("cat"), credit: .empty), url: "https://example.com", webpageId: nil, spoiler: false),
            .paragraph(.concat([.plain("see "), .image(id: second, dimensions: PixelDimensions(width: 18, height: 18))])), .paragraph(.plain("\u{fffc}")),
        ])
        let resources = [first, second].map { ((page.media[$0]?._asMedia() as? TelegramMediaImage)?.representations.first?.resource as? InstantPageExternalMediaResource)?.url }
        XCTAssertEqual(resources, ["https://example.com/a.png", "https://example.com/b.png"])
    }

    func testDataImagesAreMeasuredBoundedAndStored() throws {
        var stored: [Data] = []
        func page(_ image: String, _ size: CGSize?) -> InstantPage? { article([part("\u{fffc}", [paragraph], image: image)], stored: { stored.append($0) }, size: { _ in size }) }
        let id = MediaId(namespace: Namespaces.Media.LocalImage, id: 1)
        let good = try XCTUnwrap(page("data:image/png;base64,aGVsbG8=", CGSize(width: 4000, height: 3000)))
        XCTAssertEqual(good.blocks, [.image(id: id, caption: InstantPageCaption(text: .empty, credit: .empty), url: nil, webpageId: nil, spoiler: false)])
        XCTAssertEqual((good.media[id]?._asMedia() as? TelegramMediaImage)?.representations.first?.dimensions, PixelDimensions(width: 4000, height: 3000))
        XCTAssertEqual(page("data:text/plain,a%20b", CGSize(width: 1, height: 1))?.media.count, 1)
        XCTAssertEqual(stored, [Data("hello".utf8), Data("a b".utf8)])
        XCTAssertEqual(page("data:image/png;base64,aGVsbG8=", CGSize(width: 4000, height: 3001))?.media.count, 0)
        XCTAssertEqual(page("data:image/png;base64,aGVsbG8=", nil)?.media.count, 0)
        XCTAssertEqual(stored.count, 2)
    }

    func testFormulasAreDrawnOnceAndFallBackToTheirText() {
        var draws = 0
        let image = drawn
        func formula(_ index: Int, block: Bool, drawn: Bool) -> MarkdownFormulaDescriptor {
            MarkdownFormulaDescriptor(placeholder: "TGMDMATH\(index)TGMD", latex: "x^\(index)", block: block) {
                draws += 1
                return drawn ? MarkdownFormulaDrawing(size: CGSize(width: 10.2, height: 5)) { _ in image } : nil
            }
        }
        let id = MediaId(namespace: Namespaces.Media.LocalImage, id: 1), second = MediaId(namespace: Namespaces.Media.LocalImage, id: 2)
        let inline = RichText.image(id: id, dimensions: PixelDimensions(width: 11, height: 5))
        let page = article([
            part("🦆 TGMDMATH1TGMD, TGMDMATH1TGMD TGMDMATH9TGMD", [paragraph]), part("TGMDMATH2TGMD", [Component(identity: 2, kind: 0)]), part("TGMDMATH3TGMD", [Component(identity: 3, kind: 0)]),
        ], formulas: [formula(1, block: false, drawn: true), formula(2, block: true, drawn: true), formula(3, block: true, drawn: false)])
        XCTAssertEqual(page?.blocks, [
            .paragraph(.concat([.plain("🦆 "), inline, .plain(", "), inline, .plain(" TGMDMATH9TGMD")])),
            .image(id: second, caption: InstantPageCaption(text: .empty, credit: .empty), url: nil, webpageId: nil, spoiler: false), .paragraph(.plain("x^3")),
        ])
        XCTAssertEqual(page?.media.count, 2)
        XCTAssertEqual(draws, 4)
    }

    func testLimitsRefuseTheWholeArticle() {
        func listed(_ depth: Int) -> [Component] { [Component(identity: 1, kind: 0)] + (0 ..< depth).flatMap { [Component(identity: $0 * 2 + 2, kind: 4, value: 1), Component(identity: $0 * 2 + 3, kind: 3)] } }
        XCTAssertNotNil(blocks([part("a", listed(42))]))
        XCTAssertNil(blocks([part("a", listed(43))]))
        let images = { (count: Int) in (0 ..< count).map { self.part("\u{fffc}", [Component(identity: $0 + 1, kind: 0)], image: "https://example.com/\($0)") } }
        XCTAssertEqual(article(images(100))?.media.count, 100)
        XCTAssertNil(article(images(101)))
        let local = part("\u{fffc}", [Component(identity: 101, kind: 0)], image: "data:text/plain,a")
        XCTAssertEqual(article(images(99) + [local], size: { _ in CGSize(width: 1, height: 1) })?.media.count, 100)
        XCTAssertNil(article(images(100) + [local], size: { _ in CGSize(width: 1, height: 1) }))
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
            return markdownArticle(from: DocumentMarkdownText(text: text, runs: runs), formulas: [], documentURL: url, images: MarkdownArticleImages(store: { _, _ in }, size: { _ in nil }))
        }
        XCTAssertEqual(page("ab", [(0, 1), (1, 1)])?.blocks, [.paragraph(.plain("ab"))])
        for ranges in [[(0, 1)], [(0, 3)], [(1, 1)], [(0, 2), (1, 1)], [(0, Int.max)], [(0, -1), (0, 2)]] { XCTAssertNil(page("ab", ranges)) }
        XCTAssertNil(page("\u{1f986}", [(0, 1), (1, 1)]))
    }

    func testTheWebpageTakesItsTitleFromTheHeadingOrTheFile() throws {
        func webpage(_ parts: [Part], _ name: String?) throws -> TelegramMediaWebpageLoadedContent? {
            let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 7), partialReference: nil, resource: LocalFileMediaResource(fileId: 1), previewRepresentations: [], videoThumbnails: [],
                                         immediateThumbnailData: nil, mimeType: "text/markdown", size: nil, attributes: name.map { [.FileName(fileName: $0)] } ?? [], alternativeRepresentations: [])
            let page = markdownWebpage(article: try XCTUnwrap(article(parts)), file: file, fileURL: url)
            XCTAssertEqual(page.webpageId, markdownWebpageId(fileId: file.fileId))
            guard case let .Loaded(content) = page.content else { return nil }
            return content
        }
        let list = [Component(identity: 5, kind: 0), Component(identity: 4, kind: 4, value: 1), Component(identity: 3, kind: 3)]
        let titled = try webpage([part("Title", [Component(identity: 1, kind: 1, value: 1)]), part("item", list)], "notes.md")
        XCTAssertEqual([titled?.title, titled?.text, titled?.url], ["Title", "item", url.absoluteString])
        XCTAssertEqual(try webpage([part("text", [paragraph])], "notes.md")?.title, "notes")
        XCTAssertEqual(try webpage([part("text", [paragraph])], nil)?.title, "guide")
    }
}
