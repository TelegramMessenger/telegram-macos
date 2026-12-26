import XCTest
import Strings

final class BasicEmojiTests: XCTestCase {
    func testStickerQueriesPreserveJoinedHeartsAndReportTheLastSkinTone() {
        let cases: [(String, String, String?)] = [
            ("❤", "❤", nil), ("❤️", "❤", nil), ("❤\u{fe0e}", "❤", nil),
            ("❤️‍🔥", "❤️‍🔥", nil), ("❤️‍🩹", "❤️‍🩹", nil), ("👩‍❤️‍👨", "👩‍❤️‍👨", nil),
            ("👩🏽‍❤️‍💋‍👨🏿", "👩‍❤️‍💋‍👨", "🏿"), ("🫱🏿‍🫲🏻", "🫱‍🫲", "🏻"),
            ("👍🏾", "👍", "🏾"), ("🧑🏼‍🔧", "🧑‍🔧", "🏼"), ("🏳️‍🌈", "🏳️‍🌈", nil)
        ]
        for (input, expected, tone) in cases {
            let (query, modifier) = input.basicEmoji
            XCTAssertEqual(Array(query.unicodeScalars), Array(expected.unicodeScalars), input)
            XCTAssertEqual(modifier, tone, input)
        }
    }

    func testCountryFlags() {
        XCTAssertEqual(["TG", "GB", "XG", "XV", "FT", "GBR"].map(emojiFlagForISOCountryCode), ["🇹🇬", "🇬🇧", "🛰️", "🌍", "💎", ""])
    }

    func testEmojisAreFoundWholeAndInOrder() {
        let cases: [(String, [String])] = [
            ("", []), ("Hello, 12 #tags * and ©", []), ("Привет\r\nмир", []),
            ("a😀b😎 c😀", ["😀", "😎", "😀"]), ("👍🏽👍", ["👍🏽", "👍"]), ("x👩🏽‍❤️‍💋‍👨🏿y", ["👩🏽‍❤️‍💋‍👨🏿"]),
            ("🏳️‍🌈 🇦🇪🇩🇪", ["🏳️‍🌈", "🇦🇪", "🇩🇪"]), ("1️⃣2", ["1️⃣"]), ("❤️", ["❤️"])
        ]
        for (text, expected) in cases { XCTAssertEqual(text.emojis, expected, text) }
        for text in ["😀", "👍🏽", "👩🏽‍❤️‍💋‍👨🏿", "🇦🇪", "1️⃣"] { XCTAssertTrue(text.isSingleEmoji, text) }
        for text in ["", "a", "1", "😀😀", "😀a", "Hello"] { XCTAssertFalse(text.isSingleEmoji, text) }
    }

    func testOnlyEmojiTextHasNothingElse() {
        for text in ["😀", "😀😎🎉", "❤️", "👩🏽‍❤️‍💋‍👨🏿", "🇦🇪", "1️⃣", "©️"] {
            XCTAssertTrue(text.unicodeScalars.isOnlyEmoji, text)
        }
        for text in ["", "a", "1", "❤", "😀a", "😀 😀", "©", "12"] {
            XCTAssertFalse(text.unicodeScalars.isOnlyEmoji, text)
        }
    }
}
