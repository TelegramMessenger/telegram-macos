import ChatModeTypes
@testable import ChatDrawnRows
import Colors
import Foundation
import InlineStickerLayer
import InputTextView
import InputView
import LoomCore; import LoomUI
import XCTest
@testable import ChatUI

final class ChatHostSelectableTextTests: XCTestCase {
    func testTimestampCreatesInteractionsOnDemand() throws {
        let spans = ChatTextSpans("12:45", color: .black, font: .systemFont(ofSize: 13))
        let time = try XCTUnwrap(ChatCompactTextItem.timestamp(spans, selectText: .black))
        XCTAssertEqual(time.value.string, "12:45")
        XCTAssertNil(time.storedInteractions)
        XCTAssertTrue(time.interactions === time.interactions)
    }

    private func pair(_ string: String, link: NSRange? = nil, date: NSRange? = nil, width: CGFloat = 220) throws -> (TelegramTextLayout, ChatHostSelectableText) {
        let text = NSMutableAttributedString(attributedString: .initialize(string: string, color: .black, font: .systemFont(ofSize: 14)))
        if let link { text.add(link: "https://example.org/path", for: link, color: .black) }
        if let date { text.addAttribute(TextInputAttributes.formattedDate, value: TextViewFormattedDateData(text: "date", date: 1000), range: date) }
        let label = TelegramTextLayout(text, width: width)
        return (label, ChatHostSelectableText(host: try XCTUnwrap(ChatLoomTextBubble.hostLayout(label, drawingSize: label.layoutSize, paletteIdentity: 1)), value: ChatAttributedTextValue(text), interactions: label.interactions))
    }

    private func points(_ size: CGSize) -> [CGPoint] {
        stride(from: CGFloat(-2), through: size.height + 2, by: 3).flatMap { y in
            stride(from: CGFloat(-2), through: size.width + 2, by: 4).map { CGPoint(x: $0, y: y) }
        }
    }

    private func point(at index: Int, in layout: ChatDrawnSelectableText) throws -> CGPoint {
        for y in stride(from: CGFloat(1), through: layout.layoutSize.height, by: 1) {
            for x in stride(from: CGFloat(0), through: layout.layoutSize.width, by: 0.5) where layout.drawnCharacterIndex(at: CGPoint(x: x, y: y)) == index {
                return CGPoint(x: x, y: y)
            }
        }
        throw XCTSkip("no point for \(index)")
    }

    func testSelectionGranularityDragEmojiLinksAndDatesMatchRowLabel() throws {
        let text = "Hello world, this is a long plain message_with words\nand a second paragraph 123 here"
        let (label, host) = try pair(text, link: NSRange(location: 6, length: 5))
        XCTAssertGreaterThan(label.lineCount, 2)
        let all = points(label.layoutSize)
        for pt in all {
            label.clearSelect(); host.clearSelect(); label.selectWord(at: pt); host.selectWord(at: pt)
            XCTAssertEqual(host.selectedRange.range, label.selectedRange.range)
            label.clearSelect(); host.clearSelect(); label.selectAll(at: pt); host.selectAll(at: pt)
            XCTAssertTrue(host.selectedRange.range == label.selectedRange.range && host.drawnSelectionRects(size: label.layoutSize) == label.drawnSelectionRects(size: label.layoutSize))
        }
        for (i, s) in all.enumerated() where i % 7 == 0 {
            for e in all where Int(e.x + e.y) % 5 == 0 {
                XCTAssertEqual(host.drawnSelectedRange(startPoint: s, currentPoint: e), label.drawnSelectedRange(startPoint: s, currentPoint: e))
            }
        }

        let ns = text as NSString
        XCTAssertEqual([1, 2, 3].map(ChatTextSelectionGranularity.init(clickCount:)), [.character, .word, .paragraph])
        for layout in [label as ChatDrawnSelectableText, host] {
            let s = try point(at: 2, in: layout), e = try point(at: ns.range(of: "this").location + 1, in: layout), s2 = try point(at: ns.range(of: "second").location + 2, in: layout)
            XCTAssertEqual(ns.substring(with: layout.drawnSelectedRange(startPoint: s, currentPoint: e, granularity: .word, anchor: s)), "Hello world, this")
            XCTAssertEqual(ns.substring(with: layout.drawnSelectedRange(startPoint: e, currentPoint: s, granularity: .word, anchor: e)), "Hello world, this")
            XCTAssertEqual(ns.substring(with: layout.drawnSelectedRange(startPoint: s, currentPoint: s, granularity: .word, anchor: s)), "Hello")
            XCTAssertEqual(layout.drawnSelectedRange(startPoint: s, currentPoint: e, granularity: .character, anchor: s), layout.drawnSelectedRange(startPoint: s, currentPoint: e))
            XCTAssertEqual(ns.substring(with: layout.drawnSelectedRange(startPoint: s, currentPoint: s2, granularity: .paragraph, anchor: s)), text)
            XCTAssertEqual(ns.substring(with: layout.drawnSelectedRange(startPoint: e, currentPoint: e, granularity: .paragraph, anchor: e)), "Hello world, this is a long plain message_with words")
        }

        let (_, emojiHost) = try pair("A👩‍💻B")
        let emoji = (emojiHost.value.string as NSString).range(of: "👩‍💻")
        XCTAssertEqual(emoji, NSRange(location: 1, length: 5))
        let emMgr = SelectManager()
        emojiHost.selectedRange.range = emoji; emojiHost.selectedRange.anchor = emoji.location
        emMgr.add(range: emoji, layout: emojiHost, header: nil, stableId: 1, index: 0)
        XCTAssertTrue(emMgr.extendCharacterSelection(forward: true) && emojiHost.selectedRange.range == NSRange(location: 1, length: 6) && emMgr.selectedText == "👩‍💻B")
        XCTAssertFalse(emMgr.extendCharacterSelection(forward: true))
        XCTAssertTrue(emMgr.extendCharacterSelection(forward: false) && emMgr.selectedText == "👩‍💻")
        emojiHost.selectedRange.anchor = NSMaxRange(emoji)
        XCTAssertTrue(emMgr.extendCharacterSelection(forward: false) && emMgr.selectedText == "A👩‍💻")

        let (linkLabel, linkHost) = try pair("Open example and meet at noon today please", link: NSRange(location: 5, length: 7), date: NSRange(location: 25, length: 4))
        var links = 0
        for pt in points(linkLabel.layoutSize) {
            let a = linkLabel.link(at: pt), b = linkHost.link(at: pt)
            XCTAssertTrue(a?.2 == b?.2 && a?.3 == b?.3 && (a?.0 as? String) == (b?.0 as? String))
            if a != nil { links += 1 }
            XCTAssertEqual(linkLabel.formattedDate(at: pt)?.1, linkHost.formattedDate(at: pt)?.1)
        }
        XCTAssertGreaterThan(links, 0)
        let mgr = SelectManager(), range = NSRange(location: 0, length: 12)
        linkHost.selectedRange.range = range; linkHost.selectedRange.anchor = 0
        mgr.add(range: range, layout: linkHost, header: nil, stableId: AnyHashable(1), index: 0)
        XCTAssertEqual(mgr.selectedText, "Open example")
        XCTAssertTrue(mgr.extendCharacterSelection(forward: true) && linkHost.selectedRange.range == NSRange(location: 0, length: 13))
        XCTAssertTrue(mgr.extendCharacterSelection(forward: false) && mgr.selectedText == "Open example")
        linkHost.selectedRange.anchor = 12
        XCTAssertTrue(mgr.extendCharacterSelection(forward: true) && mgr.selectedText == "pen example")
        XCTAssertTrue(mgr.extendCharacterSelection(forward: false) && mgr.selectedText == "Open example")
        mgr.removeAll(); XCTAssertFalse(linkHost.hasSelectText)
    }
}
