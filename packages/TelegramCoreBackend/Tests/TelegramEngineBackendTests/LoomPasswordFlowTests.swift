@testable import TelegramEngineBackend
import XCTest

final class LoomPasswordFlowTests: XCTestCase {
    func testPasswordChangeKeepsTheRecoveryEmailUnlessANewOneIsEntered() {
        XCTAssertNil(LoomPasswordFlow.recoveryEmailUpdate("", changesPassword: true))
        XCTAssertEqual(LoomPasswordFlow.recoveryEmailUpdate("me@example.com", changesPassword: true), "me@example.com")
    }

    func testFirstSetupSendsTheEmailAsEntered() {
        XCTAssertEqual(LoomPasswordFlow.recoveryEmailUpdate("", changesPassword: false), "")
        XCTAssertEqual(LoomPasswordFlow.recoveryEmailUpdate("me@example.com", changesPassword: false), "me@example.com")
    }
}
