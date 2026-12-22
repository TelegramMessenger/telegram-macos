import XCTest
import SceneSimulation

final class DissolvePacingTests: XCTestCase {
    func testReadinessOrderAndDelay() {
        for first in [DissolvePacing.Event.presented, .mainFree] {
            var clock = DissolvePacing()
            XCTAssertFalse(clock.signal(first, now: 1))
            XCTAssertEqual(clock.submit(now: 2, duration: 1), 0)
            clock.complete()
            XCTAssertTrue(clock.signal(first == .presented ? .mainFree : .presented, now: 3))
            XCTAssertFalse(clock.signal(.presented, now: 4))
            XCTAssertEqual(clock.submit(now: 3.03, duration: 1), 0)
            XCTAssertEqual(clock.submit(now: 3.535, duration: 1), 0.5)
            clock.complete()
            XCTAssertNil(clock.submit(now: 4.04, duration: 1))
        }
    }

    func testBackpressureAndRecovery() {
        var clock = DissolvePacing()
        XCTAssertNil(clock.submit(now: .nan, duration: 1))
        for _ in 0..<2 { XCTAssertNotNil(clock.submit(now: 1, duration: 1)) }
        XCTAssertFalse(clock.canSubmit)
        XCTAssertNil(clock.submit(now: 1, duration: 1))
        clock.complete()
        XCTAssertTrue(clock.canSubmit)
        XCTAssertNotNil(clock.submit(now: 2, duration: 1))
    }
}
