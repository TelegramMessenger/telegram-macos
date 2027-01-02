import TelegramContext
import TelegramCore
import XCTest

final class RelativeUserPresenceTests: XCTestCase {
    func testLastSeenClampsBeforeTheFirstRepresentableSecond() {
        let presence = TelegramUserPresence(status: .present(until: .min), lastActivity: 0)
        XCTAssertEqual(readUserPresence(presence, timeDifference: 1, relativeTo: 0), UserPresenceReading(kind: .lastSeen, at: .min))
    }

    func testClockSkewTruncatesTowardZeroAndIncludesExpiry() {
        for difference in [-2.9, -0.9, 0.0, 0.9, 2.9] {
            let expiry: Int32 = 100 - Int32(difference)
            let present = TelegramUserPresence(status: .present(until: 100), lastActivity: 0)
            let recent = TelegramUserPresence(status: .recently(isHidden: false), lastActivity: 70)
            for presence in [present, recent] {
                XCTAssertEqual(readUserPresence(presence, timeDifference: difference, relativeTo: expiry), UserPresenceReading(kind: .online, at: expiry))
            }
            XCTAssertEqual(readUserPresence(present, timeDifference: difference, relativeTo: expiry + 1).kind, .lastSeen)
            XCTAssertEqual(readUserPresence(recent, timeDifference: difference, relativeTo: expiry + 1).kind, .recently)
        }
    }

    func testPresenceClampsAfterTheLastRepresentableSecond() {
        let present = TelegramUserPresence(status: .present(until: .max), lastActivity: 0)
        let recent = TelegramUserPresence(status: .recently(isHidden: false), lastActivity: .max)
        for presence in [present, recent] {
            XCTAssertEqual(readUserPresence(presence, timeDifference: -1, relativeTo: .max), UserPresenceReading(kind: .online, at: .max))
        }
    }
}
