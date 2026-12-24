import XCTest
@testable import CodeHighlightXPC

final class CodeHighlightFailurePolicyTests: XCTestCase {
    private func withTempPoisonFile(_ body: (URL) throws -> Void) throws {
        let dir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CODE_HIGHLIGHT_TEST_SCRATCH"] ?? NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try body(dir.appendingPathComponent("poison.bin"))
    }

    func testFailurePolicyCooldownEvictionBackoffAndPoisonPersistence() throws {
        var p = CodeHighlightFailurePolicy()
        p.record(key: "bad", language: "swift", now: 0)
        XCTAssertTrue(p.contains(key: "bad", language: "swift", now: 10_000_000)); XCTAssertFalse(p.contains(key: "good", language: "swift", now: 1))
        for i in 1 ..< 5 { p.record(key: "bad", language: "swift", now: Double(i)) }
        XCTAssertFalse(p.contains(key: "good", language: "swift", now: 5))

        var cooled = CodeHighlightFailurePolicy()
        for i in 0 ..< 3 { cooled.record(key: "bad\(i)", language: "swift", now: Double(i)) }
        XCTAssertTrue(cooled.contains(key: "good", language: "swift", now: 301))
        XCTAssertFalse(cooled.contains(key: "good", language: "swift", now: 302))
        XCTAssertFalse(cooled.contains(key: "other", language: "python", now: 3))

        var win = CodeHighlightFailurePolicy()
        win.record(key: "a", language: "swift", now: 0); win.record(key: "b", language: "swift", now: 1); win.record(key: "c", language: "swift", now: 601)
        XCTAssertFalse(win.contains(key: "good", language: "swift", now: 602))

        var full = CodeHighlightFailurePolicy()
        for i in 0 ... CodeHighlightFailurePolicy.maximumFailures { full.record(key: String(i), language: "swift", now: Double(i) * 1000) }
        XCTAssertFalse(full.contains(key: "0", language: "swift", now: 10_000_000))
        XCTAssertFalse(full.contains(key: "new", language: "python", now: 10_000_000))
        XCTAssertTrue(full.contains(key: String(CodeHighlightFailurePolicy.maximumFailures), language: "swift", now: 10_000_000))

        var tr = CodeHighlightFailurePolicy()
        for i in 0 ..< 4 { tr.recordTransient(key: "bad\(i)", now: 0) }
        XCTAssertTrue(tr.contains(key: "bad0", language: "swift", now: 0.1))
        XCTAssertFalse(tr.contains(key: "bad0", language: "swift", now: 0.25))
        XCTAssertFalse(tr.contains(key: "good", language: "swift", now: 0.1))
        tr.recordTransient(key: "bad0", now: 0.25)
        XCTAssertTrue(tr.contains(key: "bad0", language: "swift", now: 0.7))
        XCTAssertFalse(tr.contains(key: "bad0", language: "swift", now: 0.75))
        tr.succeeded(key: "bad0"); tr.recordTransient(key: "bad0", now: 1)
        XCTAssertFalse(tr.contains(key: "bad0", language: "swift", now: 1.25))

        var lost = CodeHighlightFailurePolicy()
        lost.recordLoss(key: "bad", language: "swift", now: 0)
        XCTAssertFalse(lost.contains(key: "bad", language: "swift", now: 1))
        lost.recordLoss(key: "bad", language: "swift", now: 400)
        XCTAssertFalse(lost.contains(key: "bad", language: "swift", now: 500))
        lost.recordLoss(key: "bad", language: "swift", now: 600)
        XCTAssertTrue(lost.contains(key: "bad", language: "swift", now: 10_000_000))

        try withTempPoisonFile { file in
            var pf = CodeHighlightFailurePolicy(poisonFile: file)
            for i in 0 ..< CodeHighlightFailurePolicy.maximumFailures * 2 + 2 { pf.record(key: CodeHighlightClient.key(code: String(i), language: "swift"), language: "swift", now: Double(i) * 1000) }
            let size = try Data(contentsOf: file).count
            XCTAssertEqual(size, (CodeHighlightFailurePolicy.maximumFailures + 1) * 32)
            var restored = CodeHighlightFailurePolicy(poisonFile: file)
            XCTAssertFalse(restored.contains(key: CodeHighlightClient.key(code: "0", language: "swift"), language: "swift", now: 10_000_000))
            XCTAssertFalse(restored.contains(key: "new", language: "python", now: 10_000_000))
            XCTAssertTrue(restored.contains(key: CodeHighlightClient.key(code: String(CodeHighlightFailurePolicy.maximumFailures * 2 + 1), language: "swift"), language: "swift", now: 10_000_000))
            restored.recordTransient(key: "temporary", now: 10_000_000)
            XCTAssertEqual(try Data(contentsOf: file).count, size)
        }
        try withTempPoisonFile { file in
            let limit = CodeHighlightFailurePolicy.maximumFailures * 64
            let kept = String(repeating: "07", count: 32), dropped = String(repeating: "09", count: 32)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try (Data(repeating: 9, count: 32) + Data(repeating: 7, count: limit)).write(to: file)
            let tail = CodeHighlightFailurePolicy(poisonFile: file, build: "")
            XCTAssertTrue(tail.contains(key: kept, language: "swift", now: 0))
            XCTAssertFalse(tail.contains(key: dropped, language: "swift", now: 0))
            XCTAssertEqual(try Data(contentsOf: file).count, 32)
        }
        try withTempPoisonFile { file in
            let key = CodeHighlightClient.key(code: "bad", language: "swift")
            var pf = CodeHighlightFailurePolicy(poisonFile: file); pf.record(key: key, language: "swift", now: 0)
            var bytes = try Data(contentsOf: file); bytes.append(contentsOf: [1, 2, 3]); try bytes.write(to: file)
            XCTAssertTrue(CodeHighlightFailurePolicy(poisonFile: file).contains(key: key, language: "swift", now: 1000))
            XCTAssertEqual(try Data(contentsOf: file).count, 32)
        }
        try withTempPoisonFile { file in
            let target = file.appendingPathExtension("target")
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data([5]).write(to: target)
            guard (try? FileManager.default.createSymbolicLink(at: file, withDestinationURL: target)) != nil else { return }
            var pf = CodeHighlightFailurePolicy(poisonFile: file, build: ""); pf.record(key: CodeHighlightClient.key(code: "bad", language: "swift"), language: "swift", now: 0)
            XCTAssertEqual(try Data(contentsOf: target), Data([5]))
            XCTAssertNoThrow(try FileManager.default.destinationOfSymbolicLink(atPath: file.path))
        }
        try withTempPoisonFile { file in
            let key = CodeHighlightClient.key(code: "bad", language: "swift")
            var pf = CodeHighlightFailurePolicy(poisonFile: file, build: "283550"); pf.record(key: key, language: "swift", now: 0)
            XCTAssertTrue(CodeHighlightFailurePolicy(poisonFile: file, build: "283550").contains(key: key, language: "swift", now: 10_000))
            XCTAssertFalse(CodeHighlightFailurePolicy(poisonFile: file, build: "283551").contains(key: key, language: "swift", now: 10_000))
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
            var again = CodeHighlightFailurePolicy(poisonFile: file, build: "283551"); again.record(key: key, language: "swift", now: 0)
            XCTAssertTrue(CodeHighlightFailurePolicy(poisonFile: file, build: "283551").contains(key: key, language: "swift", now: 10_000))
            XCTAssertTrue(CodeHighlightFailurePolicy(poisonFile: file, build: "").contains(key: key, language: "swift", now: 10_000))
        }
    }
}
