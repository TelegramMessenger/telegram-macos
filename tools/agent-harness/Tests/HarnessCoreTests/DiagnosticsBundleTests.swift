import XCTest
@testable import HarnessCore

final class DiagnosticsBundleTests: XCTestCase {
    private var root: URL!
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("diagnostics-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
    }

    private func file(_ url: URL, _ text: String, age: TimeInterval = 3600) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-age)], ofItemAtPath: url.path)
    }

    func testReportsAreTheNewestTenTeleharnessAndTelegramOnesFromTwoWeeks() throws {
        let user = root.appendingPathComponent("user", isDirectory: true)
        let system = root.appendingPathComponent("system", isDirectory: true)
        try file(user.appendingPathComponent("Dictator-2026-11-03.ips"), "crash", age: 60)
        try file(system.appendingPathComponent("Telegram_2026-11-03.hang"), "hang", age: 120)
        try file(user.appendingPathComponent("AgentHarness-1.diag"), "diag", age: 180)
        try file(user.appendingPathComponent("Safari-2026-11-03.ips"), "other app", age: 60)
        try file(user.appendingPathComponent("Dictator-notes.txt"), "not a report", age: 60)
        try file(user.appendingPathComponent("Dictator-old.ips"), "too old", age: 15 * 24 * 3600)
        for index in 0 ..< 12 {
            try file(user.appendingPathComponent("Telegram-\(index).ips"), "crash \(index)", age: 3600 * Double(index + 1))
        }
        let names = DiagnosticsBundle.reports(in: [user, system, root.appendingPathComponent("missing")], now: now).map(\.lastPathComponent)
        XCTAssertEqual(names.count, DiagnosticsBundle.maximumReports)
        XCTAssertEqual(Array(names.prefix(3)), ["Dictator-2026-11-03.ips", "Telegram_2026-11-03.hang", "AgentHarness-1.diag"])
        XCTAssertFalse(names.contains("Safari-2026-11-03.ips"))
        XCTAssertFalse(names.contains("Dictator-notes.txt"))
        XCTAssertFalse(names.contains("Dictator-old.ips"))
        XCTAssertFalse(names.contains("Telegram-11.ips"), "only the newest ten")
    }

    func testSecretsAreRedactedAndSettingsAreKept() throws {
        let input: [String: Any] = [
            "apiKey": "plain-key",
            "maxTokens": 4096,
            "model": "gpt-6.1-terra",
            "nested": ["accessToken": "t", "keyPage": "https://example.com/keys", "SCHEMA_TOKEN": "x"],
            "list": [["password": "p", "name": "Lab"]],
            "note": "sk-abcdefghijklmnopqrstuvwxyz0123",
            "hotkey": "option",
            "authorizationHeader": "Basic abc"
        ]
        let output = try XCTUnwrap(DiagnosticsBundle.redacted(input) as? [String: Any])
        XCTAssertEqual(output["apiKey"] as? String, DiagnosticsBundle.redactedValue)
        XCTAssertEqual(output["maxTokens"] as? Int, 4096)
        XCTAssertEqual(output["model"] as? String, "gpt-6.1-terra")
        let nested = try XCTUnwrap(output["nested"] as? [String: Any])
        XCTAssertEqual(nested["accessToken"] as? String, DiagnosticsBundle.redactedValue)
        XCTAssertEqual(nested["SCHEMA_TOKEN"] as? String, DiagnosticsBundle.redactedValue)
        XCTAssertEqual(nested["keyPage"] as? String, "https://example.com/keys")
        let item = try XCTUnwrap((output["list"] as? [[String: Any]])?.first)
        XCTAssertEqual(item["password"] as? String, DiagnosticsBundle.redactedValue)
        XCTAssertEqual(item["name"] as? String, "Lab")
        XCTAssertEqual(output["note"] as? String, DiagnosticsBundle.redactedValue)
        XCTAssertEqual(output["hotkey"] as? String, "option")
        XCTAssertEqual(output["authorizationHeader"] as? String, DiagnosticsBundle.redactedValue)
    }

    func testCountsAndFileName() {
        XCTAssertEqual(DiagnosticsBundle.entryCount(Data("[1,2,3]".utf8)), 3)
        XCTAssertEqual(DiagnosticsBundle.entryCount(Data("{\"tasks\":[1,2]}".utf8)), 2)
        XCTAssertEqual(DiagnosticsBundle.entryCount(Data("{\"a\":1,\"b\":2}".utf8)), 2)
        XCTAssertNil(DiagnosticsBundle.entryCount(Data("not json".utf8)))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let date = calendar.date(from: DateComponents(year: 2026, month: 11, day: 3, hour: 18, minute: 7))!
        XCTAssertEqual(DiagnosticsBundle.fileName(now: date), "Dictator-diagnostics-20261103-1807.zip")
    }

    func testTheArchiveHoldsLogsReportsCleanSettingsAndOnlyCounts() throws {
        let paths = HarnessPaths(root: root.appendingPathComponent("home", isDirectory: true))
        try file(paths.journal, "2026-11-03 [image] extracting disk image")
        try file(Journal.previous(paths.journal), "older journal")
        try file(paths.console, "[    0.0] Linux")
        try file(paths.config, "{\"provider\":\"custom-1\",\"apiKey\":\"plain-key\",\"maxTokens\":4096}")
        try file(paths.dictation, "{\"locale\":\"ru-RU\",\"engine\":\"automatic\"}")
        try file(paths.backgroundTasks, "{\"tasks\":[{\"result\":\"PRIVATE TASK RESULT\"}]}")
        try file(paths.pendingRequests, "[{\"text\":\"PRIVATE MESSAGE\"},{\"text\":\"another\"}]")
        let reports = root.appendingPathComponent("reports", isDirectory: true)
        try file(reports.appendingPathComponent("Dictator-2026-11-03-144432.ips"), "{\"crash\":true}")
        let bundle = DiagnosticsBundle(paths: paths, summary: ["phase": "failed", "token": "abc"], reportDirectories: [reports], now: now)
        let out = root.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let archive = try bundle.write(to: out)
        XCTAssertEqual(archive.lastPathComponent, DiagnosticsBundle.fileName(now: now))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: out.path), [archive.lastPathComponent], "the staging folder is gone")
        let unpacked = root.appendingPathComponent("unpacked", isDirectory: true)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-x", "-k", archive.path, unpacked.path]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        let folder = unpacked.appendingPathComponent((archive.lastPathComponent as NSString).deletingPathExtension, isDirectory: true)
        let files = Set((FileManager.default.enumerator(atPath: folder.path)?.allObjects as? [String]) ?? [])
        XCTAssertEqual(files, ["journal.log", "journal.1.log", "vm-console.log", "reports", "reports/Dictator-2026-11-03-144432.ips", "config.json", "dictation.json", "summary.json"])
        let config = try String(contentsOf: folder.appendingPathComponent("config.json"), encoding: .utf8)
        XCTAssertFalse(config.contains("plain-key"))
        XCTAssertTrue(config.contains("custom-1") && config.contains("4096"))
        let summaryText = try String(contentsOf: folder.appendingPathComponent("summary.json"), encoding: .utf8)
        XCTAssertFalse(summaryText.contains("PRIVATE") || summaryText.contains("abc"))
        let summary = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(summaryText.utf8)) as? [String: Any])
        XCTAssertEqual(summary["phase"] as? String, "failed")
        let counts = try XCTUnwrap(summary["counts"] as? [String: Int])
        XCTAssertEqual(counts["backgroundTasks"], 1)
        XCTAssertEqual(counts["pendingRequests"], 2)
        XCTAssertEqual((summary["included"] as? [String])?.last, "summary.json")
    }

    func testTheSummaryDescribesThisMacWithoutSecrets() throws {
        let harness = try Harness(paths: HarnessPaths(root: root.appendingPathComponent("summary", isDirectory: true)), secrets: SecretStore(service: "org.telegram.agent-harness.tests.\(getpid())"))
        harness.handlesSignals = false
        let summary = harness.diagnosticsSummary()
        for key in ["teleharness", "mac", "status", "model", "vm", "plugins", "incidents", "dictation"] {
            XCTAssertNotNil(summary[key], key)
        }
        let mac = try XCTUnwrap(summary["mac"] as? [String: Any])
        XCTAssertFalse((mac["macOS"] as? String ?? "").isEmpty)
        XCTAssertGreaterThan(mac["memoryGB"] as? Double ?? 0, 0)
        XCTAssertNotNil(try? JSONSerialization.data(withJSONObject: DiagnosticsBundle.redacted(summary)))
    }
}
