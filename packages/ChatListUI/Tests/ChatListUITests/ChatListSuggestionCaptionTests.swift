import AppKit
import InlineStickerLayer
import InputView
import TGUIKit
import XCTest
@testable import ChatListUI

final class ChatListSuggestionCaptionTests: XCTestCase {
    func testWrappedCaptionKeepsHostGeometryAndLeavesLinksToTheCard() throws {
        let source = NSMutableAttributedString(string: "Read the full update before opening the channel today.",
            attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.labelColor])
        let linked = (source.string as NSString).range(of: "the full update")
        source.addAttribute(.link, value: "https://example.test/update", range: linked)
        source.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: linked)

        let body = try XCTUnwrap(ChatListSuggestionCaption.layout(source, width: 125))
        let title = try XCTUnwrap(ChatListSuggestionCaption.layout(source, width: 125, lineLimit: 1))
        XCTAssertTrue(body.links.isEmpty)
        XCTAssertFalse(body.fills.isEmpty)
        XCTAssertGreaterThan(body.lines.count, 1)
        XCTAssertEqual(title.lines.count, 1)
        XCTAssertLessThan(title.size.height, body.size.height)
    }

    func testCustomEmojiUsesLastRunColor() throws {
        let source = NSMutableAttributedString(string: "🎉 News", attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.labelColor])
        let emoji = NSRange(location: 0, length: 2)
        source.addAttribute(TextInputAttributes.embedded, value: InlineStickerItem(source: .attribute(
            TextInputTextCustomEmojiAttribute(fileId: 42, file: nil, emoji: "🎉"))), range: emoji)
        let accent = NSColor.systemBlue
        source.addAttribute(.foregroundColor, value: accent, range: NSRange(location: 2, length: source.length - 2))

        let result = try XCTUnwrap(ChatListSuggestionCaption.layout(source, width: 150))
        XCTAssertEqual(result.emojis.map(\.id), ["42"])
        XCTAssertEqual(result.emojis.map(\.range), [emoji])
        XCTAssertEqual(result.inlineMediaTint, accent.cgColor)
        XCTAssertEqual(result.withFixedColors().inlineMediaTint, accent.cgColor)
    }
}
