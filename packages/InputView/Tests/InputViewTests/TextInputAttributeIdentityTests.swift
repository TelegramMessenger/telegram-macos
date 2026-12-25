#if os(macOS)
import LoomAppKit
#endif
import Colors
import Foundation
import LoomUI
import Postbox
import TelegramCore
import XCTest
@testable import InputView
@testable import ChatInputText

final class TextInputAttributeIdentityTests: XCTestCase {
    private func runs<Mark: Hashable>(_ key: NSAttributedString.Key, _ first: Mark, _ second: Mark) -> Int {
        let text = NSMutableAttributedString(string: "abcdef")
        text.addAttribute(key, value: comparableValue(first), range: NSRange(location: 0, length: 3))
        text.addAttribute(key, value: comparableValue(second), range: NSRange(location: 3, length: 3))
        var count = 0
        text.enumerateAttribute(key, in: NSRange(location: 0, length: text.length)) { value, _, _ in if value != nil { count += 1 } }
        return count
    }

    func testEqualLinksAndDatesFormOneRun() {
        XCTAssertEqual(runs(TextInputAttributes.textUrl, TextInputTextUrlAttribute(url: "https://a.b"), TextInputTextUrlAttribute(url: "https://a.b")), 1)
        XCTAssertEqual(runs(TextInputAttributes.textUrl, TextInputTextUrlAttribute(url: "\u{E9}"), TextInputTextUrlAttribute(url: "e\u{301}")), 2)
        XCTAssertEqual(runs(TextInputAttributes.formattedDate, TextInputTextDateAttribute(date: 5), TextInputTextDateAttribute(date: 5)), 1)
        XCTAssertEqual(runs(TextInputAttributes.formattedDate, TextInputTextDateAttribute(date: 5), TextInputTextDateAttribute(date: 6)), 2)
    }

    private func mentions(in string: String, _ ranges: [NSRange], sharing: Bool = false) -> [NSRange] {
        let peer = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7))
        let shared = ChatTextInputTextMentionAttribute(peerId: peer)
        let view = detachedEditor()
        view.textStorage.setAttributedString(NSAttributedString(string: string))
        let storage = view.textStorage
        for range in ranges {
            storage.addAttribute(TextInputAttributes.textMention, value: comparableValue(sharing ? shared : ChatTextInputTextMentionAttribute(peerId: peer)), range: range)
        }
        refreshTextInputAttributes(textView: view, primaryTextColor: .black, accentTextColor: PlatformColor(0x0000ff), baseFontSize: 13, spoilersRevealed: false, availableEmojis: [])
        var found: [NSRange] = []
        storage.enumerateAttribute(TextInputAttributes.textMention, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            if value != nil { found.append(range) }
        }
        return found
    }

    func testMentioningTheSamePersonTwiceKeepsBothMentions() {
        let both = [NSRange(location: 0, length: 3), NSRange(location: 8, length: 3)]
        XCTAssertEqual(mentions(in: "Bob and Bob", both), both)
    }

    func testAMentionSplitByPunctuationKeepsOnlyItsFirstPart() {
        XCTAssertEqual(mentions(in: "Bob, Ray", [NSRange(location: 0, length: 3), NSRange(location: 5, length: 3)], sharing: true), [NSRange(location: 0, length: 3)])
    }

    func testTouchingMentionsOfOnePersonBecomeOneMention() {
        XCTAssertEqual(mentions(in: "BobRay", [NSRange(location: 0, length: 3), NSRange(location: 3, length: 3)]), [NSRange(location: 0, length: 6)])
    }

    func testNeighbouringQuotesAndEmojiStaySeparateUnlessTheyAreTheSameObject() {
        let quote = TextInputTextQuoteAttribute(collapsed: false), emoji = TextInputTextCustomEmojiAttribute(fileId: 1, file: nil, emoji: "🙂")
        XCTAssertEqual(runs(TextInputAttributes.quote, quote, quote), 1)
        XCTAssertEqual(runs(TextInputAttributes.quote, quote, TextInputTextQuoteAttribute(collapsed: false)), 2)
        XCTAssertEqual(runs(TextInputAttributes.customEmoji, emoji, emoji), 1)
        XCTAssertEqual(runs(TextInputAttributes.customEmoji, emoji, TextInputTextCustomEmojiAttribute(fileId: 1, file: nil, emoji: "🙂")), 2)
    }
}
