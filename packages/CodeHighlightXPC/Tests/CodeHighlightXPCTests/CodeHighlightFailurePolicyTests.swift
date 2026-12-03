import XCTest
@testable import CodeHighlightXPC

final class CodeHighlightFailurePolicyTests: XCTestCase {
    func testCulpritHashNeverExpires() {
        var policy = CodeHighlightFailurePolicy()
        policy.record(key: "bad", language: "swift", now: 0)
        XCTAssertTrue(policy.contains(key: "bad", language: "swift", now: 10_000_000))
        XCTAssertFalse(policy.contains(key: "good", language: "swift", now: 1))
    }

    func testThirdDistinctOffenderTemporarilyDisablesLanguage() {
        var policy = CodeHighlightFailurePolicy()
        for index in 0 ..< 3 { policy.record(key: "bad\(index)", language: "swift", now: Double(index)) }
        XCTAssertTrue(policy.contains(key: "good", language: "swift", now: 301))
        XCTAssertFalse(policy.contains(key: "good", language: "swift", now: 302))
        XCTAssertFalse(policy.contains(key: "other", language: "python", now: 3))
    }

    func testRepeatedSameCulpritDoesNotCountAsDistinctLanguageFailures() {
        var policy = CodeHighlightFailurePolicy()
        for index in 0 ..< 5 { policy.record(key: "bad", language: "swift", now: Double(index)) }
        XCTAssertFalse(policy.contains(key: "good", language: "swift", now: 5))
    }

    func testOldLanguageFailuresFallOutOfWindow() {
        var policy = CodeHighlightFailurePolicy()
        policy.record(key: "a", language: "swift", now: 0)
        policy.record(key: "b", language: "swift", now: 1)
        policy.record(key: "c", language: "swift", now: 601)
        XCTAssertFalse(policy.contains(key: "good", language: "swift", now: 602))
    }

    func testFullPoisonBudgetEvictsOldestWithoutDisablingOtherCode() {
        var policy = CodeHighlightFailurePolicy()
        for index in 0 ... CodeHighlightFailurePolicy.maximumFailures {
            policy.record(key: String(index), language: "swift", now: Double(index) * 1000)
        }
        XCTAssertFalse(policy.contains(key: "0", language: "swift", now: 10_000_000))
        XCTAssertFalse(policy.contains(key: "new", language: "python", now: 10_000_000))
        XCTAssertTrue(policy.contains(key: String(CodeHighlightFailurePolicy.maximumFailures), language: "swift", now: 10_000_000))
    }
    func testTransientFailuresBackOffAndNeverDisableLanguage() {
        var policy = CodeHighlightFailurePolicy()
        for index in 0 ..< 4 { policy.recordTransient(key: "bad\(index)", now: 0) }
        XCTAssertTrue(policy.contains(key: "bad0", language: "swift", now: 0.1))
        XCTAssertFalse(policy.contains(key: "bad0", language: "swift", now: 0.25))
        XCTAssertFalse(policy.contains(key: "good", language: "swift", now: 0.1))
        policy.recordTransient(key: "bad0", now: 0.25)
        XCTAssertTrue(policy.contains(key: "bad0", language: "swift", now: 0.7))
        XCTAssertFalse(policy.contains(key: "bad0", language: "swift", now: 0.75))
        policy.succeeded(key: "bad0")
        policy.recordTransient(key: "bad0", now: 1)
        XCTAssertFalse(policy.contains(key: "bad0", language: "swift", now: 1.25))
    }

    func testPoisonFileAppendsCompactHashesAndReloadsEvictionOrder() throws {
        let directory = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CODE_HIGHLIGHT_TEST_SCRATCH"] ?? NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("poison.bin")
        var policy = CodeHighlightFailurePolicy(poisonFile: file)
        for index in 0 ..< CodeHighlightFailurePolicy.maximumFailures * 2 + 2 {
            policy.record(key: CodeHighlightClient.key(code: String(index), language: "swift"), language: "swift", now: Double(index) * 1000)
        }
        let size = try Data(contentsOf: file).count
        XCTAssertEqual(size, (CodeHighlightFailurePolicy.maximumFailures + 1) * 32)
        var restored = CodeHighlightFailurePolicy(poisonFile: file)
        XCTAssertFalse(restored.contains(key: CodeHighlightClient.key(code: "0", language: "swift"), language: "swift", now: 10_000_000))
        XCTAssertFalse(restored.contains(key: "new", language: "python", now: 10_000_000))
        let newest = CodeHighlightClient.key(code: String(CodeHighlightFailurePolicy.maximumFailures * 2 + 1), language: "swift")
        XCTAssertTrue(restored.contains(key: newest, language: "swift", now: 10_000_000))
        restored.recordTransient(key: "temporary", now: 10_000_000)
        XCTAssertEqual(try Data(contentsOf: file).count, size)
        print("poison compact file bytes=\(size) entries=\(CodeHighlightFailurePolicy.maximumFailures)")
    }

    func testTruncatedPoisonAppendPreservesCompleteRecords() throws {
        let directory = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CODE_HIGHLIGHT_TEST_SCRATCH"] ?? NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("poison.bin")
        let key = CodeHighlightClient.key(code: "bad", language: "swift")
        var policy = CodeHighlightFailurePolicy(poisonFile: file)
        policy.record(key: key, language: "swift", now: 0)
        var bytes = try Data(contentsOf: file)
        bytes.append(contentsOf: [1, 2, 3])
        try bytes.write(to: file)
        let restored = CodeHighlightFailurePolicy(poisonFile: file)
        XCTAssertTrue(restored.contains(key: key, language: "swift", now: 1000))
        XCTAssertEqual(try Data(contentsOf: file).count, 32)
    }

    func testQuarantineResetsWhenTheBuildChanges() throws {
        let directory = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CODE_HIGHLIGHT_TEST_SCRATCH"] ?? NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("poison.bin")
        let key = CodeHighlightClient.key(code: "bad", language: "swift")
        var policy = CodeHighlightFailurePolicy(poisonFile: file, build: "283550")
        policy.record(key: key, language: "swift", now: 0)
        XCTAssertTrue(CodeHighlightFailurePolicy(poisonFile: file, build: "283550").contains(key: key, language: "swift", now: 10_000))
        XCTAssertFalse(CodeHighlightFailurePolicy(poisonFile: file, build: "283551").contains(key: key, language: "swift", now: 10_000))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        var again = CodeHighlightFailurePolicy(poisonFile: file, build: "283551")
        again.record(key: key, language: "swift", now: 0)
        XCTAssertTrue(CodeHighlightFailurePolicy(poisonFile: file, build: "283551").contains(key: key, language: "swift", now: 10_000))
        XCTAssertTrue(CodeHighlightFailurePolicy(poisonFile: file, build: "").contains(key: key, language: "swift", now: 10_000))
    }
}
