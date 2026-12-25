import XCTest
import NewsRules

final class NewsListMotionTests: XCTestCase {
    func testSpeedIsSmoothedWhileScrollingAndFreshAfterARest() {
        var speed = NewsScrollSpeed()
        XCTAssertNil(speed.sampledAt)
        XCTAssertEqual(speed.velocity(at: 0), 0)
        speed.sample(100, at: 1)
        XCTAssertEqual(speed.velocity(at: 1), 0)
        speed.sample(200, at: 1.125)
        XCTAssertEqual(speed.velocity(at: 1.125), 800)
        speed.sample(200, at: 1.1875)
        XCTAssertEqual(speed.velocity(at: 1.1875), 400)
        speed.sample(150, at: 1.25)
        XCTAssertEqual(speed.velocity(at: 1.25), -200)
        speed.sample(500, at: 1.25)
        XCTAssertEqual(speed.velocity(at: 1.25), -200)
        XCTAssertEqual(speed.sampledAt, 1.25)
        XCTAssertEqual(speed.velocity(at: 1.36), -200)
        XCTAssertEqual(speed.velocity(at: 1.375), 0)
        speed.sample(500, at: 1.5)
        XCTAssertEqual(speed.velocity(at: 1.5), 0)
        var slow = NewsScrollSpeed()
        slow.sample(0, at: 0)
        slow.sample(12, at: 0.12)
        XCTAssertEqual(slow.velocity(at: 0.12), 50, accuracy: 1e-9)
        XCTAssertEqual(slow.velocity(at: 0.24), 0)
        slow.sample(100, at: 0.0625)
        XCTAssertEqual(slow.velocity(at: 0.0625), 50, accuracy: 1e-9)
    }

    func testAShiftMadeByTheListIsNotSpeed() {
        var speed = NewsScrollSpeed()
        speed.shift(by: 50)
        XCTAssertNil(speed.sampledAt)
        speed.sample(100, at: 1)
        speed.shift(by: 5000)
        speed.sample(5200, at: 1.125)
        XCTAssertEqual(speed.velocity(at: 1.125), 800)
    }

    func testOnlyAFastScrollHasMomentum() {
        func moves(_ distance: CGFloat) -> Bool {
            var speed = NewsScrollSpeed()
            speed.sample(0, at: 1)
            speed.sample(distance, at: 1.125)
            return speed.hasMomentum(at: 1.125) && !speed.hasMomentum(at: 1.25)
        }
        XCTAssertEqual([-37.625, -37.5, 0, 37.5, 37.625].map(moves), [true, false, false, false, true])
    }

    func testAClockOfLongStepsHidesTheMomentumOfAScroll() {
        func speed(step: TimeInterval) -> CGFloat {
            var speed = NewsScrollSpeed(), now: TimeInterval = 0
            for frame in 0 ..< 72 {
                let time = TimeInterval(frame) / 144
                now = step > 0 ? (time / step).rounded(.down) * step : time
                speed.sample(600 * CGFloat(time), at: now)
            }
            XCTAssertEqual(speed.hasMomentum(at: now), step == 0)
            return speed.velocity(at: now)
        }
        XCTAssertEqual(speed(step: 0), 600, accuracy: 1)
        XCTAssertEqual(speed(step: 0.015625), 267, accuracy: 1)
    }

    func testARepublishWaitsForAFrameItsOwnCostAndTheSettling() {
        var pacing = NewsListPacing()
        XCTAssertEqual(pacing.republishDelay(at: 10), 1.0 / 60 - 10, accuracy: 1e-9)
        pacing.republished(from: 9.999, to: 10)
        XCTAssertEqual(pacing.republishDelay(at: 10), 1.0 / 60, accuracy: 1e-9)
        pacing.republished(from: 9.9, to: 10)
        XCTAssertEqual(pacing.republishDelay(at: 10.05), 0.1, accuracy: 1e-9)
        pacing.settle(until: 11)
        pacing.settle(until: 10.5)
        XCTAssertEqual(pacing.settlesAt, 11)
        XCTAssertEqual(pacing.republishDelay(at: 10.05), 0.95, accuracy: 1e-9)
        XCTAssertEqual(pacing.republishDelay(at: 12), -1, accuracy: 1e-9)
    }

    func testAFillWaitsForAFrameItsOwnCostAndTheSettling() {
        var pacing = NewsListPacing()
        XCTAssertEqual(pacing.fillDelay(at: 10), 1.0 / 60, accuracy: 1e-9)
        pacing.fillCost = 0.1
        XCTAssertEqual(pacing.fillDelay(at: 10), 0.15, accuracy: 1e-9)
        pacing.settle(until: 11)
        XCTAssertEqual(pacing.fillDelay(at: 10), 1, accuracy: 1e-9)
    }

    func testAnEdgeIsReachedInTheLastSixthOfTheRows() {
        func edge(_ old: CGFloat, _ new: CGFloat, _ first: Int, _ length: Int = 4, count: Int = 30) -> NewsListEdge? {
            var edges = NewsListEdges()
            return edges.reached(from: old, to: new, shown: NSRange(location: first, length: length), count: count, at: 1)
        }
        XCTAssertEqual([20, 21, 26].map { edge(0, 1, $0) }, [nil, .bottom, .bottom])
        XCTAssertEqual([0, 5, 6].map { edge(1, 0, $0) }, [.top, .top, nil])
        XCTAssertNil(edge(1, 1, 0))
        XCTAssertNil(edge(1, 1, 26))
        XCTAssertNil(edge(0, 1, 0))
        XCTAssertNil(edge(1, 0, 26))
        XCTAssertNil(edge(0, 1, NSNotFound, 0))
        XCTAssertEqual(edge(0, 1, 0, 2, count: 2), .bottom)
        XCTAssertEqual(edge(1, 0, 0, 2, count: 2), .top)
    }

    func testEdgesAreReportedAtMostTwentyTimesASecond() {
        var edges = NewsListEdges()
        func reach(_ first: Int, at time: TimeInterval) -> NewsListEdge? {
            edges.reached(from: 1, to: 0, shown: NSRange(location: first, length: 4), count: 30, at: time)
        }
        XCTAssertNil(reach(0, at: 0.04))
        XCTAssertEqual(reach(0, at: 0.05), .top)
        XCTAssertEqual(reach(0, at: 1), .top)
        XCTAssertNil(reach(0, at: 1.03125))
        XCTAssertNil(reach(20, at: 1.04))
        XCTAssertEqual(reach(0, at: 1.0625), .top)
    }
}
