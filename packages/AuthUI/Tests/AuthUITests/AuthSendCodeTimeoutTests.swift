import XCTest
@testable import AuthUI

final class AuthSendCodeTimeoutTests: XCTestCase {
    func testTimeoutUnlocksThePhoneStep() {
        var state = AuthController.State(tokenAvailable: false, qrEnabled: false)
        state.locked = true
        XCTAssertFalse(AuthController.stateAfterSendCodeTimeout(state).locked)
    }

    func testTimeoutKeepsTheRestOfTheStep() {
        var state = AuthController.State(tokenAvailable: true, qrEnabled: true)
        state.locked = true
        state.lockAfterLogin = true
        let result = AuthController.stateAfterSendCodeTimeout(state)
        XCTAssertTrue(result.tokenAvailable)
        XCTAssertTrue(result.qrEnabled)
        XCTAssertTrue(result.lockAfterLogin)
    }
}
