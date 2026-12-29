import XCTest
@testable import FeatureScreensUI

final class PasscodeLockStateTests: XCTestCase {
    func testLockWithNoWindowToShowItOnDoesNotLock() {
        XCTAssertFalse(passcodeLockIsActive(unlockedByWindow: [], loggedOut: false))
    }

    func testLockStaysUntilAWindowIsUnlocked() {
        XCTAssertTrue(passcodeLockIsActive(unlockedByWindow: [false, false], loggedOut: false))
        XCTAssertFalse(passcodeLockIsActive(unlockedByWindow: [false, true], loggedOut: false))
    }

    func testLoggingOutFromTheLockScreenReleasesTheLock() {
        XCTAssertFalse(passcodeLockIsActive(unlockedByWindow: [false], loggedOut: true))
    }
}

final class PasscodeLockDeferralTests: XCTestCase {
    private let deferral = PasscodeLockDeferral()

    func testActionIsNotDeferredWhileUnlocked() {
        var runs = 0
        XCTAssertFalse(deferral.deferWhileLocked({ runs += 1 }))
        deferral.updateLocked(false)
        XCTAssertEqual(runs, 0)
    }

    func testActionWaitsForUnlockAndRunsOnce() {
        deferral.updateLocked(true)
        var runs = 0
        XCTAssertTrue(deferral.deferWhileLocked({ runs += 1 }))
        XCTAssertEqual(runs, 0)
        deferral.updateLocked(true)
        XCTAssertEqual(runs, 0)
        deferral.updateLocked(false)
        XCTAssertEqual(runs, 1)
        deferral.updateLocked(false)
        deferral.updateLocked(true)
        deferral.updateLocked(false)
        XCTAssertEqual(runs, 1)
    }

    func testOnlyTheLatestActionRunsAfterUnlock() {
        deferral.updateLocked(true)
        var ran: [String] = []
        XCTAssertTrue(deferral.deferWhileLocked({ ran.append("link") }))
        XCTAssertTrue(deferral.deferWhileLocked({ ran.append("notification") }))
        deferral.updateLocked(false)
        XCTAssertEqual(ran, ["notification"])
    }

    func testDiscardedActionNeverRuns() {
        deferral.updateLocked(true)
        var runs = 0
        XCTAssertTrue(deferral.deferWhileLocked({ runs += 1 }))
        deferral.discardPendingAction()
        deferral.updateLocked(false)
        XCTAssertEqual(runs, 0)
    }

    func testActionRunAfterUnlockIsNotDeferredAgain() {
        deferral.updateLocked(true)
        var deferredAgain: Bool?
        XCTAssertTrue(deferral.deferWhileLocked({
            deferredAgain = self.deferral.deferWhileLocked({})
        }))
        deferral.updateLocked(false)
        XCTAssertEqual(deferredAgain, false)
    }
}
