import XCTest
@testable import AuthUI

final class AuthStaleCodeErrorTests: XCTestCase {
    private func stateWithWrongCode() -> AuthSession.State {
        var state = AuthSession.State(tokenAvailable: false, qrEnabled: false)
        state.codeError = .invalidCode
        state.emailSetupError = .invalidEmail
        state.locked = true
        return state
    }

    func testNewCodeStartsWithoutTheLastCodeError() {
        let result = AuthSession.stateAfterSentCode(stateWithWrongCode())
        XCTAssertNil(result.codeError)
        XCTAssertNil(result.emailSetupError)
        XCTAssertNil(result.error)
        XCTAssertFalse(result.locked)
    }

    func testCancellingLoginClearsCodeErrors() {
        let result = AuthSession.stateAfterCancellingLogin(stateWithWrongCode())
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
