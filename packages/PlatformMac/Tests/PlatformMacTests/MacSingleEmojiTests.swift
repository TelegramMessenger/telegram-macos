import PlatformMac
import PlatformServices
import Strings
import XCTest

final class MacSingleEmojiTests: XCTestCase {
    func testEmojiDrawnAsAPairCountAsOne() {
        XCTAssertTrue(Platform.current is MacPlatform)
        for emoji in ["👨‍❤️‍👨", "👩‍❤️‍💋‍👩", "👩🏽‍❤️‍💋‍👨🏿", "🧑🏻‍🤝‍🧑🏿", "🫱🏻‍🫲🏿"] {
            XCTAssertTrue(emoji.isSingleEmoji, emoji)
            XCTAssertEqual("\(emoji)👍".emojis, [emoji, "👍"])
        }
    }

    func testOrdinaryEmojiStillCountAsOne() {
        for emoji in ["👍", "👍🏽", "❤️", "👩‍💻", "👨‍👩‍👧", "🇺🇸", "1️⃣"] {
            XCTAssertTrue(emoji.isSingleEmoji, emoji)
        }
    }

    func testSeparateImagesAndTextDoNotCountAsOne() {
        for text in ["", "a", "1", "ab", "👍👍", "👍a", "🐱🏻", "🐱‍🐶", "👨‍❤️‍👨👍"] {
            XCTAssertFalse(text.isSingleEmoji, text)
        }
    }
}
