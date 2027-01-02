import CodeHighlightCore
import XCTest

final class CodeHighlightSpanTests: XCTestCase {
    private func packet(_ values: [UInt32]) -> Data { Data(values.flatMap { value in (0 ..< 4).map { UInt8(truncatingIfNeeded: value >> UInt32($0 * 8)) } }) }

    func testThemeKeysSpanDecodingAndInputBudget() throws {
        let names = [
            "comment", "block-comment", "prolog", "doctype", "cdata", "punctuation", "property", "tag", "boolean", "number", "constant", "symbol",
            "deleted", "selector", "attr-name", "string", "char", "builtin", "inserted", "operator", "entity", "url", "atrule", "attr-value",
            "keyword", "function-definition", "class-name", "function", "regex", "important", "variable",
        ]
        XCTAssertEqual(CodeHighlightTokenKind.allCases.count, names.count)
        for (i, name) in names.enumerated() { XCTAssertEqual(CodeHighlightTokenKind.allCases[i].rawValue, name) }

        XCTAssertEqual(CodeHighlightLimits.decode(packet([0, 3, 25, 4, 2, 16]), code: "let 🐻 = 1")?.map(\.kind), [.keyword, .string])
        XCTAssertEqual(CodeHighlightLimits.decode(Data(), code: "plain")?.count, 0)
        XCTAssertEqual(CodeHighlightLimits.decode(packet([99, 0, 2, 1, 2, 2, 16]).dropFirst(4), code: "abcd")?.map(\.range), [NSRange(0 ..< 2), NSRange(2 ..< 4)])
        XCTAssertEqual(CodeHighlightLimits.decode(packet([0, 2, 1]), code: "🐻")?.count, 1)
        let ascii = String(repeating: "x", count: CodeHighlightLimits.maximumCodeBytes), last = UInt32(ascii.utf16.count - 1)
        XCTAssertEqual(CodeHighlightLimits.decode(packet([last, 1, 1]), code: ascii)?.first?.range, NSRange(location: Int(last), length: 1))
        XCTAssertNil(CodeHighlightLimits.decode(packet([last, 2, 1]), code: ascii))
        let mixed = "aЖ🐻b"
        XCTAssertEqual(CodeHighlightLimits.decode(packet([1, 3, 1]), code: mixed)?.first?.range, NSRange(location: 1, length: 3))
        for (values, code): ([UInt32], String) in [([1, 2, 1], mixed), ([0, 1, 1000], "a")] { XCTAssertNil(CodeHighlightLimits.decode(packet(values), code: code)) }
        XCTAssertNil(CodeHighlightLimits.decode(Data(repeating: 0, count: 11), code: "let value = 1"))

        XCTAssertNotNil(CodeHighlightRequest(code: String(repeating: "a", count: 65536), language: "swift"))
        XCTAssertNil(CodeHighlightRequest(code: String(repeating: "a", count: 65537), language: "swift"))
        XCTAssertNotNil(CodeHighlightRequest(code: String(repeating: "🐻", count: 16384), language: "swift"))
        XCTAssertNil(CodeHighlightRequest(code: String(repeating: "🐻", count: 16385), language: "swift"))
        for lang in ["../../swift", "/tmp/grammars.dat", "swift\u{0}python", "not-a-real-language", String(repeating: "a", count: 65536)] {
            XCTAssertNil(CodeHighlightRequest(code: "a", language: lang))
        }
    }
}
