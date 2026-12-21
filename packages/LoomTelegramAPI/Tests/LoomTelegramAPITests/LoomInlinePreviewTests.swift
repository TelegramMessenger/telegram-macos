import LoomCore
import LoomTelegramAPI
import XCTest

final class LoomInlinePreviewTests: XCTestCase {
    func testComposedPreviewUsesUTF16AndRejectsOverlappingMedia() throws {
        let text = "🎉🎈!"
        let spans = try XCTUnwrap(LoomInlinePreview.line(text, entities: [0..<2, 2..<4]) { ($0, 42) })
        var preview = LoomInlinePreview()
        preview.append("e\u{301}", color: .token("text"))
        guard case let .spans(parsed) = spans else { return XCTFail() }
        preview.append(parsed, emojiPrefix: "item:")
        XCTAssertEqual(preview.runs.map(\.location), [0, 2, 4, 6])
        XCTAssertEqual(preview.runs[2].emoji, "item:42")
        XCTAssertEqual(preview.string, "e\u{301}" + text)
        XCTAssertTrue(LoomSpans.parse(preview.value(selected: true)).runs.allSatisfy { $0.color == nil })
        XCTAssertNil(LoomInlinePreview.line(text, entities: [0..<2, 0..<2]) { ($0, 1) })
        XCTAssertNil(LoomInlinePreview.line(text, entities: [0..<3]) { ($0, 1) })
    }

    func testPartialAndSparseRunsOnlyAppendRepresentedText() {
        let source = LoomParsedSpans(LoomRichText(string: "abc", runs: [LoomRun(location: 0, length: 1), LoomRun(location: 2, length: 1)]))
        var preview = LoomInlinePreview()
        preview.append(source)
        XCTAssertEqual(preview.string, "ac")
        XCTAssertEqual(preview.runs.map(\.location), [0, 1])
        for _ in 2..<(LoomSpans.maxSpans - 1) { preview.append("x") }
        preview.append(source)
        XCTAssertEqual(preview.string.last, "a")
        XCTAssertEqual(preview.string.utf16.count, LoomSpans.maxSpans)
    }

    func testTruncatedMediaPreviewKeepsPrefixAndFormatting() {
        var line = LoomInlinePreview()
        line.append("e\u{301}")
        let rich = LoomSpans.parse([["text": "🎉", "emoji": "42"], ["text": "話", "strike": true, "spoiler": true, "weight": "semibold"]])
        line.append(LoomParsedSpans(rich), emojiPrefix: "topic:")
        for i in 0..<LoomSpans.maxSpans { line.append("x", color: .token(i.isMultiple(of: 2) ? "text" : "red")) }
        XCTAssertEqual(line.runs.count, LoomSpans.maxSpans)
        XCTAssertEqual(line.runs[1].emoji, "topic:42")
        XCTAssertEqual(line.runs[2].location, 4)
        XCTAssertTrue(line.runs[2].strike && line.runs[2].spoiler)
        XCTAssertEqual(line.runs[2].weight, "semibold")
        XCTAssertEqual(line.runs.last?.range.upperBound, line.string.utf16.count)
    }

    func testPreviewUsesExactBytesAndInvalidatesMetrics() {
        var cache = LoomPreviewMetrics()
        let font = FontSpec(size: 12, weight: "regular")
        var calls = 0
        func measure() -> CGRect { calls += 1; return .zero }
        for width: CGFloat in [20, 40, 20] {
            for text in ["é", "e\u{301}"] {
                _ = cache.frame(text, font: font, revision: 1, width: width, measure: measure)
            }
        }
        XCTAssertEqual(calls, 4)
        _ = cache.frame("é", font: font, revision: 2, width: 20, measure: measure)
        XCTAssertEqual(calls, 5)
    }

    func testMediaKeepsRecentlyReplacedItemsWhenPruning() {
        let media = LoomPreviewMedia<Int>()
        for index in 0..<513 { media.register(index, id: String(index)) }
        media.register(700, id: "0")
        media.register(701, id: "last")
        XCTAssertEqual(media["0"], 700)
        XCTAssertEqual(media["last"], 701)
        XCTAssertNil(media["1"])
    }
}
