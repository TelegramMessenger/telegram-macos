import XCTest
@testable import TelegramEngineBackend

final class LoomServerClockTests: XCTestCase {
    private let server: TimeInterval = 1_800_000_000

    func testTheServersTimeIsTheComputersTimeMovedByTheKnownDifference() {
        for difference: TimeInterval in [-7200, 0, 7200] {
            XCTAssertEqual(LoomServerClock.now(difference, local: server - difference), server)
        }
    }

    func testAGiftStaysLockedUntilTheServersDate() {
        let unlock = Int32(server + 3_600)
        for difference: TimeInterval in [-7200, 0, 7200] {
            let local = server - difference
            XCTAssertTrue(LoomServerClock.giftIsLocked(until: unlock, now: LoomServerClock.now(difference, local: local)), "a computer \(-difference) seconds off")
            XCTAssertFalse(LoomServerClock.giftIsLocked(until: Int32(server - 3_600), now: LoomServerClock.now(difference, local: local)), "a computer \(-difference) seconds off")
        }
        XCTAssertFalse(LoomServerClock.giftIsLocked(until: nil, now: server))
        XCTAssertFalse(LoomServerClock.giftIsLocked(until: Int32(server), now: server))
    }

    func testABoostSlotIsReadyAtTheServersCooldownEnd() {
        let cooldownEnd = Int32(server + 600)
        for difference: TimeInterval in [-7200, 0, 7200] {
            let local = server - difference
            XCTAssertFalse(LoomServerClock.boostIsReady(cooldownUntil: cooldownEnd, now: LoomServerClock.now(difference, local: local)), "a computer \(-difference) seconds off")
            XCTAssertTrue(LoomServerClock.boostIsReady(cooldownUntil: Int32(server - 600), now: LoomServerClock.now(difference, local: local)), "a computer \(-difference) seconds off")
        }
        XCTAssertTrue(LoomServerClock.boostIsReady(cooldownUntil: nil, now: server))
    }

    func testAGiveawayStartsFromTheServersNow() {
        for difference: TimeInterval in [-7200, 0, 7200] {
            let now = LoomServerClock.now(difference, local: server - difference)
            let dates = LoomServerClock.giveawayDates(now: now, longestPeriod: 7 * 86_400)
            XCTAssertEqual(dates.initial, Int(server) + 3 * 86_400, "a computer \(-difference) seconds off")
            XCTAssertEqual(dates.longest, Int(server) + 7 * 86_400, "a computer \(-difference) seconds off")
        }
        XCTAssertEqual(LoomServerClock.giveawayDates(now: server, longestPeriod: 86_400).initial, Int(server) + 86_400)
    }
}
