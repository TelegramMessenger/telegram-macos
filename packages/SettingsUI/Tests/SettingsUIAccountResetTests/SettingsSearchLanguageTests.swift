import TelegramCore
import XCTest
@testable import SettingsUI

final class SettingsSearchLanguageTests: XCTestCase {
    func testSavedAndOfficialLanguageOrder() {
        func language(_ code: String, _ title: String, official: Bool = false) -> LocalizationInfo {
            LocalizationInfo(languageCode: code, baseLanguageCode: nil, customPluralizationCode: nil, title: title, localizedTitle: title, isOfficial: official, totalStringCount: 0, translatedStringCount: 0, platformUrl: "")
        }
        let first = language("one", "First saved")
        let replacement = language("two", "Official replacement", official: true)
        let third = language("three", "Second saved")
        let saved = [first, language("two", "Old saved"), third, language("three", "Later saved")]
        let official = [replacement, language("two", "Later official", official: true)]
        XCTAssertEqual(settingsSearchLocalizations(saved: saved, official: official, activeLanguageCode: nil), [first, third, replacement])
        XCTAssertEqual(settingsSearchLocalizations(saved: saved, official: official, activeLanguageCode: "three"), [first, replacement])
        XCTAssertEqual(settingsSearchLocalizations(saved: saved, official: official, activeLanguageCode: "two"), [first, third])
        XCTAssertEqual(settingsSearchLocalizations(saved: saved, official: [], activeLanguageCode: nil), [])
    }
}
