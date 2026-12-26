import LoomCore
import TelegramCore
import XCTest
@testable import TelegramContext

final class UserPresenceReadingTests: XCTestCase {
    private let now: Int32 = 1_800_000_000

    private func read(_ status: UserPresenceStatus, lastActivity: Int32 = 0, difference: TimeInterval = 0) -> UserPresenceReading {
        readUserPresence(TelegramUserPresence(status: status, lastActivity: lastActivity), timeDifference: difference, relativeTo: now)
    }

    func testTheServerClockDecidesBeforeTheDeviceClock() {
        XCTAssertEqual(read(.present(until: now + 100), difference: 200), UserPresenceReading(kind: .lastSeen, at: now - 100))
        XCTAssertEqual(read(.present(until: now + 100), difference: 0), UserPresenceReading(kind: .online, at: now + 100))
        XCTAssertEqual(read(.present(until: now + 100), difference: -200), UserPresenceReading(kind: .online, at: now + 300))
    }

    func testRecentlyIsStillOnlineForThirtySecondsAfterTheLastActivity() {
        XCTAssertEqual(read(.recently(isHidden: false), lastActivity: now - 30), UserPresenceReading(kind: .online, at: now))
        XCTAssertEqual(read(.recently(isHidden: false), lastActivity: now - 31), UserPresenceReading(kind: .recently))
        XCTAssertEqual(read(.recently(isHidden: false), lastActivity: now - 10, difference: 60), UserPresenceReading(kind: .recently))
    }

    func testHiddenLastSeenIsKeptForEveryHiddenKind() {
        XCTAssertEqual(read(.recently(isHidden: true), lastActivity: 0), UserPresenceReading(kind: .recently, isHidden: true))
        XCTAssertEqual(read(.lastWeek(isHidden: true)), UserPresenceReading(kind: .lastWeek, isHidden: true))
        XCTAssertEqual(read(.lastMonth(isHidden: false)), UserPresenceReading(kind: .lastMonth))
        XCTAssertEqual(read(.none), UserPresenceReading(kind: .longAgo))
    }

    func testEnginePresenceIsReadLikeThePostboxOne() {
        for status: EnginePeer.Presence.Status in [.longTimeAgo, .present(until: now + 5), .present(until: now - 5), .recently(isHidden: true), .lastWeek(isHidden: false), .lastMonth(isHidden: true)] {
            let engine = EnginePeer.Presence(status: status, lastActivity: now - 3)
            XCTAssertEqual(readUserPresence(engine, timeDifference: 2, relativeTo: now), readUserPresence(engine._asPresence(), timeDifference: 2, relativeTo: now))
        }
    }

    func testDocumentsReadOneSetOfWordsAndNoPresenceIsNull() {
        XCTAssertEqual(UserPresenceFacts.record(nil), .null)
        let cases: [(UserPresenceStatus, Value)] = [
            (.none, ["status": "none"]),
            (.present(until: 77), ["status": "present", "timestamp": 77]),
            (.recently(isHidden: true), ["status": "recently", "lastActivity": 9, "hidden": true]),
            (.lastWeek(isHidden: false), ["status": "lastWeek", "hidden": false]),
            (.lastMonth(isHidden: true), ["status": "lastMonth", "hidden": true]),
        ]
        for (status, expected) in cases {
            XCTAssertEqual(UserPresenceFacts.record(TelegramUserPresence(status: status, lastActivity: 9)), expected)
        }
    }
}
