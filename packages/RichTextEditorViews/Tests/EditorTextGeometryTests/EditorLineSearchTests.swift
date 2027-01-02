import EditorTextGeometry
import Foundation
import Testing

private struct Page {
    static let advance: CGFloat = 10
    static let height: CGFloat = 20
    let lines: [Range<Int>]
    var length: Int { lines.last?.upperBound ?? 0 }

    func caret(_ offset: Int) -> CGRect {
        let row = lines.lastIndex { $0.lowerBound <= offset } ?? 0
        return CGRect(origin: CGPoint(x: CGFloat(offset - lines[row].lowerBound) * Self.advance, y: CGFloat(row) * Self.height), size: CGSize(width: 2, height: Self.height))
    }

    func line(_ row: Int) -> EditorTextLine {
        EditorTextLine(location: lines[row].lowerBound, length: lines[row].count, textLength: length,
                       minY: CGFloat(row) * Self.height, maxY: CGFloat(row + 1) * Self.height)
    }

    func closest(_ point: CGPoint) -> (offset: Int, measured: Int, released: Bool) {
        var search = EditorClosestOffset<(range: Range<Int>, token: NSObject)>(to: point)
        weak var previous: NSObject?
        var released = true, measured = 0
        for row in lines.indices {
            let token = NSObject()
            search.visit(line(row), (lines[row], token))
            released = released && previous == nil
            previous = token
        }
        let column = Int((point.x / Self.advance).rounded(.down))
        let offset = search.resolve(index: {
            (0 ..< $0.range.count).contains(column) ? $0.range.lowerBound + column : nil
        }, caretAt: { measured += 1; return caret($0) })
        return (offset, measured, released)
    }
}

struct EditorLineSearchTests {
    private let page = Page(lines: [0..<5, 5..<8, 8..<12])

    @Test(arguments: [(4, 9, 4, 6), (9, 3, 6, 6), (-3, 2, 0, 2)])
    func lineRangesStayInsideTheText(location: Int, length: Int, start: Int, end: Int) {
        let line = EditorTextLine(location: location, length: length, textLength: 6, minY: 1, maxY: 2)
        #expect(line.start == start && line.end == end)
    }

    @Test(arguments: [(0, 0, 4, true), (2, 0, 4, true), (4, 0, 4, true), (5, 5, 7, true),
                      (6, 5, 7, true), (8, 8, 12, true), (12, 8, 12, true), (6, 5, 7, false)])
    func boundariesOfTheVisualLine(offset: Int, start: Int, end: Int, withLines: Bool) {
        for (forward, expected) in [(false, start), (true, end)] {
            var search = EditorLineBoundary(offset: offset, textLength: page.length, forward: forward, caret: page.caret(offset))
            for row in (withLines ? page.lines.indices : 0..<0) where !search.visit(page.line(row)) { break }
            #expect(search.resolve(caretAt: page.caret) == expected)
        }
    }

    @Test func theSearchStopsAtTheLineOfTheCaret() {
        var search = EditorLineBoundary(offset: 6, textLength: page.length, forward: true, caret: page.caret(6))
        let first = search.visit(page.line(0))
        let second = search.visit(page.line(1))
        #expect(first && !second)
    }

    @Test(arguments: [(-40, 5, 0), (23, 10, 2), (28, 10, 3), (11, 30, 6), (900, 50, 12), (21, 900, 10), (21, -900, 2), (16, 10, 1)])
    func pointsPickTheNearestCaret(x: Int, y: Int, offset: Int) {
        #expect(page.closest(CGPoint(x: x, y: y)).offset == offset)
    }

    @Test(arguments: [
        ([8, 3, 2, 1, 0, 0.5, 1, CGFloat(1).nextUp], [4, 3, 2, 1]),
        ([CGFloat(1).nextUp, 0, 5, 1, 0, 0.5], [4, 2, 1, 0]),
        ([.greatestFiniteMagnitude, 0, -0.0, .nan, .infinity, -.infinity, 1, CGFloat(1).nextUp], [6, 5, 4, 1]),
        ([.infinity, -.infinity], []), ([], []),
    ] as [([CGFloat], [Int])])
    func candidatesKeepTheirOrderAndTolerance(distances: [CGFloat], expected: [Int]) {
        var search = EditorClosestOffset<Int>(to: .zero)
        for (offset, distance) in zip(distances.indices.reversed(), distances) {
            search.visit(EditorTextLine(location: offset, length: 0, textLength: distances.count,
                                        minY: distance, maxY: distance + 20), offset)
        }
        var seen: [Int] = []
        let found = search.resolve(index: { seen.append($0); return $0 }, caretAt: { _ in CGRect(x: 0, y: 0, width: 2, height: 20) })
        #expect(seen == expected)
        #expect(found == (expected.min() ?? 0))
    }

    @Test func longSearchesMeasureOnlyTheHitAndReleaseDistantFragments() {
        let line = Page(lines: [0..<10_000]).closest(CGPoint(x: 50_000, y: 10))
        #expect(line.offset == 5_000)
        #expect(line.measured == 12)
        let page = Page(lines: (0..<10_000).map { $0 * 2 ..< $0 * 2 + 2 }).closest(CGPoint(x: 1, y: 199_990))
        #expect(page.offset == 19_998)
        #expect(page.released)
    }
}
