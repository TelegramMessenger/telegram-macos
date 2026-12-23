import EditorTextGeometry
import Foundation
import Testing

struct EditorInkGeometryTests {
    @Test func hexColorClampsAndRoundsChannelsToUppercaseRGBA() {
        #expect(EditorInkGeometry.hexColor(red: 1, green: 0, blue: 0.5, alpha: 1) == "#FF0080FF")
        #expect(EditorInkGeometry.hexColor(red: -0.5, green: 2.0, blue: 0, alpha: 0.2) == "#00FF0033")
        #expect(EditorInkGeometry.hexColor(red: .nan, green: .infinity, blue: -.infinity, alpha: 0) == "#00FF0000")
    }

    @Test func tableCanvasSizeCeilsAndAddsOnePointMargin() {
        let exact = EditorInkGeometry.tableCanvasSize(width: 100, height: 40)
        #expect(exact.width == 101 && exact.height == 41)
        let fractional = EditorInkGeometry.tableCanvasSize(width: 100.2, height: 40.8)
        #expect(fractional.width == 102 && fractional.height == 42)
    }
}
