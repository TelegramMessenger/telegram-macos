import Foundation
import XCTest
@testable import QrStudioUI

final class QrStudioPillRustTests: XCTestCase {
    private func freeExpiring(at time: Double) -> QrStudioCodeState {
        var state = QrStudioCodeState()
        state.perform(.expire, at: time)
        return state
    }

    func testPermanentHasNoOutline() {
        var state = self.freeExpiring(at: 0)
        state.perform(.permanent, at: 20)
        XCTAssertTrue(QrStudioPillRust.cutOutline(front: QrStudioBurn.front(state, width: 200, at: 25), rect: CGRect(x: 0, y: 0, width: 200, height: 24), time: 25, liquid: 0).isEmpty)
    }

    func testBurnGeometry() {
        let rect = CGRect(x: 0, y: 0, width: 160, height: 24)
        XCTAssertTrue(QrStudioPillRust.cutOutline(front: 0, rect: rect, time: 1, liquid: 0).isEmpty)
        XCTAssertEqual(QrStudioPillRust.cutOutline(front: 80, rect: rect, time: 1, liquid: 0.5).count, 29)
        XCTAssertEqual(QrStudioPillRust.cutOutline(front: 200, rect: rect, time: 1, liquid: 0).count, 4)
    }

    func testParticlesAreFiniteAndBounded() {
        let state = self.freeExpiring(at: 0)
        let pill = CGSize(width: 180, height: 24)
        var maxCount = 0
        for i in 0 ..< 200 {
            let time = Double(i) * 0.05
            let particles = QrStudioPillRust.timerParticles(state, pill: pill, at: time)
            maxCount = max(maxCount, particles.count)
            for particle in particles {
                XCTAssertTrue(particle.x.isFinite && particle.y.isFinite && particle.radius.isFinite)
                XCTAssertGreaterThan(particle.radius, 0)
                XCTAssertTrue((0.0 ... 1.0).contains(particle.alpha))
                XCTAssertTrue((0.0 ... 1.0).contains(particle.heat))
            }
        }
        XCTAssertGreaterThan(maxCount, 20)
        XCTAssertLessThan(maxCount, 400)
    }

    func testShatterParticles() {
        let shatter = QrStudioShatter(at: 10, width: 180, level: 0.5)
        XCTAssertEqual(shatter.front, 95, accuracy: 0.001)
        let early = QrStudioPillRust.shatterParticles(shatter, at: 10.05)
        XCTAssertGreaterThan(early.count, 100)
        XCTAssertTrue(QrStudioPillRust.shatterParticles(shatter, at: 9.0).isEmpty)
        XCTAssertTrue(QrStudioPillRust.shatterParticles(shatter, at: 11.0).isEmpty)
    }
}
