@testable import InAppSettings
import XCTest

final class RecentUsedEmojiTests: XCTestCase {
    func testAnOldListKeepsAFamilyAndShowsTheToneOfACouple() throws {
        let skins = ["👨‍👩‍👦", "👩‍❤‍👨", "👍"].map { ["e": $0, "m": "🏽"] }
        let stored = try JSONSerialization.data(withJSONObject: ["ae": [], "sm_new": skins, "e": ["👨‍👩‍👦", "👩‍❤️‍👨", "👍"]])
        let legacy = try JSONDecoder().decode(RecentUsedEmoji.self, from: stored)
        XCTAssertEqual(legacy.emojies, ["👨‍👩‍👦", "👩🏽‍❤️‍👨🏽", "👍🏽"])
        let current = try JSONEncoder().encode(legacy)
        XCTAssertEqual((try JSONSerialization.jsonObject(with: current) as? [String: Any])?["v"] as? Int, 1)
        XCTAssertTrue(try JSONDecoder().decode(RecentUsedEmoji.self, from: current).isValueEqual(to: legacy))
    }

    func testVersionOneKeepsTheFirstVisibleFormWithoutReapplyingSkin() throws {
        let stored = Data(#"{"ae":[],"sm_new":[{"e":"👍","m":"🏽"}],"e":["👍","👍️","👍🏽","👍","x"],"v":1}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(RecentUsedEmoji.self, from: stored).emojies, ["👍", "👍🏽"])
    }

    func testEquivalentEmojiKeepTheFirstStoredAndLastUsedSpelling() {
        let first = "👍\u{09cb}", last = "👍\u{09c7}\u{09be}"
        let forms = [first, "👍\u{09c7}\u{fe0f}\u{09be}", last]
        XCTAssertEqual(recentEmojiUsing([], in: forms).map { Array($0.utf8) }, [Array(first.utf8)])
        XCTAssertEqual(recentEmojiUsing(forms, in: [first]).map { Array($0.utf8) }, [Array(last.utf8)])
    }
}
