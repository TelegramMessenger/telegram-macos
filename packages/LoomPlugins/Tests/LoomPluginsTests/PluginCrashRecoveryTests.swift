import XCTest
@testable import LoomPlugins

final class PluginCrashRecoveryTests: XCTestCase {
    private func record(enabled: Bool = true, notice: String? = nil, strikes: Int? = nil) -> LoomPluginRecord {
        let manifest = LoomPluginManifest(
            format: 1, id: "org.example.crash", name: "Crash Probe", version: .initial, author: "Author",
            minimumEngineVersion: .initial, documents: ["overlay": "documents/overlay.loom"], permissions: [],
            extensions: [LoomPluginManifest.Entry(id: "overlay", point: .overlay, document: "overlay", title: "Overlay")]
        )
        var record = LoomPluginRecord(manifest: manifest, digest: String(repeating: "a", count: 64), signer: nil, grants: [], enabled: enabled,
                                      notice: notice, developmentFolder: nil, badges: nil, scheduledNotifications: nil, scheduledMutePolicy: nil)
        record.crashStrikes = strikes
        return record
    }

    private func recover(_ record: LoomPluginRecord, crashed: Bool) -> LoomPluginRecord {
        let id = record.manifest.id
        return LoomPluginRegistry.recoverAfterLaunch([id: record], crashed: crashed ? [id] : [])[id]!
    }

    func testAStopWithoutACrashKeepsThePluginOn() {
        let after = recover(record(), crashed: false)
        XCTAssertTrue(after.enabled)
        XCTAssertNil(after.notice)
        XCTAssertNil(after.crashStrikes)
    }

    func testTheFirstCrashWarnsAndTheSecondInARowTurnsThePluginOff() {
        let first = recover(record(), crashed: true)
        XCTAssertTrue(first.enabled)
        XCTAssertEqual(first.notice, LoomPluginRegistry.crashWarning)
        XCTAssertEqual(first.crashStrikes, 1)

        let second = recover(first, crashed: true)
        XCTAssertFalse(second.enabled)
        XCTAssertEqual(second.notice, LoomPluginRegistry.crashStop)
    }

    func testACleanRunClearsTheWarningAndTheStrikes() {
        let warned = recover(record(), crashed: true)
        let clean = recover(warned, crashed: false)
        XCTAssertTrue(clean.enabled)
        XCTAssertNil(clean.notice)
        XCTAssertNil(clean.crashStrikes)
        XCTAssertTrue(recover(clean, crashed: true).enabled)
    }

    func testAPluginTurnedOffByTheOldStopRuleComesBack() {
        let after = recover(record(enabled: false, notice: LoomPluginRegistry.legacyStopNotice), crashed: false)
        XCTAssertTrue(after.enabled)
        XCTAssertNil(after.notice)
        let userChoice = recover(record(enabled: false, notice: nil), crashed: false)
        XCTAssertFalse(userChoice.enabled)
    }
}
