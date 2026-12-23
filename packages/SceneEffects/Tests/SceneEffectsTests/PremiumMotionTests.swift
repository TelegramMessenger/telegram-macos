import XCTest
import SceneSimulation

final class PremiumMotionTests: XCTestCase {
    func testParticleScenes() throws {
        for (name, resource, nodes, opacity) in [
            ("dataRain", "swirl", ["particles"], 0.6), ("swirlStars", "swirl", ["particles"], 0.6),
            ("fasterStars", "lightspeed", ["particles"], 0.4), ("badgeStars", "badge", ["particles_left", "particles_right"], 0.6)
        ] {
            let scene = try XCTUnwrap(PremiumParticleScene("premiumScene:\(name)"))
            XCTAssertEqual(scene.rawValue, resource)
            XCTAssertEqual(scene.nodes, nodes)
            XCTAssertEqual(scene.opacity, CGFloat(opacity))
        }
        XCTAssertNil(PremiumParticleScene("badgeStars"))
    }

    func testFasterStarsTransitions() throws {
        var stars = PremiumStarSpeed()
        XCTAssertNil(stars.update(active: true, reduced: true))
        let start = try XCTUnwrap(stars.update(active: true, reduced: false))
        XCTAssertEqual([start.speed.from, start.speed.to, start.speed.final, start.duration], [1, 1.8, 3, 0.8])
        XCTAssertEqual([start.stretch.from, start.stretch.to], [0.05, 0.3])
        XCTAssertNil(stars.update(active: true, reduced: false))
        let reset = try XCTUnwrap(stars.update(active: false, reduced: false))
        XCTAssertEqual([reset.speed.from, reset.speed.to, reset.speed.final, reset.duration], [3, 1, 1, 0.35])
        XCTAssertEqual([reset.stretch.from, reset.stretch.to], [0.3, 0.05])
        XCTAssertNil(stars.update(active: false, reduced: false))
        XCTAssertNotNil(stars.update(active: true, reduced: false))
        XCTAssertEqual(stars.update(active: true, reduced: true)?.duration, 0)
        XCTAssertNil(stars.update(active: false, reduced: true))
    }

    func testLateParticleLoadUsesLatestRequest() throws {
        var stars = PremiumStarSpeed()
        XCTAssertNil(stars.update(active: true, reduced: false, ready: false))
        XCTAssertNil(stars.update(active: false, reduced: false, ready: false))
        XCTAssertNil(stars.update(reduced: false))
        XCTAssertNil(stars.update(active: true, reduced: false, ready: false))
        XCTAssertNil(stars.update(reduced: true))
        XCTAssertEqual(stars.update(reduced: false)?.speed.final, 3)
        XCTAssertNil(stars.update(reduced: false))
        XCTAssertEqual(stars.update(reduced: true)?.duration, 0)
        XCTAssertEqual(stars.update(reduced: false)?.duration, 0.8)
    }

    func testSceneStartsOnceWhenReadyAndMotionIsAllowed() {
        for initiallyReduced in [true, false] {
            var scene = PremiumScenePlayback()
            XCTAssertFalse(scene.shouldStart(rendered: false, reduced: false))
            XCTAssertEqual(scene.shouldStart(rendered: true, reduced: initiallyReduced), !initiallyReduced)
            XCTAssertEqual(scene.shouldStart(rendered: false, reduced: false), initiallyReduced)
            XCTAssertFalse(scene.shouldStart(rendered: false, reduced: true))
            XCTAssertFalse(scene.shouldStart(rendered: false, reduced: false))
        }
    }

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
