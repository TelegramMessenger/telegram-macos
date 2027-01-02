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

    func testChatLinkThatMayStillCloseWaitsWhileTextArrives() throws {
        for (text, arriving, whole) in [("a](tg://user?id=42 b", 0, 1), ("a](tg://user?id=42 b)", 1, 1), ("a](tg://user?id=42 b](tg://user?id=43 c", 0, 2), ("a](tg://user?id=42 b) ](tg://user?id=43 c", 1, 2)] {
            XCTAssertEqual(try XCTUnwrap(DocumentInlineMarkdownParser.parse(data: Data(text.utf8), arriving: true)).entities.count, arriving, text)
            XCTAssertEqual(try XCTUnwrap(DocumentInlineMarkdownParser.parse(data: Data(text.utf8), arriving: false)).entities.count, whole, text)
        }
    }
}
