@testable import InAppSettings
import XCTest

final class ShownCountTests: IsolatedSettingsTestCase {
    private func checkCount(_ key: String, increment: () -> Int) {
        for count in 0...4 {
            XCTAssertEqual(increment(), count)
            XCTAssertEqual(DeviceSettings.store.value(key, as: Int.self), count + 1)
        }
        DeviceSettings.store.set(Int.max - 1, for: key)
        XCTAssertEqual(increment(), Int.max - 1)
        XCTAssertEqual(DeviceSettings.store.value(key, as: Int.self), Int.max)
        XCTAssertEqual(increment(), Int.max)
        XCTAssertEqual(DeviceSettings.store.value(key, as: Int.self), Int.max)
    }

    func testCraftCounterReturnsPreviousValueAndStopsAtMaximum() {
        checkCount("craft_about_shown_count", increment: DeviceSettings.craftAboutShownCountAndIncrement)
    }

    func testSharingCounterReturnsPreviousValueAndStopsAtMaximum() {
        checkCount("disable_sharing_modal_shown_count_v4", increment: DeviceSettings.disableSharingModalShownCountAndIncrement)
    }

    func testTypedSettingsReadBackWhatTheyStored() {
        let prefs = migrated([:])
        for flag in [true, false] {
            DeviceSettings.contactsSort = flag ? .name : .lastSeen
            DeviceSettings.changeSendingType(flag ? .cmdEnter : .enter)
            DeviceSettings.sendLargePhotos(flag)
            DeviceSettings.isNeedCollage = flag
            prefs.lastAgeVerification = flag ? 1_700_000_000.5 : 1_700_000_000
            DeviceSettings.storyIsMuted = flag
            DeviceSettings.toggleSwapEmoji(flag)
            XCTAssertEqual(DeviceSettings.contactsSort, flag ? .name : .lastSeen)
            XCTAssertEqual(DeviceSettings.sendingType, flag ? .cmdEnter : .enter)
            XCTAssertEqual(DeviceSettings.photoDimension, flag ? 2560 : 1280)
            XCTAssertEqual(prefs.lastAgeVerification, flag ? 1_700_000_000.5 : 1_700_000_000)
            XCTAssertEqual([DeviceSettings.isNeedCollage, DeviceSettings.storyIsMuted, DeviceSettings.suggestSwapEmoji], [flag, flag, flag])
        }
    }

    func testFirstAccountStaysTheDefaultOne() {
        XCTAssertEqual([7_000_000_001, 5, 7_000_000_001].map(DeviceSettings.isDefaultAccount), [true, false, true])
    }
}
