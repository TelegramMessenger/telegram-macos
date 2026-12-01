import XCTest
@testable import AuthUI

final class AuthStaleCodeErrorTests: XCTestCase {
    private func stateWithWrongCode() -> AuthController.State {
        var state = AuthController.State(tokenAvailable: false, qrEnabled: false)
        state.codeError = .invalidCode
        state.emailSetupError = .invalidEmail
        state.locked = true
        return state
    }

    func testNewCodeStartsWithoutTheLastCodeError() {
        let result = AuthController.stateAfterSentCode(stateWithWrongCode())
        XCTAssertNil(result.codeError)
        XCTAssertNil(result.emailSetupError)
        XCTAssertNil(result.error)
        XCTAssertFalse(result.locked)
    }

    func testCancellingLoginClearsCodeErrors() {
        let result = AuthController.stateAfterCancellingLogin(stateWithWrongCode())
        XCTAssertNil(result.codeError)
        XCTAssertNil(result.emailSetupError)
        guard case .empty? = result.state else {
            return XCTFail()
        }
        XCTAssertFalse(result.locked)
        XCTAssertFalse(result.tokenAvailable)
        XCTAssertFalse(result.qrEnabled)
    }
}
