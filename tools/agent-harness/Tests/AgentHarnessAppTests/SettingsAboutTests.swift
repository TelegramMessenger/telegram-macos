import AppKit
import XCTest
import TGUIKit
@testable import AgentHarnessApp

@MainActor
final class SettingsAboutTests: XCTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        try SettingsPagesTests.prepareAssets()
    }

    private let now = ISO8601DateFormatter().date(from: "2026-11-12T16:00:00Z")!

    func testAPublishedBuildShowsItsNumberAndCommit() {
        let info = DictatorBuildInfo(info: ["CFBundleShortVersionString": "1.0", "CFBundleVersion": "4108", "DictatorCommit": "6f6d8eb9b", "DictatorBuilt": "2026-11-12T15:45:00Z", "DictatorConfiguration": "release"])
        XCTAssertFalse(info.isLocal)
        XCTAssertEqual(info.versionText, "Version 1.0 (4108)")
        let details = info.details(now: now)
        XCTAssertEqual(details.first, "Commit 6f6d8eb9b")
        XCTAssertEqual(details.count, 2)
        XCTAssertTrue(details[1].hasPrefix("Built "))
        XCTAssertTrue(info.copyText.hasPrefix("Dictator 1.0 (4108), commit 6f6d8eb9b, release, built 2026-11-12T15:45:00Z, macOS "))
    }

    func testALocalBuildSaysSoInsteadOfBuildOne() {
        let info = DictatorBuildInfo(info: ["CFBundleShortVersionString": "1.0", "CFBundleVersion": "1", "DictatorCommit": "6f6d8eb9b+", "DictatorBuilt": "2026-11-12T15:45:00Z", "DictatorConfiguration": "debug"])
        XCTAssertTrue(info.isLocal)
        XCTAssertEqual(info.versionText, "Version 1.0 · Local build")
        XCTAssertEqual(info.details(now: now).first, "Commit 6f6d8eb9b with local changes · Debug")
        XCTAssertFalse(info.versionText.contains("(1)"))
    }

    func testAnUnstampedBundleStillReadsSensibly() {
        let info = DictatorBuildInfo(info: ["CFBundleVersion": "1", "DictatorCommit": "unknown", "DictatorBuilt": "not a date"])
        XCTAssertEqual(info.version, "1.0")
        XCTAssertNil(info.commit)
        XCTAssertNil(info.built)
        XCTAssertEqual(info.details(now: now), [])
        XCTAssertEqual(DictatorBuildInfo(info: [:]).versionText, "Version 1.0 · Local build")
    }

    func testTheModalIsTallEnoughForEveryLine() {
        let info = DictatorBuildInfo(info: ["CFBundleShortVersionString": "1.0", "CFBundleVersion": "4108", "DictatorCommit": "6f6d8eb9b", "DictatorBuilt": "2026-11-12T15:45:00Z"])
        let controller = SettingsAboutController(info: info, now: now)
        let bare = SettingsAboutController(info: DictatorBuildInfo(info: ["CFBundleVersion": "4108"]), now: now)
        XCTAssertGreaterThan(controller.frame.height, bare.frame.height + 20)
        XCTAssertEqual(controller.frame.width, SettingsAboutController.width)
        XCTAssertGreaterThan(bare.frame.height, SettingsAboutController.top + SettingsAboutController.iconSide + SettingsAboutController.buttonHeight + 40)
    }
}
