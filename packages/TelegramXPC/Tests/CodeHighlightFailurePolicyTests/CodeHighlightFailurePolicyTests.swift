import XCTest
@testable import CodeHighlightXPC

final class CodeHighlightFailurePolicyTests: XCTestCase {
    private func pad(_ name: String) -> String { String(repeating: "0", count: 64 - name.count) + name }

    private func withTempPoisonFile(_ body: (URL) throws -> Void) throws {
        let dir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CODE_HIGHLIGHT_TEST_SCRATCH"] ?? NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try body(dir.appendingPathComponent("poison.bin"))
    }

    func testFailurePolicyCooldownEvictionBackoffAndPoisonPersistence() throws {
        let p = CodeHighlightFailurePolicy()
        p.record(key: pad("bad"), language: "swift", now: 0)
        XCTAssertTrue(p.contains(key: pad("bad"), language: "swift", now: 10_000_000)); XCTAssertFalse(p.contains(key: pad("good"), language: "swift", now: 1))
        for i in 1 ..< 5 { p.record(key: pad("bad"), language: "swift", now: Double(i)) }
        XCTAssertFalse(p.contains(key: pad("good"), language: "swift", now: 5))

        let cooled = CodeHighlightFailurePolicy()
        for i in 0 ..< 3 { cooled.record(key: pad("bad\(i)"), language: "swift", now: Double(i)) }
        XCTAssertTrue(cooled.contains(key: pad("good"), language: "swift", now: 301))
        XCTAssertFalse(cooled.contains(key: pad("good"), language: "swift", now: 302))
        XCTAssertFalse(cooled.contains(key: pad("other"), language: "python", now: 3))

        cooled.record(key: pad("bad1"), language: "swift", now: 302)
        XCTAssertFalse(cooled.contains(key: pad("good"), language: "swift", now: 302.5))

        let win = CodeHighlightFailurePolicy()
        win.record(key: pad("a"), language: "swift", now: 0); win.record(key: pad("b"), language: "swift", now: 1); win.record(key: pad("c"), language: "swift", now: 601)
        XCTAssertFalse(win.contains(key: pad("good"), language: "swift", now: 602))

        let full = CodeHighlightFailurePolicy()
        for i in 0 ... CodeHighlightFailurePolicy.maximumFailures { full.record(key: pad(String(i)), language: "swift", now: Double(i) * 1000) }
        XCTAssertFalse(full.contains(key: pad("0"), language: "swift", now: 10_000_000))
        XCTAssertFalse(full.contains(key: pad("new"), language: "python", now: 10_000_000))
        XCTAssertTrue(full.contains(key: pad(String(CodeHighlightFailurePolicy.maximumFailures)), language: "swift", now: 10_000_000))

        let tr = CodeHighlightFailurePolicy()
        for i in 0 ..< 4 { tr.recordTransient(key: pad("bad\(i)"), now: 0) }
        XCTAssertTrue(tr.contains(key: pad("bad0"), language: "swift", now: 0.1))
        XCTAssertFalse(tr.contains(key: pad("bad0"), language: "swift", now: 0.25))
        XCTAssertFalse(tr.contains(key: pad("good"), language: "swift", now: 0.1))
        tr.recordTransient(key: pad("bad0"), now: 0.25)
        XCTAssertTrue(tr.contains(key: pad("bad0"), language: "swift", now: 0.7))
        XCTAssertFalse(tr.contains(key: pad("bad0"), language: "swift", now: 0.75))
        tr.succeeded(key: pad("bad0")); tr.recordTransient(key: pad("bad0"), now: 1)
        XCTAssertFalse(tr.contains(key: pad("bad0"), language: "swift", now: 1.25))

        let lost = CodeHighlightFailurePolicy()
        lost.recordLoss(key: pad("bad"), language: "swift", now: 0)
        XCTAssertFalse(lost.contains(key: pad("bad"), language: "swift", now: 1))
        lost.recordLoss(key: pad("bad"), language: "swift", now: 400)
        XCTAssertFalse(lost.contains(key: pad("bad"), language: "swift", now: 500))
        lost.recordLoss(key: pad("bad"), language: "swift", now: 600)
        XCTAssertTrue(lost.contains(key: pad("bad"), language: "swift", now: 10_000_000))

        try withTempPoisonFile { file in
            let pf = CodeHighlightFailurePolicy(poisonFile: file)
            let limit = CodeHighlightFailurePolicy.maximumFailures
            pf.record(key: pad("0"), language: "swift", now: 0)
            try (Data(contentsOf: file) + Data((1 ..< limit * 32 - 31).map { UInt8(truncatingIfNeeded: $0 / 32) })).write(to: file)
            pf.record(key: pad("last"), language: "swift", now: 1000)
            let size = try Data(contentsOf: file).count
            XCTAssertEqual(size, (limit + 1) * 32)
            let restored = CodeHighlightFailurePolicy(poisonFile: file)
            XCTAssertFalse(restored.contains(key: pad("0"), language: "swift", now: 10_000_000))
            XCTAssertFalse(restored.contains(key: pad("new"), language: "python", now: 10_000_000))
            XCTAssertTrue(restored.contains(key: pad("last"), language: "swift", now: 10_000_000))
            restored.recordTransient(key: pad("temporary"), now: 10_000_000)
            XCTAssertEqual(try Data(contentsOf: file).count, size)
        }
        try withTempPoisonFile { file in
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            for size in [(CodeHighlightFailurePolicy.maximumFailures + 2) * 32, 35] {
                try Data(repeating: 9, count: size).write(to: file)
                let empty = CodeHighlightFailurePolicy(poisonFile: file, build: "")
                XCTAssertFalse(empty.contains(key: pad("any"), language: "swift", now: 0))
                XCTAssertEqual(try Data(contentsOf: file).count, 32)
            }
        }
        try withTempPoisonFile { file in
            let key = CodeHighlightClient.key(code: "bad", language: "swift")
            let pf = CodeHighlightFailurePolicy(poisonFile: file); pf.record(key: key, language: "swift", now: 0)
            var bytes = try Data(contentsOf: file); bytes.append(contentsOf: [1, 2, 3]); try bytes.write(to: file)
            XCTAssertTrue(CodeHighlightFailurePolicy(poisonFile: file).contains(key: key, language: "swift", now: 1000))
            XCTAssertEqual(try Data(contentsOf: file).count, 2 * 32)
        }
        try withTempPoisonFile { file in
            let target = file.appendingPathExtension("target")
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data([5]).write(to: target)
            guard (try? FileManager.default.createSymbolicLink(at: file, withDestinationURL: target)) != nil else { return }
            let pf = CodeHighlightFailurePolicy(poisonFile: file, build: ""); pf.record(key: CodeHighlightClient.key(code: "bad", language: "swift"), language: "swift", now: 0)
            XCTAssertEqual(try Data(contentsOf: target), Data([5]))
            XCTAssertThrowsError(try FileManager.default.destinationOfSymbolicLink(atPath: file.path))
        }
        try withTempPoisonFile { file in
            let key = CodeHighlightClient.key(code: "bad", language: "swift")
            let pf = CodeHighlightFailurePolicy(poisonFile: file, build: "283550"); pf.record(key: key, language: "swift", now: 0)
            XCTAssertTrue(CodeHighlightFailurePolicy(poisonFile: file, build: "283550").contains(key: key, language: "swift", now: 10_000))
            XCTAssertFalse(CodeHighlightFailurePolicy(poisonFile: file, build: "283551").contains(key: key, language: "swift", now: 10_000))
            XCTAssertEqual(try Data(contentsOf: file).count, 32)
            let again = CodeHighlightFailurePolicy(poisonFile: file, build: "283551"); again.record(key: key, language: "swift", now: 0)
            XCTAssertTrue(CodeHighlightFailurePolicy(poisonFile: file, build: "283551").contains(key: key, language: "swift", now: 10_000))
            XCTAssertTrue(CodeHighlightFailurePolicy(poisonFile: file, build: "").contains(key: key, language: "swift", now: 10_000))
        }
    }
}
