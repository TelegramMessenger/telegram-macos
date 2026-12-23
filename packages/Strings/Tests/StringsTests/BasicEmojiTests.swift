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
}
