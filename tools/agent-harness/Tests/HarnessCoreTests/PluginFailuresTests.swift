import XCTest
@testable import HarnessCore

final class PluginFailuresTests: XCTestCase {
    func testAFailedDefaultPluginIsTriedAgainLaterAndOnlyGivenUpAfterThreeFailures() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("failures-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        var failures = PluginFailures(url: url)
        let start = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertFalse(failures.skips("memory-sig", now: start))
        failures.record("memory-sig", now: start)
        XCTAssertTrue(failures.skips("memory-sig", now: start.addingTimeInterval(60)), "right after a failure it waits")
        XCTAssertFalse(failures.skips("memory-sig", now: start.addingTimeInterval(3601)), "an hour later it tries again")
        failures.record("memory-sig", now: start.addingTimeInterval(3601))
        XCTAssertTrue(failures.skips("memory-sig", now: start.addingTimeInterval(3601 + 3600)))
        XCTAssertFalse(failures.skips("memory-sig", now: start.addingTimeInterval(3601 + 6 * 3600 + 1)))
        failures.record("memory-sig", now: start.addingTimeInterval(30_000))
        XCTAssertTrue(failures.skips("memory-sig", now: start.addingTimeInterval(10_000_000)), "after three failures it waits for the user")
        XCTAssertTrue(PluginFailures(url: url).skips("memory-sig", now: start.addingTimeInterval(10_000_000)), "kept across launches")
        XCTAssertFalse(failures.skips("other-sig", now: start), "a changed plugin has a new signature and starts fresh")
        failures.clear()
        XCTAssertFalse(PluginFailures(url: url).skips("memory-sig", now: start))
    }
}

final class DiskSwapTests: XCTestCase {
    func testANewDiskReplacesTheOldOneInOneStepSoACrashNeverLeavesNone() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("swap-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let base = root.appendingPathComponent("base.raw")
        let fresh = root.appendingPathComponent("maintenance.raw")
        try Data("old".utf8).write(to: base)
        try Data("new".utf8).write(to: fresh)
        try Harness.replace(base, with: fresh)
        XCTAssertEqual(try String(contentsOf: base, encoding: .utf8), "new")
        XCTAssertFalse(FileManager.default.fileExists(atPath: fresh.path))
        try Data("first".utf8).write(to: fresh)
        try FileManager.default.removeItem(at: base)
        try Harness.replace(base, with: fresh)
        XCTAssertEqual(try String(contentsOf: base, encoding: .utf8), "first", "it also works when there was no disk yet")
        XCTAssertThrowsError(try Harness.replace(base, with: root.appendingPathComponent("missing.raw")))
        XCTAssertEqual(try String(contentsOf: base, encoding: .utf8), "first", "a failed swap keeps the disk that was there")
    }
}

final class PendingDiskPluginsTests: XCTestCase {
    func testAPluginMissingFromTheAgentsDiskIsTriedAgainAFewTimesAndClearedByAFreshDisk() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("pending-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        var pending = PendingDiskPlugins(url: url)
        XCTAssertEqual(pending.due, [])
        pending.recordFailure(["whisper"])
        XCTAssertEqual(PendingDiskPlugins(url: url).due, ["whisper"], "kept across launches")
        pending.recordFailure(["whisper", "office"])
        pending.recordFailure(["whisper"])
        XCTAssertEqual(pending.due, ["office"], "after three failed tries it waits for Reset VM")
        pending.installed(["office"])
        XCTAssertEqual(pending.due, [])
        pending.recordFailure(["browser"])
        pending.clear()
        XCTAssertEqual(PendingDiskPlugins(url: url).due, [], "a disk made from the clean snapshot already has everything")
    }
}
