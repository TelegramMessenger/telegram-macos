import Foundation
import XCTest
@testable import InputView
@testable import ChatInputText

final class InputTextTokensTests: XCTestCase {
    private let token = NSRange(location: 5, length: 22)
    private lazy var tokens = [token, NSRange(location: 40, length: 20)]

    func testDeletingNextToATokenRemovesAllOfIt() {
        XCTAssertEqual(InputTextTokenRanges.edit(NSRange(location: 26, length: 1), tokens: tokens), token, "backspace right after a token")
        XCTAssertEqual(InputTextTokenRanges.edit(NSRange(location: 5, length: 1), tokens: tokens), token, "forward delete right before a token")
        XCTAssertEqual(InputTextTokenRanges.edit(NSRange(location: 4, length: 1), tokens: tokens), NSRange(location: 4, length: 1))
        XCTAssertEqual(InputTextTokenRanges.edit(NSRange(location: 27, length: 1), tokens: tokens), NSRange(location: 27, length: 1))
        XCTAssertEqual(InputTextTokenRanges.edit(NSRange(location: 20, length: 25), tokens: tokens), NSRange(location: 5, length: 55), "a selection over parts of two tokens takes both")
    }

    func testTypingNeverLandsInsideAToken() {
        XCTAssertEqual(InputTextTokenRanges.edit(NSRange(location: 10, length: 0), tokens: tokens), NSRange(location: 27, length: 0))
        XCTAssertEqual(InputTextTokenRanges.edit(NSRange(location: 5, length: 0), tokens: tokens), NSRange(location: 5, length: 0))
        XCTAssertEqual(InputTextTokenRanges.edit(NSRange(location: 27, length: 0), tokens: tokens), NSRange(location: 27, length: 0))
    }

    func testTheCaretSkipsOverATokenAsOneCharacter() {
        XCTAssertEqual(InputTextTokenRanges.selection(NSRange(location: 6, length: 0), from: NSRange(location: 5, length: 0), tokens: tokens), NSRange(location: 27, length: 0), "right arrow")
        XCTAssertEqual(InputTextTokenRanges.selection(NSRange(location: 26, length: 0), from: NSRange(location: 27, length: 0), tokens: tokens), NSRange(location: 5, length: 0), "left arrow")
        XCTAssertEqual(InputTextTokenRanges.selection(NSRange(location: 8, length: 0), from: NSRange(location: 8, length: 0), tokens: tokens), NSRange(location: 5, length: 0), "a click near the start")
        XCTAssertEqual(InputTextTokenRanges.selection(NSRange(location: 24, length: 0), from: NSRange(location: 24, length: 0), tokens: tokens), NSRange(location: 27, length: 0), "a click near the end")
        XCTAssertEqual(InputTextTokenRanges.selection(NSRange(location: 3, length: 4), from: NSRange(location: 3, length: 0), tokens: tokens), NSRange(location: 3, length: 24), "selecting into a token")
        XCTAssertEqual(InputTextTokenRanges.selection(NSRange(location: 30, length: 2), from: NSRange(location: 30, length: 0), tokens: tokens), NSRange(location: 30, length: 2))
    }

    func testOverlappingProposalsKeepTheEstablishedSelectionAndEditOrder() {
        let ranges = [NSRange(location: 40, length: 20), NSRange(location: 20, length: 22), NSRange(location: 5, length: 25)]
        XCTAssertEqual(InputTextTokenRanges.edit(NSRange(location: 28, length: 3), tokens: ranges),
                       NSRange(location: 5, length: 55))
        XCTAssertEqual(InputTextTokenRanges.selection(NSRange(location: 22, length: 0), from: NSRange(location: 23, length: 0), tokens: ranges),
                       NSRange(location: 20, length: 0))
        XCTAssertEqual(InputTextTokenRanges.selection(NSRange(location: NSNotFound, length: 0), from: NSRange(location: 22, length: 0), tokens: ranges).location,
                       NSNotFound)
    }

    func testOnlyTokensTheOwnerKnowsCountAndCopyExpandsThem() {
        let pattern = try! NSRegularExpression(pattern: "\\[Pasted #([0-9]{1,6})\\]")
        let known = InputTextTokens(pattern: pattern, title: { $0 == "[Pasted #1]" ? "Pasted" : nil }, accessibilityLabel: { _ in nil }, expanded: { $0 == "[Pasted #1]" ? "FULL\nTEXT" : nil })
        let text = "a [Pasted #1] b [Pasted #2]"
        XCTAssertEqual(known.ranges(in: text), [NSRange(location: 2, length: 11)])
        XCTAssertEqual(known.expandedText(NSAttributedString(string: text)).string, "a FULL\nTEXT b [Pasted #2]")
        XCTAssertEqual(known.expandedText(NSAttributedString(string: "plain")).string, "plain")
    }

    func testATokenSurvivesTheDraftRoundTrip() throws {
        let space = "\u{00A0}"
        let token = "[Pasted" + space + "#4" + space + "·" + space + "44" + space + "lines]"
        let pattern = try NSRegularExpression(pattern: "\\[Pasted" + space + "#([0-9]{1,6})" + space + "·" + space + "[^\\]\\s]{1,12}(?:" + space + "[^\\]\\s]{1,12}){0,2}\\]")
        let known = InputTextTokens(pattern: pattern, title: { _ in "Pasted · 44 lines" }, accessibilityLabel: { _ in nil }, expanded: { _ in nil })
        let text = "look at " + token + " please"
        let typed = Updated_ChatTextInputState(string: text)
        let stored = try JSONEncoder().encode(typed.textInputState())
        let restored = try JSONDecoder().decode(ChatTextInputState.self, from: stored).textInputState()
        XCTAssertEqual(restored.string, text)
        XCTAssertEqual(known.ranges(in: restored.string), known.ranges(in: text))
        XCTAssertEqual(known.ranges(in: text), [NSRange(location: 8, length: (token as NSString).length)])
    }

    func testAnExpandedTokenLeavesTheAccentBehindIt() throws {
        let tokens = try InputTextTokens(pattern: NSRegularExpression(pattern: "<token>"), title: { _ in "Token" }, accessibilityLabel: { _ in nil }, expanded: { _ in "hello" })
        let text = NSMutableAttributedString(string: "a<token>\u{301}z")
        text.addAttribute(TextInputAttributes.bold, value: true as NSNumber, range: NSRange(location: 1, length: 7))
        let expanded = tokens.expandedText(text)
        XCTAssertTrue(expanded.string.utf16.elementsEqual("ahello\u{301}z".utf16))
        XCTAssertEqual(expanded.length, 8)
        XCTAssertEqual(chatTextAttributes(from: expanded), [.bold(1 ..< 6)])
    }
}
