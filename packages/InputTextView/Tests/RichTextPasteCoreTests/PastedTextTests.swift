import XCTest
import RichTextPasteCore

final class PastedTextTests: XCTestCase {
    func testRunsReachRustAndItsAnswerComesBack() {
        let first = PastedTextAttachment(data: Data([1]), filename: "a.png"), second = PastedTextAttachment(data: Data([2]), filename: "b.png")
        let url = "https://telegram.org/x"
        let pasted = PastedText(runs: [
            .init(text: "a", isBold: true, underline: 0, strikethrough: 0), .init(text: "b", isItalic: true), .init(text: "c", isMonospaced: true),
            .init(text: "d", underline: 9, strikethrough: 1), .init(text: "e", link: url), .init(text: "\u{fffc}", attachment: first), .init(text: "\u{fffc}", attachment: second),
        ])
        XCTAssertEqual(pasted.text, "abcde\u{fffc}\u{fffc}")
        XCTAssertEqual(pasted.styles, [.bold(0 ..< 1), .italic(1 ..< 2), .code(2 ..< 3), .strikethrough(3 ..< 4), .underline(3 ..< 4), .url(4 ..< 5, url)])
        XCTAssertEqual(pasted.attachments, [first, second])
    }
}
