import Foundation
import InAppSettings
import Postbox
import SwiftSignalKit
import TelegramCore
@testable import TelegramUtils
import XCTest

final class LaunchSettingsTests: XCTestCase {
    private func launchSettings(in postbox: Postbox) -> LaunchSettings? {
        awaitSignal(postbox.transaction { $0.getPreferencesEntry(key: ApplicationSpecificPreferencesKeys.launchSettings)?.get(LaunchSettings.self) }) ?? nil
    }

    private func updateMessages(in postbox: Postbox) -> [String?] {
        let local = Namespaces.Message.Local
        return awaitSignal(postbox.transaction {
            $0.getMessages(peerId: servicePeerId, namespace: local, from: .upperBound(peerId: servicePeerId, namespace: local),
                           includeFrom: true, to: .lowerBound(peerId: servicePeerId, namespace: local), limit: 10).map(AppUpdateMessage.text(of:))
        }) ?? []
    }

    private func install(_ accounts: Signal<[Postbox], NoError>, version: String = "Version 12.4 (280000)", notes: String = "• Fixes", withNotes: Bool = true, timeout: Double = 2.0) {
        let done = expectation(description: "install")
        installAppUpdate(version: version, notes: notes, withNotes: withNotes, accounts: accounts, timeout: timeout) { done.fulfill() }
        wait(for: [done], timeout: 10)
    }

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
            XCTAssertEqual(launchSettings(in: postbox), LaunchSettings(applyText: "new", previousText: previous, navigation: nil))
        }
    }

    func testInstallAppUpdateSavesForEveryAccountAndDeliversOnce() throws {
        let first = try openFixturePostbox(), second = try openFixturePostbox()
        let expected = TelegramUtils.L.appUpdate.updatedTo("version 12.4 (280000)") + "\n\n• Fixes"
        install(.single([first]), withNotes: false)
        install(.single([first]), notes: " \n ")
        install(.never(), timeout: 0.05)
        XCTAssertNil(launchSettings(in: first))
        _ = awaitSignal(applyUpdateTextIfNeeded(first))
        XCTAssertEqual(updateMessages(in: first), [])
        install(.single([first, second]))
        for postbox in [first, second] {
            XCTAssertEqual(launchSettings(in: postbox)?.applyText, expected)
            _ = awaitSignal(applyUpdateTextIfNeeded(postbox))
            _ = awaitSignal(applyUpdateTextIfNeeded(postbox))
            XCTAssertEqual(updateMessages(in: postbox), [expected])
        }
        install(.single([first]), version: "Version 12.5 (280001)")
        _ = awaitSignal(applyUpdateTextIfNeeded(first))
        XCTAssertEqual(updateMessages(in: first), [expected])
    }
}
