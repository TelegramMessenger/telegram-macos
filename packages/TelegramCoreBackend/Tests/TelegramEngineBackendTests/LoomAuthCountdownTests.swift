import TelegramCore
@testable import TelegramEngineBackend
import XCTest

final class LoomAuthCountdownTests: XCTestCase {
    private func code(hash: String, timeout: Int32? = 120) -> UnauthorizedAccountStateContents {
        .confirmationCodeEntry(number: "+12025550123", type: .sms(length: 5), hash: hash, timeout: timeout, nextType: .call, syncContacts: false, previousCodeEntry: nil, usePrevious: false)
    }

    func testCountdownRestartsOnlyForANewCode() {
        var countdown = LoomAppDataAuthBackend.CodeCountdown()
        XCTAssertEqual(countdown.start(for: code(hash: "a"), now: 100), 100)
        XCTAssertEqual(countdown.start(for: code(hash: "a"), now: 160), 100)
        XCTAssertEqual(countdown.start(for: code(hash: "b"), now: 170), 170)
        XCTAssertEqual(countdown.start(for: .empty, now: 180), 0)
        XCTAssertEqual(countdown.start(for: code(hash: "b"), now: 190), 190)
        XCTAssertEqual(countdown.start(for: code(hash: "c", timeout: nil), now: 200), 0)
    }
}
