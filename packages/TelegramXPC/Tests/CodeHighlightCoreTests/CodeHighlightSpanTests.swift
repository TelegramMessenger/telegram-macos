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
        for (i, name) in names.enumerated() { XCTAssertEqual(try XCTUnwrap(CodeHighlightTokenKind(rawValue: UInt32(i + 1))).themeKey, name) }

        XCTAssertEqual(CodeHighlightLimits.decode(packet([0, 3, 25, 4, 2, 16]), code: "let 🐻 = 1")?.map(\.kind), [.keyword, .string])
        XCTAssertEqual(CodeHighlightLimits.decode(Data(), code: "plain")?.count, 0)
        XCTAssertEqual(CodeHighlightLimits.decode(packet([99, 0, 2, 1, 2, 2, 16]).dropFirst(4), code: "abcd")?.map(\.range), [NSRange(0 ..< 2), NSRange(2 ..< 4)])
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
            ([0, 1, 1, 1, 1, 0], "abcd"), ([0, 3, 1, 2, 1, 1], "abcd"), ([2, 1, 1, 0, 1, 1], "abcd"),
        ] { XCTAssertNil(CodeHighlightLimits.decode(packet(values), code: code)) }
        for count in 1 ... 23 where count % 12 != 0 { XCTAssertNil(CodeHighlightLimits.decode(Data(repeating: 0, count: count), code: "let value = 1")) }
        for count in 1 ..< 12 { XCTAssertNil(CodeHighlightLimits.decode(packet([0, 3, 25]) + Data(repeating: 0, count: count), code: "let value = 1")) }
        let excessive: [UInt32] = (0 ... CodeHighlightLimits.maximumSpans).flatMap { [UInt32($0), UInt32(1), UInt32(1)] }
        XCTAssertNil(CodeHighlightLimits.decode(packet(excessive), code: String(repeating: "a", count: CodeHighlightLimits.maximumSpans + 1)))

        XCTAssertTrue(CodeHighlightLimits.validInput(code: String(repeating: "a", count: 65536), language: "swift"))
        XCTAssertFalse(CodeHighlightLimits.validInput(code: String(repeating: "a", count: 65537), language: "swift"))
        XCTAssertTrue(CodeHighlightLimits.validInput(code: String(repeating: "🐻", count: 16384), language: "swift"))
        XCTAssertFalse(CodeHighlightLimits.validInput(code: String(repeating: "🐻", count: 16385), language: "swift"))
        for lang in ["../../swift", "/tmp/grammars.dat", "swift\u{0}python", "not-a-real-language", String(repeating: "a", count: 65536)] {
            XCTAssertFalse(CodeHighlightLimits.validInput(code: "a", language: lang))
        }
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
}
