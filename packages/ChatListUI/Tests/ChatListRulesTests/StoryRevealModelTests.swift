import XCTest
@testable import ChatListRules

final class StoryRevealModelTests: XCTestCase {
    func testBridgeDecodesStateAndPreservesPresentationOnDeltaRead() throws {
        var time = 100.0
        func send(_ model: StoryRevealModel, _ phase: StoryRevealInput.Phase, dy: CGFloat, dx: CGFloat = 0, momentum: StoryRevealInput.Momentum = .none, offset: CGFloat = 0) -> StoryRevealModel.Decision {
            time += 1.0 / 120.0
            return model.handle(StoryRevealInput(phase: phase, momentum: momentum, deltaX: dx, deltaY: dy, precise: true, time: time), tableOffset: offset)
        }
        let open = StoryRevealModel()
        XCTAssertEqual(send(open, .began, dy: 0), .consumed)
        XCTAssertEqual(send(open, .changed, dy: 15, dx: 4), .consumed)
        XCTAssertEqual(open.axis, .vertical)
        XCTAssertTrue(open.isTracking)
        XCTAssertEqual(open.presentation, .moving(fraction: 0.2, opening: false, tracking: true))
        XCTAssertEqual(send(open, .ended, dy: 0), .consumed)
        XCTAssertEqual(open.spring?.target, 1)
        XCTAssertTrue(open.isAnimating)
        #if os(Android)
        XCTAssertTrue(StoryRevealModel.opensAfterScroll)
        #else
        XCTAssertFalse(StoryRevealModel.opensAfterScroll)
        #endif
        let glide = StoryRevealModel(revealed: true)
        _ = send(glide, .began, dy: -6); _ = send(glide, .changed, dy: -8); _ = send(glide, .changed, dy: -10); _ = send(glide, .ended, dy: 0)
        XCTAssertNotNil(glide.glide)
        time += 0.3; glide.advance(to: time)
        let before = glide.presentation
        XCTAssertGreaterThan(try XCTUnwrap(glide.takeTableDelta()), 0)
        XCTAssertEqual(glide.presentation, before)
        let stopped = StoryRevealModel(revealed: true)
        _ = send(stopped, .began, dy: -6); _ = send(stopped, .changed, dy: -8); _ = send(stopped, .changed, dy: -10); _ = send(stopped, .ended, dy: 0)
        stopped.stopGlide(); stopped.finishIfPartial(time: time)
        XCTAssertNil(stopped.glide); XCTAssertNotNil(stopped.spring)
    }
}
