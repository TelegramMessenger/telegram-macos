import XCTest
import BuildConfig
@testable import FeatureScreensUI

final class ColdStartLockStateTests: XCTestCase {
    private let failures: [AppEncryptionStatus] = [.wrongPasscode, .recoveryPending, .deviceKeyUnavailable, .deviceKeyMissing, .deviceKeyMismatch, .deviceKeyDamaged, .damaged, .databaseUnavailable]

    func testPasscodeEntryOnlyWithARealPasscode() {
        for status in failures {
            for passcode in [AppPasscodeState.notSet, .unknown] {
                let state = ColdStartLockState(status: status, passcode: passcode)
                XCTAssertNotEqual(state, .passcode, "\(status.rawValue) \(passcode.rawValue)")
            }
        }
        XCTAssertEqual(ColdStartLockState(status: .wrongPasscode, passcode: .set), .passcode)
        XCTAssertEqual(ColdStartLockState(status: .recoveryPending, passcode: .set), .passcode)
    }

    func testTransientFailuresAreNeutralWithRetry() {
        for status in [AppEncryptionStatus.deviceKeyUnavailable, .databaseUnavailable] {
            for passcode in [AppPasscodeState.notSet, .set, .unknown] {
                let state = ColdStartLockState(status: status, passcode: passcode)
                XCTAssertEqual(state, .unavailable(status))
            }
        }
        XCTAssertEqual(ColdStartLockState(status: .recoveryPending, passcode: .notSet), .unavailable(.recoveryPending))
        XCTAssertEqual(ColdStartLockState(status: .wrongPasscode, passcode: .unknown), .unavailable(.wrongPasscode))
    }

    func testUnrecoverableStatesOfferResetButNotPasscode() {
        for status in [AppEncryptionStatus.deviceKeyMissing, .deviceKeyMismatch, .deviceKeyDamaged, .damaged] {
            let state = ColdStartLockState(status: status, passcode: .notSet)
            XCTAssertEqual(state, .unrecoverable(status))
        }
        XCTAssertEqual(ColdStartLockState(status: .ok, passcode: .set), .unlocked)
    }

    func testEraseNeedsTheNoPasscodeConfirmationUnlessAPasscodeIsSet() {
        XCTAssertTrue(coldStartEraseNeedsNoPasscodeConfirmation(.notSet))
        XCTAssertTrue(coldStartEraseNeedsNoPasscodeConfirmation(.unknown))
        XCTAssertFalse(coldStartEraseNeedsNoPasscodeConfirmation(.set))
    }
}
