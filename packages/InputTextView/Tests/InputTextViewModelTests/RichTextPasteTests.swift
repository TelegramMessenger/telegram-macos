import Colors
import Foundation
import InputView
import LoomCore
import LoomUI
import RichTextPasteCore
import XCTest
@testable import InputTextView

final class RichTextPasteTests: XCTestCase {
    func testStripsSelfReferentialLinkAndKeepsLabeledLink() {
        let paste = RichTextPaste(runs: [.init(text: "https://example.com", link: "https://example.com/"), .init(text: " and "), .init(text: "click", link: "https://telegram.org")])
        XCTAssertTrue(paste.attachments.isEmpty)
        XCTAssertEqual(paste.state.attributes, [.url(24 ..< 29, "https://telegram.org")])
    }

    func testDistinctUnicodeLinksSurvivePasteAndSendPreparation() {
        let first = "https://example.org/café", second = "https://example.org/cafe\u{301}"
        let paste = RichTextPaste(runs: [.init(text: "😀", link: first), .init(text: "b", link: second)]).state
        let storage = paste.storageText(fontSize: 13, textColor: .black, accentTextColor: .accent, spoilersRevealed: false)
        let restored = Updated_ChatTextInputState(storage: storage)
        let sent = restored.textInputState().subInputState(from: NSRange(location: 0, length: restored.length))
        let overlap = Updated_ChatTextInputState(string: "😀b", attributes: [.url(0 ..< 3, first), .url(2 ..< 3, second)])
        for attributes in [paste.attributes, restored.attributes, sent.attributes, overlap.attributes] {
            XCTAssertEqual(attributes.map(\.range), [0 ..< 2, 2 ..< 3])
            for (attribute, expected) in zip(attributes, [first, second]) {
                guard case let .url(_, target) = attribute else { return XCTFail("Expected a link") }
                XCTAssertEqual(Array(target.utf8), Array(expected.utf8))
            }
        }
        XCTAssertNotEqual(TextInputTextUrlAttribute(url: first), TextInputTextUrlAttribute(url: second))
        XCTAssertEqual(TextInputTextUrlAttribute(url: first), TextInputTextUrlAttribute(url: first))
    }

    func testKeepsTabsFollowedByZero() {
        XCTAssertEqual(RichTextPaste(text: "a\t0\t0\n\t0x01").state.string, "a\t0\t0\n\t0x01")
    }

    func testKeepsStrikethroughAndUnderlineOutsideLinks() {
        let single = 1
        let paste = RichTextPaste(runs: [.init(text: "gone", strikethrough: single), .init(text: " "), .init(text: "under", underline: single), .init(text: " "), .init(text: "link", link: "https://telegram.org", underline: single), .init(text: "i", isItalic: true), .init(text: "code", isMonospaced: true)])
        XCTAssertEqual(paste.state.attributes.sorted { $0.range.lowerBound < $1.range.lowerBound }, [.strikethrough(0 ..< 4), .underline(5 ..< 10), .url(11 ..< 15, "https://telegram.org"), .italic(15 ..< 16), .code(16 ..< 20)])
    }

    func testTrimsNewlinesAndKeepsAttachmentsInOrder() {
        let first = PastedTextAttachment(data: Data([1]), filename: "first.png")
        let second = PastedTextAttachment(data: Data([2]), filename: "second.png")
        let paste = RichTextPaste(runs: [.init(text: "\r\n\n"), .init(text: "\u{fffc}", attachment: first), .init(text: "text", isBold: true), .init(text: "\u{fffc}", attachment: second), .init(text: "\n\u{2029}\n")])
        XCTAssertEqual(paste.state.string, "\u{fffc}text\u{fffc}")
        XCTAssertEqual(paste.state.attributes, [.bold(1 ..< 5)])
        XCTAssertEqual(paste.attachments, [first, second])
    }
}
