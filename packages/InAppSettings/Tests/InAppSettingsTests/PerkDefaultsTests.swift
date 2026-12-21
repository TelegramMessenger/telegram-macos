import Foundation
import InAppSettings
import XCTest

final class PerkDefaultsTests: XCTestCase {
    func testRepeatedDismissalsKeepOneEntryPerPerkAndPreserveLegacyNames() {
        let defaults = UserDefaults.standard
        let key = "dismissedPerks"
        let original = defaults.object(forKey: key)
        defer { defaults.set(original, forKey: key) }
        defaults.removeObject(forKey: key)
        let all = FastSettings.premiumPerks
        XCTAssertTrue(all.contains("stories"))
        XCTAssertTrue(all.contains("business"))
        defaults.set(["legacy", "stories", "stories", "legacy"], forKey: key)
        XCTAssertEqual(FastSettings.premiumPerks, all.filter { $0 != "stories" })
        FastSettings.dismissPremiumPerk("stories")
        XCTAssertEqual(defaults.stringArray(forKey: key), ["legacy", "stories"])
        for _ in 0..<128 {
            FastSettings.dismissPremiumPerk("business")
            FastSettings.dismissPremiumPerk("stories")
        }
        let stored = defaults.stringArray(forKey: key)
        XCTAssertEqual(stored?.count, 3)
        XCTAssertEqual(stored.map { Array($0.prefix(3)) }, ["legacy", "stories", "business"])
        XCTAssertEqual(FastSettings.premiumPerks, all.filter { $0 != "stories" && $0 != "business" })
        defaults.set(["stories", 1], forKey: key)
        XCTAssertEqual(FastSettings.premiumPerks, all)
        FastSettings.dismissPremiumPerk("business")
        XCTAssertEqual(defaults.stringArray(forKey: key), ["business"])
        for perk in all {
            FastSettings.dismissPremiumPerk(perk)
        }
        XCTAssertTrue(FastSettings.premiumPerks.isEmpty)
        XCTAssertEqual(defaults.stringArray(forKey: key)?.count, all.count)
    }
}
