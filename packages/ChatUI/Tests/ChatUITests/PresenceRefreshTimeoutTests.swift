import XCTest
import TelegramCore
import PeerPresenceRefresh

final class PresenceRefreshTimeoutTests: XCTestCase {
    func testExpiringOnlineStatusWaitsForNextSecond() {
        let presence = TelegramUserPresence(status: .present(until: 1_800_000_000), lastActivity: 0)
        XCTAssertEqual(userPresenceStringRefreshTimeout(presence, timeDifference: 0, relativeTo: 1_800_000_000), 1.0)
    }

    func testFutureOnlineStatusKeepsItsDeadline() {
        let presence = TelegramUserPresence(status: .present(until: 1_800_000_060), lastActivity: 0)
        XCTAssertEqual(userPresenceStringRefreshTimeout(presence, timeDifference: 0, relativeTo: 1_800_000_000), 60.0)
    }

    func testExpiredStatusHasPositiveTimeout() {
        let presence = TelegramUserPresence(status: .present(until: 1_800_000_000), lastActivity: 0)
        for elapsed in 1 ... 3600 {
            XCTAssertGreaterThan(userPresenceStringRefreshTimeout(presence, timeDifference: 0, relativeTo: 1_800_000_000 + Int32(elapsed)), 0)
        }
    }

    func testMinutesAgoRefreshesJustAfterTheNextMinute() {
        let seen: Int32 = 1_800_000_000
        let presence = TelegramUserPresence(status: .present(until: seen), lastActivity: 0)
        for elapsed in Int32(30) ..< 3600 {
            let timeout = userPresenceStringRefreshTimeout(presence, timeDifference: 0, relativeTo: seen + elapsed)
            let next = elapsed + Int32(timeout)
            XCTAssertEqual(next / 60, elapsed / 60 + 1, "elapsed \(elapsed)")
            XCTAssertEqual(next % 60, 1, "elapsed \(elapsed)")
        }
    }

    func testJustNowWaitsUntilThirtySeconds() {
        let seen: Int32 = 1_800_000_000
        let presence = TelegramUserPresence(status: .present(until: seen), lastActivity: 0)
        XCTAssertEqual(userPresenceStringRefreshTimeout(presence, timeDifference: 0, relativeTo: seen + 10), 21)
    }

    func testPermanentOnlineStatusDoesNotCreateTimer() {
        let presence = TelegramUserPresence(status: .present(until: Int32.max), lastActivity: 0)
        XCTAssertEqual(userPresenceStringRefreshTimeout(presence, timeDifference: 0, relativeTo: 1_800_000_000), .infinity)
    }
}
