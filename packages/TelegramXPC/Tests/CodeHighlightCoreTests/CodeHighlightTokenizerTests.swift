import CodeHighlightCore
import CodeHighlightTokenizerCore
import XCTest

final class CodeHighlightTokenizerTests: XCTestCase {
    private func tokenizer() throws -> CodeHighlightTokenizer {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 5 { root.deleteLastPathComponent() }
        return try XCTUnwrap(CodeHighlightTokenizer(grammarData: try Data(contentsOf: root.appendingPathComponent("submodules/libprisma/libprisma/grammars.dat"))))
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

    func testRefusalsLanguageNamesAndConcurrentCalls() throws {
        XCTAssertNil(CodeHighlightTokenizer(grammarData: Data()))
        let tokenizer = try tokenizer()
        XCTAssertEqual(CodeHighlightLimits.normalizedLanguage("DiFf-C++"), "diff-cpp")
        XCTAssertEqual(tokenizer.tokenize(language: "C++", code: "int a = 1;"), tokenizer.tokenize(language: "cpp", code: "int a = 1;"))
        for name in ["", "C+++", "diff-swift\u{0}", String(repeating: "a", count: 300)] { XCTAssertNil(CodeHighlightLimits.normalizedLanguage(name), name) }
        XCTAssertNil(tokenizer.tokenize(language: "../../swift", code: "let x = 1"))
        XCTAssertNil(tokenizer.tokenize(language: String(repeating: "a", count: 300), code: "let x = 1"))
        XCTAssertNil(tokenizer.tokenize(language: "swift", code: String(repeating: "x", count: 65537)))

        let lock = NSLock(); var successes = 0
        DispatchQueue.concurrentPerform(iterations: 64) { i in
            let c = "let value\(i) = \(i)\n"
            if tokenizer.tokenize(language: "swift", code: c).flatMap({ CodeHighlightLimits.decode($0, code: c) }) != nil { lock.lock(); successes += 1; lock.unlock() }
        }
        XCTAssertEqual(successes, 64)
    }
}
