import XCTest
@testable import TelegramUtils

final class SlowModeTimeLeftTests: XCTestCase {
    func testTheTimeLeftCountsDownFromTheServersTimeout() {
        let slow = SlowMode(validUntil: 1_800_000_030, timeout: 30)
        XCTAssertEqual(slow.timeLeft(afterSeconds: 0), 30)
        XCTAssertEqual(slow.timeLeft(afterSeconds: 0.9), 30)
        XCTAssertEqual(slow.timeLeft(afterSeconds: 1), 29)
        XCTAssertEqual(slow.timeLeft(afterSeconds: 29.5), 1)
        XCTAssertNil(slow.timeLeft(afterSeconds: 30))
        XCTAssertNil(slow.timeLeft(afterSeconds: 4000))
    }

    func testTheTimeLeftNeverReadsTheClockOfTheComputer() {
        for difference: Int32 in [-7200, 0, 7200] {
            let local = Int32(Date().timeIntervalSince1970)
            let server = local + difference
            let slow = SlowMode(validUntil: server + 20, timeout: 20)
            XCTAssertEqual(slow.timeLeft(afterSeconds: 5), 15, "a computer \(difference) seconds off")
        }
    }

    func testNothingCountsWithoutATimeout() {
        XCTAssertNil(SlowMode(validUntil: 1_800_000_030).timeLeft(afterSeconds: 0))
        XCTAssertNil(SlowMode(validUntil: 1_800_000_030, timeout: 0).timeLeft(afterSeconds: 0))
        XCTAssertEqual(SlowMode(timeout: 10).timeLeft(afterSeconds: -5), 10)
    }
}
