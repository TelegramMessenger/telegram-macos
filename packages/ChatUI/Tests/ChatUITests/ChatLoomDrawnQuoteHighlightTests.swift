import AppKit
import XCTest
import ColorPalette
import InputView
import InputTextView
import LoomCore
import TGUIKit
@testable import ChatUI

final class ChatLoomDrawnQuoteHighlightTests: XCTestCase {
    private let first = "Dear {name}, one of the devices that you recently connected was flagged as suspicious and automatically removed for security reasons.\n\nDevice: {device}"
    private let second = "You previously reported login issues affecting another user."

    private func message() -> (string: NSAttributedString, text: NSString) {
        let text = "1.\n" + first + "\n[OK] [Telegram made a mistake]\n2.\n" + second as NSString
        let string = NSMutableAttributedString(string: text as String, attributes: [.font: NSFont.systemFont(ofSize: 13)])
        let colors = PeerNameColors.Colors(main: .blue, secondary: nil, tertiary: nil)
        string.addAttribute(TextInputAttributes.quote, value: TextViewBlockQuoteData(id: 1, colors: colors, space: 4), range: text.range(of: first))
        string.addAttribute(TextInputAttributes.quote, value: TextViewBlockQuoteData(id: 2, colors: colors, space: 4), range: text.range(of: second))
        return (string, text)
    }

    private func spans(_ string: NSAttributedString, quote: String, offset: Int?) -> (spans: [ChatLoomDrawnRowNative.QuoteSpan], blocks: [NSString]) {
        let ranges = FoldingTextLayout.breakString(string)
        let blocks = ranges.map { string.attributedSubstring(from: $0).string as NSString }
        let spans = ChatLoomDrawnRowNative.quoteSpans(layoutString: string, blockRanges: ranges, blockStrings: blocks, text: quote, offset: offset)
        return (spans, blocks)
    }

    func testTheMessageSplitsIntoTextAndBlockquoteBlocks() {
        let blocks = spans(message().string, quote: "x", offset: nil).blocks
        XCTAssertEqual(blocks.count, 4)
        XCTAssertEqual(blocks[1] as String, first)
        XCTAssertEqual(blocks[3] as String, second)
    }

    func testAQuoteInsideABlockquoteHighlightsExactlyThatRangeOfItsBlock() throws {
        let (string, text) = message()
        let offset = text.range(of: "automatically removed").location
        let result = spans(string, quote: "automatically removed", offset: offset)
        XCTAssertEqual(result.spans.count, 1)
        let span = try XCTUnwrap(result.spans.first)
        XCTAssertEqual(span.block, 1)
        XCTAssertEqual(result.blocks[1].substring(with: span.range), "automatically removed")
        XCTAssertEqual(span.range, (first as NSString).range(of: "automatically removed"))
    }

    func testAQuoteAcrossBlocksHighlightsEveryBlockItTouches() throws {
        let (string, text) = message()
        let quote = "Device: {device}\n[OK] [Telegram made a mistake]"
        let result = spans(string, quote: quote, offset: text.range(of: quote).location)
        XCTAssertEqual(result.spans.map(\.block), [1, 2])
        XCTAssertEqual(result.spans.map { result.blocks[$0.block].substring(with: $0.range) }, ["Device: {device}", "[OK] [Telegram made a mistake]"])
    }

    func testAQuoteWithoutAnOffsetUsesItsFirstOccurrence() throws {
        let (string, _) = message()
        let result = spans(string, quote: "another user", offset: nil)
        let span = try XCTUnwrap(result.spans.first)
        XCTAssertEqual(result.spans.count, 1)
        XCTAssertEqual(span.block, 3)
        XCTAssertEqual(result.blocks[3].substring(with: span.range), "another user")
    }

    func testAQuoteThatIsNotInTheTextLeavesTheWholeMessageToTheRowFlash() {
        let (string, _) = message()
        XCTAssertTrue(spans(string, quote: "not in this message", offset: 4).spans.isEmpty)
        XCTAssertTrue(spans(string, quote: "", offset: nil).spans.isEmpty)
    }

    func testAPlainSingleBlockMessageStillMapsItsQuote() throws {
        let string = NSAttributedString(string: "Bold it please", attributes: [.font: NSFont.systemFont(ofSize: 13)])
        let result = spans(string, quote: "it", offset: 5)
        XCTAssertEqual(result.spans, [ChatLoomDrawnRowNative.QuoteSpan(block: 0, range: NSRange(location: 5, length: 2))])
    }

    func testTheHighlightFadesInHoldsAndIsReleasedOnlyAfterItFadedOut() {
        XCTAssertEqual(ChatLoomDrawnRowMotion.quoteFade, 0.2)
        XCTAssertEqual(ChatLoomDrawnRowMotion.quoteHold, 3.0)
        XCTAssertGreaterThan(ChatLoomDrawnRowMotion.quoteRelease, ChatLoomDrawnRowMotion.quoteFade)
        XCTAssertGreaterThan(ChatLoomDrawnRowMotion.quoteHold, ChatLoomDrawnRowMotion.focusDuration * 2)
        let value = ChatLoomDrawnRowNative.quoteValue([("a", CGRect(x: 10, y: 4, width: 90, height: 18)), ("b", CGRect(x: 12, y: 40, width: 60, height: 36))])
        guard case let .list(items) = value else { return XCTFail("one record per highlighted block") }
        XCTAssertEqual(items.count, 2)
        guard case let .record(last)? = items.last else { return XCTFail("record") }
        XCTAssertEqual(last["i"], .string("b"))
        XCTAssertEqual(last["y"]?.asDouble, 40)
        XCTAssertEqual(last["h"]?.asDouble, 36)
    }
}
