import Foundation
import XCTest
@testable import AIAssistantUI

final class AIFloatingPhysicsTests: XCTestCase {
    private let screen = CGRect(x: -1440, y: 0, width: 1440, height: 900)
    private let size = CGSize(width: 56, height: 56)

    func testReleaseCarriesMomentumFromTheLastTimedDrag() throws {
        var physics = AIFloatingPhysics(position: CGPoint(x: -700, y: 400))
        physics.beginDrag()
        physics.drag(to: CGPoint(x: -680, y: 390), dt: 0.1)
        physics.drag(to: CGPoint(x: -678, y: 389), dt: 0)
        physics.release(in: screen, size: size, margin: 16)
        let target = try XCTUnwrap(physics.target)
        XCTAssertEqual(target.x, -663.7, accuracy: 1e-9)
        XCTAssertEqual(target.y, 381.85, accuracy: 1e-9)
        physics.beginDrag()
        XCTAssertNil(physics.target)
    }

    func testCatchingAThrowAndReleasingWithoutMovingDoesNotCarryTheOldVelocity() throws {
        var physics = AIFloatingPhysics(position: CGPoint(x: -700, y: 400))
        physics.beginDrag()
        physics.drag(to: CGPoint(x: -680, y: 400), dt: 0.1)
        physics.release(in: screen, size: size, margin: 16)
        for _ in 0 ..< 6 {
            physics.step(dt: 1.0 / 60.0)
        }
        let caught = physics.position
        XCTAssertGreaterThan(physics.velocity.length, 1)

        physics.beginDrag()
        physics.release(in: screen, size: size, margin: 16)

        XCTAssertEqual(try XCTUnwrap(physics.target), caught)
    }

    func testReleaseStopsInsideTheSecondaryScreenAtBothFrameRates() {
        for fps in [60, 120] {
            var physics = AIFloatingPhysics(position: CGPoint(x: -700, y: 400))
            physics.beginDrag()
            physics.drag(to: CGPoint(x: -50, y: 890), dt: 1 / CGFloat(fps))
            physics.release(in: screen, size: size, margin: 16)
            XCTAssertEqual(physics.target, CGPoint(x: -44, y: 856))
            for _ in 0 ..< 5 * fps { physics.step(dt: 1 / CGFloat(fps)) }
            XCTAssertEqual(physics.position, physics.target)
            XCTAssertTrue(physics.isAtRest)
        }
    }

    func testVerticalJoltStretchesThenReturnsToRestWithoutMoving() {
        var physics = AIFloatingPhysics(position: screen.origin)
        physics.jolt(.init(dx: 0, dy: 7))
        XCTAssertTrue(physics.step(dt: 1.0 / 120))
        let shape = physics.deformation
        XCTAssertEqual(shape.angle, .pi / 2, accuracy: 1e-9)
        XCTAssertGreaterThan(shape.along, 1)
        XCTAssertEqual(shape.across, 1 / sqrt(shape.along), accuracy: 1e-9)
        for _ in 0 ..< 600 { physics.step(dt: 1.0 / 120) }
        XCTAssertEqual(physics, AIFloatingPhysics(position: screen.origin))
    }
}
