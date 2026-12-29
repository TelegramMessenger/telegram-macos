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

    func testTheTimeWithSleepRunsAsTheOtherWhileTheComputerIsAwake() {
        let (slept, awake) = (PlatformClock.nowWithSleep, PlatformClock.now)
        Thread.sleep(forTimeInterval: 0.05)
        XCTAssertEqual(PlatformClock.nowWithSleep - slept, PlatformClock.now - awake, accuracy: 0.02)
    }

    func testPlayersTellTheTimeOfTheApp() {
        for clock in [PortableMediaClock(), PortableSoundClock(audio: UnavailableAudio()).clock, HeadlessAudio().makeHostClock(), UnavailableAudio().makeOutputClock()] {
            let start = PlatformClock.now
            XCTAssertTrue(clock.setRate(1, anchoredAt: start))
            let started = PlatformClock.now
            var times = Set<Double>(), off = 0.0
            while PlatformClock.now < started + 0.05 {
                let before = PlatformClock.now, time = clock.seconds, after = PlatformClock.now
                off = max(off, before - (started - start) - time, time - after)
                times.insert(time)
            }
            XCTAssertLessThan(off, 0.001)
            XCTAssertGreaterThan(times.count, 50)
        }
    }
}
