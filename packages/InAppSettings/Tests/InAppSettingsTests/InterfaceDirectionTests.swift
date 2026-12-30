@testable import InAppSettings
import XCTest

final class InterfaceDirectionTests: IsolatedSettingsTestCase {
    func testRightToLeftLanguagesUseTheBaseOrPluralCode() {
        for code in ["ar", "fa", "he", "ur", "ar-raw", "fa-beta", "he-il"] {
            XCTAssertTrue(InterfaceRules.isRightToLeftLanguage([code]), code)
        }
        for code in ["en", "ru", "de", "zh-hans", "", "en-raw"] {
            XCTAssertFalse(InterfaceRules.isRightToLeftLanguage([code]), code)
        }
        XCTAssertTrue(InterfaceRules.isRightToLeftLanguage(["custom-pack", "ar"]))
    }

    func testThePreferenceIsOffByDefaultAndPublishesChanges() {
        XCTAssertFalse(DeviceSettings.rightToLeftInterfaceEnabled)
        var seen: [Bool] = []
        let disposable = DeviceSettings.rightToLeftInterfaceEnabledSignal.start(next: { seen.append($0) })
        DeviceSettings.rightToLeftInterfaceEnabled = true
        XCTAssertTrue(DeviceSettings.rightToLeftInterfaceEnabled)
        DeviceSettings.rightToLeftInterfaceEnabled = false
        disposable.dispose()
        XCTAssertEqual(seen.last, false)
        XCTAssertTrue(seen.contains(true))
    }
}
