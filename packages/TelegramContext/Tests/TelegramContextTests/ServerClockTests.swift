import XCTest
@testable import TelegramContext

final class ServerClockTests: XCTestCase {
    private let server: TimeInterval = 1_800_000_000

    func testTheServersTimeFollowsTheKnownDifferenceOnAnyClock() {
        for difference: TimeInterval in [-7200, 0, 7200] {
            XCTAssertEqual(ServerClock.now(timeDifference: difference, local: server - difference), server, "a computer \(-difference) seconds off")
        }
    }

    func testACountdownToAServerMomentIgnoresTheComputersOffset() {
        for difference: TimeInterval in [-7200, 0, 7200] {
            let local = server - difference
            XCTAssertEqual(ServerClock.secondsLeft(until: server + 90, timeDifference: difference, local: local), 90, "a computer \(-difference) seconds off")
            XCTAssertEqual(ServerClock.secondsLeft(until: server - 90, timeDifference: difference, local: local), 0, "a computer \(-difference) seconds off")
        }
    }

    func testAnUnusableDifferenceFallsBackToTheComputersClock() {
        XCTAssertEqual(ServerClock.now(timeDifference: .infinity, local: server), server)
        XCTAssertEqual(ServerClock.now(timeDifference: .nan, local: server), server)
    }

    func testTimeDifferenceCacheRefreshesLazilyAfterTTL() {
        let cache = ServerTimeDifferenceCache(ttl: 5)
        var reads = 0, remote: TimeInterval = 1_800_012.7
        let read = { reads += 1; return remote }
        XCTAssertEqual(cache.value(now: 10, read: read, local: { 1_800_000 }), 12)
        XCTAssertEqual(cache.value(now: 14.9, read: read, local: { 1_800_000 }), 12)
        XCTAssertEqual(reads, 1)
        remote = 1_800_025.2
        XCTAssertEqual(cache.value(now: 15, read: read, local: { 1_800_000 }), 25)
        XCTAssertEqual(reads, 2)
        remote = 0
        XCTAssertEqual(cache.value(now: 21, read: read, local: { 1_800_000 }), 25)
        XCTAssertEqual(reads, 3)
    }
}
