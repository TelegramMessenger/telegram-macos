import Foundation
import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class StoryCurveEditorTests: XCTestCase {
    func testThePointsLieOnTheLineInBothDirections() throws {
        let source = #"StoryCurveEditor(grid: "M0 0L200 100", line: "M7 80L50 60L100 40L150 20L193 10", channel: 0, points: [[7, 80], [50, 60], [100, 40], [150, 20], [193, 10]], width: 200, height: 100)"#
        let document = try LoomCompiler.compile("ZStack(alignment: .topLeading) { \(source) }", prelude: LoomPrelude.telegram)
        for rightToLeft in [false, true] {
            let runtime = LoomRuntime(document: document)
            _ = runtime.flush()
            let engine = LayoutEngine(measurer: FixedMeasurer())
            engine.rightToLeft = rightToLeft
            engine.layout(runtime.root, in: CGSize(width: 200, height: 100))
            XCTAssertEqual(runtime.root.rightToLeft, rightToLeft)
            var points: [CGPoint] = []
            runtime.root.forEachDescendant { if $0.kind == .circle { points.append(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) } }
            XCTAssertEqual(points, [CGPoint(x: 7, y: 80), CGPoint(x: 50, y: 60), CGPoint(x: 100, y: 40), CGPoint(x: 150, y: 20), CGPoint(x: 193, y: 10)], "right to left: \(rightToLeft)")
        }
    }
}
