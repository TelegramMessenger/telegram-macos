import AppKit
import TelegramCore
import XCTest
@testable import ChatModeTypes

final class ChatListTextTests: XCTestCase {
    func testMediaLabelIsTheTextBeforeTheCaption() {
        XCTAssertEqual(chatListMediaLabelLength("Photo", caption: ""), 5)
        XCTAssertEqual(chatListMediaLabelLength("GIF, a\u{1F3B2}b", caption: "a\u{1F3B2}b"), 5)
        XCTAssertEqual(chatListMediaLabelLength("\u{1F5BC} caption", caption: "caption"), 3)
        XCTAssertEqual(chatListMediaLabelLength("plain text", caption: "plain text"), 0)
        XCTAssertEqual(chatListMediaLabelLength("Self-destructing photo", caption: "secret"), 0)
    }

    private func styles(_ text: ChatListPreviewText, at index: Int) -> [ChatListPreviewText.Style] {
        text.marks.filter { $0.location <= index && index < $0.location + $0.length }.map(\.style)
    }

    func testPreviewStylesHonorUTF16OffsetsClippingAndEntityOrder() {
        var text = ChatListPreviewText("🎉abcdefgh")
        let entities = [
            MessageTextEntity(range: 0..<4, type: .Italic),
            MessageTextEntity(range: 2..<6, type: .Code),
            MessageTextEntity(range: 1..<5, type: .Strikethrough),
            MessageTextEntity(range: 5..<7, type: .Italic),
            MessageTextEntity(range: 7..<20, type: .Pre(language: nil)),
            MessageTextEntity(range: 0..<8, type: .Bold),
            MessageTextEntity(range: 0..<8, type: .Underline),
            MessageTextEntity(range: 30..<40, type: .Italic)
        ]
        text.applyStyles(entities, offset: 2)
        XCTAssertEqual(text.text, "🎉abcdefgh")
        for index in 0..<text.length {
            let found = styles(text, at: index)
            XCTAssertEqual(found.contains(.strike), (3..<7).contains(index), "\(index)")
            let italic = (2..<4).contains(index) || (7..<9).contains(index)
            XCTAssertEqual(found.contains(.italic), italic, "\(index)")
            XCTAssertEqual(found.contains(.mono), index >= 2 && !italic, "\(index)")
        }
    }

    func testFormattedDatesHandleOutOfOrderShrinkingEmptyAndOverlappingRanges() {
        var shrinking = ChatListPreviewText("0123456789012345678901234567890123456789 end 99999")
        shrinking.applyDates([
            MessageTextEntity(range: 45..<50, type: .FormattedDate(format: .relative, date: 1_700_000_000)),
            MessageTextEntity(range: 0..<40, type: .FormattedDate(format: .relative, date: 1_600_000_000))
        ], offset: 0)
        XCTAssertTrue(shrinking.text.contains(" end "))
        XCTAssertFalse(shrinking.text.contains("0123456789"))
        XCTAssertFalse(shrinking.text.contains("99999"))
        XCTAssertEqual(shrinking.marks.filter { if case .date = $0.style { return true } else { return false } }.count, 2)

        var ooo = ChatListPreviewText("Team\r", style: .peer)
        ooo.append(ChatListPreviewText("A 11111 and B 22222 end"))
        ooo.applyDates([
            MessageTextEntity(range: 14..<19, type: .FormattedDate(format: .relative, date: 1_700_000_000)),
            MessageTextEntity(range: 2..<7, type: .FormattedDate(format: .relative, date: 1_600_000_000))
        ], offset: "Team\r".utf16.count)
        XCTAssertTrue(ooo.text.hasPrefix("Team\rA "))
        XCTAssertTrue(ooo.text.contains(" and B "))
        XCTAssertTrue(ooo.text.hasSuffix(" end"))
        XCTAssertFalse(ooo.text.contains("11111"))
        XCTAssertFalse(ooo.text.contains("22222"))
        XCTAssertEqual(ooo.marks.first, ChatListPreviewText.Mark(location: 0, length: 5, style: .peer))

        var edge = ChatListPreviewText("Hello")
        edge.applyDates([
            MessageTextEntity(range: 0..<0, type: .FormattedDate(format: .relative, date: 1_700_000_000)),
            MessageTextEntity(range: 5..<5, type: .FormattedDate(format: .relative, date: 1_700_000_000)),
            MessageTextEntity(range: 10..<15, type: .FormattedDate(format: .relative, date: 1_700_000_000))
        ], offset: 0)
        XCTAssertEqual(edge.text, "Hello")
        XCTAssertTrue(edge.marks.isEmpty)

        var overlap = ChatListPreviewText("abcdef")
        overlap.applyDates([
            MessageTextEntity(range: 1..<4, type: .FormattedDate(format: .relative, date: 1_600_000_000)),
            MessageTextEntity(range: 2..<5, type: .FormattedDate(format: .relative, date: 1_700_000_000))
        ], offset: 0)
        XCTAssertTrue(overlap.text.hasPrefix("ab"))
        XCTAssertTrue(overlap.text.hasSuffix("f"))
    }

    func testAnAbsoluteDateKeepsItsTextAndSpreadsTheStyleOfItsFirstCharacter() {
        var text = ChatListPreviewText("at 12:00 now")
        text.mark(NSRange(location: 0, length: 5), .italic)
        text.applyDates([MessageTextEntity(range: 3..<8, type: .FormattedDate(format: nil, date: 1_700_000_000))], offset: 0)
        XCTAssertEqual(text.text, "at 12:00 now")
        for index in 3..<8 {
            XCTAssertTrue(styles(text, at: index).contains(.italic), "\(index)")
        }
        XCTAssertFalse(styles(text, at: 8).contains(.italic))
    }
}
