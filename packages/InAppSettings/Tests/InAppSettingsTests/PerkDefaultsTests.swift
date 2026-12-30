@testable import InAppSettings
import XCTest

final class PerkDefaultsTests: IsolatedSettingsTestCase {
    func testRepeatedDismissalsKeepOneEntryPerPerkAndPreserveLegacyNames() {
        let key = "dismissedPerks"
        let all = migrated([:]).premiumPerks
        XCTAssertTrue(all.contains("stories"))
        XCTAssertTrue(all.contains("business"))
        var prefs = migrated([key: ["legacy", "stories", "stories", "legacy"]])
        XCTAssertEqual(prefs.premiumPerks, all.filter { $0 != "stories" })
        prefs.dismissPremiumPerk("stories")
        XCTAssertEqual(prefs.store.value(key, as: [String].self), ["legacy", "stories"])
        for _ in 0..<128 {
            prefs.dismissPremiumPerk("business")
            prefs.dismissPremiumPerk("stories")
        }
        let stored = prefs.store.value(key, as: [String].self)
        XCTAssertEqual(stored?.count, 3)
        XCTAssertEqual(stored.map { Array($0.prefix(3)) }, ["legacy", "stories", "business"])
        XCTAssertEqual(prefs.premiumPerks, all.filter { $0 != "stories" && $0 != "business" })
        prefs = migrated([key: ["stories", 1]])
        XCTAssertEqual(prefs.premiumPerks, all)
        prefs.dismissPremiumPerk("business")
        XCTAssertEqual(prefs.store.value(key, as: [String].self), ["business"])
        for perk in all {
            prefs.dismissPremiumPerk(perk)
        }
        XCTAssertTrue(prefs.premiumPerks.isEmpty)
        XCTAssertEqual(prefs.store.value(key, as: [String].self)?.count, all.count)
    }
}
