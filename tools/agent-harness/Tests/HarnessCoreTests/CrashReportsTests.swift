import XCTest
@testable import HarnessCore

final class CrashReportsTests: XCTestCase {
    private var directory: URL!
    private var defaults: UserDefaults!
    private var suiteName = ""
    private let launched = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUpWithError() throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("crash-reports-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        suiteName = "CrashReportsTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        defaults.removePersistentDomain(forName: suiteName)
    }

    @discardableResult
    private func report(_ name: String, after seconds: TimeInterval, bugType: String = "309", bundleIdentifier: String? = HarnessCrashReports.bundleIdentifier, procPath: String = "/Applications/Dictator.app/Contents/MacOS/Dictator") throws -> URL {
        let header: [String: Any] = ["app_name": "Dictator", "app_version": "1.0", "build_version": "3977", "bug_type": bugType, "incident_id": UUID().uuidString]
        var body: [String: Any] = ["procPath": procPath, "threads": [], "usedImages": []]
        if let bundleIdentifier {
            body["bundleInfo"] = ["CFBundleIdentifier": bundleIdentifier]
        }
        var data = try JSONSerialization.data(withJSONObject: header)
        data.append(UInt8(ascii: "\n"))
        data.append(try JSONSerialization.data(withJSONObject: body))
        let url = directory.appendingPathComponent(name)
        try data.write(to: url)
        try FileManager.default.setAttributes([.modificationDate: launched.addingTimeInterval(seconds)], ofItemAtPath: url.path)
        return url
    }

    func testOnlyNewTeleharnessCrashesAreOfferedOnce() throws {
        let store = HarnessCrashReports(directory: directory, defaults: defaults, now: launched)
        try report("Dictator-old.ips", after: -60)
        let first = try report("Dictator-2026-11-03-235714.ips", after: 10)
        let second = try report("Dictator-2026-11-04-090000.ips", after: 20, procPath: "/Users/USER/Downloads/Dictator.app/Contents/MacOS/Dictator")
        try report("Dictator-hang.ips", after: 30, bugType: "288")
        try report("Dictator-impostor.ips", after: 40, bundleIdentifier: "com.example.teleharness")
        try report("Dictator-helper.ips", after: 50, procPath: "/Applications/Dictator.app/Contents/MacOS/agent-desktop")
        try report("Telegram-2026-11-04.ips", after: 60)
        try Data("not json".utf8).write(to: directory.appendingPathComponent("Dictator-broken.ips"))

        XCTAssertEqual(store.pending().map(\.lastPathComponent), [second.lastPathComponent, first.lastPathComponent])

        store.markHandled(store.pending())
        XCTAssertTrue(store.pending().isEmpty)
        XCTAssertTrue(HarnessCrashReports(directory: directory, defaults: defaults, now: launched.addingTimeInterval(1000)).pending().isEmpty)

        let next = try report("Dictator-2026-11-05-000000.ips", after: 100)
        XCTAssertEqual(store.pending().map(\.lastPathComponent), [next.lastPathComponent])
    }

    func testCrashesFromBeforeTheRenameAreStillOffered() throws {
        let store = HarnessCrashReports(directory: directory, defaults: defaults, now: launched)
        let former = try report("Teleharness-2026-11-03-235714.ips", after: 10, procPath: "/Applications/Teleharness.app/Contents/MacOS/Teleharness")
        let current = try report("Dictator-2026-11-04-090000.ips", after: 20, procPath: "/Applications/Teleharness.app/Contents/MacOS/Dictator")
        try report("Teleharness-other.ips", after: 30, procPath: "/Applications/Other.app/Contents/MacOS/Other")
        XCTAssertEqual(store.pending().map(\.lastPathComponent), [current.lastPathComponent, former.lastPathComponent])
    }

    func testTheFirstLaunchDoesNotOfferEarlierCrashes() throws {
        try report("Dictator-before-install.ips", after: -10)
        XCTAssertTrue(HarnessCrashReports(directory: directory, defaults: defaults, now: launched).pending().isEmpty)
        XCTAssertTrue(HarnessCrashReports(directory: directory.appendingPathComponent("missing"), defaults: defaults, now: launched).pending().isEmpty)
    }
}
