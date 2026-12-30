import AccountTestSupport
import Foundation
import InAppSettings
import SwiftSignalKit
import TelegramCore
@testable import TelegramUtils
import XCTest

final class LaunchSettingsTests: XCTestCase {
    private func openFixtureEngine() throws -> TelegramEngine {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { OfflineAccount.removeAccountDirectory(root) }
        return TelegramEngine(account: try OfflineAccount.open(at: root.path).account)
    }

    private func launchSettings(in engine: TelegramEngine) -> LaunchSettings? {
        (awaitSignal(engine.data.get(TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: ApplicationSpecificPreferencesKeys.launchSettings))) ?? nil)?.get(LaunchSettings.self)
    }

    private func updateMessages(in engine: TelegramEngine) -> [String?] {
        awaitSignal(engine.messages.messagesInIdRange(peerId: servicePeerId, namespaces: [Namespaces.Message.Local], range: 0 ..< Int32.max))?.map { AppUpdateMessage.text(of: $0._asMessage()) } ?? []
    }

    private func install(_ accounts: Signal<[TelegramEngine], NoError>, version: String = "Version 12.4 (280000)", notes: String = "• Fixes", withNotes: Bool = true, timeout: Double = 2.0) {
        let done = expectation(description: "install")
        installAppUpdate(version: version, notes: notes, withNotes: withNotes, accounts: accounts, timeout: timeout) { done.fulfill() }
        wait(for: [done], timeout: 10)
    }

    func testPendingAndPreviousTextRoundTripWithoutPersistingNavigation() throws {
        let decoder = JSONDecoder(), encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let legacy = Data("{\"at\":\"pending\",\"pt\":\"seen\"}".utf8)
        let decoded = try decoder.decode(LaunchSettings.self, from: legacy)
        XCTAssertEqual(decoded, LaunchSettings(applyText: "pending", previousText: "seen", navigation: nil))
        XCTAssertEqual(try encoder.encode(LaunchSettings(applyText: "pending", previousText: "seen", navigation: .settings)), legacy)
        XCTAssertEqual(try decoder.decode(LaunchSettings.self, from: Data("{}".utf8)), .defaultSettings)
        XCTAssertEqual(try encoder.encode(LaunchSettings.defaultSettings), Data("{}".utf8))
    }

    func testAnUpdateTextKeepsThePreviousText() throws {
        let engine = try openFixtureEngine(), key = ApplicationSpecificPreferencesKeys.launchSettings
        for previous in [nil, "seen"] {
            if let previous { _ = awaitSignal(engine.updateSetting(key, default: .defaultSettings) { _ in LaunchSettings(applyText: "old", previousText: previous, navigation: nil) }) }
            _ = addAppUpdateText(engine, applyText: "new").start()
            XCTAssertEqual(launchSettings(in: engine), LaunchSettings(applyText: "new", previousText: previous, navigation: nil))
        }
    }

    func testInstallAppUpdateSavesForEveryAccountAndDeliversOnce() throws {
        let first = try openFixtureEngine(), second = try openFixtureEngine()
        let expected = TelegramUtils.L.appUpdate.updatedTo("version 12.4 (280000)") + "\n\n• Fixes"
        install(.single([first]), withNotes: false)
        install(.single([first]), notes: " \n ")
        install(.never(), timeout: 0.05)
        XCTAssertNil(launchSettings(in: first))
        _ = awaitSignal(applyUpdateTextIfNeeded(first))
        XCTAssertEqual(updateMessages(in: first), [])
        install(.single([first, second]))
        for engine in [first, second] {
            XCTAssertEqual(launchSettings(in: engine)?.applyText, expected)
            _ = awaitSignal(applyUpdateTextIfNeeded(engine))
            _ = awaitSignal(applyUpdateTextIfNeeded(engine))
            XCTAssertEqual(updateMessages(in: engine), [expected])
        }
        install(.single([first]), version: "Version 12.5 (280001)")
        _ = awaitSignal(applyUpdateTextIfNeeded(first))
        XCTAssertEqual(updateMessages(in: first), [expected])
    }
}
