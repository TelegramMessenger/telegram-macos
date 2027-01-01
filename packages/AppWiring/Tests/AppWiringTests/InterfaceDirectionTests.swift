@testable import AppWiring
import Foundation
import InAppSettings
import Localization
import LoomNavigation
import LoomUI
import TelegramCore
import XCTest

final class InterfaceDirectionTests: XCTestCase {
    func testFoldersResizeAtTheirOwnEdge() {
        let screen = CGRect(x: -1000, y: 0, width: 1000, height: 800), frame = CGRect(x: -900, y: 50, width: 800, height: 600)
        func move(_ delta: CGFloat, right: Bool = false, fixed: Bool = false, movable: Bool = true) -> (frame: CGRect?, minimum: CGSize) {
            folderWindow(frame, screen: screen, fixed: fixed, width: delta < 0 ? 0 : 80, delta: delta, onRight: right, movable: movable)
        }
        XCTAssertEqual(move(80).frame, CGRect(x: -980, y: 50, width: 880, height: 600))
        XCTAssertEqual(move(80, right: true).frame, CGRect(x: -900, y: 50, width: 880, height: 600))
        XCTAssertEqual(move(80, movable: false).frame, move(80, right: true).frame)
        XCTAssertEqual(move(-80).frame, CGRect(x: -820, y: 50, width: 720, height: 600))
        XCTAssertEqual(move(300).frame, CGRect(x: -1000, y: 50, width: 1000, height: 600))
        XCTAssertEqual(move(0).minimum, CGSize(width: 460, height: 550))
        XCTAssertEqual(move(-80).minimum.width, 380)
        XCTAssertNil(move(0).frame)
        XCTAssertNil(move(80, fixed: true).frame)
        let tile = CGRect(x: -1000, y: 0, width: 500, height: 800)
        XCTAssertNil(folderWindow(tile, screen: screen, fixed: false, width: 80, delta: 80, onRight: false).frame)
        let small = CGRect(x: 0, y: 0, width: 350, height: 440)
        XCTAssertEqual(folderWindow(frame, screen: small, fixed: false, width: 80, delta: 0, onRight: false).minimum, small.size)
        XCTAssertNil(folderWindow(frame, screen: nil, fixed: false, width: 80, delta: 80, onRight: false).frame)
        XCTAssertNil(folderWindow(screen, screen: screen, fixed: false, width: 80, delta: 80, onRight: false).frame)
    }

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
        let enabled = DeviceSettings.rightToLeftInterfaceEnabled
        var turns: [Bool] = []
        apply("ar")
        DeviceSettings.rightToLeftInterfaceEnabled = true
        let following = AppInterfaceDirection.follow {
            XCTAssertEqual(LoomNavigationStage.rightToLeft, $0)
            turns.append($0)
        }
        defer {
            following.dispose()
            DeviceSettings.rightToLeftInterfaceEnabled = enabled
            apply("en")
            LoomNavigationStage.turnPages(rightToLeft: false)
        }
        settle()
        XCTAssertEqual(turns, [true])
        DeviceSettings.rightToLeftInterfaceEnabled = false
        settle()
        XCTAssertEqual(turns, [true, false])
        DeviceSettings.rightToLeftInterfaceEnabled = true
        settle()
        apply("he")
        settle()
        XCTAssertEqual(turns, [true, false, true])
        apply("en")
        settle()
        XCTAssertEqual(turns, [true, false, true, false])
    }
}
