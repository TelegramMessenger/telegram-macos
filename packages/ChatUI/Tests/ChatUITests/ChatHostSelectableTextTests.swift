import AppKit
import XCTest
import TGUIKit
import LoomUI
import InputTextView
@testable import ChatUI

final class ChatHostSelectableTextTests: XCTestCase {
    private func pair(_ string: String, link: NSRange? = nil, date: NSRange? = nil, width: CGFloat = 220) throws -> (TextViewLayout, ChatHostSelectableText) {
        let text = NSMutableAttributedString(string: string, attributes: [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.black])
        if let link { text.addAttribute(.link, value: "https://example.org/path", range: link) }
        if let date { text.addAttribute(TextInputAttributes.formattedDate, value: TextViewFormattedDateData(text: "date", date: 1000), range: date) }
        let legacy = TextViewLayout(text, disableTooltips: false)
        legacy.measure(width: width)
        let families: ChatLoomBubbleFamilies = date != nil ? [.links, .entities, .richText] : link == nil ? [] : .links
        let host = try XCTUnwrap(ChatLoomTextBubble.hostLayout(legacy, drawingSize: legacy.layoutSize, paletteIdentity: 1, families: families))
        return (legacy, ChatHostSelectableText(host: host, string: text, interactions: legacy.interactions))
    }

    private func points(_ size: CGSize) -> [CGPoint] {
        stride(from: CGFloat(-2), through: size.height + 2, by: 3).flatMap { y in
            stride(from: CGFloat(-2), through: size.width + 2, by: 4).map { CGPoint(x: $0, y: y) }
        }
    }

    func testWordAndParagraphSelectionMatchTextViewLayout() throws {
        let (legacy, host) = try pair("Hello world, this is a long plain message_with words\nand a second paragraph 123 here", link: NSRange(location: 6, length: 5))
        XCTAssertGreaterThan(legacy.lines.count, 2)
        for point in points(legacy.layoutSize) {
            legacy.clearSelect(); host.clearSelect()
            legacy.selectWord(at: point); host.selectWord(at: point)
            XCTAssertEqual(host.selectedRange.range, legacy.selectedRange.range, "word \(point)")
            legacy.clearSelect(); host.clearSelect()
            legacy.selectAll(at: point); host.selectAll(at: point)
            XCTAssertEqual(host.selectedRange.range, legacy.selectedRange.range, "all \(point)")
            XCTAssertEqual(host.drawnSelectionRects(size: legacy.layoutSize), legacy.drawnSelectionRects(size: legacy.layoutSize), "rects \(point)")
        }
    }

    func testDragRangeMatchesTextViewLayout() throws {
        let (legacy, host) = try pair("Drag across several lines of a plain message to compare ranges with the legacy layout code")
        let all = points(legacy.layoutSize)
        for (index, start) in all.enumerated() where index % 7 == 0 {
            for end in all where Int(end.x + end.y) % 5 == 0 {
                XCTAssertEqual(host.drawnSelectedRange(startPoint: start, currentPoint: end),
                               legacy.drawnSelectedRange(startPoint: start, currentPoint: end), "\(start) -> \(end)")
            }
        }
    }

    func testLinkDateAndCopyMatchTextViewLayout() throws {
        let (legacy, host) = try pair("Open example and meet at noon today please", link: NSRange(location: 5, length: 7), date: NSRange(location: 25, length: 4))
        var links = 0
        for point in points(legacy.layoutSize) {
            let a = legacy.link(at: point), b = host.link(at: point)
            XCTAssertEqual(a?.2, b?.2, "link \(point)")
            XCTAssertEqual(a?.3, b?.3, "link rect \(point)")
            XCTAssertEqual(a?.0 as? String, b?.0 as? String)
            if a != nil { links += 1 }
            XCTAssertEqual(legacy.formattedDate(at: point)?.1, host.formattedDate(at: point)?.1, "date \(point)")
        }
        XCTAssertGreaterThan(links, 0)
        let manager = SelectManager()
        let range = NSRange(location: 0, length: 12)
        host.selectedRange.range = range
        manager.add(range: range, textView: nil, layout: host, text: host.attributedString, header: nil, stableId: AnyHashable(1), index: 0)
        XCTAssertEqual(manager.selectedText.string, "Open example")
        manager.removeAll()
        XCTAssertFalse(host.selectedRange.hasSelectText)
    }
}
