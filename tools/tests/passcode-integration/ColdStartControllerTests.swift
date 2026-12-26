import XCTest
import BuildConfig
import SwiftSignalKit
@testable import PasscodeUI

private final class ColdStartControllerFixture {
    let lockModel = makeLockModel(coldStart: true)
    lazy var events = LockEvents(lockModel)
    let verificationQueue = Queue(name: "ColdStartControllerFixture.verification")
    lazy var verification = PasscodeVerification(queue: verificationQueue)
    var verificationInProgress: Bool { verification.isInProgress }
    var unlocked = false
    let retry: () -> AppEncryptionStatus
    let clock = RecoveryClock()
    let deviceKeyRecovery: DeviceKeyRecovery
    var passcode: AppPasscodeState
    var loggedState: ColdStartLockState?
    private let passcodeLock = NSLock()
    private var storedPasscode: AppPasscodeState
    var quits = 0
    var resets = 0
    var dismissals = 0
    var pendingErase: (() -> Void)?

    init(realtime: Bool = false, passcode: AppPasscodeState = .notSet, retry: @escaping () -> AppEncryptionStatus) {
        self.retry = retry
        self.passcode = passcode
        self.storedPasscode = passcode
        let clock = self.clock
        deviceKeyRecovery = realtime ? DeviceKeyRecovery() : DeviceKeyRecovery(now: { clock.time }, schedule: clock.schedule)
        _ = events
        lockModel.retryImpl = { [weak self] in self?.performRetry() }
        lockModel.quitImpl = { [weak self] in self?.quits += 1 }
        lockModel.logoutImpl = { [weak self] in self?.resets += 1 }
    }
    var passcodeOnDisk: AppPasscodeState {
        get { passcodeLock.lock(); defer { passcodeLock.unlock() }; return storedPasscode }
        set { passcodeLock.lock(); storedPasscode = newValue; passcodeLock.unlock() }
    }
    func passcodeState() -> AppPasscodeState { passcodeOnDisk }
    lazy var dismissQuestion: (() -> Void)? = { [weak self] in self?.dismissals += 1 }
    func confirmErase(_ erase: @escaping () -> Void) { recheckBeforeErase(erase) }
    func focus() { lockModel.focusInput() }
    func start(_ status: AppEncryptionStatus = .deviceKeyUnavailable) { apply(status) }
    func retryNow() { performRetry() }
    deinit { deviceKeyRecovery.cancel(); verification.cancel() }

__COLD_START_METHODS__
}

final class ActualColdStartControllerTests: XCTestCase {
    override class func setUp() { SessionSignals.install() }

    private func drain(_ controller: ColdStartControllerFixture) {
        for _ in 0 ..< 3 {
            controller.verificationQueue.sync {}
            let delivered = expectation(description: "status delivered")
            DispatchQueue.main.async { delivered.fulfill() }
            wait(for: [delivered], timeout: 5)
        }
    }

    func testQuietRecoveryOnThirdAttempt() {
        var attempts = 1
        let recovered = expectation(description: "third attempt recovers")
        let controller = ColdStartControllerFixture(realtime: true) {
            XCTAssertFalse(Thread.isMainThread)
            attempts += 1
            if attempts == 3 { recovered.fulfill(); return .ok }
            return .deviceKeyUnavailable
        }
        controller.start()
        XCTAssertEqual(controller.lockModel.recovery, .opening)
        XCTAssertTrue(controller.lockModel.isShowingRecovery)
        wait(for: [recovered], timeout: 2)
        drain(controller)
        XCTAssertEqual(attempts, 3)
        XCTAssertTrue(controller.unlocked)
        XCTAssertFalse(controller.lockModel.isShowingRecovery)
    }

    func testSystemSignalRetriesBeforeBackoff() {
        let recovered = expectation(description: "signal recovers immediately")
        let controller = ColdStartControllerFixture { recovered.fulfill(); return .ok }
        controller.start()
        SessionSignals.send(.sessionDidBecomeActive)
        wait(for: [recovered], timeout: 0.2)
        drain(controller)
        XCTAssertTrue(controller.unlocked)
        XCTAssertFalse(controller.lockModel.isShowingRecovery)
    }

    func testCalmScreenAfterDeadlineStillRecoversAutomatically() {
        var status = AppEncryptionStatus.deviceKeyUnavailable
        let controller = ColdStartControllerFixture { status }
        controller.start()
        controller.clock.advance(11.99)
        XCTAssertEqual(controller.lockModel.recovery, .opening)
        controller.clock.advance(0.01)
        drain(controller)
        XCTAssertEqual(controller.lockModel.recovery, .waiting)
        status = .ok
        controller.clock.advance(30)
        drain(controller)
        XCTAssertTrue(controller.unlocked)
        XCTAssertFalse(controller.deviceKeyRecovery.isActive)
    }

    func testTerminalStatusesStillShowRecoveryImmediately() {
        for status in [AppEncryptionStatus.deviceKeyMissing, .deviceKeyMismatch, .deviceKeyDamaged, .damaged] {
            let controller = ColdStartControllerFixture { XCTFail("terminal status retried"); return .ok }
            controller.start(status)
            XCTAssertTrue(controller.lockModel.isShowingRecovery)
        }
    }

    func testRetryReadsOffMainAndRestoresFocusedPasscodeEntry() {
        var onMain: Bool?
        let controller = ColdStartControllerFixture(passcode: .set) {
            onMain = Thread.isMainThread
            return .wrongPasscode
        }
        controller.start()
        controller.clock.advance(12)
        controller.lockModel.runRetry()
        drain(controller)
        XCTAssertEqual(onMain, false)
        XCTAssertFalse(controller.lockModel.isShowingRecovery)
        XCTAssertFalse(controller.lockModel.isVerifying)
        XCTAssertEqual(controller.events.focuses, 1)
    }

    func testSuccessfulRetryHandsOffToLaunchOnlyOnce() {
        var launches = 0
        let controller = ColdStartControllerFixture {
            launches += 1
            return .ok
        }
        controller.start()
        controller.clock.advance(12)
        controller.lockModel.runRetry()
        controller.retryNow()
        drain(controller)
        controller.retryNow()
        drain(controller)
        XCTAssertTrue(controller.unlocked)
        XCTAssertEqual(launches, 1)
    }

    func testUnavailableRetryKeepsRecoveryAndCanBeRetriedAgain() {
        var status = AppEncryptionStatus.deviceKeyUnavailable
        let controller = ColdStartControllerFixture(passcode: .set) { status }
        controller.start()
        controller.clock.advance(12)
        controller.lockModel.runRetry()
        drain(controller)
        XCTAssertTrue(controller.lockModel.isShowingRecovery)
        XCTAssertFalse(controller.lockModel.isVerifying)
        status = .wrongPasscode
        controller.lockModel.runRetry()
        drain(controller)
        XCTAssertFalse(controller.lockModel.isShowingRecovery)
    }

    func testNoPasscodeAndUnavailableDeviceKeyNeverAsksForAPasscode() {
        var status = AppEncryptionStatus.deviceKeyUnavailable
        let controller = ColdStartControllerFixture { status }
        controller.start()
        XCTAssertEqual(controller.lockModel.recovery, .opening)
        XCTAssertTrue(controller.lockModel.isShowingRecovery)
        controller.lockModel.quitImpl()
        XCTAssertEqual(controller.quits, 1)
        controller.clock.advance(12)
        drain(controller)
        XCTAssertEqual(controller.lockModel.recovery, .waiting)
        controller.lockModel.logoutImpl()
        XCTAssertEqual(controller.resets, 1)
        status = .wrongPasscode
        controller.lockModel.runRetry()
        drain(controller)
        XCTAssertTrue(controller.lockModel.isShowingRecovery)
        XCTAssertTrue(controller.lockModel.isShowingRecovery)
        XCTAssertEqual(controller.lockModel.recovery, .notReady)
        XCTAssertEqual(controller.events.focuses, 0)
    }

    func testARealPasscodeShowsAndFocusesTheField() {
        let controller = ColdStartControllerFixture(passcode: .set) { .wrongPasscode }
        controller.start(.wrongPasscode)
        XCTAssertFalse(controller.lockModel.isShowingRecovery)
        XCTAssertEqual(controller.events.focuses, 1)
        let pending = ColdStartControllerFixture(passcode: .set) { .recoveryPending }
        pending.start(.recoveryPending)
        XCTAssertFalse(pending.lockModel.isShowingRecovery)
    }

    func testRecoveryPendingOrWrongPasscodeWithoutAPasscodeIsNeutral() {
        for (status, passcode) in [(AppEncryptionStatus.recoveryPending, AppPasscodeState.notSet), (.wrongPasscode, .notSet), (.wrongPasscode, .unknown)] {
            let controller = ColdStartControllerFixture(passcode: passcode) { status }
            controller.start(status)
            XCTAssertEqual(controller.lockModel.recovery, .notReady)
            XCTAssertTrue(controller.lockModel.isShowingRecovery)
            }
    }

    func testAPasscodeFoundOnRetryBringsTheFieldBack() {
        let controller = ColdStartControllerFixture(passcode: .unknown) { .wrongPasscode }
        controller.start(.databaseUnavailable)
        XCTAssertTrue(controller.lockModel.isShowingRecovery)
        controller.passcodeOnDisk = .set
        controller.lockModel.runRetry()
        drain(controller)
        XCTAssertFalse(controller.lockModel.isShowingRecovery)
    }

    func testUnrecoverableKeyStatesExplainAndOfferResetBehindAnExplicitAction() {
        let controller = ColdStartControllerFixture { XCTFail("retried"); return .ok }
        controller.start(.deviceKeyMissing)
        XCTAssertEqual(controller.lockModel.recovery, .deviceKeyMissing)
        XCTAssertEqual(controller.resets, 0)
        controller.lockModel.logoutImpl()
        XCTAssertEqual(controller.resets, 1)
    }

    func testConfirmedEraseDoesNotWipeWhenTheProfileOpensOnTheRecheck() {
        var erases = 0
        let controller = ColdStartControllerFixture { .ok }
        controller.start(.deviceKeyMissing)
        controller.confirmErase { erases += 1 }
        drain(controller)
        XCTAssertEqual(erases, 0)
        XCTAssertTrue(controller.unlocked)
        XCTAssertGreaterThan(controller.dismissals, 0)
        controller.confirmErase { erases += 1 }
        drain(controller)
        XCTAssertEqual(erases, 0)
    }

    func testConfirmedEraseWipesOnlyAfterAFreshFailedRecheck() {
        var calls = 0
        var erases = 0
        let controller = ColdStartControllerFixture { calls += 1; return .deviceKeyMissing }
        controller.start(.deviceKeyMissing)
        controller.confirmErase { erases += 1 }
        drain(controller)
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(erases, 1)
        XCTAssertFalse(controller.unlocked)
    }

    func testAStaleRecoveryResultIsNotTheRecheck() {
        let calls = Atomic<Int>(value: 0)
        var erases = 0
        let controller = ColdStartControllerFixture {
            return calls.modify { $0 + 1 } == 1 ? .deviceKeyUnavailable : .ok
        }
        controller.start()
        controller.clock.advance(0.25)
        XCTAssertTrue(controller.verificationInProgress)
        controller.confirmErase { erases += 1 }
        drain(controller)
        drain(controller)
        XCTAssertEqual(calls.with { $0 }, 2)
        XCTAssertEqual(erases, 0)
        XCTAssertTrue(controller.unlocked)
        XCTAssertFalse(controller.deviceKeyRecovery.isActive)
    }

    func testDisappearingDiscardsAQueuedRetryResult() {
        let controller = ColdStartControllerFixture { .wrongPasscode }
        controller.start()
        controller.clock.advance(12)
        controller.retryNow()
        controller.disappear()
        drain(controller)
        XCTAssertTrue(controller.lockModel.isShowingRecovery)
        XCTAssertEqual(controller.events.focuses, 0)
    }
}
