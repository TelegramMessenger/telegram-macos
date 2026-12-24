import Foundation
import PeerPresenceRefresh
import TelegramCore
import XCTest

final class PresenceRefreshClockTests: XCTestCase {
    private let now: Int32 = 1_800_000_000

    func testOnlineExpiryUsesLocalTimeOnEitherSideOfServerTime() {
        for offset: Int32 in [-7200, -120, 0, 120, 7200] {
            let presence = TelegramUserPresence(status: .present(until: now + offset + 45), lastActivity: 0)
            XCTAssertEqual(userPresenceStringRefreshTimeout(presence, timeDifference: offset, relativeTo: now), 45)
            XCTAssertEqual(userPresenceStringRefreshTimeout(presence, timeDifference: offset, relativeTo: now + 45), 1)
        }
    }

    func testLastSeenUsesTheSameClockAtEachRefreshBoundary() {
        for offset: Int32 in [-7200, 120] {
            let presence = TelegramUserPresence(status: .present(until: now + offset), lastActivity: 0)
            for (elapsed, expected): (Int32, Double) in [(10, 21), (30, 31), (119, 2), (3599, 2)] {
                XCTAssertEqual(userPresenceStringRefreshTimeout(presence, timeDifference: offset, relativeTo: now + elapsed), expected)
            }
        }
    }

    func testHoursAgoRefreshesUntilTheDateIsShown() throws {
        let evening = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2027, month: 1, day: 12, hour: 21, minute: 30)))
        let seen = Int32(evening.timeIntervalSince1970)
        // After midnight the time of yesterday is shown, and a day later the date, which stays.
        let presence = TelegramUserPresence(status: .present(until: seen), lastActivity: 0)
        for (elapsed, expected): (Int32, Double) in [(3600, 3601), (3601, 3600), (7199, 2), (7200, 1801), (9000, 86401), (9001, 86400), (95400, .infinity), (400_000, .infinity)] {
            XCTAssertEqual(userPresenceStringRefreshTimeout(presence, timeDifference: 0, relativeTo: seen + elapsed), expected, "\(elapsed)")
        }
    }

    func testPermanentAndRecentlyActiveStatusesKeepTheirOwnDeadlines() {
        let permanent = TelegramUserPresence(status: .present(until: .max), lastActivity: 0)
        for offset: Int32 in [-120, 120] {
            XCTAssertEqual(userPresenceStringRefreshTimeout(permanent, timeDifference: offset, relativeTo: now), .infinity)
            let recent = TelegramUserPresence(status: .recently(isHidden: false), lastActivity: now + offset)
            XCTAssertEqual(userPresenceStringRefreshTimeout(recent, timeDifference: offset, relativeTo: now), 31)
            XCTAssertEqual(userPresenceStringRefreshTimeout(recent, timeDifference: offset, relativeTo: now + 31), .infinity)
        }
    }

    func testRecentExpiryCanSpanTheFullTimestampRange() {
        let recent = TelegramUserPresence(status: .recently(isHidden: false), lastActivity: .max)
        XCTAssertEqual(userPresenceStringRefreshTimeout(recent, timeDifference: 0, relativeTo: .max), 1)
        XCTAssertEqual(userPresenceStringRefreshTimeout(recent, timeDifference: 0, relativeTo: 0), 2_147_483_648)
        XCTAssertEqual(userPresenceStringRefreshTimeout(recent, timeDifference: .min, relativeTo: .min), 4_294_967_296)
    }

    func testReschedulingDoesNotAccumulatePendingTimerAllocations() {
        let manager = PeerPresenceStatusManager { XCTFail() }
        let online = TelegramUserPresence(status: .present(until: .max - 1), lastActivity: 0)
        manager.reset(presence: online, timeDifference: 0)
        var before = malloc_statistics_t()
        var after = malloc_statistics_t()
        malloc_zone_statistics(nil, &before)
        for offset in 0 ..< 512 {
            manager.reset(presence: online, timeDifference: Int32(offset))
        }
        malloc_zone_statistics(nil, &after)
        XCTAssertLessThan(Int(after.blocks_in_use) - Int(before.blocks_in_use), 1024)
        withExtendedLifetime(manager) {}
    }

    func testCancellationAndReschedulingFromTheCallback() {
        let soon = TelegramUserPresence(status: .present(until: Int32(Date().timeIntervalSince1970) + 1), lastActivity: 0)
        let later = TelegramUserPresence(status: .present(until: .max - 1), lastActivity: 0)
        let offline = TelegramUserPresence(status: .none, lastActivity: 0)
        let cancelled = PeerPresenceStatusManager { XCTFail() }
        cancelled.reset(presence: soon, timeDifference: 0)
        cancelled.reset(presence: offline, timeDifference: 0)
        weak var released: PeerPresenceStatusManager?
        autoreleasepool {
            let transient = PeerPresenceStatusManager { XCTFail() }
            transient.reset(presence: soon, timeDifference: 0)
            released = transient
        }
        XCTAssertNil(released)
        let fired = expectation(description: "Both requested refreshes")
        fired.expectedFulfillmentCount = 2
        var calls = 0
        weak var current: PeerPresenceStatusManager?
        let manager = PeerPresenceStatusManager {
            XCTAssertTrue(Thread.isMainThread)
            calls += 1
            if calls == 1 {
                let timestamp = Int32(Date().timeIntervalSince1970)
                current?.reset(presence: TelegramUserPresence(status: .present(until: timestamp + 1), lastActivity: 0), timeDifference: 0)
            }
            fired.fulfill()
        }
        current = manager
        manager.reset(presence: later, timeDifference: 0)
        manager.reset(presence: soon, timeDifference: 0)
        withExtendedLifetime((manager, cancelled)) {
            wait(for: [fired], timeout: 6)
        }
        XCTAssertEqual(calls, 2)
    }
}
