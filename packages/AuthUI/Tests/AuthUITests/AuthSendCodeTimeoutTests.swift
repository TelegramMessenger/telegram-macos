import XCTest
@testable import AuthUI

final class AuthSendCodeTimeoutTests: XCTestCase {
    func testTimeoutUnlocksThePhoneStep() {
        var state = AuthSession.State(tokenAvailable: false, qrEnabled: false)
        state.locked = true
        XCTAssertFalse(AuthSession.stateAfterSendCodeTimeout(state).locked)
    }

    func testTimeoutKeepsTheRestOfTheStep() {
        var state = AuthSession.State(tokenAvailable: true, qrEnabled: true)
        state.locked = true
        state.lockAfterLogin = true
        let result = AuthSession.stateAfterSendCodeTimeout(state)
        XCTAssertTrue(result.tokenAvailable)
        XCTAssertTrue(result.qrEnabled)
        XCTAssertTrue(result.lockAfterLogin)
    }
}
