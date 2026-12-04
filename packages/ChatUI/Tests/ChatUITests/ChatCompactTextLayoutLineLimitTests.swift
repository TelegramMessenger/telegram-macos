import XCTest
import AppKit
@testable import ChatUI

final class ChatCompactTextLayoutLineLimitTests: XCTestCase {
    private let text = NSAttributedString(string: String(repeating: "Sponsored message text that wraps. ", count: 40),
                                          attributes: [.font: NSFont.systemFont(ofSize: 13)])

    func testLineLimitTruncatesLastLine() throws {
        let full = try XCTUnwrap(ChatCompactTextLayout.body(text, maxWidth: 240))
        XCTAssertGreaterThan(full.lines.count, 10)
        let limited = try XCTUnwrap(ChatCompactTextLayout.body(text, maxWidth: 240, maxLines: 10))
        XCTAssertEqual(limited.lines.count, 10)
        let last = try XCTUnwrap(limited.lines.last)
        XCTAssertLessThanOrEqual(CGFloat(CTLineGetTypographicBounds(last, nil, nil, nil)), 240.5)
        XCTAssertLessThan(limited.size.height, full.size.height)
    }

    func testLineLimitKeepsShortText() throws {
        let short = NSAttributedString(string: "Short", attributes: [.font: NSFont.systemFont(ofSize: 13)])
        let limited = try XCTUnwrap(ChatCompactTextLayout.body(short, maxWidth: 240, maxLines: 1))
        XCTAssertEqual(limited.lines.count, 1)
    }
}
