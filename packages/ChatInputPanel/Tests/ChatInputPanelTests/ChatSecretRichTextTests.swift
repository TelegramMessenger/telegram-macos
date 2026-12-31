import XCTest
import TelegramCore
import RichTextEditorCore
import RichTextEditorViews
@testable import ChatInputPanel

final class ChatSecretRichTextTests: XCTestCase {
    private func paragraph(_ runs: [TextRun], style: ParagraphStyleName = .body) -> RichTextOutgoingBlock {
        .paragraph(ParagraphBlock(id: .generate(), style: style, runs: runs))
    }

    private func greeting(_ style: ParagraphStyleName, attributes: CharacterAttributes) -> [RichTextOutgoingBlock] {
        [paragraph([TextRun(text: "🧪 "), TextRun(text: "Hello", attributes: attributes)], style: style)]
    }

    func testEntityOnlyCompositionKeepsItsNormalSendRoute() {
        let blocks = greeting(.body, attributes: .init(bold: true, italic: true, underline: true, strikethrough: true, link: "https://telegram.org", spoiler: true))
        guard case let .plain(text, entities) = composeRichMessage(from: blocks, media: [:]) else {
            return XCTFail("Entity-only formatting must use text and entities")
        }
        XCTAssertEqual(text, "🧪 Hello")
        XCTAssertEqual(entities.count, 6)
        XCTAssertTrue(entities.allSatisfy { $0.range == 3..<8 })
    }

    func testHeadingFallbackKeepsInlineFormattingAndCloudRichRoute() throws {
        let blocks = greeting(.heading1, attributes: .init(bold: true, link: "https://telegram.org"))
        guard case .rich = composeRichMessage(from: blocks, media: [:]) else {
            return XCTFail("A cloud heading must keep its rich page")
        }
        let fallback = try XCTUnwrap(secretChatRichTextFallback(from: blocks))
        XCTAssertEqual(fallback.text, "🧪 Hello")
        XCTAssertEqual(Set(fallback.entities.map(\.range)), [3..<8])
        XCTAssertTrue(fallback.entities.contains { $0.type == .Bold })
        XCTAssertTrue(fallback.entities.contains { $0.type == .TextUrl(url: "https://telegram.org") })
    }

    func testNestedQuoteAndCodeUseSupportedEntities() throws {
        let nested = TextRun(text: "nested", attributes: .init(italic: true))
        let quote: RichTextOutgoingBlock = .blockQuote(children: [
            .blockQuote(children: [paragraph([nested])], collapsed: false),
            .code(CodeBlock(id: .generate(), language: "swift", runs: [TextRun(text: "example()")]))
        ], collapsed: false)
        let code: RichTextOutgoingBlock = .code(CodeBlock(id: .generate(), language: "swift", runs: [TextRun(text: "done()")]))
        let fallback = try XCTUnwrap(secretChatRichTextFallback(from: [quote, code]))
        XCTAssertEqual(fallback.text, "nested\nexample()\ndone()")
        XCTAssertTrue(fallback.entities.contains(.init(range: 0..<6, type: .Italic)))
        XCTAssertTrue(fallback.entities.contains(.init(range: 0..<16, type: .BlockQuote(isCollapsed: false))))
        XCTAssertTrue(fallback.entities.contains(.init(range: 17..<23, type: .Pre(language: "swift"))))
    }

    func testFormulaAndMediaCaptionKeepTheirText() throws {
        let caption = TextRun(text: "Caption", attributes: .init(bold: true))
        let fallback = try XCTUnwrap(secretChatRichTextFallback(from: [
            paragraph([TextRun(text: "\u{FFFC}", attributes: .init(formula: "x^2"))]),
            .media(kind: "image", mediaID: "fixture", caption: [caption], spoiler: false)
        ]))
        XCTAssertEqual(fallback.text, "x^2\nCaption")
        XCTAssertEqual(fallback.entities, [MessageTextEntity(range: 4..<11, type: .Bold)])
    }

    func testPriceRangesStayTextWhileFormulasAreExtracted() {
        for (text, formulas) in [
            ("$5-$10", []), ("$5/$8", []), ("$5-$10 or $x$", ["x"]), ("$x$", ["x"]), ("$E=mc^2$", ["E=mc^2"]), ("$x$ be", ["x"]), ("$x$-axis", ["x"]), ("$x$一", ["x"]), ("3$\\times$3", ["\\times"])
        ] as [(String, [String])] {
            guard case let .paragraph(result)? = extractingAIFormulas([.paragraph(ParagraphBlock(id: .generate(), runs: [TextRun(text: text)]))]).first else { return XCTFail(text) }
            XCTAssertEqual(result.runs.compactMap(\.attributes.formula), formulas, text)
            if formulas.isEmpty { XCTAssertEqual(result.text, text) }
        }
    }

    func testMediaOnlyAndBlankDraftHaveNoSendableFallback() {
        XCTAssertNil(secretChatRichTextFallback(from: [
            .media(kind: "image", mediaID: "fixture", caption: [], spoiler: false)
        ]))
        XCTAssertNil(secretChatRichTextFallback(from: [paragraph([TextRun(text: " \n ")])]))
    }

    func testRichSpoilerWrapsStylesAndLinks() throws {
        for link in [nil, "https://telegram.org"] as [String?] {
            let blocks = [paragraph([TextRun(text: "Secret", attributes: .init(bold: true, link: link, spoiler: true))])]
            let page = try XCTUnwrap(richTextInstantPage(from: blocks, media: [:]))
            let inner: RichText = .bold(.plain("Secret"))
            let expected: RichText = link.map { .url(text: inner, url: $0, webpageId: nil) } ?? inner
            XCTAssertEqual(page.blocks, [.paragraph(.textSpoiler(text: expected))])
        }
    }

    func testOrdinaryTextStaysVisible() throws {
        let blocks = [paragraph([TextRun(text: "Visible")])]
        let page = try XCTUnwrap(richTextInstantPage(from: blocks, media: [:]))
        XCTAssertEqual(page.blocks, [.paragraph(.plain("Visible"))])
    }
}
