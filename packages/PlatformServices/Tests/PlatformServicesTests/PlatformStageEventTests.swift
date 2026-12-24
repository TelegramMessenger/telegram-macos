import Foundation
import PlatformServices
import XCTest

final class PlatformStageEventTests: XCTestCase {
    func testOnlyAReleaseAndAMoveCarryNoPressure() {
        let cases: [(PlatformEventKind, Float)] = [(.mouseDown, 1), (.mouseDragged, 1), (.rightMouseDown, 1), (.mouseUp, 0), (.mouseMoved, 0)]
        for (kind, pressure) in cases {
            XCTAssertEqual(PlatformStagePointer(kind, at: CGPoint(x: 1, y: 2), modifiers: [], clickCount: 1).pressure, pressure, "\(kind)")
        }
    }

    func testWholeDeltasRoundAndStayWithinTheirType() {
        let cases: [(Double, Int32)] = [(0, 0), (0.4, 0), (0.5, 1), (-0.5, -1), (-2.6, -3), (1e300, .max), (-1e300, .min), (.infinity, 0), (.nan, 0)]
        for (delta, whole) in cases {
            let scroll = PlatformStageScroll(at: CGPoint(x: 0, y: 0), deltaX: delta, deltaY: -7, isPrecise: true, phase: 0, momentumPhase: 0)
            XCTAssertEqual(scroll.wholeDeltaX, whole, "\(delta)")
            XCTAssertEqual(scroll.wholeDeltaY, -7)
            XCTAssertEqual(PlatformStageScroll(at: CGPoint(x: 0, y: 0), deltaX: 2, deltaY: delta, isPrecise: false, phase: 0, momentumPhase: 0).wholeDeltaY, whole, "\(delta)")
        }
    }
}
