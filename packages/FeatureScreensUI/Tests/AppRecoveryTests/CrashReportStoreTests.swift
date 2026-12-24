import SwiftSignalKit
import XCTest
@testable import AppRecovery

final class CrashReportStoreTests: XCTestCase {
    private var directory: URL!, defaults: UserDefaults!, suiteName = ""
    private let home = "/Users/tester", executable = "/Users/tester/Applications/Telegram.app/Contents/MacOS/Telegram", key = "crashReports.handled.test"

    override func setUpWithError() throws {
        try super.setUpWithError()
        let id = UUID().uuidString
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("CrashReportStoreTests-\(id)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        suiteName = "CrashReportStoreTests-\(id)"; defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: suiteName); super.tearDown() }

    private func store(now: Date) -> CrashReportStore {
        CrashReportStore(handledKey: key, directory: directory, executablePath: executable, homeDirectory: home, defaults: defaults, now: now)
    }

    @discardableResult
    private func writeReport(_ name: String, procPath: String, bugType: String = "309", incident: String = UUID().uuidString, bundleId: String? = nil, date: Date) throws -> String {
        let header: [String: Any] = ["app_name": "Telegram", "app_version": "12.10", "build_version": "283256", "bug_type": bugType, "incident_id": incident]
        var body: [String: Any] = ["procPath": procPath, "threads": [], "usedImages": []]
        if let bundleId { body["bundleInfo"] = ["CFBundleIdentifier": bundleId, "CFBundleShortVersionString": "1.0", "CFBundleVersion": "3977"] }
        var data = try JSONSerialization.data(withJSONObject: header)
        data.append(UInt8(ascii: "\n")); data.append(try JSONSerialization.data(withJSONObject: body, options: [.prettyPrinted]))
        let url = directory.appendingPathComponent(name)
        let unfinished = FileManager.default.temporaryDirectory.appendingPathComponent(directory.lastPathComponent + name)
        try data.write(to: unfinished); try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: unfinished.path)
        try FileManager.default.moveItem(at: unfinished, to: url)
        return url.lastPathComponent
    }

    private func markHandledAndWait(_ target: CrashReportStore, _ reports: [CrashReport]) {
        target.markHandled(reports)
        let handled = expectation(description: "handled")
        _ = target.reports.start(next: { if $0.isEmpty { handled.fulfill() } })
        wait(for: [handled], timeout: 5)
    }

    func testFilteringLimitMissingDirAndPersistence() throws {
        let t0 = Date(timeIntervalSince1970: 1_000_000), s = store(now: t0)
        for (name, path, bug, inc, dt) in [
            ("Telegram-old.ips", executable, "309", "0", -60.0),
            ("Telegram-anonymized.ips", "/Users/USER/Applications/Telegram.app/Contents/MacOS/Telegram", "309", "A", 10),
            ("Telegram-exact.ips", executable, "309", "B", 20),
            ("Telegram-other-channel.ips", "/Applications/Telegram.app/Contents/MacOS/Telegram", "309", "0", 30),
            ("Telegram-hang.ips", executable, "288", "0", 40),
            ("Other-app.ips", executable, "309", "0", 50),
        ] { try writeReport(name, procPath: path, bugType: bug, incident: inc, date: t0.addingTimeInterval(dt)) }
        try "not json".write(to: directory.appendingPathComponent("Telegram-broken.ips"), atomically: true, encoding: .utf8)

        let reports = s.scan()
        XCTAssertEqual(reports.map(\.url.lastPathComponent), ["Telegram-exact.ips", "Telegram-anonymized.ips"])
        XCTAssertTrue(reports.map(\.incidentId) == ["B", "A"] && reports.first?.buildVersion == "283256" && store(now: t0.addingTimeInterval(1000)).scan().count == 2)
        s.rescan(); markHandledAndWait(s, reports); XCTAssertTrue(s.scan().isEmpty)
        for i in 0 ..< 8 { try writeReport("Telegram-\(i).ips", procPath: executable, date: t0.addingTimeInterval(Double(100 + i))) }
        XCTAssertEqual(s.scan().map(\.url.lastPathComponent), ["Telegram-7.ips", "Telegram-6.ips", "Telegram-5.ips", "Telegram-4.ips", "Telegram-3.ips"])
        XCTAssertTrue(CrashReportStore(handledKey: key, directory: directory.appendingPathComponent("missing"), executablePath: executable, homeDirectory: home, defaults: defaults).scan().isEmpty)
    }

    func testBundleIdentifierAndRenamedProcessDiscovery() throws {
        let t0 = Date(timeIntervalSince1970: 5_000_000), bundle = "org.telegram.agent-harness", bin = "/Applications/Dictator.app/Contents/MacOS/Dictator"
        let renamed = CrashReportStore(handledKey: key + ".renamed", processName: "Dictator", formerNames: ["Teleharness"], bundleIdentifier: bundle, directory: directory, defaults: defaults, now: t0)
        for (name, path, bug, bid, dt) in [
            ("Teleharness-2026-11-03-235714.ips", "/Applications/Teleharness.app/Contents/MacOS/Teleharness", "309", bundle, 10.0),
            ("Dictator-2026-11-04-101010.ips", "/Applications/Teleharness.app/Contents/MacOS/Dictator", "309", bundle, 20),
            ("Teleharness-other.ips", "/Applications/Other.app/Contents/MacOS/Other", "309", bundle, 30),
        ] as [(String, String, String, String?, Double)] { try writeReport(name, procPath: path, bugType: bug, bundleId: bid, date: t0.addingTimeInterval(dt)) }
        XCTAssertEqual(renamed.scan().map(\.url.lastPathComponent), ["Dictator-2026-11-04-101010.ips", "Teleharness-2026-11-03-235714.ips"])

        let harness = CrashReportStore(handledKey: key + ".harness", processName: "Dictator", bundleIdentifier: bundle, directory: directory, defaults: defaults, now: t0)
        for (name, path, bug, bid, dt) in [
            ("Dictator-2026-11-03-235714.ips", bin, "309", bundle, 35.0),
            ("Dictator-2026-11-04-101011.ips", "/Users/USER/projects/agent-harness/bin/Dictator.app/Contents/MacOS/Dictator", "309", bundle, 40),
            ("Dictator-old.ips", bin, "309", bundle, -10),
            ("Dictator-impostor.ips", bin, "309", "com.example.teleharness", 45),
            ("Dictator-no-bundle.ips", bin, "309", nil, 50),
            ("Dictator-helper.ips", "/Applications/Dictator.app/Contents/MacOS/agent-desktop", "309", bundle, 55),
            ("Dictator-hang.ips", bin, "288", bundle, 60),
            ("Telegram-1.ips", executable, "309", nil, 70),
        ] as [(String, String, String, String?, Double)] { try writeReport(name, procPath: path, bugType: bug, bundleId: bid, date: t0.addingTimeInterval(dt)) }
        let reports = harness.scan()
        XCTAssertEqual(reports.map(\.url.lastPathComponent), ["Dictator-2026-11-04-101011.ips", "Dictator-2026-11-03-235714.ips", "Dictator-2026-11-04-101010.ips"])
        XCTAssertTrue(store(now: t0).scan().allSatisfy { $0.url.lastPathComponent.hasPrefix("Telegram-") })
        markHandledAndWait(harness, reports)
        try writeReport("Dictator-2026-11-05-000000.ips", procPath: bin, bundleId: bundle, date: t0.addingTimeInterval(100))
        XCTAssertEqual(harness.scan().map(\.url.lastPathComponent), ["Dictator-2026-11-05-000000.ips"])
    }
}
