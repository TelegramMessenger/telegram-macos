import XCTest
import BuildConfig
import SwiftSignalKit
@testable import FeatureScreensUI

final class PasscodeVerificationTests: XCTestCase {
    func testVerificationRunsOffMainAndDeliversOnMain() {
        let verification = PasscodeVerification()
        let completed = expectation(description: "verification completed")
        XCTAssertTrue(verification.run({
            XCTAssertFalse(Thread.isMainThread)
            return AppEncryptionStatus.wrongPasscode
        }, completion: { status in
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertEqual(status, .wrongPasscode)
            XCTAssertFalse(verification.isInProgress)
            completed.fulfill()
        }))
        wait(for: [completed], timeout: 5)
    }

    func testOnlyOneRetryCanRunAtATimeAndFailureAllowsAnother() {
        let queue = Queue(name: "PasscodeVerificationTests")
        let verification = PasscodeVerification(queue: queue)
        let first = expectation(description: "first retry completed")
        XCTAssertTrue(verification.run({ AppEncryptionStatus.deviceKeyUnavailable }, completion: { status in
            XCTAssertEqual(status, .deviceKeyUnavailable)
            first.fulfill()
        }))
        XCTAssertFalse(verification.run({ XCTFail("duplicate retry"); return AppEncryptionStatus.ok }, completion: { _ in XCTFail("duplicate completion") }))
        wait(for: [first], timeout: 5)
        let second = expectation(description: "second retry completed")
        XCTAssertTrue(verification.run({ AppEncryptionStatus.ok }, completion: { status in
            XCTAssertEqual(status, .ok)
            second.fulfill()
        }))
        wait(for: [second], timeout: 5)
    }

    func testCancellationDiscardsQueuedResultsAndPreventsRestart() {
        let queue = Queue(name: "PasscodeVerificationTests")
        let verification = PasscodeVerification(queue: queue)
        verification.run({ AppEncryptionStatus.ok }, completion: { _ in XCTFail("cancelled result") })
        verification.cancel()
        XCTAssertFalse(verification.run({ AppEncryptionStatus.ok }, completion: { _ in XCTFail("cancelled restart") }))
        queue.sync {}
        let drained = expectation(description: "main queue drained")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 5)
        XCTAssertFalse(verification.isInProgress)
    }

    func testQueuedVerificationDoesNotRetainItsOwner() {
        let queue = Queue(name: "PasscodeVerificationTests")
        var verification: PasscodeVerification? = PasscodeVerification(queue: queue)
        weak var weakVerification = verification
        verification?.run({ AppEncryptionStatus.ok }, completion: { _ in XCTFail("released owner") })
        verification = nil
        XCTAssertNil(weakVerification)
        queue.sync {}
        let drained = expectation(description: "main queue drained")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 5)
    }
}
