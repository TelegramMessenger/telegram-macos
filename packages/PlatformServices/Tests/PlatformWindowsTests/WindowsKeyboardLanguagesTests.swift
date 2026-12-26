import Foundation
import PlatformWindows
import XCTest

final class WindowsKeyboardLanguagesTests: XCTestCase {
    private typealias Layout = WindowsKeyboardLanguages.Layout
    private let us = Layout(handle: 0x04090409)
    private let uk = Layout(handle: 0x08090809)
    private let ru = Layout(handle: 0x04190419)
    private let center = NotificationCenter()

    func testLowWordSelectsLanguageEvenForSignExtendedIME() {
        XCTAssertEqual(us.language, "en")
        XCTAssertEqual(ru.language, "ru")
        XCTAssertEqual(Layout(handle: 0xffffffffe0010411).language, "ja")
        XCTAssertEqual(Layout(handle: 0x04090407).language, "de")
        XCTAssertNil(Layout(handle: 0, languageTag: "en-US").language)
        XCTAssertNil(Layout(handle: 0xffff).language)
    }

    func testTransientIdentifiersRequireCurrentMetadata() {
        for id: UInt64 in [0x1000, 0x2000, 0x2400, 0x2800, 0x2c00] {
            XCTAssertNil(Layout(handle: id).language)
            XCTAssertEqual(Layout(handle: id, languageTag: "sr-Latn-RS").language, "sr")
        }
        for tag in ["", "en--US", "und", "root", "en\0US", "fr-💬", String(repeating: "a", count: 86)] {
            XCTAssertNil(Layout(handle: 0x2000, languageTag: tag).language)
            XCTAssertEqual(Layout(handle: us.handle, languageTag: tag).language, "en")
        }
    }

    func testChangeAheadOfEnumerationAndRemoval() {
        let source = WindowsKeyboardLanguages(center: center)
        source.refresh(installed: [us, uk], active: uk)
        XCTAssertEqual(source.keyboardLanguages, ["en"])
        source.refresh(installed: [us, uk], active: ru)
        XCTAssertEqual(source.keyboardLanguage, "ru")
        XCTAssertEqual(source.keyboardLanguages, ["en", "ru"])
        source.refresh(installed: [ru, uk], active: ru)
        XCTAssertEqual(source.keyboardLanguages, ["ru", "en"])
        source.refresh(installed: [], active: nil)
        XCTAssertNil(source.keyboardLanguage)
        XCTAssertTrue(source.keyboardLanguages.isEmpty)
    }

    func testReusedTransientHandleReplacesStaleLanguage() {
        let source = WindowsKeyboardLanguages(center: center)
        let french = Layout(handle: 0x2000, languageTag: "fr-FR")
        source.refresh(installed: [us, french], active: french)
        source.refresh(installed: [us, french], active: Layout(handle: 0x2000, languageTag: "it_IT"))
        XCTAssertEqual(source.keyboardLanguage, "it")
        XCTAssertEqual(source.keyboardLanguages, ["en", "it"])
        source.refresh(installed: [us, french], active: Layout(handle: 0x2000))
        XCTAssertNil(source.keyboardLanguage)
        XCTAssertEqual(source.keyboardLanguages, ["en"])
    }

    func testObserverReadsCommittedStateAndOnlyMeaningfulChangesFire() {
        let source = WindowsKeyboardLanguages(center: center)
        let changes = expectation(description: "initial, different layout, changed languages")
        changes.expectedFulfillmentCount = 3
        changes.assertForOverFulfill = true
        let token = center.addObserver(forName: source.keyboardSelectionDidChange, object: nil, queue: nil) { note in
            let sender = note.object as? WindowsKeyboardLanguages
            XCTAssertEqual(sender?.keyboardLanguage, "en")
            XCTAssertEqual(sender?.keyboardLanguages.first, "en")
            changes.fulfill()
        }
        defer { center.removeObserver(token) }
        source.refresh(installed: [us], active: us)
        source.refresh(installed: [us, uk], active: us)
        source.refresh(installed: [us, uk], active: uk)
        source.refresh(installed: [us, uk], active: uk)
        source.refresh(installed: [us, uk, ru], active: uk)
        wait(for: [changes], timeout: 1)
    }
}
