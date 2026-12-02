import AppKit
import XCTest
import TGUIKit
import LoomUI
@testable import ChatUI

final class ChatCompactTextLayoutTests: XCTestCase {
    private static let corpus: [String] = [
        "Hi",
        "Hello world, this is a long plain message that wraps over several lines in the bubble",
        "Short\nwith a newline\n\nand an empty line",
        "averyveryverylongwordwithoutanybreakopportunityatallthatmustbreakbycharacters",
        "Пример текста на русском языке, который тоже переносится на несколько строк",
        "Mixed 123 numbers, punctuation!? and (brackets) — dashes… ellipsis",
        "Emoji 😀 in the 👍🏽 middle of text 🇺🇦 flags",
        "   leading and trailing spaces   ",
        "Tabs\tand\tmore\ttabs"
    ]

    private static let widths: [CGFloat] = [60, 120, 213, 320, 480]

    private func offMain<T>(_ body: @escaping () -> T) -> T {
        var result: T?
        let done = expectation(description: "off main")
        DispatchQueue.global().async {
            result = body()
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        return result!
    }

    private func ranges(_ lines: [CTLine]) -> [NSRange] {
        lines.map { let range = CTLineGetStringRange($0); return NSRange(location: range.location, length: range.length) }
    }

    func testTextSystemLineBreakingMatchesTextViewLayout() throws {
        for string in Self.corpus {
            for width in Self.widths {
                let text = NSAttributedString(string: string, attributes: [.font: NSFont.normal(.text), .foregroundColor: NSColor.black])
                let legacy = TextViewLayout(text)
                legacy.measure(width: width)
                let expected = try XCTUnwrap(ChatLoomTextBubble.hostLayout(legacy, drawingSize: legacy.layoutSize, paletteIdentity: 1, families: []))
                let compact = try XCTUnwrap(offMain { ChatCompactTextLayout.body(text, maxWidth: width) })
                let label = "\(string.prefix(16)) @\(width)"
                XCTAssertEqual(ranges(compact.lines), ranges(expected.lines), label)
                XCTAssertEqual(compact.origins, expected.origins, label)
                XCTAssertEqual(compact.size, expected.size, label)
                XCTAssertEqual(compact.size, legacy.layoutSize, label)
                XCTAssertEqual(compact.lineHeight, expected.lineHeight, label)
            }
        }
    }
}
