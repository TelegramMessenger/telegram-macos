import XCTest
@testable import CodeHighlightXPC

final class CodeHighlightValidationTests: XCTestCase {
    private func packet(_ values: [UInt32]) -> Data { Data(bytes: values.map { $0.littleEndian }, count: values.count * 4) }

    private func withTempPoisonFile(_ body: (URL) throws -> Void) throws {
        let dir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CODE_HIGHLIGHT_TEST_SCRATCH"] ?? NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try body(dir.appendingPathComponent("poison.bin"))
    }

    func testThemeKeysSpanDecodingInputBudgetAndSharedBoard() throws {
        let names = [
            "comment", "block-comment", "prolog", "doctype", "cdata", "punctuation", "property", "tag", "boolean", "number", "constant", "symbol",
            "deleted", "selector", "attr-name", "string", "char", "builtin", "inserted", "operator", "entity", "url", "atrule", "attr-value",
            "keyword", "function-definition", "class-name", "function", "regex", "important", "variable",
        ]
        XCTAssertEqual(CodeHighlightTokenKind.allCases.count, names.count)
        for (i, name) in names.enumerated() { XCTAssertEqual(try XCTUnwrap(CodeHighlightTokenKind(rawValue: UInt32(i + 1))).themeKey, name) }

        XCTAssertEqual(CodeHighlightLimits.decode(packet([0, 3, 25, 4, 2, 16]), code: "let 🐻 = 1")?.count, 2)
        XCTAssertEqual(CodeHighlightLimits.decode(Data(), code: "plain")?.count, 0)
        XCTAssertEqual(CodeHighlightLimits.decode(packet([0, 2, 1, 2, 2, 16]), code: "abcd")?.count, 2)
        XCTAssertEqual(CodeHighlightLimits.decode(packet([0, 2, 1]), code: "🐻")?.count, 1)
        let ascii = String(repeating: "x", count: CodeHighlightLimits.maximumCodeBytes), last = UInt32(ascii.utf16.count - 1)
        XCTAssertEqual(CodeHighlightLimits.decode(packet([last, 1, 1]), code: ascii)?.first?.range, NSRange(location: Int(last), length: 1))
        XCTAssertNil(CodeHighlightLimits.decode(packet([last, 2, 1]), code: ascii))
        let mixed = "aЖ🐻b"
        XCTAssertEqual(CodeHighlightLimits.decode(packet([1, 3, 1]), code: mixed)?.first?.range, NSRange(location: 1, length: 3))
        for (values, code): ([UInt32], String) in [
            ([1, 2, 1], mixed), ([3, 1, 1], mixed), ([0, 1, 1], "🐻"), ([1, 1, 1], "🐻"),
            ([0, 1, 0], "a"), ([0, 1, 1000], "a"), ([0, 1, UInt32.max], "a"), ([0, 0, 1], "a"),
            ([4, 1, 1], "abcd"), ([0, 5, 1], "abcd"), ([UInt32.max, 1, 1], "abcd"), ([1, UInt32.max, 1], "abcd"),
            ([0, 3, 1, 2, 1, 1], "abcd"), ([2, 1, 1, 0, 1, 1], "abcd"),
        ] { XCTAssertNil(CodeHighlightLimits.decode(packet(values), code: code)) }
        for count in 1 ... 23 where count % 12 != 0 { XCTAssertNil(CodeHighlightLimits.decode(Data(repeating: 0, count: count), code: "let value = 1")) }
        let excessive: [UInt32] = (0 ... CodeHighlightLimits.maximumSpans).flatMap { [UInt32($0), UInt32(1), UInt32(1)] }
        XCTAssertNil(CodeHighlightLimits.decode(packet(excessive), code: String(repeating: "a", count: CodeHighlightLimits.maximumSpans + 1)))

        XCTAssertTrue(CodeHighlightLimits.validInput(code: String(repeating: "a", count: 65536), language: "swift"))
        XCTAssertFalse(CodeHighlightLimits.validInput(code: String(repeating: "a", count: 65537), language: "swift"))
        XCTAssertTrue(CodeHighlightLimits.validInput(code: String(repeating: "🐻", count: 16384), language: "swift"))
        XCTAssertFalse(CodeHighlightLimits.validInput(code: String(repeating: "🐻", count: 16385), language: "swift"))
        for lang in ["../../swift", "/tmp/grammars.dat", "swift\u{0}python", "not-a-real-language", String(repeating: "a", count: 65536)] {
            XCTAssertFalse(CodeHighlightLimits.validInput(code: "a", language: lang))
        }
        try XCTSkipIf(CodeHighlightLimits.makeBoard() == nil, "IOSurface unavailable")
        let board = try XCTUnwrap(CodeHighlightLimits.makeBoard()), data = packet([0, 1, 25])
        XCTAssertEqual(CodeHighlightLimits.writeReply(data, board: board), 1)
        XCTAssertEqual(CodeHighlightLimits.readReply(1, board: board), data)
        for bad in [nil, Data([0]), Data(repeating: 0, count: CodeHighlightLimits.maximumReplyBytes + 12)] { XCTAssertEqual(CodeHighlightLimits.writeReply(bad, board: board), -1) }
    }

    func testRandomWirePacketsCannotCreateInvalidRanges() {
        var random: UInt64 = 0x1f012a345987bcde
        let code = "let 🐻 = \"e\u{301}\"\n"
        for size in 0 ..< 2048 {
            var bytes = Data()
            for _ in 0 ..< size % 193 {
                random ^= random << 13; random ^= random >> 7; random ^= random << 17
                bytes.append(UInt8(truncatingIfNeeded: random))
            }
            if let spans = CodeHighlightLimits.decode(bytes, code: code) {
                XCTAssertLessThanOrEqual(spans.count, CodeHighlightLimits.maximumSpans)
                XCTAssertEqual(bytes.count % 12, 0)
            }
        }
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
            let key = CodeHighlightClient.key(code: "bad", language: "swift")
            var pf = CodeHighlightFailurePolicy(poisonFile: file); pf.record(key: key, language: "swift", now: 0)
            var bytes = try Data(contentsOf: file); bytes.append(contentsOf: [1, 2, 3]); try bytes.write(to: file)
            XCTAssertTrue(CodeHighlightFailurePolicy(poisonFile: file).contains(key: key, language: "swift", now: 1000))
            XCTAssertEqual(try Data(contentsOf: file).count, 32)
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
