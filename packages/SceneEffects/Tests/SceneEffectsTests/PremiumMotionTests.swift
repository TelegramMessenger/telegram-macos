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

    func testReducedMotionKeepsLogoSelection() {
        for business in [true, false] {
            XCTAssertEqual(PremiumMotion.coinMaterial(name: "Business", business: business).hidden, !business)
            XCTAssertEqual(PremiumMotion.coinMaterial(name: "Affiliate", business: business).hidden, business)
            XCTAssertNil(PremiumMotion.coinMaterial(name: "Plane", business: business).hidden)
        }
        for coin in [false, true] {
            XCTAssertNil(PremiumMotion.shimmer(coin: coin, reduced: true))
            let cycle = PremiumMotion.shimmer(coin: coin, reduced: false)
            XCTAssertEqual(cycle?.cycle.period, coin ? 4 : 3)
            XCTAssertEqual(cycle?.cycle.delay, coin ? 1.1 : 0.6)
        }
    }

    func testBurstReturnsToIdle() {
        let idle = PremiumMotion.particles(burst: false)
        let burst = PremiumMotion.particles(burst: true)
        XCTAssertLessThan(idle.rate, burst.rate)
        XCTAssertLessThan(idle.speed, burst.speed)
        XCTAssertGreaterThan(idle.lifetime, burst.lifetime)
        XCTAssertEqual(PremiumMotion.spring(speed: nil).scale, 0.8)
        XCTAssertEqual(PremiumMotion.spring(speed: 0).scale, 0.75)
    }
}
