import XCTest
@testable import ChatListRules

final class StoryRevealModelTests: XCTestCase {
    private var time = 100.0
    private func send(_ model: StoryRevealModel, _ phase: StoryRevealInput.Phase, dy: CGFloat, dx: CGFloat = 0, momentum: StoryRevealInput.Momentum = .none, precise: Bool = true, offset: CGFloat = 0) -> StoryRevealModel.Decision {
        time += 1.0 / 120.0
        return model.handle(StoryRevealInput(phase: phase, momentum: momentum, deltaX: dx, deltaY: dy, precise: precise, time: time), tableOffset: offset)
    }

    func testInputAndPresentationCrossTheRustBoundary() {
        let model = StoryRevealModel()
        XCTAssertEqual(model.presentation, .concealed)
        XCTAssertEqual(model.fraction, 0)
        XCTAssertFalse(model.isAnimating)
        XCTAssertFalse(model.isSettledRevealed)
        XCTAssertEqual(send(model, .began, dy: 0), .consumed)
        XCTAssertEqual(model.axis, .undecided)
        XCTAssertEqual(send(model, .changed, dy: 15, dx: 4), .consumed)
        XCTAssertEqual(model.axis, .vertical)
        XCTAssertEqual(send(model, .stationary, dy: 0), .consumed)
        XCTAssertTrue(model.isTracking)
        XCTAssertEqual(model.presentation, .moving(fraction: 0.2, opening: false, tracking: true))
        XCTAssertEqual(send(model, .changed, dy: 60), .consumed)
        XCTAssertEqual(model.presentation, .moving(fraction: 1, opening: true, tracking: true))
        XCTAssertEqual(send(model, .ended, dy: 0), .consumed)
        XCTAssertFalse(model.isTracking)
        XCTAssertTrue(model.isSettledRevealed)
        XCTAssertEqual(model.presentation, .revealed)

        let horizontal = StoryRevealModel()
        XCTAssertEqual(send(horizontal, .began, dy: 1, dx: 8), .passThrough)
        XCTAssertEqual(horizontal.axis, .horizontal)
        XCTAssertEqual(horizontal.fraction, 0)

        let wheel = StoryRevealModel()
        XCTAssertEqual(send(wheel, .none, dy: 4, precise: false, offset: 40), .passThrough)
        XCTAssertEqual(send(wheel, .none, dy: 4, precise: false), .consumed)
        XCTAssertTrue(wheel.isAnimating)
        XCTAssertEqual(wheel.spring?.target, 1)
        XCTAssertEqual(wheel.spring?.start ?? 0, time, accuracy: 1e-9)
        XCTAssertEqual(send(wheel, .none, dy: 4, momentum: .changed), .consumed)
        XCTAssertTrue(wheel.advance(to: time + 1))
        XCTAssertFalse(wheel.advance(to: time + 2))
        XCTAssertEqual(wheel.presentation, .revealed)
        wheel.tableDidScroll(offset: 40, time: time + 2)
        XCTAssertEqual(wheel.spring?.target, 0)
        XCTAssertEqual(wheel.spring?.start, time + 2)
        wheel.setRevealed(true, animated: false, time: time + 3)
        XCTAssertEqual(wheel.presentation, .revealed)
        wheel.enabled = false
        XCTAssertEqual(send(wheel, .began, dy: -10), .passThrough)
    }

    func testGlideAndDeltaDecodeWithoutChangingPresentation() throws {
        let model = StoryRevealModel(revealed: true)
        XCTAssertEqual(model.presentation, .revealed)
        XCTAssertEqual(model.fraction, 1)
        XCTAssertTrue(model.isSettledRevealed)
        XCTAssertEqual(send(model, .began, dy: -6), .consumed)
        XCTAssertEqual(send(model, .changed, dy: -8), .consumed)
        XCTAssertEqual(send(model, .changed, dy: -10), .consumed)
        XCTAssertEqual(send(model, .ended, dy: 0), .consumed)
        XCTAssertNil(model.spring)
        let glide = try XCTUnwrap(model.glide)
        XCTAssertEqual(glide.fromFraction, 1 - 24 / StoryRevealModel.span, accuracy: 1e-9)
        XCTAssertGreaterThan(glide.speed, 350)
        XCTAssertTrue(model.isAnimating)
        XCTAssertEqual(send(model, .none, dy: -12, momentum: .began), .consumed)
        time += 0.3
        model.advance(to: time)
        let before = model.presentation
        XCTAssertGreaterThan(try XCTUnwrap(model.takeTableDelta()), 0)
        XCTAssertEqual(model.presentation, before)
        XCTAssertNil(model.takeTableDelta())
        XCTAssertEqual(model.presentation, before)
        XCTAssertEqual(send(model, .mayBegin, dy: 0, offset: 50), .passThrough)
        XCTAssertNil(model.glide)
        _ = send(model, .cancelled, dy: 0)

        let interrupted = StoryRevealModel(revealed: true)
        _ = send(interrupted, .began, dy: -6)
        _ = send(interrupted, .changed, dy: -8)
        _ = send(interrupted, .changed, dy: -10)
        _ = send(interrupted, .ended, dy: 0)
        XCTAssertEqual(send(interrupted, .none, dy: -2, momentum: .ended), .consumed)
        interrupted.stopGlide()
        XCTAssertNil(interrupted.glide)
        XCTAssertNil(interrupted.takeTableDelta())
        interrupted.finishIfPartial(time: time)
        XCTAssertNotNil(interrupted.spring)
    }

    func testOpeningAfterScrollFlag() {
        #if os(Android)
        XCTAssertTrue(StoryRevealModel.opensAfterScroll)
        #else
        XCTAssertFalse(StoryRevealModel.opensAfterScroll)
        #endif
        for isPhone in [true, false] {
            let model = StoryRevealModel(opensAfterScroll: isPhone)
            _ = send(model, .began, dy: 30, offset: 40)
            _ = send(model, .changed, dy: 30, offset: 40)
            XCTAssertEqual(model.fraction, 0)
            XCTAssertEqual(send(model, .changed, dy: 20), isPhone ? .consumed : .passThrough)
        }
    }
}
