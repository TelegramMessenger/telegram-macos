#if !os(macOS)
import XCTest
@testable import AppRecovery

final class NextCrashReportTests: XCTestCase {
    private let id = UUID().uuidString
    #if os(Windows)
    private let home = "D:\\Telegram\\Тестер", executable = "D:/telegram/Тестер/Apps/Telegram.exe", other = "C:/Other/Telegram.exe", suffix = ".exe", crashes = [("null", 1), ("abort", 1), ("overflow", 1), ("heap", 1), ("damaged", 1)]
    #else
    private let home = "/opt/telegram/Тестер", executable = "/opt/telegram/Тестер/Apps/Telegram", other = "/opt/Telegram", suffix = "", crashes = [("null", 1), ("abort", 1), ("overflow", 0), ("malloc", 1)]
    #endif
    private var folder: URL { FileManager.default.temporaryDirectory.appendingPathComponent("NextCrashReportTests-" + id) }
    private var reports: URL { folder.appendingPathComponent("отчёты") }
    private var defaults: UserDefaults { UserDefaults(suiteName: "NextCrashReportTests-" + id)! }

    override func setUpWithError() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        defaults.removePersistentDomain(forName: "NextCrashReportTests-" + id)
    }

    private func next() throws -> NextCrashReport {
        try NextCrashReport(folder: reports, executablePath: executable, homeDirectory: home, info: ["CFBundleShortVersionString": "12.10", "CFBundleVersion": "283256", "CFBundleIdentifier": "org.telegram.test"])
    }

    private func crash(_ kind: String, threads: Int = 1, _ report: NextCrashReport) throws {
        let process = Process(), ended = DispatchSemaphore(value: 0)
        process.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent("CrashSignalMarkerChild" + suffix)
        process.arguments = [folder.path + "/crashhandler-signal", kind, "thread", "queue", String(threads), "arm", report.file.path, report.beginning]
        process.environment = ProcessInfo.processInfo.environment.merging(["SWIFT_BACKTRACE": "enable=no"]) { $1 }
        process.standardOutput = FileHandle.nullDevice
        process.terminationHandler = { _ in ended.signal() }
        try process.run()
        guard ended.wait(timeout: .now() + 15) == .success else {
            process.terminate()
            return XCTFail("\(kind) did not end")
        }
        XCTAssertEqual(process.terminationReason, .uncaughtSignal)
    }

    func testTheStoreFindsTheReportOfARealCrash() throws {
        let store = CrashReportStore(handledKey: "path", directory: reports, executablePath: executable, homeDirectory: home, defaults: defaults, now: Date(timeIntervalSinceNow: -60))
        let named = CrashReportStore(handledKey: "name", processName: "Telegram" + suffix, bundleIdentifier: "org.telegram.test", directory: reports, defaults: defaults, now: Date(timeIntervalSinceNow: -60))
        let other = CrashReportStore(handledKey: "other", directory: reports, executablePath: self.other, homeDirectory: home, defaults: defaults, now: Date(timeIntervalSinceNow: -60))
        XCTAssertEqual(store.scan(), [])
        for (count, (kind, threads)) in crashes.enumerated() {
            let report = try next()
            XCTAssertEqual(store.scan().count, count)
            try crash(kind, threads: threads, report)
            let found = try XCTUnwrap(store.scan().first { $0.url.lastPathComponent == report.file.lastPathComponent }, kind)
            XCTAssertEqual([found.appVersion, found.buildVersion], ["12.10", "283256"])
            XCTAssertTrue(report.file.lastPathComponent.contains(found.incidentId))
            XCTAssertEqual(named.scan().count, count + 1)
            let text = try String(contentsOf: report.file, encoding: .utf8)
            XCTAssertFalse(text.contains("Тестер") || text.contains("\\u0422"))
        }
        XCTAssertEqual(other.scan(), [])
    }

    #if os(Linux)
    func testNoFolderOfTheUserIsNamed() throws {
        let place = folder.appendingPathComponent("place/Тестер"), link = folder.appendingPathComponent("link")
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder.appendingPathComponent("place"))
        let home = link.appendingPathComponent("Тестер").path
        for program in [place.path + "/Telegram", home + "/Telegram"] {
            let report = try NextCrashReport(folder: reports, executablePath: program, homeDirectory: home, info: [:])
            XCTAssertFalse(report.beginning.contains("Тестер"), report.beginning)
        }
        let outside = try NextCrashReport(folder: reports, executablePath: place.path + "/Telegram", homeDirectory: "/opt/telegram/other", info: [:])
        XCTAssertTrue(outside.beginning.contains(#""procPath":"Telegram""#) && !outside.beginning.contains("Тестер"), outside.beginning)
    }
    #endif

    func testAnUnfinishedReportIsNotOffered() throws {
        let store = CrashReportStore(handledKey: "path", directory: reports, executablePath: executable, homeDirectory: home, defaults: defaults, now: Date(timeIntervalSinceNow: -60))
        let report = try next()
        try crash("null", report)
        let data = try Data(contentsOf: report.file)
        XCTAssertEqual(store.scan().count, 1)
        for length in Array(stride(from: 0, to: data.count, by: data.count / 40)) + [data.count - 1] {
            try data.prefix(length).write(to: report.file)
            XCTAssertEqual(store.scan(), [], "\(length) of \(data.count)")
        }
    }

    func testOnlyTheNewestReportsAreKept() throws {
        try FileManager.default.createDirectory(at: reports, withIntermediateDirectories: true)
        for index in 0 ..< 8 {
            let file = reports.appendingPathComponent("Telegram\(suffix)-\(index).ips")
            try Data((index == 7 ? "" : "{}").utf8).write(to: file)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(1_000_000 + index * 60))], ofItemAtPath: file.path)
        }
        for name in ["note.txt", "Other-1.ips"] { try Data().write(to: reports.appendingPathComponent(name)) }
        _ = try next()
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: reports.path).sorted(), ["Other-1.ips"] + (2 ..< 7).map { "Telegram\(suffix)-\($0).ips" } + ["note.txt"])
    }
}
#endif
