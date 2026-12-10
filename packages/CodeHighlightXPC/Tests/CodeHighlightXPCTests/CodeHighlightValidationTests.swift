import XCTest
@testable import CodeHighlightXPC

final class CodeHighlightValidationTests: XCTestCase {
    func testThemeKeysMatchGrammarTokenNames() throws {
        let names = [
            "comment", "block-comment", "prolog", "doctype", "cdata", "punctuation",
            "property", "tag", "boolean", "number", "constant", "symbol", "deleted",
            "selector", "attr-name", "string", "char", "builtin", "inserted", "operator",
            "entity", "url", "atrule", "attr-value", "keyword", "function-definition", "class-name",
            "function", "regex", "important", "variable"
        ]
        XCTAssertEqual(CodeHighlightTokenKind.allCases.count, names.count)
        for (index, name) in names.enumerated() {
            let kind = try XCTUnwrap(CodeHighlightTokenKind(rawValue: UInt32(index + 1)))
            XCTAssertEqual(kind.themeKey, name)
        }
    }

    private func packet(_ values: [UInt32]) -> Data {
        var result = Data()
        for var value in values.map({ $0.littleEndian }) {
            withUnsafeBytes(of: &value) { result.append(contentsOf: $0) }
        }
        return result
    }

    func testValidSpansPreserveUTF16OffsetsAndGaps() {
        let spans = CodeHighlightLimits.decode(packet([0, 3, 25, 4, 2, 16]), code: "let 🐻 = 1")
        XCTAssertEqual(spans?.count, 2)
    }

    func testMaximumLengthASCIIRangesAndSurrogateBoundaries() {
        let ascii = String(repeating: "x", count: CodeHighlightLimits.maximumCodeBytes)
        let last = UInt32(ascii.utf16.count - 1)
        XCTAssertEqual(CodeHighlightLimits.decode(packet([last, 1, 1]), code: ascii)?.first?.range,
                       NSRange(location: Int(last), length: 1))
        XCTAssertNil(CodeHighlightLimits.decode(packet([last, 2, 1]), code: ascii))
        let mixed = "aЖ🐻b"
        XCTAssertEqual(CodeHighlightLimits.decode(packet([1, 3, 1]), code: mixed)?.first?.range,
                       NSRange(location: 1, length: 3))
        XCTAssertNil(CodeHighlightLimits.decode(packet([1, 2, 1]), code: mixed))
        XCTAssertNil(CodeHighlightLimits.decode(packet([3, 1, 1]), code: mixed))
    }

    func testEmptyReplyIsValidPlainText() {
        XCTAssertEqual(CodeHighlightLimits.decode(Data(), code: "plain")?.count, 0)
    }

    func testRejectsTruncatedRecords() {
        for count in 1 ... 23 where count % 12 != 0 {
            XCTAssertNil(CodeHighlightLimits.decode(Data(repeating: 0, count: count), code: "let value = 1"))
        }
    }

    func testRejectsUnknownTokenKind() {
        for kind: UInt32 in [0, 1000, UInt32.max] {
            XCTAssertNil(CodeHighlightLimits.decode(packet([0, 1, kind]), code: "a"))
        }
    }

    func testRejectsEmptyRanges() {
        XCTAssertNil(CodeHighlightLimits.decode(packet([0, 0, 1]), code: "a"))
    }

    func testRejectsOutOfBoundsAndOverflowingRanges() {
        for values: [UInt32] in [[4, 1, 1], [0, 5, 1], [UInt32.max, 1, 1], [1, UInt32.max, 1]] {
            XCTAssertNil(CodeHighlightLimits.decode(packet(values), code: "abcd"))
        }
    }

    func testRejectsOverlappingAndUnorderedRanges() {
        XCTAssertNil(CodeHighlightLimits.decode(packet([0, 3, 1, 2, 1, 1]), code: "abcd"))
        XCTAssertNil(CodeHighlightLimits.decode(packet([2, 1, 1, 0, 1, 1]), code: "abcd"))
    }

    func testAllowsAdjacentRanges() {
        XCTAssertEqual(CodeHighlightLimits.decode(packet([0, 2, 1, 2, 2, 16]), code: "abcd")?.count, 2)
    }

    func testRejectsRangesSplittingSurrogatePairs() {
        XCTAssertNil(CodeHighlightLimits.decode(packet([0, 1, 1]), code: "🐻"))
        XCTAssertNil(CodeHighlightLimits.decode(packet([1, 1, 1]), code: "🐻"))
        XCTAssertEqual(CodeHighlightLimits.decode(packet([0, 2, 1]), code: "🐻")?.count, 1)
    }

    func testRejectsExcessiveSpanCount() {
        var values: [UInt32] = []
        for index in 0 ... CodeHighlightLimits.maximumSpans {
            values += [UInt32(index), 1, 1]
        }
        XCTAssertNil(CodeHighlightLimits.decode(packet(values), code: String(repeating: "a", count: CodeHighlightLimits.maximumSpans + 1)))
    }

    func testInputBudgetCountsUTF8Bytes() {
        XCTAssertTrue(CodeHighlightLimits.validInput(code: String(repeating: "a", count: 65536), language: "swift"))
        XCTAssertFalse(CodeHighlightLimits.validInput(code: String(repeating: "a", count: 65537), language: "swift"))
        XCTAssertTrue(CodeHighlightLimits.validInput(code: String(repeating: "🐻", count: 16384), language: "swift"))
        XCTAssertFalse(CodeHighlightLimits.validInput(code: String(repeating: "🐻", count: 16385), language: "swift"))
    }

    func testLanguageAdmissionRejectsPathsAndArbitraryNames() {
        for language in ["../../swift", "/tmp/grammars.dat", "swift\u{0}python", "not-a-real-language", String(repeating: "a", count: 65536)] {
            XCTAssertFalse(CodeHighlightLimits.validInput(code: "a", language: language))
        }
    }

    func testRandomWirePacketsCannotCreateInvalidRanges() {
        var random: UInt64 = 0x1f012a345987bcde
        let code = "let 🐻 = \"e\u{301}\"\n"
        for size in 0 ..< 2048 {
            var bytes = Data()
            for _ in 0 ..< size % 193 {
                random ^= random << 13
                random ^= random >> 7
                random ^= random << 17
                bytes.append(UInt8(truncatingIfNeeded: random))
            }
            if let spans = CodeHighlightLimits.decode(bytes, code: code) {
                XCTAssertLessThanOrEqual(spans.count, CodeHighlightLimits.maximumSpans)
                XCTAssertEqual(bytes.count % 12, 0)
            }
        }
    }

    func testSharedReplyRejectsCountBeforeCopying() {
        let bytes = Data(repeating: 0, count: CodeHighlightLimits.maximumReplyBytes)
        bytes.withUnsafeBytes { buffer in
            for count in [Int32.min, -1, Int32(CodeHighlightLimits.maximumSpans + 1), Int32.max] {
                XCTAssertNil(CodeHighlightLimits.copyReply(count, from: buffer))
            }
            XCTAssertEqual(CodeHighlightLimits.copyReply(0, from: buffer), Data())
            XCTAssertEqual(CodeHighlightLimits.copyReply(Int32(CodeHighlightLimits.maximumSpans), from: buffer)?.count, bytes.count)
        }
        Data(repeating: 0, count: 11).withUnsafeBytes { buffer in
            XCTAssertNil(CodeHighlightLimits.copyReply(1, from: buffer))
        }
    }

    func testSharedReplyCopiesAnImmutableBoundedSnapshot() {
        var bytes = packet([0, 1, 25])
        let snapshot = bytes.withUnsafeBytes { CodeHighlightLimits.copyReply(1, from: $0) }
        bytes[0] = 255
        XCTAssertEqual(snapshot.flatMap { CodeHighlightLimits.decode($0, code: "a") }?.first?.range, NSRange(location: 0, length: 1))
    }

    func testSharedReplyBoardRoundTrip() throws {
        try XCTSkipIf(CodeHighlightLimits.makeBoard() == nil, "IOSurface creation is unavailable in the execution sandbox")
        let board = try XCTUnwrap(CodeHighlightLimits.makeBoard(), "IOSurface unavailable")
        let data = packet([0, 1, 25])
        XCTAssertEqual(CodeHighlightLimits.writeReply(data, board: board), 1)
        XCTAssertEqual(CodeHighlightLimits.readReply(1, board: board), data)
        XCTAssertEqual(CodeHighlightLimits.writeReply(nil, board: board), -1)
        XCTAssertEqual(CodeHighlightLimits.writeReply(Data([0]), board: board), -1)
        XCTAssertEqual(CodeHighlightLimits.writeReply(Data(repeating: 0, count: CodeHighlightLimits.maximumReplyBytes + 12), board: board), -1)
    }
}
