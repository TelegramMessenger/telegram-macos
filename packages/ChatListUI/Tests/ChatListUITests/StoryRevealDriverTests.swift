import Foundation
import LoomCore
import StoryStripInput
import XCTest
@testable import ChatListUI

final class StoryRevealDriverTests: XCTestCase {
    private final class Frames: LoomFrameDriver {
        private(set) var rates: [Double] = []
        private(set) var cancels = 0
        private(set) var tick: ((Double) -> Void)?

        func loomFrames(maxFps: Double, _ tick: @escaping (Double) -> Void) -> () -> Void {
            self.rates.append(maxFps)
            self.tick = tick
            return { self.cancels += 1 }
        }
    }

    private final class Table: StoryRevealScrollTarget {
        var revealOffset: CGFloat = 0
        var revealLimit: CGFloat = 1000

        func revealScroll(to y: CGFloat) {
            self.revealOffset = y
        }
    }

    private var time: Double = 100
    private let frames = Frames()
    private let table = Table()

    private func makeDriver() -> StoryRevealDriver {
        return StoryRevealDriver(table: self.table, frames: self.frames, now: { [unowned self] in self.time })
    }

    func testFramesStartOnceAndCancelOnceWhenRevealSettles() throws {
        var driver: StoryRevealDriver? = self.makeDriver()
        let model = try XCTUnwrap(driver?.model)
        XCTAssertEqual(self.frames.rates, [])

        driver?.setRevealed(true, animated: true)
        let tick = try XCTUnwrap(self.frames.tick)
        for _ in 0 ..< 3 {
            self.time += 1.0 / 120.0
            tick(1.0 / 120.0)
        }
        XCTAssertGreaterThan(model.fraction, 0)
        XCTAssertLessThan(model.fraction, 1)
        XCTAssertEqual(self.frames.rates, [0])
        XCTAssertEqual(self.frames.cancels, 0)

        self.time += 2
        tick(1.0 / 120.0)
        XCTAssertEqual(model.fraction, 1)
        XCTAssertEqual(self.frames.cancels, 1)

        tick(1.0 / 120.0)
        driver = nil
        XCTAssertEqual(self.frames.rates, [0])
        XCTAssertEqual(self.frames.cancels, 1)
    }

    func testFramesRestartAfterSettling() throws {
        let driver = self.makeDriver()
        driver.setRevealed(true, animated: true)
        self.time += 2
        try XCTUnwrap(self.frames.tick)(1.0 / 120.0)

        driver.setRevealed(false, animated: true)
        XCTAssertEqual(self.frames.rates, [0, 0])
        XCTAssertEqual(self.frames.cancels, 1)
    }

    func testReleaseDuringAnimationCancelsFrames() {
        var driver: StoryRevealDriver? = self.makeDriver()
        driver?.setRevealed(true, animated: true)
        XCTAssertEqual(self.frames.rates, [0])
        XCTAssertEqual(self.frames.cancels, 0)

        driver = nil
        XCTAssertEqual(self.frames.cancels, 1)
    }

    func testGesturePhaseMapping() {
        let expected: [(StoryStripPhase, StoryRevealInput.Phase)] = [
            (.none, .none), (.mayBegin, .mayBegin), (.began, .began), (.changed, .changed),
            (.stationary, .stationary), (.ended, .ended), (.cancelled, .cancelled), (.other, .none),
        ]
        for (phase, result) in expected {
            XCTAssertEqual(StoryRevealInput.Phase(phase), result, "\(phase)")
        }
    }

    func testMomentumMapping() {
        let expected: [(StoryStripPhase, StoryRevealInput.Momentum)] = [
            (.none, .none), (.mayBegin, .none), (.began, .began), (.changed, .changed),
            (.stationary, .changed), (.ended, .ended), (.cancelled, .ended), (.other, .none),
        ]
        for (phase, result) in expected {
            XCTAssertEqual(StoryRevealInput.Momentum(phase), result, "\(phase)")
        }
    }

    func testHandlePassesGestureAndMomentumToModel() {
        let driver = self.makeDriver()
        XCTAssertTrue(driver.handle(phase: .began, momentum: .none, deltaX: 0, deltaY: 30, precise: true, timestamp: self.time))
        XCTAssertTrue(driver.model.isTracking)
        XCTAssertEqual(driver.model.fraction, 30 / StoryRevealModel.span, accuracy: 1e-9)

        let other = self.makeDriver()
        XCTAssertFalse(other.handle(phase: .none, momentum: .changed, deltaX: 0, deltaY: 30, precise: true, timestamp: self.time))
        XCTAssertEqual(other.model.fraction, 0)
        XCTAssertFalse(other.model.isAnimating)
    }

    func testEventTimeUsesFreshTimestampsAndClampsOthersToNow() {
        let expected: [(timestamp: Double, time: Double)] = [
            (99.75, 99.75), (99.5, 100), (99, 100), (100.25, 100), (101, 100),
        ]
        for (timestamp, time) in expected {
            let driver = self.makeDriver()
            XCTAssertTrue(driver.handle(phase: .none, momentum: .none, deltaX: 0, deltaY: 1, precise: false, timestamp: timestamp))
            XCTAssertEqual(driver.model.spring?.start, time, "\(timestamp)")
        }
    }
}
