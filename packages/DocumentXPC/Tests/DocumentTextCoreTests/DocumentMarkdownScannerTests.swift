import DocumentRecords
@testable import DocumentTextCore
import TelegramRust
import XCTest

final class DocumentMarkdownScannerTests: XCTestCase {
    func testLockdownAnswerOverTheByteLimitIsNotCopied() {
        let text = Array("[a](".utf8)
        XCTAssertNil(DocumentLockdownMarkdown.bytes(telegram_document_text_inline(0, text, text.count), maximum: 8))
        XCTAssertEqual(DocumentLockdownMarkdown.bytes(telegram_document_text_inline(0, text, text.count), maximum: 9)?.count, 9)
    }

    func testSlowHTMLTakesAboutAsLongAsOrdinary() {
        func work(_ html: String) -> Double {
            let start = clock()
            XCTAssertLessThan(DocumentMarkdownText.withoutRawHTML(text: html, runs: [.init(location: 0, length: html.utf16.count, components: [], inline: DocumentMarkdownText.blockHTMLIntent, link: nil, image: nil, alternate: nil)])?.runs.count ?? Int.max, 20_000)
            return Double(clock() - start)
        }
        let length = 200_000
        let ordinary = "<p><a href=\"https://example.org\"><b>Some</b></a> words &amp; more</p>\n"
        let expected = work(String(repeating: ordinary, count: length / ordinary.count))
        for (start, part, end) in [("<div>", "<a''", "'>'"), ("<div>", "<a\"'\"", "'>'"), ("<pre>", "\n", "a</pre>"), ("<pre>a", "\n", "</pre>"), ("", "<p>" + String(repeating: "あ", count: 13) + "</p>", "")] {
            XCTAssertLessThan(work(start + String(repeating: part, count: length / part.count) + end), expected * 50, start + part.debugDescription)
        }
    }

    func testChatLinkThatMayStillCloseWaitsWhileTextArrives() throws {
        for (text, arriving, whole) in [("a](tg://user?id=42 b", 0, 1), ("a](tg://user?id=42 b)", 1, 1), ("a](tg://user?id=42 b](tg://user?id=43 c", 0, 2), ("a](tg://user?id=42 b) ](tg://user?id=43 c", 1, 2)] {
            XCTAssertEqual(try XCTUnwrap(DocumentInlineMarkdownParser.parse(data: Data(text.utf8), arriving: true)).entities.count, arriving, text)
            XCTAssertEqual(try XCTUnwrap(DocumentInlineMarkdownParser.parse(data: Data(text.utf8), arriving: false)).entities.count, whole, text)
        }
    }

    func testPreparedSourceHandlesPreflightAndMathWithoutRegressions() throws {
        let plain = "# Title\n\nParagraph without math.\n\n- a\n- b\n"
        let plainLF = try XCTUnwrap(markdownPreparedSource(data: Data(plain.utf8)))
        let plainCRLF = try XCTUnwrap(markdownPreparedSource(data: Data(plain.replacingOccurrences(of: "\n", with: "\r\n").utf8)))
        XCTAssertEqual(plainLF.text, plain)
        XCTAssertEqual(plainCRLF.text, plain)
        XCTAssertTrue(plainLF.formulasByPlaceholder.isEmpty)

        let mixed = "Plain\n$a^2 + b^2$ and \\(x + 1\\)\n```\n$ignored$\n```\n$$\n\\sum x\n$$\n"
        let prepared = try XCTUnwrap(markdownPreparedSource(data: Data(mixed.utf8)))
        XCTAssertEqual(prepared.formulasByPlaceholder.count, 3)
        XCTAssertTrue(prepared.text.contains("$ignored$"))
    }
}
