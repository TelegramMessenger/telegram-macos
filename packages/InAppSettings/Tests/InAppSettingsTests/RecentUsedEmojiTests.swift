import InAppSettings
import XCTest

final class RecentUsedEmojiTests: XCTestCase {
    func testAnOldListKeepsAFamilyAndShowsTheToneOfACouple() throws {
        let skins = ["👨‍👩‍👦", "👩‍❤‍👨", "👍"].map { ["e": $0, "m": "🏽"] }
        let stored = try JSONSerialization.data(withJSONObject: ["ae": [], "sm_new": skins, "e": ["👨‍👩‍👦", "👩‍❤️‍👨", "👍"]])
        XCTAssertEqual(try JSONDecoder().decode(RecentUsedEmoji.self, from: stored).emojies, ["👨‍👩‍👦", "👩🏽‍❤️‍👨🏽", "👍🏽"])
    }
}
