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

    private func makeRect(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect {
        CGRect(origin: CGPoint(x: x, y: y), size: CGSize(width: width, height: height))
    }

    private func components(_ rect: CGRect) -> [CGFloat] {
        [rect.origin.x, rect.origin.y, rect.size.width, rect.size.height]
    }

    @Test func coverLayoutOffsetsInsetsUnionsAndLocalizesLines() {
        #expect(EditorSpoilerCoverLayout(canvasLineRects: []) == nil)

        let lines = EditorSpoilerCoverLayout.canvasLines(
            [makeRect(10, 0, 40, 18), makeRect(0, 20, 30, 18)],
            origin: CGPoint(x: 5, y: 10)
        )
        #expect(lines.map(components) == [
            [16, 11, 38, 16],
            [6, 31, 28, 16],
        ])

        let layout = EditorSpoilerCoverLayout(canvasLineRects: lines)
        #expect(layout != nil)
        if let layout {
            #expect(components(layout.canvasFrame) == [6, 11, 48, 36])
            #expect(layout.localLines.map(components) == [
                [10, 0, 38, 16],
                [0, 20, 28, 16],
            ])
            #expect(layout == EditorSpoilerCoverLayout(canvasLineRects: lines))
            #expect(layout != EditorSpoilerCoverLayout(canvasLineRects: [makeRect(6, 11, 38, 16)]))
        }

        let reversed = EditorSpoilerCoverLayout.canvasLines(
            [makeRect(50, 18, -40, -18)],
            origin: CGPoint(x: 5, y: 10)
        )
        #expect(reversed.map(components) == [[16, 11, 38, 16]])
    }
}
