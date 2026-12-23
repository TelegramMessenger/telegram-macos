import XCTest
import WidgetRenderContract
import WidgetRenderCore

final class WidgetFramePacingTests: XCTestCase {
    private let slots = WidgetRenderLimits.initialSlots

    private func running(displayRate: Int, at now: Double = 100) -> WidgetFramePacing {
        var pacing = WidgetFramePacing(now: now)
        XCTAssertEqual(pacing.step(now: now, displayRate: displayRate, isPrepared: true), .render)
        pacing.rendered(now: now)
        pacing.frameProduced()
        return pacing
    }

    private func wait(_ step: WidgetFramePacing.Step) -> Double? {
        guard case let .wait(until) = step else { return nil }
        return until
    }

    func testTheFirstFrameWaitsForTilesUpToALimit() {
        var pacing = WidgetFramePacing(now: 100)
        XCTAssertEqual(pacing.step(now: 100.5, displayRate: 60, isPrepared: false), .wait(until: 100.5 + WidgetFramePacing.retryDelay * 2))
        XCTAssertEqual(pacing.step(now: 101.1, displayRate: 60, isPrepared: false), .render)
        XCTAssertEqual(pacing.step(now: 101.2, displayRate: 60, isPrepared: false), .render)
    }

    func testAShownWidgetWaitsForTilesOnlyAfterItProducedAFrame() {
        var fresh = WidgetFramePacing(now: 100)
        XCTAssertEqual(fresh.step(now: 100, displayRate: 60, isPrepared: true), .render)
        fresh.shown(now: 101)
        XCTAssertEqual(fresh.step(now: 101, displayRate: 60, isPrepared: false), .render)

        var produced = running(displayRate: 60)
        produced.shown(now: 101)
        XCTAssertNotNil(wait(produced.step(now: 101.2, displayRate: 60, isPrepared: false)))
        XCTAssertEqual(produced.step(now: 101.4, displayRate: 60, isPrepared: false), .render)
    }

    func testAmbientFramesStayAtSixtyAndInputUsesTheDisplayRate() throws {
        var pacing = running(displayRate: 120)
        XCTAssertEqual(pacing.step(now: 100, displayRate: 120, isPrepared: true), .render)
        pacing.rendered(now: 100)
        XCTAssertEqual(try XCTUnwrap(wait(pacing.step(now: 100.01, displayRate: 120, isPrepared: true))), 100 + 1.0 / 60, accuracy: 1e-9)
        pacing.receiveInput(now: 100.01)
        XCTAssertEqual(pacing.step(now: 100.01, displayRate: 120, isPrepared: true), .render)
    }

    func testDisplayRatesAreClamped() throws {
        for (rate, expected) in [(1, 30.0), (1000, 240.0)] {
            var pacing = WidgetFramePacing(now: 100)
            pacing.receiveInput(now: 100)
            XCTAssertEqual(pacing.step(now: 100, displayRate: rate, isPrepared: true), .render)
            pacing.rendered(now: 100)
            pacing.frameProduced()
            XCTAssertEqual(pacing.step(now: 100, displayRate: rate, isPrepared: true), .render)
            pacing.rendered(now: 100)
            XCTAssertEqual(try XCTUnwrap(wait(pacing.step(now: 100, displayRate: rate, isPrepared: true))), 100 + 1 / expected, accuracy: 1e-9)
        }
    }

    func testReplacedSurfacesAreDrawnWithoutWaitingForTheInterval() {
        var pacing = running(displayRate: 60)
        XCTAssertTrue(pacing.produced)
        pacing.surfacesReplaced()
        XCTAssertFalse(pacing.produced)
        XCTAssertEqual(pacing.step(now: 100, displayRate: 60, isPrepared: true), .render)
    }

    func testABlockedRingGrowsAtOnceBelowItsInitialSizeAndLaterAboveIt() {
        var small = running(displayRate: 60)
        XCTAssertTrue(small.blocked(now: 101, slots: slots - 1))

        var pacing = running(displayRate: 60)
        XCTAssertFalse(pacing.blocked(now: 101, slots: slots))
        XCTAssertFalse(pacing.blocked(now: 101.04, slots: slots))
        XCTAssertTrue(pacing.blocked(now: 101.06, slots: slots))
        pacing.unblocked()
        XCTAssertFalse(pacing.blocked(now: 101.07, slots: slots))
        pacing.rendered(now: 101.08)
        XCTAssertFalse(pacing.blocked(now: 101.2, slots: slots))
    }
}
