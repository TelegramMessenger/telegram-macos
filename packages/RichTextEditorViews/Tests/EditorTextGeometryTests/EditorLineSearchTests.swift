import EditorTextGeometry
import Foundation
import Testing

private struct Page {
    static let advance: CGFloat = 10
    static let height: CGFloat = 20
    let lines: [Range<Int>]
    var length: Int { lines.last?.upperBound ?? 0 }

    func row(of offset: Int) -> Int { lines.lastIndex { $0.lowerBound <= offset } ?? 0 }

    func caret(_ offset: Int) -> CGRect {
        let row = row(of: offset)
        return CGRect(origin: CGPoint(x: CGFloat(offset - lines[row].lowerBound) * Self.advance, y: CGFloat(row) * Self.height), size: CGSize(width: 2, height: Self.height))
    }

    func line(_ row: Int) -> EditorTextLine {
        EditorTextLine(location: lines[row].lowerBound, length: lines[row].count, textLength: length,
                       minY: CGFloat(row) * Self.height, maxY: CGFloat(row + 1) * Self.height)
    }

    func boundary(_ offset: Int, forward: Bool) -> Int {
        var search = EditorLineBoundary(offset: offset, textLength: length, forward: forward, caret: caret(offset))
        for row in lines.indices where !search.visit(line(row)) { break }
        return search.resolve(caretAt: caret)
    }

    func closest(_ point: CGPoint) -> Int {
        var search = EditorClosestOffset<Range<Int>>(to: point)
        for row in lines.indices { search.visit(line(row), lines[row]) }
        return search.resolve(index: { range in
            let column = Int((point.x / Self.advance).rounded(.down))
            return column < 0 || column >= range.count ? nil : range.lowerBound + column
        }, caretAt: caret)
    }
}

struct EditorLineSearchTests {
    private let page = Page(lines: [0..<5, 5..<8, 8..<12])

    @Test func lineRangesStayInsideTheText() {
        let line = EditorTextLine(location: 4, length: 9, textLength: 6, minY: 1, maxY: 2)
        #expect(line.start == 4 && line.end == 6)
        let past = EditorTextLine(location: 9, length: 3, textLength: 6, minY: 0, maxY: 0)
        #expect(past.start == 6 && past.end == 6)
        let before = EditorTextLine(location: -3, length: 2, textLength: 6, minY: 0, maxY: 0)
        #expect(before.start == 0 && before.end == 2)
    }

    @Test(arguments: [(0, 0, 4), (2, 0, 4), (4, 0, 4), (5, 5, 7), (6, 5, 7), (8, 8, 12), (12, 8, 12)])
    func boundariesOfTheVisualLine(offset: Int, start: Int, end: Int) {
        #expect(page.boundary(offset, forward: false) == start)
        #expect(page.boundary(offset, forward: true) == end)
    }

    @Test func theSearchStopsAtTheLineOfTheCaret() {
        var search = EditorLineBoundary(offset: 6, textLength: page.length, forward: true, caret: page.caret(6))
        let first = search.visit(page.line(0))
        let second = search.visit(page.line(1))
        #expect(first && !second)
    }

    @Test func aTextWithoutLinesFollowsTheCaret() {
        let start = EditorLineBoundary(offset: 6, textLength: page.length, forward: false, caret: page.caret(6))
        #expect(start.resolve(caretAt: page.caret) == 5)
        let end = EditorLineBoundary(offset: 6, textLength: page.length, forward: true, caret: page.caret(6))
        #expect(end.resolve(caretAt: page.caret) == 7)
    }

    @Test func pointsPickTheNearestCaret() {
        #expect(page.closest(CGPoint(x: -40, y: 5)) == 0)
        #expect(page.closest(CGPoint(x: 23, y: 10)) == 2)
        #expect(page.closest(CGPoint(x: 28, y: 10)) == 3)
        #expect(page.closest(CGPoint(x: 11, y: 30)) == 6)
        #expect(page.closest(CGPoint(x: 900, y: 50)) == 12)
        #expect(page.closest(CGPoint(x: 21, y: 900)) == 10)
        #expect(page.closest(CGPoint(x: 21, y: -900)) == 2)
    }

    @Test func aTieGoesToTheEarlierOffset() {
        #expect(page.closest(CGPoint(x: 16, y: 10)) == 1)
    }

    @Test func aTextWithoutLinesHasNoCloserOffset() {
        let search = EditorClosestOffset<Int>(to: CGPoint())
        #expect(search.resolve(index: { $0 }, caretAt: { _ in CGRect() }) == 0)
    }

    @Test func aLongLineMeasuresOnlyTheNeighboursOfTheHit() {
        let long = Page(lines: [0..<10_000])
        var search = EditorClosestOffset<Void>(to: CGPoint(x: 50_000, y: 10))
        search.visit(long.line(0), ())
        var measured = 0
        let found = search.resolve(index: { _ in 5_000 }, caretAt: { measured += 1; return long.caret($0) })
        #expect(found == 5_000)
        #expect(measured == 12)
    }
}
