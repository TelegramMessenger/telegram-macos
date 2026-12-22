import XCTest
import StoryStripInput

final class StoryStripInputTests: XCTestCase {
    private var time: Double = 100

    private func route(_ router: inout StoryStripScrollRouter, _ phase: StoryStripPhase, momentum: StoryStripPhase = .none,
                       dx: CGFloat = 0, dy: CGFloat = 0, precise: Bool = true, expanded: Bool = true,
                       atLeadingEdge: Bool = false, after delay: Double = 1.0 / 120.0) -> StoryStripScrollRoute {
        time += delay
        return router.route(phase: phase, momentum: momentum, dx: dx, dy: dy, precise: precise, expanded: expanded, time: time, composeAtLeadingEdge: atLeadingEdge)
    }

    private func gesture(_ router: inout StoryStripScrollRouter, _ deltas: [(CGFloat, CGFloat)], expanded: Bool = true) -> [StoryStripScrollRoute] {
        deltas.enumerated().map { i, d in route(&router, i == 0 ? .began : .changed, dx: d.0, dy: d.1, expanded: expanded) } + [route(&router, .ended, expanded: expanded)]
    }

    func testAxisLockMomentumAndUnexpandedForwarding() {
        var r = StoryStripScrollRouter()
        XCTAssertEqual(gesture(&r, [(-6, 0.4), (-6, 1.5), (-8, 3), (-2, 4)]), Array(repeating: .native, count: 5))
        XCTAssertEqual(r.axis, .horizontal)
        XCTAssertEqual(route(&r, .mayBegin), .forward); XCTAssertNil(r.axis)

        XCTAssertEqual(gesture(&r, [(0.3, -3), (2, -3), (6, -1)]), Array(repeating: .forward, count: 4))
        XCTAssertEqual(r.axis, .vertical)
        XCTAssertEqual(route(&r, .none, momentum: .began, dy: -8), .forward)
        XCTAssertEqual(route(&r, .none, momentum: .ended), .forward)

        XCTAssertEqual(gesture(&r, [(-8, 0), (-8, 0)], expanded: false), [.forward, .forward, .forward])

        var fresh = StoryStripScrollRouter()
        XCTAssertEqual(route(&fresh, .began), .forward); XCTAssertNil(fresh.axis)
        XCTAssertEqual(route(&fresh, .changed), .ignore)
        XCTAssertEqual(route(&fresh, .changed, dx: 0.5, dy: 3), .forward)
        XCTAssertEqual(route(&fresh, .changed, dx: 9), .forward)
        XCTAssertEqual(route(&fresh, .began, dx: -6, dy: 1), .native)
    }

    func testNativeOwnershipTailTimeoutAndWheelLimits() {
        var r = StoryStripScrollRouter()
        XCTAssertEqual(route(&r, .began, dx: -6), .native)
        XCTAssertEqual(route(&r, .ended), .native)
        XCTAssertEqual(route(&r, .none, momentum: .began, dx: -8), .native)
        XCTAssertEqual(route(&r, .none, momentum: .ended), .native)
        XCTAssertEqual(route(&r, .began), .forward)
        XCTAssertEqual(route(&r, .ended), .forward); XCTAssertNil(r.axis)
        XCTAssertEqual(route(&r, .changed, dx: -6), .forward)

        var unseen = StoryStripScrollRouter()
        XCTAssertEqual(route(&unseen, .began, dx: -6), .native)
        XCTAssertEqual(route(&unseen, .ended, after: StoryStripScrollRouter.nativeTail + 0.2), .forward)

        var stale = StoryStripScrollRouter()
        XCTAssertEqual(route(&stale, .began, dx: -6), .native)
        XCTAssertEqual(route(&stale, .changed, dx: 0.5, dy: 4, after: StoryStripScrollRouter.nativeTail + 0.2), .forward)
        XCTAssertEqual(stale.axis, .vertical)

        var wheel = StoryStripScrollRouter()
        XCTAssertEqual(route(&wheel, .none, dy: 2, precise: false), .scrollHorizontally(2))
        XCTAssertEqual(route(&wheel, .none, dy: -1, precise: false), .scrollHorizontally(-1))
        XCTAssertEqual(route(&wheel, .none, dy: 1, precise: false, expanded: false), .forward)
        XCTAssertEqual(route(&wheel, .none, dx: 1, precise: false), .native)
        XCTAssertEqual(route(&wheel, .none, precise: false), .ignore)
        XCTAssertEqual(route(&wheel, .none, dy: 1, precise: true), .forward)
        XCTAssertEqual(route(&wheel, .none, dx: 1, precise: true), .native)

        for (cur, delta, limit, exp): (CGFloat, CGFloat, CGFloat, CGFloat?) in [(0, -1, 0, nil), (0, 2, 300, nil), (300, -2, 300, nil), (0, -2, 300, 20), (295, -2, 300, 300), (100, 3, 300, 70)] {
            XCTAssertEqual(StoryStripScrollRouter.wheelOffset(current: cur, delta: delta, limit: limit), exp)
        }
    }

    func testComposePullExpiresWithHorizontalOwnership() {
        var r = StoryStripScrollRouter()
        XCTAssertEqual(route(&r, .began, dx: 70, atLeadingEdge: true), .composePull(distance: 70, open: false))
        XCTAssertEqual(route(&r, .ended, atLeadingEdge: true, after: 0.301), .composePull(distance: 0, open: false))
        XCTAssertNil(r.axis)

        XCTAssertEqual(route(&r, .began, dx: 69, atLeadingEdge: true), .composePull(distance: 69, open: false))
        XCTAssertEqual(route(&r, .changed, dx: 1, dy: 30, atLeadingEdge: true, after: 0.301), .composePull(distance: 0, open: false))
        XCTAssertEqual(r.axis, .vertical)
        XCTAssertEqual(route(&r, .ended, atLeadingEdge: true), .forward)

        XCTAssertEqual(route(&r, .began, dx: 70, atLeadingEdge: true), .composePull(distance: 70, open: false))
        XCTAssertEqual(route(&r, .ended, atLeadingEdge: true, after: 0.3), .composePull(distance: 0, open: true))
        XCTAssertEqual(route(&r, .changed, dx: 85, atLeadingEdge: true), .native)
    }

    func testExpiredPullDoesNotConsumeTheNextWheelTick() {
        var r = StoryStripScrollRouter()
        XCTAssertEqual(route(&r, .began, dx: 70, atLeadingEdge: true), .composePull(distance: 70, open: false))
        XCTAssertEqual(route(&r, .none, dy: -2, precise: false, atLeadingEdge: true, after: 0.301), .scrollHorizontally(-2))
        XCTAssertEqual(route(&r, .ended, atLeadingEdge: true), .composePull(distance: 0, open: false))
    }

    func testLeadingEdgeComposePullReleaseCancelAndSingleOpen() {
        var r = StoryStripScrollRouter()
        XCTAssertEqual(route(&r, .began, atLeadingEdge: true), .forward)
        XCTAssertEqual(route(&r, .changed, dx: 32, atLeadingEdge: true), .composePull(distance: 32, open: false))
        XCTAssertEqual(route(&r, .changed, dx: 38, atLeadingEdge: true), .composePull(distance: 70, open: false))
        XCTAssertEqual(route(&r, .ended, atLeadingEdge: true), .composePull(distance: 0, open: true))
        XCTAssertEqual(route(&r, .none, momentum: .began, dx: 15, atLeadingEdge: true), .native)

        XCTAssertEqual(route(&r, .began, dx: 50, atLeadingEdge: true), .composePull(distance: 50, open: false))
        XCTAssertEqual(route(&r, .changed, dx: 35, atLeadingEdge: true), .composePull(distance: 0, open: true))
        XCTAssertEqual(route(&r, .changed, dx: 10, atLeadingEdge: true), .composePull(distance: 0, open: false))
        XCTAssertEqual(route(&r, .ended, atLeadingEdge: true), .composePull(distance: 0, open: false))

        XCTAssertEqual(route(&r, .began, dx: 73, atLeadingEdge: true), .composePull(distance: 73, open: false))
        XCTAssertEqual(route(&r, .changed, dx: -14, atLeadingEdge: true), .composePull(distance: 59, open: false))
        XCTAssertEqual(route(&r, .ended, atLeadingEdge: true), .composePull(distance: 0, open: false))
        XCTAssertEqual(route(&r, .began, dx: 74, atLeadingEdge: true), .composePull(distance: 74, open: false))
        XCTAssertEqual(route(&r, .cancelled, atLeadingEdge: true), .composePull(distance: 0, open: false))
        XCTAssertEqual(route(&r, .changed, dx: 85, atLeadingEdge: true), .native)

        XCTAssertEqual(route(&r, .began, dx: 50, atLeadingEdge: false), .native)
        XCTAssertEqual(route(&r, .ended, atLeadingEdge: false), .native)
        XCTAssertEqual(route(&r, .began, dx: 50, expanded: false, atLeadingEdge: true), .forward)
        XCTAssertEqual(route(&r, .ended, expanded: false, atLeadingEdge: true), .forward)
        XCTAssertEqual(route(&r, .none, dx: 10, precise: false, atLeadingEdge: true), .native)
        XCTAssertEqual(route(&r, .began, dx: 85, precise: false, atLeadingEdge: true), .native)
        XCTAssertEqual(route(&r, .began, dx: -10, atLeadingEdge: true), .native)
        XCTAssertEqual(route(&r, .began, dx: 2, dy: 10, atLeadingEdge: true), .forward)
        XCTAssertEqual(route(&r, .changed, dx: 80, atLeadingEdge: true), .forward)
        XCTAssertEqual(route(&r, .ended, atLeadingEdge: true), .forward)
        XCTAssertEqual(route(&r, .began, dx: 40, atLeadingEdge: true), .composePull(distance: 40, open: false))
        XCTAssertEqual(route(&r, .ended, atLeadingEdge: true), .composePull(distance: 0, open: false))
    }
}
