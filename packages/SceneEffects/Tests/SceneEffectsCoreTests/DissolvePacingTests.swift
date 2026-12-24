import XCTest
import SceneSimulation
@testable import SceneEffectsCore

final class DissolvePacingTests: XCTestCase {
    func testReadinessOrderAndDelay() {
        for first in [DissolvePacing.Event.presented, .mainFree] {
            var clock = DissolvePacing()
            XCTAssertFalse(clock.signal(first, now: 1))
            XCTAssertEqual(clock.submit(now: 2, duration: 1), 0)
            clock.complete()
            XCTAssertTrue(clock.signal(first == .presented ? .mainFree : .presented, now: 3))
            XCTAssertFalse(clock.signal(.presented, now: 4))
            XCTAssertEqual(clock.submit(now: 3.03, duration: 1), 0)
            XCTAssertEqual(clock.submit(now: 3.535, duration: 1), 0.5)
            clock.complete()
            XCTAssertNil(clock.submit(now: 4.04, duration: 1))
        }
    }

    func testBackpressureAndRecovery() {
        var clock = DissolvePacing()
        XCTAssertNil(clock.submit(now: .nan, duration: 1))
        for _ in 0..<2 { XCTAssertNotNil(clock.submit(now: 1, duration: 1)) }
        XCTAssertFalse(clock.canSubmit)
        XCTAssertNil(clock.submit(now: 1, duration: 1))
        clock.complete()
        XCTAssertTrue(clock.canSubmit)
        XCTAssertNotNil(clock.submit(now: 2, duration: 1))
    }

    func testFinishRejectsLateCallbacks() {
        var clock = DissolvePacing()
        XCTAssertNotNil(clock.submit(now: 0, duration: 1))
        XCTAssertFalse(clock.signal(.mainFree, now: 0))
        XCTAssertTrue(clock.finish())
        clock.complete()
        XCTAssertFalse(clock.signal(.presented, now: 0.1))
        XCTAssertFalse(clock.canSubmit)
        XCTAssertNil(clock.submit(now: 0.2, duration: 1))
        XCTAssertFalse(clock.finish())
    }

    func testPlanReplaysTheSameUniformsInBothPalettes() {
        let size = CGSize(width: 320, height: 200)
        for dark in [false, true] {
            for bubble: Bool? in [true, false, nil] {
                let plan = ThemeDissolvePlan(style: .init(), size: size, intoDark: dark, bubbled: bubble)
                let replay = ThemeDissolvePlan(style: .init(), size: size, intoDark: dark, bubbled: bubble)
                XCTAssertEqual(plan.mirrored, bubble ?? !dark)
                XCTAssertEqual(plan.instances, 160 * 100)
                XCTAssertEqual(plan.frame(at: 0.25), replay.frame(at: 0.25))
                XCTAssertEqual(plan.frame(at: 0).seed, plan.frame(at: 0.25).seed)
            }
        }
    }

    func testRadialUniformLayoutAndBudget() {
        var style = ThemeDissolveStyle.radialFromCenter
        style.maxBlocks = 9
        let plan = ThemeDissolvePlan(style: style, size: CGSize(width: 300, height: 300), intoDark: true, bubbled: nil)
        XCTAssertEqual(plan.instances, 9)
        let frame = plan.frame(at: 0.125)
        XCTAssertEqual(frame.values, [300, 300, 3, 3, 100, 0.125, style.sweep, style.jitter, style.ragged,
                                      style.drag, style.kick, style.lifeMin, style.lifeMax, frame.seed, 0, 0,
                                      style.speckFraction, style.vanish, 0, 1, 150, 150])
    }
}
