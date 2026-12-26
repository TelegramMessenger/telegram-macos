import Foundation
import InAppSettings
import Postbox
import TelegramUtils
import XCTest

final class LaunchSettingsTests: XCTestCase {
    func testPendingAndPreviousTextRoundTripWithoutPersistingNavigation() throws {
        let decoder = JSONDecoder()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let legacy = Data("{\"at\":\"pending\",\"pt\":\"seen\"}".utf8)
        let decoded = try decoder.decode(LaunchSettings.self, from: legacy)
        XCTAssertEqual(decoded, LaunchSettings(applyText: "pending", previousText: "seen", navigation: nil))
        XCTAssertEqual(try encoder.encode(LaunchSettings(applyText: "pending", previousText: "seen", navigation: .settings)), legacy)
        XCTAssertEqual(try decoder.decode(LaunchSettings.self, from: Data("{}".utf8)), .defaultSettings)
        XCTAssertEqual(try encoder.encode(LaunchSettings.defaultSettings), Data("{}".utf8))
    }

    func testAnUpdateTextKeepsThePreviousText() throws {
        let postbox = try openFixturePostbox()
        let key = ApplicationSpecificPreferencesKeys.launchSettings
        for previous in [nil, "seen"] {
            if let previous { _ = postbox.transaction { $0.updatePreferencesEntry(key: key) { _ in PreferencesEntry(LaunchSettings(applyText: "old", previousText: previous, navigation: nil)) } }.start() }
            _ = addAppUpdateText(postbox, applyText: "new").start()
            let read = expectation(description: "read")
            var stored: LaunchSettings?
            let request = postbox.transaction { $0.getPreferencesEntry(key: key)?.get(LaunchSettings.self) }.start(next: { stored = $0 }, completed: { read.fulfill() })
            wait(for: [read], timeout: 10)
            request.dispose()
            XCTAssertEqual(stored, LaunchSettings(applyText: "new", previousText: previous, navigation: nil))
        }
    }
}
