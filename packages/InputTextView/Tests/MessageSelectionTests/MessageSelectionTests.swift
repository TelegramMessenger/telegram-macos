import Foundation
import LoomCore
import LoomUI
import MessageSelection
import PlatformServices
import XCTest

#if !canImport(CoreGraphics)
private struct ShapedLine: PlatformTextLine {
    let line: LoomClusterLine

    var metrics: TextLineMetrics {
        let bounds = line.typographicBounds
        return TextLineMetrics(width: bounds.width, ascent: bounds.ascent, descent: bounds.descent, leading: bounds.leading)
    }

    var width: CGFloat { line.typographicBounds.width }
    var trailingWhitespace: CGFloat { line.typographicBounds.trailingWhitespace }
    var stringRange: NSRange { line.characterRange }
    func offset(at index: Int) -> CGFloat { line.caret(at: index).primary }
    func index(at position: CGPoint) -> Int { line.character(at: position) }

    var containsRightToLeft: Bool { line.containsRightToLeft }
    func spans(of range: NSRange) -> [(minX: CGFloat, maxX: CGFloat)] {
        spans(of: range, in: line.directionRuns.compactMap { run in run.extent.map { TextLineRun(range: run.range, minX: $0.minX, maxX: $0.maxX, isRightToLeft: run.isRightToLeft) } })
    }
}
#endif

private struct FixedLine: PlatformTextLine {
    let stringRange: NSRange
    var metrics: TextLineMetrics { TextLineMetrics(width: width, ascent: 8, descent: 2, leading: 0) }
    var width: CGFloat { CGFloat(stringRange.length) * 10 }
    var trailingWhitespace: CGFloat { 0 }
    func offset(at index: Int) -> CGFloat { CGFloat(min(max(0, index - stringRange.location), stringRange.length)) * 10 }
    func index(at position: CGPoint) -> Int { stringRange.location + min(max(0, Int((position.x / 10).rounded())), stringRange.length) }
    func spans(of range: NSRange) -> [(minX: CGFloat, maxX: CGFloat)] { [] }
}

final class MessageSelectionTests: XCTestCase {
    private let lines = LaidOutLines([FixedLine(stringRange: NSRange(location: 0, length: 6)), FixedLine(stringRange: NSRange(location: 6, length: 4))],
                                     origins: [CGPoint(x: 5, y: 12), CGPoint(x: 5, y: 28)], lineHeight: 12, length: 10)

    private func units(_ text: String, link: NSRange? = nil, quote: NSRange? = nil) -> SelectionUnits {
        func inside(_ range: NSRange?) -> (Int) -> NSRange? { { index in range.flatMap { NSLocationInRange(index, $0) ? $0 : nil } } }
        return SelectionUnits(text, link: inside(link), quote: inside(quote), doubleClick: { NSRange(location: $0, length: 1) })
    }

    func testNearestLineIsHit() {
        for (y, index) in [(0, 0), (5, 0), (20, 1), (500, 1), (CGFloat.greatestFiniteMagnitude, 1)] {
            XCTAssertEqual(lines.lineIndex(CGPoint(x: 0, y: y)), index, "\(y)")
        }
        XCTAssertEqual(LaidOutLines<FixedLine>([], origins: [], lineHeight: 12, length: 0).lineIndex(.zero), -1)
    }

    func testHitStaysInsideTheLine() {
        XCTAssertEqual(lines.hit(at: CGPoint(x: 26, y: 5))?.index, 2)
        XCTAssertEqual(lines.hit(at: CGPoint(x: 26, y: 20))?.index, 8)
        XCTAssertNil(lines.hit(at: CGPoint(x: 2, y: 5)))
        XCTAssertNil(lines.hit(at: CGPoint(x: 70, y: 5)))
        XCTAssertEqual(lines.hit(at: CGPoint(x: 44, y: 20))?.index, 9)
        XCTAssertEqual(lines.characterIndex(at: CGPoint(x: 70, y: 5), inLine: 0), -1)
    }

    func testDraggingSelectsInBothDirections() {
        let start = CGPoint(x: 25, y: 5), end = CGPoint(x: 25, y: 20)
        XCTAssertEqual(lines.selectedRange(from: start, to: end), NSRange(location: 2, length: 6))
        XCTAssertEqual(lines.selectedRange(from: end, to: start), NSRange(location: 2, length: 6))
        XCTAssertEqual(lines.selectedRange(from: CGPoint(x: 45, y: 5), to: start), NSRange(location: 2, length: 2))
        XCTAssertEqual(lines.selectedRange(from: start, to: start).location, NSNotFound)
        XCTAssertEqual(lines.selectedRange(from: CGPoint(x: -1, y: 5), to: end).location, NSNotFound)
    }

    func testHighlightCoversEachLine() {
        let rects = lines.selectionRects(of: NSRange(location: 2, length: 6))
        let top = 12 * 0.88
        XCTAssertEqual(rects, [CGRect(x: 25, y: 12 - top, width: 40, height: top + 2), CGRect(x: 5, y: 28 - top, width: 20, height: top + 2)])
        XCTAssertEqual(LaidOutLines([FixedLine(stringRange: NSRange(location: 0, length: 4))], origins: [CGPoint(x: 0, y: 10)], lineHeight: 8, length: 4).selectionRects(of: NSRange(location: 0, length: 4)), [CGRect(x: 0, y: 2, width: 40, height: 10)])
        XCTAssertTrue(lines.selectionRects(of: NSRange(location: NSNotFound, length: 0)).isEmpty)
        XCTAssertEqual(lines.frame(of: NSRange(location: 4, length: 4)), CGRect(x: 5, y: 2, width: 60, height: 30))
        XCTAssertNil(lines.frame(of: NSRange(location: 20, length: 2)))
        XCTAssertEqual(lines.rect(NSRange(location: 4, length: 4), line: 0), CGRect(x: 45, y: 2, width: 20, height: 14))
        XCTAssertEqual(lines.rect(NSRange(location: 4, length: 4), line: 1), CGRect(x: 5, y: 18, width: 20, height: 14))
    }

    func testDoubleClickTakesTheWordTheLinkOrTheQuote() {
        XCTAssertEqual(units("say some_word now").wordRange(at: 6), NSRange(location: 4, length: 9))
        XCTAssertEqual(units("say word").wordRange(at: 5), NSRange(location: 4, length: 4))
        XCTAssertEqual(units("say word").wordRange(at: 3), NSRange(location: 3, length: 1))
        XCTAssertEqual(units("see t.me/a now", link: NSRange(location: 4, length: 6)).wordRange(at: 8), NSRange(location: 4, length: 6))
        XCTAssertEqual(units("a quoted line", quote: NSRange(location: 2, length: 11)).wordRange(at: 4), NSRange(location: 2, length: 11))
    }

    func testTripleClickTakesTheParagraph() {
        let text = "one\ntwo words\nthree"
        XCTAssertEqual(units(text).paragraphRange(at: 6), NSRange(location: 4, length: 9))
        XCTAssertEqual(units(text).paragraphRange(at: 1), NSRange(location: 0, length: 3))
        XCTAssertEqual(units(text).paragraphRange(at: 16), NSRange(location: 14, length: 5))
        XCTAssertEqual(units(text, quote: NSRange(location: 4, length: 9)).paragraphRange(at: 6), NSRange(location: 4, length: 10))
    }

    func testDraggingAfterATripleClickKeepsWholeParagraphs() {
        let units = units("one\ntwo words\nthree")
        XCTAssertEqual(units.extended(NSRange(location: 5, length: 2), by: .paragraph) { 1 }, NSRange(location: 0, length: 13))
        XCTAssertEqual(units.extended(NSRange(location: 5, length: 2), by: .character) { 1 }, NSRange(location: 5, length: 2))
        XCTAssertEqual(units.extended(NSRange(location: NSNotFound, length: 0), by: .paragraph) { 15 }, NSRange(location: 14, length: 5))
        XCTAssertEqual([1, 2, 3].map(ChatTextSelectionGranularity.init(clickCount:)), [.character, .word, .paragraph])
    }

    #if !canImport(CoreGraphics)
    private func shaped(_ text: String, width: CGFloat) -> LaidOutLines<ShapedLine> {
        let shape = TextSystem.shapeAttributedParagraph(.init(text, font: .normal(13), color: LoomColor(red: 0, green: 0, blue: 0, alpha: 1)), width: width)
        return LaidOutLines(shape.lines.map { ShapedLine(line: $0.line) }, origins: shape.glyphOrigins(), lineHeight: shape.lineHeight, length: text.utf16.count)
    }

    func testRealLinesSelectWhatTheyShow() throws {
        let text = "Several words that wrap onto more than one line"
        let lines = shaped(text, width: 120)
        XCTAssertGreaterThan(lines.lines.count, 1)
        let all = lines.selectedRange(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 1000, y: CGFloat.greatestFiniteMagnitude))
        XCTAssertEqual(all, NSRange(location: 0, length: text.utf16.count))
        let rects = lines.selectionRects(of: all)
        XCTAssertEqual(rects.count, lines.lines.count)
        for (index, (line, rect)) in zip(lines.lines, rects).enumerated() {
            let range = line.stringRange, y = lines.origins[index].y - 5, top = max(line.metrics.ascent, lines.lineHeight * 0.88)
            XCTAssertTrue(abs(rect.minY - (lines.origins[index].y - top)) < 0.01 && abs(rect.maxY - (lines.origins[index].y + line.metrics.descent)) < 0.01)
            for character in range.location ..< NSMaxRange(range) - 1 {
                let middle = (line.offset(at: character) + line.offset(at: character + 1)) / 2 + lines.origins[index].x
                let before = lines.hit(at: CGPoint(x: middle - 0.1, y: y), inLine: index, lineX: lines.origins[index].x)
                XCTAssertEqual(before?.index, character)
            }
        }
    }

    func testTheHighlightCoversALetterExactlyWhenItIsSelected() {
        for text in ["we met דוד ורות today", "שלום we met ורות", "שלום 2026 עולם abc", "שלום עולם טוב מאוד היום", "one two three four five six seven"] {
            let lines = shaped(text, width: 90)
            for start in 0..<text.utf16.count {
                for end in start + 1...text.utf16.count {
                    let rects = lines.selectionRects(of: NSRange(location: start, length: end - start))
                    for (line, origin) in zip(lines.lines, lines.origins) {
                        for glyph in line.line.glyphs where glyph.advance > 0 {
                            let middle = CGPoint(x: origin.x + glyph.x + glyph.advance / 2, y: origin.y - 5)
                            guard rects.contains(where: { $0.standardized.contains(middle) }) == (start..<end).contains(glyph.range.location) else { return XCTFail("\(text) \(start)..<\(end) \(glyph.range.location)") }
                        }
                    }
                }
            }
        }
    }
    #endif
}
