import XCTest
@testable import AgentHarnessApp

final class SettingsLiftTests: XCTestCase {
    func testTheTitleLiftsOnceScrollingStartsAndLandsOnlyBackAtTheTop() {
        var lift = SettingsLift()
        XCTAssertFalse(lift.aim(offset: 0, covered: false))
        XCTAssertFalse(lift.aim(offset: SettingsLift.rise, covered: false))
        XCTAssertFalse(lift.aim(offset: -30, covered: false))
        XCTAssertTrue(lift.aim(offset: SettingsLift.rise + 1, covered: false))
        XCTAssertTrue(lift.raised)
        XCTAssertFalse(lift.aim(offset: 400, covered: false))
        XCTAssertFalse(lift.aim(offset: SettingsLift.fall + 1, covered: false))
        XCTAssertTrue(lift.raised)
        XCTAssertTrue(lift.aim(offset: SettingsLift.fall, covered: false))
        XCTAssertFalse(lift.raised)
    }

    func testACoveredPageKeepsTheTitleDown() {
        var lift = SettingsLift()
        XCTAssertFalse(lift.aim(offset: 200, covered: true))
        XCTAssertTrue(lift.aim(offset: 200, covered: false))
        XCTAssertTrue(lift.aim(offset: 200, covered: true))
        XCTAssertFalse(lift.raised)
    }

    func testTheFlightArrivesWithoutOvershootAndThenRests() {
        for rate in [60.0, 120.0] {
            var lift = SettingsLift()
            XCTAssertTrue(lift.aim(offset: 40, covered: false))
            var previous: CGFloat = 0
            var frames = 0
            while !lift.settled && frames < 400 {
                lift.step(1 / rate)
                XCTAssertGreaterThanOrEqual(lift.value, previous)
                XCTAssertLessThanOrEqual(lift.value, 1)
                previous = lift.value
                frames += 1
            }
            XCTAssertTrue(lift.settled)
            XCTAssertEqual(lift.value, 1)
            let seconds = Double(frames) / rate
            XCTAssertGreaterThan(seconds, 0.2)
            XCTAssertLessThan(seconds, 0.6)
        }
    }

    func testTurningBackMidFlightContinuesFromWhereTheTitleIs() {
        var lift = SettingsLift()
        XCTAssertTrue(lift.aim(offset: 40, covered: false))
        for _ in 0 ..< 6 {
            lift.step(1.0 / 60)
        }
        let reached = lift.value
        XCTAssertGreaterThan(reached, 0.1)
        XCTAssertLessThan(reached, 1)
        XCTAssertTrue(lift.aim(offset: 0, covered: false))
        lift.step(1.0 / 60)
        XCTAssertEqual(lift.value, reached, accuracy: 0.12)
        for _ in 0 ..< 120 {
            lift.step(1.0 / 60)
        }
        XCTAssertTrue(lift.settled)
        XCTAssertEqual(lift.value, 0)
    }

    func testALongStallMovesNoFurtherThanOneSlowFrame() {
        var slow = SettingsLift()
        var stalled = SettingsLift()
        XCTAssertTrue(slow.aim(offset: 40, covered: false))
        XCTAssertTrue(stalled.aim(offset: 40, covered: false))
        slow.step(0.05)
        stalled.step(3)
        XCTAssertEqual(slow.value, stalled.value, accuracy: 0.0001)
        XCTAssertLessThan(stalled.value, 1)
    }
}
