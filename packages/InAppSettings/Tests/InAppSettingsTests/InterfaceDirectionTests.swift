import Foundation
import InAppSettings
import XCTest

final class InterfaceDirectionTests: XCTestCase {
    func testRightToLeftLanguagesUseTheBaseOrPluralCode() {
        for code in ["ar", "fa", "he", "ur", "ar-raw", "fa-beta", "he-il"] {
            XCTAssertTrue(FastSettings.isRightToLeftLanguage([code]), code)
        }
        for code in ["en", "ru", "de", "zh-hans", "", "en-raw"] {
            XCTAssertFalse(FastSettings.isRightToLeftLanguage([code]), code)
        }
        XCTAssertTrue(FastSettings.isRightToLeftLanguage(["custom-pack", "ar"]))
    }

    func testThePreferenceIsOffByDefaultAndPublishesChanges() {
        let defaults = UserDefaults.standard
        let stored = defaults.object(forKey: "kRightToLeftInterface")
        defer {
            if let stored { defaults.set(stored, forKey: "kRightToLeftInterface") } else { defaults.removeObject(forKey: "kRightToLeftInterface") }
            FastSettings.rightToLeftInterfaceEnabled = stored as? Bool ?? false
        }
        defaults.removeObject(forKey: "kRightToLeftInterface")
        XCTAssertFalse(FastSettings.rightToLeftInterfaceEnabled)
        var seen: [Bool] = []
        let disposable = FastSettings.rightToLeftInterfaceEnabledSignal.start(next: { seen.append($0) })
        FastSettings.rightToLeftInterfaceEnabled = true
        XCTAssertTrue(FastSettings.rightToLeftInterfaceEnabled)
        FastSettings.rightToLeftInterfaceEnabled = false
        disposable.dispose()
        XCTAssertEqual(seen.last, false)
        XCTAssertTrue(seen.contains(true))
    }
}
