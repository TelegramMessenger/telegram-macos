import Foundation
import PlatformWindows
import XCTest

final class WindowsIdleTimeTests: XCTestCase {
    private let wrap: UInt64 = 1 << 32
    private var now: TimeInterval = 100
    private var lastInput: UInt32?
    private var ticks: UInt64 = 0

    private func makeIdle() -> WindowsIdleTime {
        WindowsIdleTime(lastInput: { self.lastInput }, ticks: { self.ticks }, clock: { self.now })
    }

    func testIdleTimeIsTheTickDifferenceInSeconds() {
        lastInput = 10_000
        ticks = 71_500
        XCTAssertEqual(makeIdle().current, 61.5)
    }

    func testInputBeforeTheTickCountWraps() {
        lastInput = UInt32.max - 999
        ticks = wrap + 4_000
        XCTAssertEqual(makeIdle().current, 5)
    }

    func testInputAfterTheTickCountWraps() {
        lastInput = 1_000
        ticks = wrap + 31_000
        XCTAssertEqual(makeIdle().current, 30)
    }

    func testInputNewerThanTheTickCountIsNotIdle() {
        lastInput = 10_016
        ticks = 10_000
        XCTAssertEqual(makeIdle().current, 0)
    }

    func testInputNewerThanTheTickCountAcrossTheWrapIsNotIdle() {
        lastInput = 6
        ticks = wrap - 10
        XCTAssertEqual(makeIdle().current, 0)
    }

    func testIdleTimeKeepsGrowingPastOneWrap() {
        lastInput = 1_000
        ticks = 61_000
        let idle = makeIdle()
        XCTAssertEqual(idle.current, 60)
        ticks += wrap
        XCTAssertEqual(idle.current, 60 + Double(wrap) / 1000)
        lastInput = 62_000
        ticks += 2_000
        XCTAssertEqual(idle.current, 1)
    }

    func testInputReadBeforeTheTickCount() {
        lastInput = 1_000
        ticks = 5_000
        let idle = WindowsIdleTime(lastInput: {
            self.ticks = 9_000
            return self.lastInput
        }, ticks: { self.ticks }, clock: { self.now })
        XCTAssertEqual(idle.current, 8)
    }

    func testOwnInputAnswersWhenTheSystemCallFails() {
        let idle = makeIdle()
        now = 130
        XCTAssertEqual(idle.current, 30)
        idle.inputReceived()
        now = 142
        XCTAssertEqual(idle.current, 12)
        lastInput = 1_000
        ticks = 3_000
        XCTAssertEqual(idle.current, 2)
    }

    func testInputBeforeSystemStartFallsBackToOwnInput() {
        lastInput = 3_000_000_000
        ticks = 600_000
        let idle = makeIdle()
        now = 104
        XCTAssertEqual(idle.current, 4)
    }
}
