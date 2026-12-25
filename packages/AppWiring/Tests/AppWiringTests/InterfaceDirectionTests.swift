@testable import AppWiring
import InAppSettings
import Localization
import LoomUI
import TelegramCore
import XCTest

final class InterfaceDirectionTests: XCTestCase {
    private func language(_ code: String, base: String? = nil, plural: String? = nil) -> TelegramLocalization {
        TelegramLocalization(primaryLanguage: Language(languageCode: code, customPluralizationCode: plural, strings: [:]),
                             secondaryLanguage: base.map { Language(languageCode: $0, customPluralizationCode: nil, strings: [:]) }, localizedName: code)
    }

    private func apply(_ code: String) {
        applyUILocalization(LocalizationSettings(primaryComponent: LocalizationComponent(languageCode: code, localizedName: code, localization: Localization(version: 1, entries: []), customPluralizationCode: nil), secondaryComponent: nil))
    }

    private func settle() {
        let settled = expectation(description: "The main queue is empty")
        DispatchQueue.main.async { DispatchQueue.main.async { settled.fulfill() } }
        wait(for: [settled], timeout: 5)
    }

    func testTheLanguageAndTheSwitchDecideTogether() {
        for turned in [language("ar"), language("he"), language("fa"), language("ur"), language("custom", base: "ar"), language("custom", plural: "fa")] {
            XCTAssertTrue(AppInterfaceDirection.isRightToLeft(turned, enabled: true), turned.localizedName)
            XCTAssertFalse(AppInterfaceDirection.isRightToLeft(turned, enabled: false), turned.localizedName)
            XCTAssertFalse(AppInterfaceDirection.isRightToLeft(turned, enabled: true, forced: false), turned.localizedName)
        }
        for straight in [language("en"), language("ru"), language("custom", base: "de")] {
            XCTAssertFalse(AppInterfaceDirection.isRightToLeft(straight, enabled: true), straight.localizedName)
            XCTAssertTrue(AppInterfaceDirection.isRightToLeft(straight, enabled: false, forced: true), straight.localizedName)
        }
    }

    func testTheInterfaceTurnsWithTheLanguageAndTheSwitch() {
        let enabled = FastSettings.rightToLeftInterfaceEnabled
        var turns: [Bool] = []
        apply("ar")
        FastSettings.rightToLeftInterfaceEnabled = true
        let following = AppInterfaceDirection.follow {
            XCTAssertEqual(LoomView.interfaceRightToLeft, $0)
            turns.append($0)
        }
        defer {
            following.dispose()
            FastSettings.rightToLeftInterfaceEnabled = enabled
            apply("en")
            LoomView.setInterfaceRightToLeft(false)
        }
        settle()
        XCTAssertEqual(turns, [true])
        FastSettings.rightToLeftInterfaceEnabled = false
        settle()
        XCTAssertEqual(turns, [true, false])
        FastSettings.rightToLeftInterfaceEnabled = true
        settle()
        apply("he")
        settle()
        XCTAssertEqual(turns, [true, false, true])
        apply("en")
        settle()
        XCTAssertEqual(turns, [true, false, true, false])
    }
}
