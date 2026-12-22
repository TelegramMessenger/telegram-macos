import Foundation
import PlatformServices
import PlatformWindows
import XCTest

final class WindowsKeyboardLanguagesTests: XCTestCase {
    private func handle(_ language: UInt16, device: UInt16 = 0) -> UInt64 {
        UInt64(device) << 16 | UInt64(language)
    }

    func testResolvesRegularHandlesThroughThePrimaryLanguageTable() {
        XCTAssertEqual(WindowsKeyboardLanguages.language(for: .init(handle: 0x0409)), "en")
        XCTAssertEqual(WindowsKeyboardLanguages.language(for: .init(handle: 0x0419)), "ru")
        XCTAssertEqual(WindowsKeyboardLanguages.language(for: .init(handle: 0x0809)), "en")
        XCTAssertEqual(WindowsKeyboardLanguages.language(for: .init(handle: 0x0C0A)), "es")
    }

    func testSignExtendedHandlesUseTheLowWord() {
        let extended: UInt64 = 0xFFFFFFFFFFFF0419
        XCTAssertEqual(WindowsKeyboardLanguages.language(for: .init(handle: extended)), "ru")
    }

    func testTemporaryHandlesRequireTheHostTagAndNeverGuess() {
        let temporary = handle(0xF001)
        XCTAssertNil(WindowsKeyboardLanguages.language(for: .init(handle: temporary)))
        XCTAssertEqual(WindowsKeyboardLanguages.language(for: .init(handle: temporary, languageTag: "de-CH")), "de")
    }

    func testInvalidTagsAreRejected() {
        let temporary = handle(0xF002)
        XCTAssertNil(WindowsKeyboardLanguages.language(for: .init(handle: temporary, languageTag: "")))
        XCTAssertNil(WindowsKeyboardLanguages.language(for: .init(handle: temporary, languageTag: "not a language!")))
        XCTAssertNil(WindowsKeyboardLanguages.language(for: .init(handle: temporary, languageTag: "x")))
        XCTAssertNil(WindowsKeyboardLanguages.language(for: .init(handle: temporary, languageTag: "abcdefgh")))
    }

    func testLanguageListPreservesOrderAndCollapsesDuplicates() {
        let languages = WindowsKeyboardLanguages(layouts: [
            .init(handle: 0x0409),
            .init(handle: 0x0419),
            .init(handle: 0x0809),
        ])
        XCTAssertEqual(languages.keyboardLanguages, ["en", "ru"])
    }

    func testSelectionFollowsTheActiveLayout() {
        let languages = WindowsKeyboardLanguages(layouts: [
            .init(handle: 0x0409),
            .init(handle: 0x0419),
        ], selection: 0x0419)
        XCTAssertEqual(languages.keyboardLanguage, "ru")
        languages.selectLayout(0x0409)
        XCTAssertEqual(languages.keyboardLanguage, "en")
    }

    func testSelectionArrivingBeforeTheLayoutListResolvesOnRefresh() {
        let languages = WindowsKeyboardLanguages()
        languages.selectLayout(0x0419)
        XCTAssertNil(languages.keyboardLanguage)
        languages.updateLayouts([.init(handle: 0x0409), .init(handle: 0x0419)])
        XCTAssertEqual(languages.keyboardLanguage, "ru")
    }

    func testSwitchingBetweenTwoEnglishLayoutsDoesNotNotify() {
        let languages = WindowsKeyboardLanguages(layouts: [
            .init(handle: 0x0409),
            .init(handle: 0x0809),
        ], selection: 0x0409)
        var calls = 0
        let observation = languages.observeSelectionChanges { calls += 1 }
        languages.selectLayout(0x0809)
        XCTAssertEqual(calls, 0)
        XCTAssertEqual(languages.keyboardLanguage, "en")
        observation.cancel()
    }

    func testRemovalDropsTheLanguageAndFallsBack() {
        let languages = WindowsKeyboardLanguages(layouts: [
            .init(handle: 0x0409),
            .init(handle: 0x0419),
        ], selection: 0x0419)
        var calls = 0
        let observation = languages.observeSelectionChanges { calls += 1 }
        languages.updateLayouts([.init(handle: 0x0409)])
        XCTAssertEqual(languages.keyboardLanguages, ["en"])
        XCTAssertEqual(languages.keyboardLanguage, "en")
        XCTAssertEqual(calls, 1)
        observation.cancel()
    }

    func testReusedTemporaryIDFollowsTheCurrentTag() {
        let temporary = handle(0xF005)
        let languages = WindowsKeyboardLanguages(layouts: [
            .init(handle: 0x0409),
            .init(handle: temporary, languageTag: "ko"),
        ], selection: temporary)
        XCTAssertEqual(languages.keyboardLanguage, "ko")
        languages.updateLayouts([
            .init(handle: 0x0409),
            .init(handle: temporary, languageTag: "vi"),
        ])
        XCTAssertEqual(languages.keyboardLanguage, "vi")
    }

    func testObserversReadConsistentStateSynchronously() {
        let languages = WindowsKeyboardLanguages(layouts: [.init(handle: 0x0409), .init(handle: 0x0419)], selection: 0x0409)
        var observed: String??
        let observation = languages.observeSelectionChanges {
            observed = languages.keyboardLanguage
        }
        languages.selectLayout(0x0419)
        XCTAssertEqual(observed ?? nil, "ru")
        observation.cancel()
    }

    func testCancellationStopsNotifications() {
        let languages = WindowsKeyboardLanguages(layouts: [.init(handle: 0x0409), .init(handle: 0x0419)], selection: 0x0409)
        var calls = 0
        let observation = languages.observeSelectionChanges { calls += 1 }
        observation.cancel()
        languages.selectLayout(0x0419)
        XCTAssertEqual(calls, 0)
    }
}
