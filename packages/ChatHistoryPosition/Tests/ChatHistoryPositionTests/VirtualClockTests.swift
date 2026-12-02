import XCTest
import ChatHistoryPosition
import ChatHistoryPositionLab

final class VirtualClockTests: XCTestCase {
    private func request(_ id: UInt64, at seconds: Double) -> TimerRequest {
        TimerRequest(kind: .highlightEnd(IntentId(raw: id)), at: PositionTime(seconds: seconds))
    }

    func testTimersFireInTimeThenSchedulingOrder() {
        let clock = VirtualClock()
        XCTAssertEqual(clock.now, PositionTime(seconds: 1_000))
        var fired: [(UInt64, Double)] = []
        let record: (TimerRequest) -> Void = { request in
            if case .highlightEnd(let id) = request.kind { fired.append((id.raw, clock.now.seconds)) }
        }
        clock.schedule(request(1, at: 1_000.5), record)
        clock.schedule(request(2, at: 1_000.2), record)
        clock.schedule(request(3, at: 1_000.5), record)
        clock.schedule(request(4, at: 1_000.2), record)
        clock.advance(to: PositionTime(seconds: 1_000.1))
        XCTAssertTrue(fired.isEmpty)
        clock.advance(to: PositionTime(seconds: 1_000.5))
        XCTAssertEqual(fired.map { $0.0 }, [2, 4, 1, 3])
        XCTAssertEqual(fired.map { $0.1 }, [1_000.2, 1_000.2, 1_000.5, 1_000.5])
        XCTAssertEqual(clock.now, PositionTime(seconds: 1_000.5))
    }

    func testSchedulingTheSameKindReplacesIt() {
        let clock = VirtualClock()
        var fired: [Double] = []
        clock.schedule(request(1, at: 1_000.1)) { fired.append($0.at.seconds) }
        clock.schedule(request(1, at: 1_000.3)) { fired.append($0.at.seconds) }
        clock.advance(to: PositionTime(seconds: 1_000.2))
        XCTAssertEqual(fired, [])
        clock.advance(to: PositionTime(seconds: 1_001))
        XCTAssertEqual(fired, [1_000.3])
        XCTAssertEqual(clock.pendingCount, 0)
    }

    func testCancelledTimersNeverFire() {
        let clock = VirtualClock()
        var fired = 0
        clock.schedule(request(1, at: 1_000.1)) { _ in fired += 1 }
        clock.schedule(TimerRequest(kind: .lockTimeout(LockId(raw: 1)), at: PositionTime(seconds: 1_000.1))) { _ in fired += 10 }
        clock.cancel(.highlightEnd(IntentId(raw: 1)))
        clock.cancel(.inputIdle(9))
        clock.advance(to: PositionTime(seconds: 1_002))
        XCTAssertEqual(fired, 10)
    }

    func testTimersScheduledWhileFiringFireInTheSameAdvance() {
        let clock = VirtualClock()
        var order: [String] = []
        clock.schedule(request(1, at: 1_000.1)) { _ in
            order.append("first")
            clock.schedule(TimerRequest(kind: .inputIdle(1), at: PositionTime(seconds: 1_000.15))) { _ in order.append("chained") }
            clock.schedule(TimerRequest(kind: .inputIdle(2), at: PositionTime(seconds: 1_000.6))) { _ in order.append("late") }
        }
        clock.schedule(request(2, at: 1_000.2)) { _ in order.append("second") }
        clock.advance(to: PositionTime(seconds: 1_000.25))
        XCTAssertEqual(order, ["first", "chained", "second"])
        clock.advance(by: 1)
        XCTAssertEqual(order, ["first", "chained", "second", "late"])
        XCTAssertEqual(clock.now.seconds, 1_001.25, accuracy: 1e-9)
    }

    func testFrameIsOneHundredTwentiethOfASecond() {
        XCTAssertEqual(VirtualClock.frame, 1.0 / 120)
        let clock = VirtualClock(start: PositionTime(seconds: 5))
        clock.advanceFrame()
        XCTAssertEqual(clock.now.seconds, 5 + 1.0 / 120, accuracy: 1e-12)
        clock.advance(to: PositionTime(seconds: 4))
        XCTAssertEqual(clock.now.seconds, 5 + 1.0 / 120, accuracy: 1e-12)
    }
}
