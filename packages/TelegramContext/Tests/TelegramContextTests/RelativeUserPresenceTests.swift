import TelegramContext
import TelegramCore
import XCTest

final class RelativeUserPresenceTests: XCTestCase {
    func testLastSeenClampsBeforeTheFirstRepresentableSecond() {
        let presence = TelegramUserPresence(status: .present(until: .min), lastActivity: 0)
        guard case let .lastSeen(at) = relativeUserPresenceStatus(presence, timeDifference: 1, relativeTo: 0) else {
            return XCTFail()
        }
        XCTAssertEqual(at, .min)
    }

    func testClockSkewTruncatesTowardZeroAndIncludesExpiry() {
        for difference in [-2.9, -0.9, 0.0, 0.9, 2.9] {
            let expiry: Int32 = 100 - Int32(difference)
            let present = TelegramUserPresence(status: .present(until: 100), lastActivity: 0)
            let recent = TelegramUserPresence(status: .recently(isHidden: false), lastActivity: 70)
            for presence in [present, recent] {
                guard case let .online(at) = relativeUserPresenceStatus(presence, timeDifference: difference, relativeTo: expiry) else {
                    return XCTFail()
                }
                XCTAssertEqual(at, expiry)
            }
            guard case .lastSeen = relativeUserPresenceStatus(present, timeDifference: difference, relativeTo: expiry + 1),
                  case .recently = relativeUserPresenceStatus(recent, timeDifference: difference, relativeTo: expiry + 1) else {
                return XCTFail()
            }
        }
    }

    func testPresenceClampsAfterTheLastRepresentableSecond() {
        let present = TelegramUserPresence(status: .present(until: .max), lastActivity: 0)
        let recent = TelegramUserPresence(status: .recently(isHidden: false), lastActivity: .max)
        for presence in [present, recent] {
            guard case let .online(at) = relativeUserPresenceStatus(presence, timeDifference: -1, relativeTo: .max) else {
                return XCTFail()
            }
            XCTAssertEqual(at, .max)
        }
    }
}
