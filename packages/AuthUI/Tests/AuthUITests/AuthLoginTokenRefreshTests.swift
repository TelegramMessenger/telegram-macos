import XCTest
@testable import AuthUI

final class AuthLoginTokenRefreshTests: XCTestCase {
    func testQrModeWithoutATokenRequestsOne() {
        let state = AuthSession.State(tokenAvailable: true, qrEnabled: true)
        XCTAssertTrue(AuthSession.renderNeedsLoginToken(state))
    }

    func testRenderWithATokenDoesNotRequestAnother() {
        var state = AuthSession.State(tokenAvailable: true, qrEnabled: true)
        state.tokenResult = .loggedIn
        XCTAssertFalse(AuthSession.renderNeedsLoginToken(state))
    }

    func testPhoneEntryDoesNotRequestATokenAfterQrWasClosed() {
        XCTAssertFalse(AuthSession.renderNeedsLoginToken(AuthSession.State(tokenAvailable: false, qrEnabled: true)))
        XCTAssertFalse(AuthSession.renderNeedsLoginToken(AuthSession.State(tokenAvailable: true, qrEnabled: false)))
    }
}
