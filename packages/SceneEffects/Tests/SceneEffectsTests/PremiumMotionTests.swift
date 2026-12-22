import XCTest
import SceneSimulation

final class PremiumMotionTests: XCTestCase {
    func testScaledTap() {
        XCTAssertEqual(PremiumMotion.tap(offset: -30, width: 100, frameWidth: 200), -0.6)
        XCTAssertEqual(PremiumMotion.tap(offset: 30, width: 100, frameWidth: 200), 0.6)
        XCTAssertNil(PremiumMotion.tap(offset: 31, width: 100, frameWidth: 200))
    }

    func testReleaseThresholds() {
        let angle = PremiumMotion.drag(CGPoint(x: -54, y: 72))
        XCTAssertEqual(angle, .pi / 2, accuracy: 0.00001)
        XCTAssertFalse(PremiumMotion.release(angle: angle, velocity: 0).reset)
        XCTAssertTrue(PremiumMotion.release(angle: 0.1, velocity: -199).reset)
        XCTAssertFalse(PremiumMotion.release(angle: 0.1, velocity: -200).reset)
        XCTAssertFalse(PremiumMotion.release(angle: 0.1, velocity: 600).burst)
        XCTAssertTrue(PremiumMotion.release(angle: 0.1, velocity: -601).burst)
    }

    func testSpringVelocity() {
        XCTAssertEqual(PremiumMotion.spin(from: 0, velocity: 0, reset: true, mirror: false).speed, 0)
        XCTAssertEqual(PremiumMotion.spin(from: 0, velocity: -720, reset: false, mirror: false).speed, 2, accuracy: 0.00001)
        XCTAssertEqual(PremiumMotion.spin(from: 0, velocity: nil, reset: false, mirror: true).angle, -2 * .pi)
        XCTAssertEqual(PremiumMotion.spin(from: 0.000001, velocity: 100, reset: true, mirror: false).speed, 100)
    }
}
