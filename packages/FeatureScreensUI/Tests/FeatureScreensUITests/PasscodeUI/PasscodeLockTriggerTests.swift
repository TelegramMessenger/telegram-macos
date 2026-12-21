import XCTest
import SwiftSignalKit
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

final class PasscodeLockTriggerTests: XCTestCase {
    func testIdleTriggerFiresBeforeAnyManualLock() {
        let idle = ValuePipe<Bool>()
        let trigger = PasscodeLockTrigger()
        trigger.installIdleTrigger(idle.signal())
        var values: [Bool] = []
        let disposable = trigger.signal.start(next: { values.append($0) })
        idle.putNext(false)
        idle.putNext(true)
        disposable.dispose()
        XCTAssertEqual(values, [false, true])
    }

    func testManualLockFiresImmediately() {
        let trigger = PasscodeLockTrigger()
        trigger.installIdleTrigger(ValuePipe<Bool>().signal())
        var values: [Bool] = []
        let disposable = trigger.signal.start(next: { values.append($0) })
        trigger.trigger(.single(true))
        disposable.dispose()
        XCTAssertEqual(values, [true])
    }

    func testIdleTriggerStillFiresAfterManualLock() {
        let idle = ValuePipe<Bool>()
        let trigger = PasscodeLockTrigger()
        trigger.installIdleTrigger(idle.signal())
        var values: [Bool] = []
        let disposable = trigger.signal.start(next: { values.append($0) })
        trigger.trigger(.single(true))
        idle.putNext(false)
        idle.putNext(true)
        disposable.dispose()
        XCTAssertEqual(values, [true, false, true])
    }

    func testIdleTriggerStillFiresAfterRepeatedManualLocks() {
        let idle = ValuePipe<Bool>()
        let trigger = PasscodeLockTrigger()
        trigger.installIdleTrigger(idle.signal())
        var values: [Bool] = []
        let disposable = trigger.signal.start(next: { values.append($0) })
        trigger.trigger(.single(true))
        trigger.trigger(.single(true))
        idle.putNext(true)
        disposable.dispose()
        XCTAssertEqual(values, [true, true, true])
    }
}

final class PasscodeLockDeferralTests: XCTestCase {
    func testActionIsNotDeferredWhileUnlocked() {
        let deferral = PasscodeLockDeferral()
        var runs = 0
        XCTAssertFalse(deferral.deferWhileLocked({ runs += 1 }))
        deferral.updateLocked(false)
        XCTAssertEqual(runs, 0)
    }

    func testActionWaitsForUnlockAndRunsOnce() {
        let deferral = PasscodeLockDeferral()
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
        let deferral = PasscodeLockDeferral()
        deferral.updateLocked(true)
        var ran: [String] = []
        XCTAssertTrue(deferral.deferWhileLocked({ ran.append("link") }))
        XCTAssertTrue(deferral.deferWhileLocked({ ran.append("notification") }))
        deferral.updateLocked(false)
        XCTAssertEqual(ran, ["notification"])
    }

    func testDiscardedActionNeverRuns() {
        let deferral = PasscodeLockDeferral()
        deferral.updateLocked(true)
        var runs = 0
        XCTAssertTrue(deferral.deferWhileLocked({ runs += 1 }))
        deferral.discardPendingAction()
        deferral.updateLocked(false)
        XCTAssertEqual(runs, 0)
    }

    func testActionRunAfterUnlockIsNotDeferredAgain() {
        let deferral = PasscodeLockDeferral()
        deferral.updateLocked(true)
        var deferredAgain: Bool?
        XCTAssertTrue(deferral.deferWhileLocked({
            deferredAgain = deferral.deferWhileLocked({})
        }))
        deferral.updateLocked(false)
        XCTAssertEqual(deferredAgain, false)
    }
}
