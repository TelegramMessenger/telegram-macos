import Foundation
import InAppSettings
import XCTest

final class ShownCountTests: XCTestCase {
    private func checkCount(_ key: String, increment: () -> Int) {
        let defaults = UserDefaults.standard
        let original = defaults.object(forKey: key)
        defer { defaults.set(original, forKey: key) }
        defaults.removeObject(forKey: key)
        for count in 0...4 {
            XCTAssertEqual(increment(), count)
            XCTAssertEqual(defaults.integer(forKey: key), count + 1)
        }
        defaults.set(Int.max - 1, forKey: key)
        XCTAssertEqual(increment(), Int.max - 1)
        XCTAssertEqual(defaults.integer(forKey: key), Int.max)
        XCTAssertEqual(increment(), Int.max)
        XCTAssertEqual(defaults.integer(forKey: key), Int.max)
    }

    func testCraftCounterReturnsPreviousValueAndStopsAtMaximum() {
        checkCount("craft_about_shown_count", increment: FastSettings.craftAboutShownCountAndIncrement)
    }

    func testSharingCounterReturnsPreviousValueAndStopsAtMaximum() {
        checkCount("disable_sharing_modal_shown_count_v4", increment: FastSettings.disableSharingModalShownCountAndIncrement)
    }
}
