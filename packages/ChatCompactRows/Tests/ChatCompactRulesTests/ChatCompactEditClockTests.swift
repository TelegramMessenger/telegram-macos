import Foundation
import XCTest
@testable import ChatCompactRules

final class ChatCompactEditClockTests: XCTestCase {
    func testAnEditIsShownOnTheClockOfThisComputerNotOfTheServer() {
        XCTAssertEqual(ChatCompactEditClock.date(editedAt: 1_000_000, timeDifference: 0).timeIntervalSince1970, 1_000_000)
        XCTAssertEqual(ChatCompactEditClock.date(editedAt: 1_000_000, timeDifference: 90).timeIntervalSince1970, 999_910)
        XCTAssertEqual(ChatCompactEditClock.date(editedAt: 1_000_000, timeDifference: -3600).timeIntervalSince1970, 1_003_600)
    }

    func testTheDifferenceCanMoveAnEditAcrossMidnight() {
        let calendar = Calendar(identifier: .gregorian)
        var utc = calendar; utc.timeZone = TimeZone(identifier: "UTC")!
        let midnight: Int32 = 1_700_006_400
        XCTAssertEqual(utc.component(.day, from: ChatCompactEditClock.date(editedAt: midnight + 30, timeDifference: 0)), 15)
        XCTAssertEqual(utc.component(.day, from: ChatCompactEditClock.date(editedAt: midnight + 30, timeDifference: 60)), 14)
    }

    func testTheWholeSecondFollowsTheSameDifference() {
        XCTAssertEqual(ChatCompactEditClock.second(editedAt: 1_000_000, timeDifference: 0), 1_000_000)
        XCTAssertEqual(ChatCompactEditClock.second(editedAt: 1_000_000, timeDifference: 90.4), 999_910)
        XCTAssertEqual(ChatCompactEditClock.second(editedAt: 1_000_000, timeDifference: -3600), 1_003_600)
    }
}
