import Dispatch
import Foundation
import PlatformServices
import XCTest

final class PlatformClockTests: XCTestCase {
    private var loomTime: TimeInterval { TimeInterval(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000 }

    func testTheAppTellsTheSameTimeAsLoom() {
        let before = loomTime, now = PlatformClock.now, after = loomTime
        XCTAssertGreaterThan(now, before - 0.001)
        XCTAssertLessThan(now, after + 0.001)
    }

    func testTheTimeMovesOnBetweenTwoFrames() {
        let end = loomTime + 0.1
        var times = Set<TimeInterval>()
        while loomTime < end { times.insert(PlatformClock.now) }
        XCTAssertGreaterThan(times.count, 100)
    }
}
