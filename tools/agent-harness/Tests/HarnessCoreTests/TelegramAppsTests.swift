import Foundation
import XCTest
@testable import HarnessCore

final class TelegramAppsTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("TelegramAppsTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func makeApp(_ name: String, identifier: String = TelegramApps.bundleIdentifier, build: String, version: String = "12.10", localAgent: Bool = false) throws -> URL {
        let url = root.appendingPathComponent("\(name).app")
        let contents = url.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents.appendingPathComponent("Resources"), withIntermediateDirectories: true)
        let info: [String: Any] = ["CFBundleIdentifier": identifier, "CFBundleVersion": build, "CFBundleShortVersionString": version]
        XCTAssertTrue(NSDictionary(dictionary: info).write(to: contents.appendingPathComponent("Info.plist"), atomically: true))
        if localAgent {
            try FileManager.default.createDirectory(at: url.appendingPathComponent(TelegramApps.harnessMarker), withIntermediateDirectories: true)
        }
        return url
    }

    private func app(_ name: String, harness: Bool, identifier: String = TelegramApps.bundleIdentifier) -> TelegramApp {
        return TelegramApp(url: URL(fileURLWithPath: "/Applications/\(name).app"), bundleIdentifier: identifier, version: "12.10", build: harness ? "283456.4015" : "283233", isHarness: harness)
    }

    func testHarnessBuildNumber() {
        XCTAssertTrue(TelegramApps.isHarnessBuildNumber("283456.4015"))
        XCTAssertFalse(TelegramApps.isHarnessBuildNumber("283456"))
        XCTAssertFalse(TelegramApps.isHarnessBuildNumber("283456."))
        XCTAssertFalse(TelegramApps.isHarnessBuildNumber("1.2.3"))
        XCTAssertFalse(TelegramApps.isHarnessBuildNumber("12.a"))
        XCTAssertFalse(TelegramApps.isHarnessBuildNumber(""))
    }

    func testReadsBundles() throws {
        let regular = try XCTUnwrap(TelegramApps.app(at: makeApp("Regular", build: "283233")))
        XCTAssertFalse(regular.isHarness)
        XCTAssertEqual(regular.title, "Telegram 12.10")
        XCTAssertTrue(try XCTUnwrap(TelegramApps.app(at: makeApp("Debug", build: "283456", localAgent: true))).isHarness)
        XCTAssertTrue(try XCTUnwrap(TelegramApps.app(at: makeApp("CI", build: "283456.4015"))).isHarness)
        let desktop = try XCTUnwrap(TelegramApps.app(at: makeApp("Telegram Desktop", identifier: "com.tdesktop.Telegram", build: "1.2", localAgent: true)))
        XCTAssertFalse(desktop.isHarness)
        XCTAssertEqual(desktop.title, "Telegram Desktop")
        XCTAssertNil(TelegramApps.app(at: root.appendingPathComponent("Missing.app")))
    }

    func testNoProblemWhenConnected() {
        XCTAssertNil(TelegramApps.problem(installed: [], running: [app("Telegram", harness: false)], refused: [], connected: true))
    }

    func testNothingInstalled() {
        XCTAssertEqual(TelegramApps.problem(installed: [], running: [], refused: [], connected: false), .notInstalled(others: []))
    }

    func testOnlyRegularInstalled() {
        let regular = app("Telegram", harness: false)
        XCTAssertEqual(TelegramApps.problem(installed: [regular], running: [], refused: [], connected: false), .notInstalled(others: [regular]))
    }

    func testRegularRunningWithoutHarness() {
        let regular = app("Telegram", harness: false)
        XCTAssertEqual(TelegramApps.problem(installed: [regular], running: [regular], refused: [], connected: false), .wrongBuildRunning(regular, harness: nil))
    }

    func testRegularRunningWithHarnessInstalled() {
        let regular = app("Telegram", harness: false)
        let harness = app("Telegram Harness", harness: true)
        XCTAssertEqual(TelegramApps.problem(installed: [regular, harness], running: [regular], refused: [], connected: false), .wrongBuildRunning(regular, harness: harness))
    }

    func testHarnessInstalledNotRunningIsFine() {
        XCTAssertNil(TelegramApps.problem(installed: [app("Telegram", harness: false), app("Telegram Harness", harness: true)], running: [], refused: [], connected: false))
    }

    func testHarnessRunningIsFine() {
        let harness = app("Telegram", harness: true)
        XCTAssertNil(TelegramApps.problem(installed: [harness], running: [harness], refused: [], connected: false))
    }

    func testDesktopRunningIsNotTheWrongBuild() {
        let desktop = app("Telegram Desktop", harness: false, identifier: "com.tdesktop.Telegram")
        let harness = app("Telegram", harness: true)
        XCTAssertNil(TelegramApps.problem(installed: [desktop, harness], running: [desktop], refused: [], connected: false))
        XCTAssertEqual(TelegramApps.problem(installed: [desktop], running: [desktop], refused: [], connected: false), .notInstalled(others: [desktop]))
    }

    func testRefusedHarness() {
        let harness = app("Telegram", harness: true)
        XCTAssertEqual(TelegramApps.problem(installed: [harness], running: [harness], refused: [harness], connected: false), .refused(harness))
    }

    func testRefusedPidsExpire() {
        let now = Date()
        XCTAssertTrue(ClientPeer.shouldLogRefusal(pid: 987_654, now: now))
        XCTAssertTrue(ClientPeer.refusedRecently(now: now.addingTimeInterval(10)).contains(987_654))
        XCTAssertFalse(ClientPeer.refusedRecently(now: now.addingTimeInterval(500)).contains(987_654))
    }
}
