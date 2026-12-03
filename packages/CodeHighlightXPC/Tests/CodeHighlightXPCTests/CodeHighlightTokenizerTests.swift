import XCTest
import CodeHighlightServer
import CodeHighlightXPC

final class CodeHighlightTokenizerTests: XCTestCase {
    private func tokenizer() throws -> CodeHighlightTokenizer {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 5 { root.deleteLastPathComponent() }
        let data = try Data(contentsOf: root.appendingPathComponent("submodules/libprisma/libprisma/grammars.dat"))
        return try XCTUnwrap(CodeHighlightTokenizer(grammarData: data))
    }

    func testTypicalLanguagesProduceValidatedSpans() throws {
        let tokenizer = try tokenizer()
        let fixtures = [("swift", "let value = 42\n"), ("javascript", "const value = true;\n"), ("python", "value = True\n")]
        for (language, code) in fixtures {
            let data = try XCTUnwrap(tokenizer.tokenize(language: language, code: code))
            let spans = try XCTUnwrap(CodeHighlightLimits.decode(data, code: code))
            XCTAssertFalse(spans.isEmpty)
        }
    }

    func testUnicodeAndEmbeddedNulKeepOriginalOffsets() throws {
        let tokenizer = try tokenizer()
        let code = "let bear = \"🐻\u{0}e\u{301}\"\nlet value = 42\n"
        let spans = try XCTUnwrap(tokenizer.tokenize(language: "swift", code: code).flatMap { CodeHighlightLimits.decode($0, code: code) })
        let number = (code as NSString).range(of: "42")
        XCTAssertTrue(spans.contains { $0.range == number && $0.kind == .number })
    }

    func testCustomPaletteKindsRemainAvailable() throws {
        let tokenizer = try tokenizer()
        let fixtures: [(String, String, CodeHighlightTokenKind)] = [
            ("javascript", "function run(value) { return value; }", .function),
            ("javascript", "const pattern = /a+/g;", .regex),
            ("css", "a { color: red !important; }", .important),
            ("bash", "echo \"$value\"", .variable),
        ]
        for (language, code, kind) in fixtures {
            let spans = try XCTUnwrap(tokenizer.tokenize(language: language, code: code).flatMap { CodeHighlightLimits.decode($0, code: code) })
            XCTAssertTrue(spans.contains { $0.kind == kind }, "Missing \(kind.themeKey) in \(language)")
        }
    }

    func testRejectsOversizeAndUnsupportedLanguage() throws {
        let tokenizer = try tokenizer()
        XCTAssertNil(tokenizer.tokenize(language: "../../swift", code: "let x = 1"))
        XCTAssertNil(tokenizer.tokenize(language: "swift", code: String(repeating: "x", count: 65537)))
    }

    func testConcurrentCallersAreSerializedAroundPrisma() throws {
        let tokenizer = try tokenizer()
        let lock = NSLock()
        var successes = 0
        DispatchQueue.concurrentPerform(iterations: 64) { index in
            let code = "let value\(index) = \(index)\n"
            let valid = tokenizer.tokenize(language: "swift", code: code).flatMap { CodeHighlightLimits.decode($0, code: code) } != nil
            lock.lock()
            if valid { successes += 1 }
            lock.unlock()
        }
        XCTAssertEqual(successes, 64)
    }

    func testLargeOrdinaryBlocksRemainHighlightable() throws {
        let tokenizer = try tokenizer()
        let fixtures = [
            ("swift", "func item(_ value: Int) -> String {\n    let label = \"item \\(value)\"\n    return value > 5 ? label : \"small\"\n}\n"),
            ("python", "def item(value):\n    label = f\"item {value}\"\n    return label if value > 5 else \"small\"\n\n"),
            ("javascript", "function item(value) {\n    const label = `item ${value}`;\n    return value > 5 ? label : \"small\";\n}\n")
        ]
        for (language, line) in fixtures {
            let code = String(repeating: line, count: 60_000 / line.utf8.count)
            let data = try XCTUnwrap(tokenizer.tokenize(language: language, code: code), language)
            let spans = try XCTUnwrap(CodeHighlightLimits.decode(data, code: code))
            XCTAssertFalse(spans.isEmpty)
            XCTAssertLessThan(spans.count, CodeHighlightLimits.maximumSpans)
        }
    }
    private func syntheticGrammar(pattern: String) -> Data {
        var data = Data()
        func byte(_ value: UInt8) { data.append(value) }
        func word(_ value: UInt16) { byte(UInt8(value & 255)); byte(UInt8(value >> 8)) }
        func string(_ value: String) { byte(UInt8(value.utf8.count)); data.append(contentsOf: value.utf8) }
        word(1)
        string(pattern)
        word(1)
        byte(1)
        string("keyword")
        byte(1)
        word(0)
        word(1)
        string("javascript")
        string("JavaScript")
        word(0)
        return data
    }

    func testNativeDepthLimitReturnsFailureInsteadOfPartialSuccess() throws {
        let tokenizer = try XCTUnwrap(CodeHighlightTokenizer(grammarData: syntheticGrammar(pattern: "/.+/,,0")))
        XCTAssertNil(tokenizer.tokenize(language: "javascript", code: "value"))
    }

    func testNativeRegexExceptionReturnsFailureInsteadOfEmptySuccess() throws {
        let tokenizer = try XCTUnwrap(CodeHighlightTokenizer(grammarData: syntheticGrammar(pattern: "/[/,,")))
        XCTAssertNil(tokenizer.tokenize(language: "javascript", code: "value"))
    }

}
