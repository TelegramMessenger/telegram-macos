@testable import ClientApp
import ClientSecurity
import ClientSession
import ClientTestSupport
import Foundation
import LoomCore
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientAlertSettingsTests: XCTestCase {
    private var platform: RecordingPlatform!

    override func setUp() {
        platform = RecordingPlatform()
        Platform.install(platform)
    }

    override func tearDown() { Platform.install(Platform.headless()) }

    func testEverySwitchOfThisDeviceWorksOnThePage() throws {
        let sample = try SampleApp(self)
        func shows(_ field: String, _ value: Value) throws { try sample.settle("\(field) \(value)") { sample.page?.value("prefs").fields?[field] == value } }
        sample.size.height = 2600
        try sample.open("notifications", "Notifications")
        let switches: [(id: String, field: String, on: Value, off: Value)] = [
            ("enabled", "enabled", true, false), ("messagePreviews", "previews", true, false), ("bounce", "attention", false, true), ("snoof", "showNotificationsOutOfFocus", false, true), ("unreadCountCategory", "unreadCountCategory", "chats", "messages"),
            ("includeGroups", "unreadTags", ["group", "channel"], ["channel"]), ("includeChannels", "unreadTags", ["group", "channel"], ["group"]), ("badgeEnabled", "badge", true, false),
        ]
        for (id, field, on, off) in switches {
            try shows(field, on)
            try sample.tap(id)
            try shows(field, off)
            try sample.tap(id)
            try shows(field, on)
        }
        try sample.tap("messageEffect")
        XCTAssertEqual(sample.page?.value("prefs").fields?["inAppSounds"], false)
        try sample.open("tone", "Notification Sound")
        try sample.tap("none")
        try sample.back("Notifications")
        try sample.settle("sound") { sample.texts("tone").last == "None" }
        XCTAssertEqual(first(appNotificationSettings(accountManager: sample.app.session.manager))?.tone, PeerMessageSound.none)
        try sample.open("privateChats", "Private Chats")
        try sample.settle("sound of the category") { sample.page?.value("prefs") != nil && sample.texts("sound").last?.contains("None") == true }
    }

    func testTheSwitchesSurviveARestart() throws {
        _ = clientTestLogs
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("client-tests-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        func session() throws -> ClientSession { try ClientSession(vault: ClientVault(root: root.path), testing: true, version: "1", device: "test", online: false) }
        func settings(_ session: ClientSession) -> InAppNotificationSettings? {
            ClientAlertSettings.prepare(session.manager)
            _ = first(session.manager.transaction { _ in 0 })
            return first(appNotificationSettings(accountManager: session.manager))
        }
        var before: ClientSession? = try session(), expected = try XCTUnwrap(before.flatMap(settings))
        XCTAssertEqual(expected, InAppNotificationSettings.defaultSettings.withUpdatedSnoof(false))
        for key in ["enabled", "previews", "attention", "inFocus", "badge", "countMessages", "groups"] {
            expected = try XCTUnwrap(ClientAlertSettings.toggled(key, expected), key)
            ClientAlertSettings.change(before!.manager) { ClientAlertSettings.toggled(key, $0) }
        }
        ClientAlertSettings.change(before!.manager) { ClientAlertSettings.toggled("somethingElse", $0) }
        XCTAssertEqual(before.flatMap(settings), expected)
        XCTAssertEqual([expected.enabled, expected.displayPreviews, expected.badgeEnabled, expected.requestUserAttention, expected.showNotificationsOutOfFocus], [false, false, false, true, true])
        before = nil
        XCTAssertEqual(settings(try session()), expected)
    }

    func testTheSystemIsAskedOnceAndARefusalIsShown() throws {
        platform.recorded.status = .notDetermined
        let sample = try SampleApp(self)
        XCTAssertEqual(platform.recorded.questions, 1)
        platform.recorded.status = .denied
        try sample.open("notifications", "Notifications")
        try sample.settle("refusal") { sample.shows("turnOn") }
    }
}
