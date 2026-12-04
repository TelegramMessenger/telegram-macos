import CoreGraphics
import Foundation
import XCTest
@testable import AIAssistantUI

final class AIFloatingWindowHoverTests: XCTestCase {
    func testContinuousMovementRestartsDwellOnTheSameWindow() {
        var dwell = AIFloatingHoverDwell(origin: .zero, since: 0)
        for step in 1...8 {
            let point = CGPoint(x: CGFloat(8 * step), y: 0)
            let now = TimeInterval(step) * 0.1
            XCTAssertNil(dwell.phase(at: point, now: now, allowsMovement: false))
            dwell = AIFloatingHoverDwell(origin: point, since: now)
            XCTAssertEqual(dwell.phase(at: point, now: now, allowsMovement: false), .waiting)
        }
    }

    func testStationaryWindowRetainsHighlightAndArmTiming() {
        let dwell = AIFloatingHoverDwell(origin: .zero, since: 0)
        let point = CGPoint(x: 3, y: 4)

        XCTAssertEqual(dwell.phase(at: point, now: 0.14, allowsMovement: false), .waiting)
        XCTAssertEqual(dwell.phase(at: point, now: 0.15, allowsMovement: false), .highlighted)
        XCTAssertEqual(dwell.phase(at: point, now: 0.49, allowsMovement: false), .highlighted)
        XCTAssertEqual(dwell.phase(at: point, now: 0.5, allowsMovement: false), .armed)
    }

    func testMovementOnReleaseDisarmsWindowButPreservesRowTarget() {
        let dwell = AIFloatingHoverDwell(origin: .zero, since: 0)
        let newPosition = CGPoint(x: 7, y: 0)

        XCTAssertEqual(dwell.phase(at: .zero, now: 0.5, allowsMovement: false), .armed)
        XCTAssertNil(dwell.phase(at: newPosition, now: 0.51, allowsMovement: false))
        XCTAssertEqual(dwell.phase(at: newPosition, now: 0.51, allowsMovement: true), .armed)
    }
}
