import RichTextEditorCore
import RichTextEditorViews
import TelegramCore
import XCTest
@testable import ChatInputPanel

final class ArticleContentTests: XCTestCase {
    private func page(_ blocks: [InstantPageBlock]) -> InstantPage {
        InstantPage(blocks: blocks, media: [:], isComplete: true, rtl: false, url: "", views: nil)
    }

    private func reopened(_ blocks: [InstantPageBlock]) -> [InstantPageBlock]? {
        let (outgoing, media) = richTextOutgoing(from: page(blocks))
        guard case let .rich(page) = composeRichMessage(from: outgoing, media: media) else { return nil }
        return page.blocks
    }

    private func reopened(_ text: String, _ entities: [MessageTextEntity]) -> ComposedRichMessage {
        composeRichMessage(from: outgoingBlocks(fromSelection: richTextDocument(text: text, entities: entities).blocks), media: [:])
    }

    private func assertKept(_ text: String, _ entities: [MessageTextEntity], as expected: [MessageTextEntity]? = nil, line: UInt = #line) {
        guard case let .plain(result, found) = reopened(text, entities) else { return XCTFail("\(text) is no plain text", line: line) }
        XCTAssertEqual(result, text, line: line)
        XCTAssertEqual(found.sorted { ($0.range.lowerBound, "\($0.type)") < ($1.range.lowerBound, "\($1.type)") }, expected ?? entities, line: line)
    }

    private func quote(_ range: Range<Int>, collapsed: Bool = false) -> MessageTextEntity {
        MessageTextEntity(range: range, type: .BlockQuote(isCollapsed: collapsed))
    }

    func testQuotesOfATextStayQuotes() {
        assertKept("Look:\nquoted line\nmy answer", [quote(6 ..< 17), MessageTextEntity(range: 18 ..< 20, type: .Bold)])
        assertKept("all of it\nis quoted", [quote(0 ..< 19, collapsed: true)])
        assertKept("a\nb\n\nc", [quote(0 ..< 1), quote(2 ..< 3, collapsed: true)])
        assertKept("one\nbold\ntwo", [quote(0 ..< 8), MessageTextEntity(range: 4 ..< 8, type: .Bold)])
        assertKept("a\ncode\nb", [quote(0 ..< 1), MessageTextEntity(range: 2 ..< 6, type: .Pre(language: "swift")), quote(7 ..< 8)])
        assertKept("\na\n\ncode\n\nb\n\nc", [quote(1 ..< 2), MessageTextEntity(range: 4 ..< 8, type: .Pre(language: nil)), quote(10 ..< 11), quote(13 ..< 14)])
        assertKept("a\nb", [quote(0 ..< 2)], as: [quote(0 ..< 1)])
        assertKept("a\n\nb", [quote(1 ..< 2)], as: [])
        assertKept("a\n\nb", [quote(0 ..< 2)], as: [quote(0 ..< 1)])
        assertKept("\na", [quote(0 ..< 2)], as: [quote(1 ..< 2)])
    }

    func testCodeInsideAQuoteStaysThere() throws {
        let entities = [quote(3 ..< 11), MessageTextEntity(range: 5 ..< 9, type: .Pre(language: "swift")), MessageTextEntity(range: 10 ..< 11, type: .Bold)]
        assertKept("Hi\nq\ncode\nz\nme", entities)
        let document = richTextDocument(text: "Hi\nq\ncode\nz\nme", entities: entities)
        let secret = try XCTUnwrap(secretChatRichTextFallback(from: outgoingBlocks(fromSelection: document.blocks)))
        XCTAssertEqual(secret.text, "Hi\nq\ncode\nz\nme")
        XCTAssertEqual(Set(secret.entities.map { "\($0.range)" }), ["3..<11", "5..<9", "10..<11"])
    }

    func testFormulasOnALineOfTheirOwnStay() {
        let formula = InstantPageBlock.formula(latex: "a^2+b^2=c^2")
        for blocks in [
            [formula],
            [.paragraph(.plain("Theorem")), formula, .paragraph(.plain("QED"))],
            [.blockQuote(blocks: [.paragraph(.plain("see")), formula], caption: .empty, collapsed: false)],
            [.paragraph(.concat([.plain("x is "), .formula(latex: "y")]))],
        ] {
            XCTAssertTrue(richTextOutgoingHasContent(richTextOutgoing(from: page(blocks)).blocks))
            XCTAssertEqual(reopened(blocks), blocks)
        }
        XCTAssertEqual(reopened([.list(items: [.blocks([.paragraph(.plain("one")), formula], nil, nil)], ordered: true)]),
                       [.list(items: [.text(.plain("one"), nil, nil), .text(.formula(latex: "a^2+b^2=c^2"), nil, nil)], ordered: true)])
    }

    func testTheContentOfACollapsibleSectionStays() {
        let map = InstantPageBlock.map(latitude: 1, longitude: 2, zoom: 15, dimensions: PixelDimensions(width: 640, height: 320), caption: InstantPageCaption(text: .plain("here"), credit: .empty))
        let missing = InstantPageBlock.image(id: EngineMedia.Id(namespace: 0, id: 1), caption: .init(text: .empty, credit: .empty), url: nil, webpageId: nil, spoiler: true)
        XCTAssertEqual(reopened([.collage(items: [missing], caption: .init(text: .empty, credit: .empty)), map]), [map])
        let details = InstantPageBlock.details(title: .plain("Q1"), blocks: [
            .paragraph(.plain("Answer")), map, .details(title: .empty, blocks: [.formula(latex: "x")], expanded: true),
        ], expanded: false)
        XCTAssertEqual(reopened([.heading(text: .plain("FAQ"), level: 1), details]),
                       [.heading(text: .plain("FAQ"), level: 1), .paragraph(.bold(.plain("Q1"))), .paragraph(.plain("Answer")), map, .formula(latex: "x")])
        XCTAssertEqual(richTextDocument(from: page([.blockQuote(blocks: [.details(title: .plain("Q"), blocks: [.paragraph(.plain("A"))], expanded: true)], caption: .empty, collapsed: nil)])).plainLines, ["Q", "A"])
    }

    func testTheAuthorOfAQuoteStays() {
        let quoted = InstantPageBlock.blockQuote(blocks: [.paragraph(.plain("Know thyself"))], caption: .bold(.plain("Socrates")), collapsed: false)
        guard case let .plain(text, entities) = composeRichMessage(from: richTextOutgoing(from: page([quoted])).blocks, media: [:]) else { return XCTFail("a quote alone is a plain text") }
        XCTAssertEqual(text, "Know thyself\nSocrates")
        XCTAssertEqual(Set(entities.map { "\($0.range)" }), ["0..<21", "13..<21"])
    }

    func testHiddenFormulasAndEmojiStayHidden() {
        for hidden in [RichText.formula(latex: "x"), .textCustomEmoji(fileId: 7, alt: "🧪")] {
            let blocks: [InstantPageBlock] = [.heading(text: .plain("Quiz"), level: 1), .paragraph(.textSpoiler(text: hidden))]
            XCTAssertEqual(reopened(blocks), blocks)
        }
        assertKept("is 🧪", [MessageTextEntity(range: 3 ..< 5, type: .CustomEmoji(stickerPack: nil, fileId: 7)), MessageTextEntity(range: 3 ..< 5, type: .Spoiler)])
    }

    func testThePlainCopyHasWordsForEveryPart() {
        let button = InstantPageButton(text: .concat([.plain("Open "), .textCustomEmoji(fileId: 7, alt: "🧪"), .formula(latex: "x")]), action: .url("https://telegram.org"), color: nil)
        let text = richTextPlainPreview(from: page([
            .heading(text: .concat([.plain("Area "), .textCustomEmoji(fileId: 7, alt: "🧪")]), level: 2),
            .formula(latex: "S = r^2"),
            .pullQuote(text: .plain("Know thyself"), caption: .plain("Socrates")),
            .paragraph(.textButton(button)),
            .buttonRow(alignment: .left, buttons: [button, button]),
        ])).text
        XCTAssertEqual(text, "Area 🧪\nS = r^2\nKnow thyself\nSocrates\nOpen 🧪x\nOpen 🧪x Open 🧪x")
    }

    func testAnArticleSentWithoutItsLayoutKeepsEveryMark() {
        let secret = RichText.concat([.textCustomEmoji(fileId: 7, alt: "🧪"), .plain(" is "), .textSpoiler(text: .bold(.plain("48213")))])
        let link = RichText.textSpoiler(text: .url(text: .plain("door"), url: "https://telegram.org", webpageId: nil))
        let code = InstantPageBlock.preformatted(text: .concat([.plain("🧪 "), .textSpoiler(text: .plain("48213"))]), language: nil)
        XCTAssertEqual(richTextPlainPreview(from: page([code])).entities, [MessageTextEntity(range: 3 ..< 8, type: .Spoiler)])
        let cells = [RichText.plain("🧪"), secret, .textSpoiler(text: .fixed(.plain("77")))].map {
            InstantPageTableCell(text: $0, header: false, alignment: .left, verticalAlignment: .top, colspan: 1, rowspan: 1)
        }
        let plain = richTextPlainPreview(from: page([
            .heading(text: .italic(.plain("Area 👩‍🚀")), level: 2),
            .list(items: [.text(secret, nil, nil), .blocks([.paragraph(link), .list(items: [.text(secret, nil, true)], ordered: true)], nil, nil)], ordered: false),
            .paragraph(.empty),
            .blockQuote(blocks: [.paragraph(.plain("👩‍🚀")), .paragraph(link)], caption: .empty, collapsed: false),
            code,
            .table(title: .empty, rows: [InstantPageTableRow(cells: cells)], bordered: true, striped: false, compact: false),
        ]))
        XCTAssertEqual(plain.text, "Area 👩‍🚀\n🧪 is 48213\ndoor\n🧪 is 48213\n\n👩‍🚀\ndoor\n🧪 48213\n🧪\t🧪 is 48213\t77")
        func words(_ type: MessageTextEntityType) -> [String] {
            plain.entities.filter { $0.type == type }.sorted { $0.range.lowerBound < $1.range.lowerBound }.map { (plain.text as NSString).substring(with: NSRange($0.range)) }
        }
        XCTAssertEqual(words(.Spoiler), ["48213", "door", "48213", "door", "48213", "48213", "77"])
        XCTAssertEqual(words(.Bold), ["48213", "48213", "48213"])
        XCTAssertEqual(words(.Italic), ["Area 👩‍🚀"])
        XCTAssertEqual(words(.TextUrl(url: "https://telegram.org")), ["door", "door"])
        XCTAssertEqual(words(.BlockQuote(isCollapsed: false)), ["👩‍🚀\ndoor"])
        XCTAssertEqual(words(.CustomEmoji(stickerPack: nil, fileId: 7)), ["🧪", "🧪", "🧪"])
        XCTAssertEqual(words(.Code) + words(.Pre(language: nil)), [])
    }
}

private extension Document {
    var plainLines: [String] {
        func lines(_ blocks: [Block]) -> [String] {
            blocks.flatMap { block -> [String] in
                switch block {
                case let .paragraph(paragraph): return [paragraph.text]
                case let .blockQuote(quote): return lines(quote.children)
                default: return []
                }
            }
        }
        return lines(blocks)
    }
}
