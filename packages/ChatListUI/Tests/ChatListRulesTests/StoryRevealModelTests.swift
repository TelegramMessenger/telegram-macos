import XCTest
@testable import ChatListRules

final class StoryRevealModelTests: XCTestCase {
    private var time: Double = 100

    private func event(_ phase: StoryRevealInput.Phase, dy: CGFloat, dx: CGFloat = 0, momentum: StoryRevealInput.Momentum = .none, precise: Bool = true, dt: Double = 1.0 / 120.0) -> StoryRevealInput {
        self.time += dt
        return StoryRevealInput(phase: phase, momentum: momentum, deltaX: dx, deltaY: dy, precise: precise, time: self.time)
    }

    @discardableResult
    private func drag(_ model: StoryRevealModel, _ deltas: [CGFloat], offset: CGFloat = 0, dt: Double = 1.0 / 120.0, end: Bool = true) -> [StoryRevealModel.Decision] {
        var decisions = deltas.enumerated().map { i, d in model.handle(self.event(i == 0 ? .began : .changed, dy: d, dt: dt), tableOffset: offset) }
        if end { decisions.append(model.handle(self.event(.ended, dy: 0, dt: dt), tableOffset: offset)) }
        return decisions
    }

    private func settle(_ model: StoryRevealModel, seconds: Double = 1.0) -> [CGFloat] {
        var values: [CGFloat] = []; let end = self.time + seconds
        while self.time < end { self.time += 1.0 / 120.0; model.advance(to: self.time); values.append(model.fraction) }
        return values
    }

    private func glide(_ model: StoryRevealModel, seconds: Double = 3.0) -> [(fraction: CGFloat, offset: CGFloat)] {
        var values: [(CGFloat, CGFloat)] = []; var offset: CGFloat = 0; let end = self.time + seconds
        while self.time < end { self.time += 1.0 / 120.0; model.advance(to: self.time); offset += model.takeTableDelta() ?? 0; values.append((model.fraction, offset)) }
        return values
    }

    func testTrackingHoldSnapFlickAndReopen() {
        let model = StoryRevealModel()
        XCTAssertEqual(self.drag(model, [3, 12, 12, 12, 12, 12], end: false), Array(repeating: .consumed, count: 6))
        XCTAssertEqual(model.fraction, 63 / StoryRevealModel.span, accuracy: 1e-9)
        XCTAssertTrue(model.isTracking); XCTAssertNil(model.spring)
        let held = model.fraction
        for _ in 0 ..< 10 { XCTAssertEqual(model.handle(self.event(.stationary, dy: 0), tableOffset: 0), .consumed) }
        XCTAssertEqual(model.fraction, held); XCTAssertNil(model.spring)

        for (deltas, target): ([CGFloat], CGFloat) in [([5, 5, 5, 5, 5, 5, 5, 5], 1), ([5, 5, 5, 5, 5], 0)] {
            let m = StoryRevealModel()
            self.drag(m, deltas, dt: 0.05)
            XCTAssertEqual(m.spring?.target, target); XCTAssertEqual(self.settle(m).last, target)
        }

        let flickOpen = StoryRevealModel()
        self.drag(flickOpen, [2, 6, 7], dt: 1.0 / 120.0)
        XCTAssertLessThan(flickOpen.fraction, 0.5); XCTAssertEqual(flickOpen.spring?.target, 1)

        let flickClose = StoryRevealModel(revealed: true)
        self.drag(flickClose, [-4, -5, -5], dt: 1.0 / 120.0)
        XCTAssertGreaterThan(flickClose.fraction, 0.5); XCTAssertNotNil(flickClose.glide); XCTAssertNil(flickClose.spring)

        let collapse = StoryRevealModel(revealed: true)
        let decisions = self.drag(collapse, [-20, -20, -20, -20, -20, -20], end: false)
        XCTAssertEqual(decisions, [.consumed, .consumed, .consumed, .consumed, .passThrough, .passThrough])
        XCTAssertEqual(collapse.fraction, 0); XCTAssertFalse(collapse.isTracking)

        let reopen = StoryRevealModel()
        self.drag(reopen, [15, 15, 15], end: false)
        XCTAssertEqual(reopen.handle(self.event(.changed, dy: -30), tableOffset: 0), .consumed)
        XCTAssertEqual(reopen.handle(self.event(.changed, dy: -30), tableOffset: 0), .consumed)
        XCTAssertEqual(reopen.fraction, 0)
        XCTAssertEqual(reopen.handle(self.event(.changed, dy: -5), tableOffset: 0), .passThrough)
        XCTAssertEqual(reopen.handle(self.event(.changed, dy: 10), tableOffset: 0), .consumed)
        XCTAssertEqual(reopen.fraction, 10 / StoryRevealModel.span, accuracy: 1e-9)

        let fullPull = StoryRevealModel()
        XCTAssertEqual(self.drag(fullPull, [40, 40, 40, 40], end: false), Array(repeating: .consumed, count: 4))
        XCTAssertEqual(fullPull.fraction, 1)
    }

    func testAPullThatScrollsTheListToItsTopGoesOnIntoTheStoriesOnAPhone() {
        for isPhone in [true, false] {
            let model = StoryRevealModel(opensAfterScroll: isPhone)
            self.drag(model, [30, 30], offset: 40, end: false)
            XCTAssertEqual(model.fraction, 0)
            for _ in 0 ..< 3 { XCTAssertEqual(model.handle(self.event(.changed, dy: 20), tableOffset: 0), isPhone ? .consumed : .passThrough) }
            XCTAssertEqual(model.handle(self.event(.ended, dy: 0), tableOffset: 0), isPhone ? .consumed : .passThrough)
            XCTAssertEqual(self.settle(model).last, isPhone ? 1 : 0)
        }
    }

    func testRevealedAndBelowTopGuardsAndMomentum() {
        let revealed = StoryRevealModel(revealed: true)
        XCTAssertEqual(self.drag(revealed, [10, 10, 10], end: false), [.passThrough, .passThrough, .passThrough])
        XCTAssertEqual(revealed.handle(self.event(.ended, dy: 0), tableOffset: -20), .passThrough)
        XCTAssertEqual(revealed.handle(self.event(.began, dy: 0), tableOffset: 0), .passThrough)
        XCTAssertEqual(revealed.handle(self.event(.changed, dy: 10), tableOffset: 0), .passThrough)
        XCTAssertEqual(revealed.handle(self.event(.changed, dy: -30), tableOffset: 0), .consumed)
        XCTAssertEqual(revealed.fraction, 1 - 30 / StoryRevealModel.span, accuracy: 1e-9)
        XCTAssertEqual(revealed.handle(self.event(.changed, dy: 30), tableOffset: 0), .consumed)
        XCTAssertEqual(revealed.fraction, 1, accuracy: 1e-9)

        let below = StoryRevealModel()
        var offset: CGFloat = 60
        XCTAssertEqual(below.handle(self.event(.began, dy: 10), tableOffset: offset), .passThrough)
        for _ in 0 ..< 8 { offset = max(0, offset - 10); XCTAssertEqual(below.handle(self.event(.changed, dy: 10), tableOffset: offset), .passThrough) }
        XCTAssertEqual(below.fraction, 0); XCTAssertNil(below.spring)

        let scrolledAway = StoryRevealModel()
        XCTAssertEqual(scrolledAway.handle(self.event(.began, dy: -10), tableOffset: 0), .passThrough)
        XCTAssertEqual(scrolledAway.handle(self.event(.changed, dy: -10), tableOffset: 20), .passThrough)
        XCTAssertEqual(scrolledAway.handle(self.event(.changed, dy: 10), tableOffset: 0), .passThrough)
        XCTAssertEqual(scrolledAway.fraction, 0)

        let momClosed = StoryRevealModel()
        self.drag(momClosed, [-10, 10], offset: 300)
        XCTAssertEqual(momClosed.handle(self.event(.none, dy: 30, momentum: .began), tableOffset: 0), .passThrough)
        XCTAssertEqual(momClosed.handle(self.event(.none, dy: 20, momentum: .changed), tableOffset: 0), .passThrough)
        XCTAssertEqual(momClosed.fraction, 0)

        let momOpen = StoryRevealModel()
        self.drag(momOpen, [20, 20, 20, 20])
        XCTAssertEqual(momOpen.handle(self.event(.none, dy: 15, momentum: .began), tableOffset: 0), .consumed)
        XCTAssertEqual(momOpen.handle(self.event(.none, dy: 10, momentum: .changed), tableOffset: 0), .consumed)

        let snapping = StoryRevealModel()
        self.drag(snapping, [5, 5, 5, 5, 5, 5, 5, 5], dt: 0.05)
        XCTAssertEqual(snapping.handle(self.event(.none, dy: 4, momentum: .changed), tableOffset: 0), .consumed)
        XCTAssertEqual(snapping.handle(self.event(.none, dy: -4, momentum: .changed), tableOffset: 0), .consumed)
    }

    func testGlideDecelerationInterruptionAndConstants() {
        let model = StoryRevealModel(revealed: true)
        let decisions = self.drag(model, [-6, -8, -10])
        XCTAssertEqual(decisions.last, .consumed); XCTAssertNil(model.spring)
        guard let glide = model.glide else { return XCTFail("a flick up glides") }
        XCTAssertEqual(glide.fromFraction, 1 - 24 / StoryRevealModel.span, accuracy: 1e-9)
        XCTAssertEqual(model.handle(self.event(.none, dy: -12, momentum: .began), tableOffset: 0), .consumed)
        let values = self.glide(model)
        XCTAssertEqual(values.last?.fraction, 0)
        XCTAssertEqual(values.last?.offset ?? 0, glide.distance(at: glide.start + glide.duration) - glide.fromFraction * StoryRevealModel.span, accuracy: 0.01)
        XCTAssertNil(model.glide); XCTAssertEqual(model.presentation, .concealed)

        var travel: [CGFloat] = [24] + values.map { (1 - $0.fraction) * StoryRevealModel.span + $0.offset }
        var lastStep = CGFloat.greatestFiniteMagnitude
        for i in 1 ..< travel.count {
            let step = travel[i] - travel[i - 1]
            XCTAssertGreaterThanOrEqual(step, -1e-9); XCTAssertLessThanOrEqual(step, lastStep + 1e-6)
            lastStep = step
        }

        let lastEvent = StoryRevealModel(revealed: true)
        XCTAssertEqual(self.drag(lastEvent, [-30, -30, -30]).last, .consumed)
        XCTAssertEqual(lastEvent.glide?.fromFraction, 0); XCTAssertGreaterThan(self.glide(lastEvent).last?.offset ?? 0, 300)

        let slowClose = StoryRevealModel(revealed: true)
        self.drag(slowClose, [-5, -5, -5, -5, -5, -5, -5, -5, -5], dt: 0.05)
        XCTAssertNil(slowClose.glide); XCTAssertEqual(slowClose.spring?.target, 0)
        XCTAssertNil(self.glide(slowClose).first { $0.offset != 0 })

        let touchStop = StoryRevealModel(revealed: true)
        self.drag(touchStop, [-6, -8, -10]); _ = self.glide(touchStop, seconds: 0.2)
        XCTAssertEqual(touchStop.handle(self.event(.mayBegin, dy: 0), tableOffset: 50), .passThrough)
        XCTAssertNil(touchStop.glide); XCTAssertNotNil(touchStop.takeTableDelta()); XCTAssertNil(touchStop.takeTableDelta())

        let oldTouch = StoryRevealModel(revealed: true)
        self.drag(oldTouch, [-6, -8, -10]); _ = self.glide(oldTouch, seconds: 0.3)
        let frac = oldTouch.fraction
        XCTAssertEqual(oldTouch.handle(StoryRevealInput(phase: .mayBegin, momentum: .none, deltaX: 0, deltaY: 0, precise: true, time: self.time - 0.02), tableOffset: 80), .passThrough)
        XCTAssertNil(oldTouch.glide); XCTAssertGreaterThanOrEqual(oldTouch.takeTableDelta() ?? 0, 0); XCTAssertLessThanOrEqual(oldTouch.fraction, frac)

        let wheelStop = StoryRevealModel(revealed: true)
        self.drag(wheelStop, [-6, -8, -10]); _ = self.glide(wheelStop, seconds: 0.01)
        _ = wheelStop.handle(self.event(.none, dy: -1, precise: false), tableOffset: 0)
        XCTAssertNil(wheelStop.glide); XCTAssertEqual(wheelStop.spring?.target, 0)

        let stateStop = StoryRevealModel(revealed: true)
        self.drag(stateStop, [-6, -8, -10])
        stateStop.setRevealed(true, animated: true, time: self.time)
        XCTAssertNil(stateStop.glide); XCTAssertEqual(stateStop.spring?.target, 1); XCTAssertNil(stateStop.takeTableDelta())

        XCTAssertEqual(StoryRevealGlide.timeConstant, 0.4995, accuracy: 0.001)
        let g = StoryRevealGlide(start: 0, fromFraction: 1, fromOffset: 0, speed: 1000)
        XCTAssertEqual(g.distance(at: g.duration), 1000 * StoryRevealGlide.timeConstant * (1 - 15.0 / 1000.0), accuracy: 0.01)
        XCTAssertEqual(g.tableOffset(at: g.duration), g.distance(at: g.duration) - StoryRevealModel.span, accuracy: 0.01)
        XCTAssertTrue(g.isFinished(at: g.duration))
    }

    func testWheelAxisLockAndPrecisePhaselessEvents() {
        let wheel = StoryRevealModel()
        XCTAssertEqual(wheel.handle(self.event(.none, dy: 4, precise: false), tableOffset: 40), .passThrough)
        XCTAssertEqual(wheel.handle(self.event(.none, dy: 4, precise: false), tableOffset: 0), .consumed)
        XCTAssertEqual(self.settle(wheel).last, 1)
        XCTAssertEqual(wheel.handle(self.event(.none, dy: -4, precise: false), tableOffset: 0), .consumed)
        XCTAssertEqual(wheel.handle(self.event(.none, dy: -4, precise: false), tableOffset: 0), .passThrough)
        XCTAssertEqual(self.settle(wheel).last, 0)

        let horiz = StoryRevealModel()
        XCTAssertEqual(horiz.handle(self.event(.began, dy: 1, dx: 8), tableOffset: 0), .passThrough)
        XCTAssertEqual(horiz.axis, .horizontal)
        XCTAssertEqual(horiz.handle(self.event(.changed, dy: 6, dx: 2), tableOffset: 0), .passThrough)

        let diag = StoryRevealModel()
        XCTAssertEqual(diag.handle(self.event(.began, dy: 6, dx: 4), tableOffset: 0), .consumed)
        XCTAssertEqual(diag.axis, .vertical)
        XCTAssertEqual(diag.handle(self.event(.changed, dy: 1, dx: 9), tableOffset: 0), .consumed)
        XCTAssertEqual(diag.fraction, 7 / StoryRevealModel.span, accuracy: 1e-9)

        let emptyTop = StoryRevealModel()
        XCTAssertEqual(emptyTop.handle(self.event(.began, dy: 0), tableOffset: 0), .consumed)
        XCTAssertEqual(emptyTop.axis, .undecided)
        XCTAssertEqual(emptyTop.handle(self.event(.changed, dy: 5), tableOffset: 0), .consumed)
        XCTAssertEqual(emptyTop.axis, .vertical)

        let emptyBelow = StoryRevealModel()
        XCTAssertEqual(emptyBelow.handle(self.event(.began, dy: 0), tableOffset: 40), .passThrough)
        XCTAssertEqual(emptyBelow.handle(self.event(.changed, dy: 5), tableOffset: 40), .passThrough)

        let phaseless = StoryRevealModel()
        XCTAssertEqual(phaseless.handle(self.event(.none, dy: -3, precise: true), tableOffset: 0), .passThrough)
        XCTAssertEqual(phaseless.handle(self.event(.none, dy: 1, dx: 6, precise: true), tableOffset: 0), .passThrough)
        XCTAssertEqual(phaseless.handle(self.event(.none, dy: 3, precise: true), tableOffset: 0), .consumed)
        XCTAssertEqual(phaseless.spring?.target, 1)
    }

    func testCatchingInterruptingDisablingAndPresentation() {
        let catchSnap = StoryRevealModel()
        self.drag(catchSnap, [5, 5, 5, 5, 5, 5, 5, 5], dt: 0.05)
        self.time += 0.06
        XCTAssertEqual(catchSnap.handle(self.event(.mayBegin, dy: 0, dt: 0), tableOffset: 0), .passThrough)
        XCTAssertNil(catchSnap.spring)
        let caught = catchSnap.fraction
        XCTAssertEqual(catchSnap.handle(self.event(.began, dy: -6), tableOffset: 0), .consumed)
        XCTAssertEqual(catchSnap.fraction, caught - 6 / StoryRevealModel.span, accuracy: 1e-9)

        let liftSnap = StoryRevealModel()
        self.drag(liftSnap, [5, 5, 5, 5, 5, 5, 5, 5], dt: 0.05); self.time += 0.06
        _ = liftSnap.handle(self.event(.mayBegin, dy: 0, dt: 0), tableOffset: 0)
        XCTAssertEqual(liftSnap.handle(self.event(.cancelled, dy: 0), tableOffset: 0), .passThrough)
        XCTAssertEqual(liftSnap.spring?.target, 1); XCTAssertEqual(self.settle(liftSnap).last, 1)

        let liftGlide = StoryRevealModel(revealed: true)
        self.drag(liftGlide, [-6, -8, -10]); _ = self.glide(liftGlide, seconds: 0.01)
        _ = liftGlide.handle(self.event(.mayBegin, dy: 0, dt: 0), tableOffset: 0)
        _ = liftGlide.handle(self.event(.cancelled, dy: 0), tableOffset: 0)
        XCTAssertEqual(liftGlide.spring?.target, 0); XCTAssertEqual(self.settle(liftGlide).last, 0)

        let sideways = StoryRevealModel()
        self.drag(sideways, [5, 5, 5, 5, 5, 5, 5, 5], dt: 0.05); self.time += 0.06
        _ = sideways.handle(self.event(.mayBegin, dy: 0, dt: 0), tableOffset: 0)
        XCTAssertEqual(sideways.handle(self.event(.began, dy: 1, dx: 9), tableOffset: 0), .passThrough)
        XCTAssertEqual(sideways.spring?.target, 1)

        let stranded = StoryRevealModel(revealed: true)
        stranded.setRevealed(false, animated: true, time: self.time); _ = self.settle(stranded, seconds: 0.03)
        _ = stranded.handle(self.event(.mayBegin, dy: 0, dt: 0), tableOffset: 0)
        stranded.finishIfPartial(time: self.time)
        XCTAssertEqual(stranded.spring?.target, 0)

        let newSpring = StoryRevealModel(revealed: true)
        newSpring.setRevealed(false, animated: true, time: self.time); _ = self.settle(newSpring, seconds: 0.03)
        _ = newSpring.handle(self.event(.mayBegin, dy: 0, dt: 0), tableOffset: 0)
        _ = newSpring.handle(self.event(.none, dy: 1, precise: false), tableOffset: 0)
        _ = self.settle(newSpring, seconds: 0.03)
        _ = newSpring.handle(self.event(.mayBegin, dy: 0, dt: 0), tableOffset: 0)
        _ = newSpring.handle(self.event(.cancelled, dy: 0), tableOffset: 0)
        XCTAssertEqual(newSpring.spring?.target, 1)

        let disRunning = StoryRevealModel(revealed: true)
        disRunning.setRevealed(false, animated: true, time: self.time); _ = self.settle(disRunning, seconds: 0.05)
        disRunning.enabled = false
        XCTAssertEqual(disRunning.handle(self.event(.began, dy: 10), tableOffset: 0), .passThrough)
        XCTAssertEqual(self.settle(disRunning).last, 0)

        let disMid = StoryRevealModel()
        self.drag(disMid, [10, 10, 10], end: false); self.time += 5; disMid.advance(to: self.time)
        disMid.enabled = false
        XCTAssertFalse(disMid.isTracking); XCTAssertEqual(disMid.spring?.start ?? 0, self.time, accuracy: 1e-9)
        XCTAssertEqual(self.settle(disMid).last, 0)
        XCTAssertEqual(disMid.handle(self.event(.none, dy: 4, precise: false), tableOffset: 0), .passThrough)

        let scrollAway = StoryRevealModel(revealed: true)
        scrollAway.tableDidScroll(offset: 2, time: self.time); XCTAssertNil(scrollAway.spring)
        scrollAway.tableDidScroll(offset: 40, time: self.time); XCTAssertEqual(scrollAway.spring?.target, 0)
        _ = scrollAway.handle(self.event(.mayBegin, dy: 0), tableOffset: 40)
        XCTAssertEqual(scrollAway.spring?.target, 0); XCTAssertEqual(self.settle(scrollAway).last, 0)

        let pres = StoryRevealModel()
        XCTAssertEqual(pres.presentation, .concealed)
        self.drag(pres, [15, 15], end: false)
        XCTAssertEqual(pres.presentation, .moving(fraction: 30 / StoryRevealModel.span, opening: false, tracking: true))
        _ = pres.handle(self.event(.changed, dy: 60), tableOffset: 0)
        XCTAssertEqual(pres.presentation, .moving(fraction: 1, opening: true, tracking: true))
        _ = pres.handle(self.event(.ended, dy: 0), tableOffset: 0)
        XCTAssertEqual(pres.presentation, .revealed)
        self.drag(pres, [-6, -8, -10]); _ = self.glide(pres, seconds: 0.3)
        XCTAssertNotNil(pres.glide); XCTAssertEqual(pres.presentation, .concealed)

        pres.setRevealed(true, animated: true, time: self.time); XCTAssertEqual(self.settle(pres).last, 1)
        pres.setRevealed(false, animated: false, time: self.time); XCTAssertEqual(pres.fraction, 0)
        pres.setRevealed(false, animated: true, time: self.time); XCTAssertNil(pres.spring)
    }

    func testSpringsAreCriticallyDampedBoundedAndQuick() {
        for (from, target, velocity) in [(CGFloat(0.3), CGFloat(1), 0.0), (1, 0, 0), (0.6, 1, 8.0), (0.4, 0, -10.0), (0.45, 1, -3.0)] {
            let spring = StoryRevealSpring(omega: target > from ? StoryRevealSpring.omegaReveal : StoryRevealSpring.omegaCollapse, target: target, from: from, velocity: velocity, start: self.time)
            var previous = from, settledAt: Double? = nil, t = self.time
            while t < self.time + 1.5 {
                t += 1.0 / 240.0
                let value = spring.value(at: t)
                XCTAssertLessThan((target >= from ? value - target : target - value) * StoryRevealModel.span, 0.5)
                if velocity * Double(target - from) >= 0, abs(value - target) > 0.01 {
                    XCTAssertTrue(target >= from ? value >= previous - 1e-9 : value <= previous + 1e-9)
                }
                previous = value
                if settledAt == nil, spring.isSettled(at: t) { settledAt = t - self.time }
            }
            XCTAssertLessThan(settledAt ?? 9, 0.55)
        }
        let m = StoryRevealModel()
        self.drag(m, [4, 12, 16], dt: 1.0 / 120.0)
        XCTAssertTrue(self.settle(m, seconds: 1.0).allSatisfy { $0 >= 0 && $0 <= 1 })
        XCTAssertTrue(m.isSettledRevealed); XCTAssertFalse(m.advance(to: self.time + 1))
    }
}
