import CodeHighlightCore
import CodeHighlightTokenizerCore
import XCTest

final class CodeHighlightTokenizerTests: XCTestCase {
    private func grammarData() throws -> Data {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 5 { root.deleteLastPathComponent() }
        return try Data(contentsOf: root.appendingPathComponent("submodules/libprisma/libprisma/grammars.dat"))
    }

    private func tokenizer() throws -> CodeHighlightTokenizer {
        try XCTUnwrap(CodeHighlightTokenizer(grammarData: try grammarData()))
    }

    private func syntheticGrammar(pattern: String) -> Data {
        var data = Data()
        func byte(_ v: UInt8) { data.append(v) }
        func word(_ v: UInt16) { byte(UInt8(v & 255)); byte(UInt8(v >> 8)) }
        func string(_ v: String) { byte(UInt8(v.utf8.count)); data.append(contentsOf: v.utf8) }
        word(1); string(pattern); word(1); byte(1); string("keyword"); byte(1); word(0); word(1); string("javascript"); string("JavaScript"); word(0)
        return data
    }

    func testLanguageLabelsWithPunctuationResolveToBundledGrammars() throws {
        let tokenizer = try tokenizer()
        for (label, identifier, code) in [("C++", "cpp", "int answer = 42;"), ("C#", "csharp", "int answer = 42;"), ("F#", "fsharp", "let answer = 42")] {
            let expected = try XCTUnwrap(tokenizer.tokenize(language: identifier, code: code))
            XCTAssertFalse(expected.isEmpty, identifier)
            XCTAssertEqual(CodeHighlightLimits.normalizedLanguage(label), identifier)
            XCTAssertEqual(tokenizer.tokenize(language: label, code: code), expected, label)
            let diff = "@@ -1 +1 @@\n \(code)\n+\(code)\n"
            let diffID = "diff-" + identifier
            let expectedDiff = try XCTUnwrap(tokenizer.tokenize(language: diffID, code: diff))
            XCTAssertFalse(expectedDiff.isEmpty, diffID)
            XCTAssertEqual(CodeHighlightLimits.normalizedLanguage("DiFf-" + label), diffID)
            XCTAssertEqual(tokenizer.tokenize(language: "diff-" + label, code: diff), expectedDiff, label)
        }
        XCTAssertNil(CodeHighlightLimits.normalizedLanguage("C+++"))
        XCTAssertNil(CodeHighlightLimits.normalizedLanguage("F##"))
        XCTAssertNil(CodeHighlightLimits.normalizedLanguage("diff-C+++"))
        XCTAssertNil(CodeHighlightLimits.normalizedLanguage("diff-diff-C++"))
    }

    func testLanguagesUnicodePaletteLimitsConcurrencyAndLargeBlocks() throws {
        let tokenizer = try tokenizer()
        for (lang, code) in [("swift", "let value = 42\n"), ("javascript", "const value = true;\n"), ("python", "value = True\n")] {
            XCTAssertFalse(try XCTUnwrap(tokenizer.tokenize(language: lang, code: code).flatMap { CodeHighlightLimits.decode($0, code: code) }).isEmpty)
        }
        let code = "let bear = \"🐻\u{0}e\u{301}\"\nlet value = 42\n"
        let unicodeSpans = try XCTUnwrap(tokenizer.tokenize(language: "swift", code: code).flatMap { CodeHighlightLimits.decode($0, code: code) })
        XCTAssertTrue(unicodeSpans.contains { $0.range == NSString(string: code).range(of: "42") && $0.kind == .number })
        let palette: [(String, String, CodeHighlightTokenKind)] = [
            ("javascript", "function run(value) { return value; }", .function), ("javascript", "const pattern = /a+/g;", .regex),
            ("css", "a { color: red !important; }", .important), ("bash", "echo \"$value\"", .variable),
        ]
        for (lang, sample, kind) in palette {
            let spans = try XCTUnwrap(tokenizer.tokenize(language: lang, code: sample).flatMap { CodeHighlightLimits.decode($0, code: sample) })
            XCTAssertTrue(spans.contains { $0.kind == kind }, "Missing \(kind.themeKey) in \(lang)")
        }
        XCTAssertNil(tokenizer.tokenize(language: "../../swift", code: "let x = 1"))
        XCTAssertNil(tokenizer.tokenize(language: "swift", code: String(repeating: "x", count: 65537)))

        let lock = NSLock(); var successes = 0
        DispatchQueue.concurrentPerform(iterations: 64) { i in
            let c = "let value\(i) = \(i)\n"
            if tokenizer.tokenize(language: "swift", code: c).flatMap({ CodeHighlightLimits.decode($0, code: c) }) != nil { lock.lock(); successes += 1; lock.unlock() }
        }
        XCTAssertEqual(successes, 64)

        let blocks = [
            ("swift", "func item(_ value: Int) -> String {\n    let label = \"item \\(value)\"\n    return value > 5 ? label : \"small\"\n}\n"),
            ("python", "def item(value):\n    label = f\"item {value}\"\n    return label if value > 5 else \"small\"\n\n"),
            ("javascript", "function item(value) {\n    const label = `item ${value}`;\n    return value > 5 ? label : \"small\";\n}\n"),
        ]
        for (lang, line) in blocks {
            let big = String(repeating: line, count: 60_000 / line.utf8.count)
            let spans = try XCTUnwrap(tokenizer.tokenize(language: lang, code: big).flatMap { CodeHighlightLimits.decode($0, code: big) }, lang)
            XCTAssertFalse(spans.isEmpty); XCTAssertLessThan(spans.count, CodeHighlightLimits.maximumSpans)
        }
        for pattern in ["/.+/,,0", "/[/,,"] {
            XCTAssertNil(try XCTUnwrap(CodeHighlightTokenizer(grammarData: syntheticGrammar(pattern: pattern))).tokenize(language: "javascript", code: "value"))
        }
    }

    func testPatternsThatBacktrackWithoutEndGiveUp() throws {
        let code = String(repeating: "a", count: CodeHighlightLimits.maximumCodeBytes - 1) + "!"
        for pattern in ["^(a+)+$", "^(a|aa)+$", "^(a+a+)+$", "^([a-zA-Z]+)*$"] {
            let tokenizer = try XCTUnwrap(CodeHighlightTokenizer(grammarData: syntheticGrammar(pattern: "/\(pattern)/,,")))
            XCTAssertNil(tokenizer.tokenize(language: "javascript", code: code), pattern)
        }
    }

    func testUnicodeSnippetKeepsItsSpans() throws {
        let code = "let 名 = \"🐻👩🏽‍💻e\u{301}\u{0}\" // Привет 🚀\nfunc run() -> Int { return 42 }\n"
        let expected: [(Int, Int, CodeHighlightTokenKind)] = [
            (0, 3, .keyword), (6, 1, .operator), (8, 14, .string), (23, 12, .comment), (36, 4, .keyword), (41, 3, .function),
            (44, 2, .punctuation), (47, 2, .operator), (50, 3, .className), (54, 1, .punctuation), (56, 6, .keyword), (63, 2, .number), (66, 1, .punctuation),
        ]
        let data = try XCTUnwrap(try tokenizer().tokenize(language: "swift", code: code))
        XCTAssertEqual(CodeHighlightLimits.decode(data, code: code), expected.map { CodeHighlightSpan(range: NSRange(location: $0.0, length: $0.1), kind: $0.2) })
        XCTAssertNil(CodeHighlightLimits.decode(data.dropLast(), code: code))
    }

    func testDiffHighlightsContextLinesInItsNamedLanguage() throws {
        let code = "@@ -1,2 +1,2 @@\n let a = 1\n-let b = 2\n+let b = 3\n"
        let language = try XCTUnwrap(CodeHighlightLimits.normalizedLanguage("Diff-Swift"))
        XCTAssertEqual(language, "diff-swift")
        let spans = try XCTUnwrap(try tokenizer().tokenize(language: language, code: code).flatMap { CodeHighlightLimits.decode($0, code: code) })
        let expected: [(Int, Int, CodeHighlightTokenKind)] = [(17, 3, .keyword), (23, 1, .operator), (25, 1, .number), (27, 11, .deleted), (38, 11, .inserted)]
        XCTAssertEqual(spans, expected.map { CodeHighlightSpan(range: NSRange(location: $0.0, length: $0.1), kind: $0.2) })
        for name in ["diff-", "-swift", "diff-unknown", "diff-diff-swift", "diff-swift\u{0}"] { XCTAssertNil(CodeHighlightLimits.normalizedLanguage(name), name) }
    }
}
