import NewsRules
import XCTest

final class NewsReadingMotionTests: XCTestCase {
    private func eased(to target: CGFloat = 100, from offset: CGFloat = 0, height: CGFloat = 600) -> NewsReadingMotion {
        var motion = NewsReadingMotion()
        XCTAssertEqual(motion.move(to: target, from: offset, height: height, duration: 1, at: 0), .run)
        return motion
    }

    private func tracked(_ targets: CGFloat..., from offset: CGFloat = 0) -> NewsReadingMotion {
        var motion = NewsReadingMotion()
        for target in targets { XCTAssertEqual(motion.track(to: target, from: offset, height: 600, animated: true, at: 0), .run) }
        return motion
    }

    private func step(_ motion: inout NewsReadingMotion, _ time: TimeInterval, _ offset: CGFloat, held: Bool = false, attached: Bool = true, follow: CGFloat? = nil) -> (offset: CGFloat?, runs: Bool) {
        motion.step(at: time, offset: offset, isHeld: held, isAttached: attached) { follow }
    }

    private func assert(_ step: (offset: CGFloat?, runs: Bool), _ offset: CGFloat?, runs: Bool, line: UInt = #line) {
        XCTAssertEqual(step.offset, offset, line: line)
        XCTAssertEqual(step.runs, runs, line: line)
    }

    func testAMoveWithoutTimeOrDistanceIsPlacedAtOnce() {
        var motion = eased()
        XCTAssertEqual(motion.move(to: 90, from: 0, height: 600, duration: 0, at: 0), .place(90))
        assert(step(&motion, 0.5, 0), nil, runs: false)
        XCTAssertEqual([0.125, 0.25].map { motion.move(to: $0, from: 0, height: 600, duration: 1, at: 0) }, [.place(0.125), .place(0.25)])
        XCTAssertEqual(motion.move(to: 100.25, from: 100, height: 600, duration: 1, at: 0), .place(100.25))
        XCTAssertEqual(motion.move(to: -0.5, from: 0, height: 600, duration: 1, at: 0), .run)
    }

    func testAMoveEasesInAndOut() {
        var motion = eased()
        assert(step(&motion, -1, 0), 0, runs: true)
        assert(step(&motion, 0.25, 0), 15.625, runs: true)
        assert(step(&motion, 0.5, 0), 50, runs: true)
        assert(step(&motion, 1, 0), 100, runs: false)
        assert(step(&motion, 1.5, 0), nil, runs: false)
        var late = NewsReadingMotion()
        XCTAssertEqual(late.move(to: 100, from: 0, height: 600, duration: 0.5, at: 8), .run)
        assert(step(&late, 8.25, 0), 50, runs: true)
        assert(step(&late, 9, 0), 100, runs: false)
    }

    func testALongMoveStartsOneScreenBeforeItsEnd() {
        var down = eased(to: 1000), up = eased(to: 0, from: 1000), whole = eased(to: 600), short = eased(to: 400, from: 500)
        assert(step(&down, 0.5, 0), 700, runs: true)
        assert(step(&up, 0.5, 1000), 300, runs: true)
        assert(step(&whole, 0.5, 0), 300, runs: true)
        assert(step(&short, 0.5, 500), 450, runs: true)
    }

    func testAMoveCarriesWhatTheListWasShiftedBy() {
        var motion = eased()
        assert(step(&motion, 0.5, 0.5), 50, runs: true)
        assert(step(&motion, 0.5, 0.25), 50, runs: true)
        var nudged = motion
        assert(step(&nudged, 0.5, 1), 51, runs: true)
        assert(step(&motion, 0.5, 20), 70, runs: true)
        motion.placed = 70
        assert(step(&motion, 0.5, 40), 40, runs: true)
        motion.placed = 40
        assert(step(&motion, 1, 40), 90, runs: false)
    }

    func testAMoveIsShiftedWithTheListAndTheRestIsReturned() {
        var motion = eased()
        XCTAssertNil(motion.listMoved(by: 30, residual: 0.5, at: 30))
        XCTAssertEqual(motion.placed, 30)
        assert(step(&motion, 0.5, 30), 80, runs: true)
        XCTAssertEqual(motion.listMoved(by: -10, residual: 0.75, at: 40), 40.75)
        XCTAssertEqual(motion.listMoved(by: 0, residual: -8, at: 40), 32)
        XCTAssertEqual(motion.placed, 30)
        assert(step(&motion, 1, 30), 120, runs: false)
        XCTAssertNil(motion.listMoved(by: 30, residual: 0, at: 50))
        assert(step(&motion, 1, 50), nil, runs: false)
    }

    func testTheListKeptWhatItMovedSinceItWasPlaced() {
        var motion = NewsReadingMotion()
        XCTAssertEqual(motion.kept(at: 120), 0)
        motion.placed = 100
        XCTAssertEqual([120, 100, 90].map(motion.kept(at:)), [20, 0, -10])
    }

    func testOnlyMoreThanAPointIsAMoveOfTheUser() {
        var motion = NewsReadingMotion()
        XCTAssertTrue(motion.isMoved(to: 0))
        motion.placed = 100
        XCTAssertEqual([98.75, 99, 100, 101, 101.25].map(motion.isMoved(to:)), [true, false, false, false, true])
    }

    func testTheListCatchesUpWithThePlace() throws {
        var motion = tracked(100)
        XCTAssertEqual(motion.placed, 0)
        let first = step(&motion, 0.01, 0, follow: 100)
        XCTAssertEqual(try XCTUnwrap(first.offset), 100 * CGFloat(1 - exp(-0.01 / 0.07)), accuracy: 1e-9)
        XCTAssertTrue(first.runs)
        let long = step(&motion, 5, 50, follow: 100)
        XCTAssertEqual(try XCTUnwrap(long.offset), 50 + 50 * CGFloat(1 - exp(-0.05 / 0.07)), accuracy: 1e-9)
        assert(step(&motion, 5.01, 99.75, follow: 100), 100, runs: false)
        assert(step(&motion, 5.02, 100, follow: 200), nil, runs: false)
        var above = tracked(100, from: 200)
        XCTAssertEqual(try XCTUnwrap(step(&above, 0.05, 200, follow: 100).offset), 200 - 100 * CGFloat(1 - exp(-0.05 / 0.07)), accuracy: 1e-9)
        var moved = tracked(100)
        XCTAssertEqual(try XCTUnwrap(step(&moved, 0.05, 0, follow: 200).offset), 200 * CGFloat(1 - exp(-0.05 / 0.07)), accuracy: 1e-9)
        var late = NewsReadingMotion()
        late.begin(at: 10)
        XCTAssertEqual(late.track(to: 100, from: 0, height: 600, animated: true, at: 10), .run)
        XCTAssertEqual(try XCTUnwrap(step(&late, 10.01, 0, follow: 100).offset), 100 * CGFloat(1 - exp(-0.01 / 0.07)), accuracy: 1e-9)
    }

    func testAClockThatStandsStillEndsTheMotion() {
        var motion = tracked(100)
        assert(step(&motion, -3, 10, follow: 100), 10, runs: false)
    }

    func testWithoutAPlaceTheListKeepsItsTargetAndItsShift() throws {
        var kept = tracked(100), shifted = tracked(100)
        for (offset, target) in [(0.25, 100), (1, 101), (-20, 80)] as [(CGFloat, CGFloat)] {
            var motion = tracked(100)
            XCTAssertEqual(try XCTUnwrap(step(&motion, 0.05, offset).offset), offset + (target - offset) * CGFloat(1 - exp(-0.05 / 0.07)), accuracy: 1e-9)
        }
        XCTAssertEqual(try XCTUnwrap(step(&kept, 0.05, 0.5).offset), 0.5 + 99.5 * CGFloat(1 - exp(-0.05 / 0.07)), accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(step(&shifted, 0.05, 99.875).offset), 99.875 + 100 * CGFloat(1 - exp(-0.05 / 0.07)), accuracy: 1e-9)
        shifted.placed = 199.75
        assert(step(&shifted, 0.1, 199.75), 199.875, runs: false)
    }

    func testAHeldListWaitsAndADetachedOneStops() throws {
        var motion = tracked(100)
        assert(step(&motion, 0.04, 0, held: true, follow: 100), nil, runs: true)
        XCTAssertEqual(try XCTUnwrap(step(&motion, 0.05, 0, follow: 100).offset), 100 * CGFloat(1 - exp(-0.01 / 0.07)), accuracy: 1e-9)
        assert(step(&motion, 0.06, 0, attached: false, follow: 100), nil, runs: false)
        assert(step(&motion, 0.07, 0, follow: 100), nil, runs: false)
        var move = eased()
        assert(step(&move, 0.5, 0, attached: false), 50, runs: true)
    }

    func testTheListDoesNotGoBackForASmallStep() throws {
        var down = tracked(100, 102)
        assert(step(&down, 0.05, 103, follow: 102), 103, runs: false)
        var far = tracked(100, 102)
        XCTAssertLessThan(try XCTUnwrap(step(&far, 0.05, 106, follow: 102).offset), 106)
        XCTAssertLessThan(try XCTUnwrap(step(&far, 0.1, 110, follow: 102).offset), 110)
        var quick = tracked(100, 105)
        assert(step(&quick, 0.05, 106, follow: 105), 106, runs: false)
        var up = tracked(100, 98)
        assert(step(&up, 0.05, 97, follow: 98), 97, runs: false)
        var ahead = tracked(100, 102)
        XCTAssertGreaterThan(try XCTUnwrap(step(&ahead, 0.05, 101, follow: 102).offset), 101)
    }

    func testAShortWayGivesNoDirection() throws {
        var short = tracked(100, 101)
        XCTAssertLessThan(try XCTUnwrap(step(&short, 0.05, 102, follow: 101).offset), 102)
        var added = tracked(100, 101, 102)
        assert(step(&added, 0.05, 103, follow: 102), 103, runs: false)
        var turned = tracked(100, 102, 101, 100)
        assert(step(&turned, 0.05, 99, follow: 100), 99, runs: false)
    }

    func testAMoveForgetsTheDirection() throws {
        var motion = tracked(100, 103)
        XCTAssertEqual(motion.move(to: 103, from: 103, height: 600, duration: 0, at: 0), .place(103))
        XCTAssertEqual(motion.track(to: 102, from: 103, height: 600, animated: true, at: 0), .run)
        XCTAssertLessThan(try XCTUnwrap(step(&motion, 0.05, 103, follow: 102).offset), 103)
        var anchored = tracked(100)
        XCTAssertEqual(anchored.move(to: 103, from: 100, height: 600, duration: 0, at: 0), .place(103))
        XCTAssertEqual(anchored.track(to: 102, from: 103, height: 600, animated: true, at: 0), .run)
        XCTAssertLessThan(try XCTUnwrap(step(&anchored, 0.05, 103, follow: 102).offset), 103)
    }

    func testAMoveThatStillRunsOnlyChangesItsEnd() {
        var motion = eased()
        XCTAssertEqual(motion.track(to: 200, from: 0, height: 600, animated: true, at: 0.75), .hold)
        assert(step(&motion, 0.5, 0), 100, runs: true)
        XCTAssertEqual(motion.track(to: 100, from: 0, height: 600, animated: true, at: 1), .run)
        XCTAssertEqual(motion.placed, 0)
        assert(step(&motion, 1, 0, attached: false), nil, runs: false)
        var past = eased()
        XCTAssertEqual(past.track(to: 200, from: 0, height: 600, animated: true, at: 2), .run)
    }

    func testANearPlaceEndsOnlyAFollowingMotion() {
        var idle = NewsReadingMotion()
        XCTAssertEqual(idle.track(to: 100.25, from: 100, height: 600, animated: true, at: 0), .hold)
        assert(step(&idle, 0.05, 100), nil, runs: false)
        var following = tracked(100)
        XCTAssertEqual(following.track(to: 100, from: 100.25, height: 600, animated: true, at: 0), .stop)
        assert(step(&following, 0.05, 100), nil, runs: false)
        var ended = eased()
        XCTAssertEqual(ended.track(to: 100, from: 100, height: 600, animated: true, at: 2), .hold)
        assert(step(&ended, 2, 0), 100, runs: false)
    }

    func testAPlaceAScreenAwayOrWithoutAnimationIsReachedAtOnce() {
        var motion = tracked(100)
        XCTAssertEqual(motion.track(to: 600, from: 0, height: 600, animated: true, at: 0), .place(600))
        assert(step(&motion, 0.05, 0), nil, runs: false)
        XCTAssertEqual(motion.track(to: 0, from: 700, height: 600, animated: true, at: 0), .place(0))
        XCTAssertEqual(motion.track(to: 599, from: 0, height: 600, animated: true, at: 0), .run)
        XCTAssertEqual(motion.track(to: 500, from: 400, height: 600, animated: true, at: 0), .run)
        XCTAssertEqual(motion.track(to: 100, from: 0, height: 600, animated: false, at: 0), .place(100))
        assert(step(&motion, 0.05, 0), nil, runs: false)
    }

    func testAFollowingMotionKeepsTheOffsetItStartedFrom() {
        var motion = tracked(100)
        XCTAssertEqual(motion.track(to: 120, from: 40, height: 600, animated: true, at: 0), .run)
        XCTAssertEqual(motion.placed, 0)
        motion.stop()
        assert(step(&motion, 0.05, 0, follow: 100), nil, runs: false)
        XCTAssertEqual(motion.track(to: 120, from: 40, height: 600, animated: true, at: 0), .run)
        XCTAssertEqual(motion.placed, 40)
    }
}
