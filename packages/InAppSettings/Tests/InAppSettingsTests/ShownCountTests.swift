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
        #if canImport(Darwin)
        defaults.set(Int.max - 1, forKey: key)
        XCTAssertEqual(increment(), Int.max - 1)
        XCTAssertEqual(defaults.integer(forKey: key), Int.max)
        XCTAssertEqual(increment(), Int.max)
        XCTAssertEqual(defaults.integer(forKey: key), Int.max)
        #endif
    }

    func testCraftCounterReturnsPreviousValueAndStopsAtMaximum() {
        checkCount("craft_about_shown_count", increment: FastSettings.craftAboutShownCountAndIncrement)
    }

    func testSharingCounterReturnsPreviousValueAndStopsAtMaximum() {
        checkCount("disable_sharing_modal_shown_count_v4", increment: FastSettings.disableSharingModalShownCountAndIncrement)
    }

    func testTypedSettingsReadBackWhatTheyStored() {
        let defaults = UserDefaults.standard
        let keys = ["kContactsSort", "kSendingType", "kPhotoSize", "kNeedCollage", "kAgeVerification2", "kStoryMuted", "kSuggestSwapEmoji"]
        let original = keys.map { defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, original) { defaults.set(value, forKey: key) } }
        for flag in [true, false] {
            FastSettings.contactsSort = flag ? .name : .lastSeen
            FastSettings.changeSendingType(flag ? .cmdEnter : .enter)
            FastSettings.sendLargePhotos(flag)
            FastSettings.isNeedCollage = flag
            FastSettings.lastAgeVerification = flag ? 1_700_000_000.5 : 1_700_000_000
            FastSettings.storyIsMuted = flag
            FastSettings.toggleSwapEmoji(flag)
            XCTAssertEqual(FastSettings.contactsSort, flag ? .name : .lastSeen)
            XCTAssertEqual(FastSettings.sendingType, flag ? .cmdEnter : .enter)
            XCTAssertEqual(FastSettings.photoDimension, flag ? 2560 : 1280)
            XCTAssertEqual(FastSettings.lastAgeVerification, flag ? 1_700_000_000.5 : 1_700_000_000)
            XCTAssertEqual([FastSettings.isNeedCollage, FastSettings.storyIsMuted, FastSettings.suggestSwapEmoji], [flag, flag, flag])
        }
    }

    func testFirstAccountStaysTheDefaultOne() {
        let defaults = UserDefaults.standard, key = "_default_account_id", original = defaults.object(forKey: key)
        defer { defaults.set(original, forKey: key) }
        defaults.removeObject(forKey: key)
        XCTAssertEqual([7_000_000_001, 5, 7_000_000_001].map(FastSettings.isDefaultAccount), [true, false, true])
    }
}
