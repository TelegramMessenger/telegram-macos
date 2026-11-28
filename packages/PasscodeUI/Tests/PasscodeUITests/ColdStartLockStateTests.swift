import XCTest
import BuildConfig
@testable import PasscodeUI

final class ColdStartLockStateTests: XCTestCase {
    private let failures: [AppEncryptionStatus] = [.wrongPasscode, .recoveryPending, .deviceKeyUnavailable, .deviceKeyMissing, .deviceKeyMismatch, .deviceKeyDamaged, .damaged, .databaseUnavailable]

    func testPasscodeEntryOnlyWithARealPasscode() {
        for status in failures {
            for passcode in [AppPasscodeState.notSet, .unknown] {
                let state = ColdStartLockState(status: status, passcode: passcode)
                XCTAssertFalse(state.showsPasscodeEntry, "\(status.rawValue) \(passcode.rawValue)")
                XCTAssertFalse(state.showsLogOutLink, "\(status.rawValue) \(passcode.rawValue)")
                XCTAssertTrue(state.offersQuit, "\(status.rawValue) \(passcode.rawValue)")
            }
        }
        XCTAssertEqual(ColdStartLockState(status: .wrongPasscode, passcode: .set), .passcode)
        XCTAssertEqual(ColdStartLockState(status: .recoveryPending, passcode: .set), .passcode)
        XCTAssertTrue(ColdStartLockState(status: .wrongPasscode, passcode: .set).showsLogOutLink)
    }

    func testTransientFailuresAreNeutralWithRetry() {
        for status in [AppEncryptionStatus.deviceKeyUnavailable, .databaseUnavailable] {
            for passcode in [AppPasscodeState.notSet, .set, .unknown] {
                let state = ColdStartLockState(status: status, passcode: passcode)
                XCTAssertEqual(state, .unavailable(status))
                XCTAssertTrue(state.offersRetry)
                XCTAssertFalse(state.showsPasscodeEntry)
            }
        }
        XCTAssertEqual(ColdStartLockState(status: .recoveryPending, passcode: .notSet), .unavailable(.recoveryPending))
        XCTAssertTrue(ColdStartLockState(status: .wrongPasscode, passcode: .unknown).offersRetry)
    }

    func testUnrecoverableStatesOfferResetButNotPasscode() {
        for status in [AppEncryptionStatus.deviceKeyMissing, .deviceKeyMismatch, .deviceKeyDamaged, .damaged] {
            let state = ColdStartLockState(status: status, passcode: .notSet)
            XCTAssertEqual(state, .unrecoverable(status))
            XCTAssertTrue(state.offersReset)
            XCTAssertFalse(state.showsLogOutLink)
        }
        XCTAssertFalse(ColdStartLockState(status: .deviceKeyMissing, passcode: .notSet).offersRetry)
        XCTAssertTrue(ColdStartLockState(status: .damaged, passcode: .notSet).offersRetry)
        XCTAssertFalse(ColdStartLockState.opening.offersReset)
        XCTAssertFalse(ColdStartLockState.opening.showsPasscodeEntry)
        XCTAssertEqual(ColdStartLockState(status: .ok, passcode: .set), .unlocked)
    }

    func testEraseNeedsTheNoPasscodeConfirmationUnlessAPasscodeIsSet() {
        XCTAssertTrue(coldStartEraseNeedsNoPasscodeConfirmation(.notSet))
        XCTAssertTrue(coldStartEraseNeedsNoPasscodeConfirmation(.unknown))
        XCTAssertFalse(coldStartEraseNeedsNoPasscodeConfirmation(.set))
    }
}
