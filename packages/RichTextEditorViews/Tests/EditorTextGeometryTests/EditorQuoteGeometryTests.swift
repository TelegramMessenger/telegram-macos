import EditorTextGeometry
import Foundation
import Testing

struct EditorQuoteGeometryTests {
    private let frame = CGRect(origin: CGPoint(x: 10, y: 20), size: CGSize(width: 200, height: 80))

    @Test func widthsNeverCollapse() {
        #expect(EditorQuoteGeometry.contentWidth(200) == 176)
        #expect(EditorQuoteGeometry.previewWidth(200) == 154)
        #expect(EditorQuoteGeometry.contentWidth(24) == 1)
        #expect(EditorQuoteGeometry.previewWidth(0) == 1)
    }

    @Test func aPreviewShowsAtMostThreeLines() {
        #expect(EditorQuoteGeometry.previewHeight(text: 34, line: 17) == 34)
        #expect(EditorQuoteGeometry.previewHeight(text: 90, line: 17) == 51)
    }

    @Test func onlyATallerQuoteCollapses() {
        #expect(!EditorQuoteGeometry.isCollapsible(contentHeight: 51, line: 17))
        #expect(EditorQuoteGeometry.isCollapsible(contentHeight: 51.5, line: 17))
    }

    @Test func aPreviewJoinsBlocksAndLines() {
        #expect(EditorQuoteGeometry.previewText(["one\ntwo", "", "three"]) == "one two  three")
        #expect(EditorQuoteGeometry.previewText([]).isEmpty)
    }

    @Test func theContentSitsInsideTheInsets() {
        let geometry = EditorQuoteGeometry(verticalInset: 6)
        let origin = geometry.contentOrigin(in: frame)
        #expect(origin.x == 26)
        #expect(origin.y == 26)
        #expect(geometry.height(content: 40) == 52)
    }

    @Test func theButtonSitsInTheTopTrailingCorner() {
        let button = EditorQuoteGeometry.button(in: frame)
        #expect(button.origin.x == 190)
        #expect(button.origin.y == 24)
        #expect(button.size.width == 16)
        #expect(button.size.height == 16)
    }

    @Test func theChevronPointsWhereTheQuoteOpens() {
        let button = CGRect(origin: CGPoint(), size: CGSize(width: 100, height: 100))
        let down = EditorQuoteGeometry.chevron(in: button, pointingDown: true)
        let up = EditorQuoteGeometry.chevron(in: button, pointingDown: false)
        #expect(down.map(\.x) == [30, 50, 70])
        #expect(up.map(\.x) == [30, 50, 70])
        #expect(down.map(\.y) == [44, 68, 44])
        #expect(up.map(\.y) == [56, 32, 56])
    }
}
