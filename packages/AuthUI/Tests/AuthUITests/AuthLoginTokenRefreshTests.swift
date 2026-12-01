import XCTest
@testable import AuthUI

final class AuthLoginTokenRefreshTests: XCTestCase {
    func testQrModeWithoutATokenRequestsOne() {
        let state = AuthController.State(tokenAvailable: true, qrEnabled: true)
        XCTAssertTrue(AuthController.renderNeedsLoginToken(state))
    }

    func testRenderWithATokenDoesNotRequestAnother() {
        var state = AuthController.State(tokenAvailable: true, qrEnabled: true)
        state.tokenResult = .loggedIn
        XCTAssertFalse(AuthController.renderNeedsLoginToken(state))
    }

    func testPhoneEntryDoesNotRequestATokenAfterQrWasClosed() {
        XCTAssertFalse(AuthController.renderNeedsLoginToken(AuthController.State(tokenAvailable: false, qrEnabled: true)))
        XCTAssertFalse(AuthController.renderNeedsLoginToken(AuthController.State(tokenAvailable: true, qrEnabled: false)))
    }
}
