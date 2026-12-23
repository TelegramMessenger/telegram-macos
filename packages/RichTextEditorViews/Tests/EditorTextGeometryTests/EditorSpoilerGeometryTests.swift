import EditorTextGeometry
import Foundation
import Testing

struct EditorSpoilerGeometryTests {
    @Test func collapsedCaretRevealsContainingRunAndBoundsStableInterval() {
        var before = EditorSpoilerInterval(caret: 1, collapsed: true, documentSize: 20)
        let beforeFirst = before.shouldHide(start: 2, end: 5)
        let beforeSecond = before.shouldHide(start: 8, end: 12)
        #expect(beforeFirst)
        #expect(beforeSecond)
        #expect(before.stableCaretRange == 0 ... 1)

        var between = EditorSpoilerInterval(caret: 6, collapsed: true, documentSize: 20)
        let betweenFirst = between.shouldHide(start: 2, end: 5)
        let betweenSecond = between.shouldHide(start: 8, end: 12)
        #expect(betweenFirst)
        #expect(betweenSecond)
        #expect(between.stableCaretRange == 6 ... 7)

        var inside = EditorSpoilerInterval(caret: 2, collapsed: true, documentSize: 20)
        let insideFirst = inside.shouldHide(start: 2, end: 5)
        let insideSecond = inside.shouldHide(start: 8, end: 12)
        #expect(!insideFirst)
        #expect(insideSecond)
        #expect(inside.stableCaretRange == 2 ... 5)

        var atEndEdge = EditorSpoilerInterval(caret: 5, collapsed: true, documentSize: 20)
        let edgeFirst = atEndEdge.shouldHide(start: 2, end: 5)
        #expect(!edgeFirst)
        #expect(atEndEdge.stableCaretRange == 2 ... 5)
    }

    @Test func nonCollapsedRangeSelectionAlwaysHidesAndHasNoCaretInterval() {
        var interval = EditorSpoilerInterval(caret: 4, collapsed: false, documentSize: 20)
        let first = interval.shouldHide(start: 2, end: 5)
        let second = interval.shouldHide(start: 8, end: 12)
        #expect(first)
        #expect(second)
        #expect(interval.stableCaretRange == nil)
    }

    @Test func coverLayoutOffsetsInsetsUnionsAndLocalizesLines() {
        #expect(EditorSpoilerCoverLayout(canvasLineRects: []) == nil)

        let lines = EditorSpoilerCoverLayout.canvasLines(
            [CGRect(x: 10, y: 0, width: 40, height: 18), CGRect(x: 0, y: 20, width: 30, height: 18)],
            origin: CGPoint(x: 5, y: 10)
        )
        #expect(lines == [
            CGRect(x: 16, y: 11, width: 38, height: 16),
            CGRect(x: 6, y: 31, width: 28, height: 16),
        ])

        let layout = EditorSpoilerCoverLayout(canvasLineRects: lines)
        #expect(layout?.canvasFrame == CGRect(x: 6, y: 11, width: 48, height: 36))
        #expect(layout?.localLines == [
            CGRect(x: 10, y: 0, width: 38, height: 16),
            CGRect(x: 0, y: 20, width: 28, height: 16),
        ])
    }
}
