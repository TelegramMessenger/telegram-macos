import XCTest
import AppKit
import BuildConfig
import SwiftSignalKit
import PlatformServices
@testable import FeatureScreensUI

final class DeviceKeyRecoveryTests: XCTestCase {
    func testBackoffQuietDeadlineAndThirtySecondPolling() {
        let clock = RecoveryClock()
        var attempts: [TimeInterval] = []
        var waiting = 0
        var observed = 0
        var signal: (() -> Void)?
        let recovery = DeviceKeyRecovery(now: { clock.time }, schedule: clock.schedule, observe: { action in
            observed += 1
            signal = action
            return ActionDisposable { observed -= 1; signal = nil }
        })
        func apply(_ status: AppEncryptionStatus) {
            _ = recovery.handle(status, retry: { attempts.append(clock.time); apply(.deviceKeyUnavailable) }, waiting: { waiting += 1 })
        }
        apply(.deviceKeyUnavailable)
        clock.advance(11.99)
        XCTAssertEqual(attempts, [0.25, 0.75, 1.75, 3.75, 7.75, 11.75])
        XCTAssertEqual(waiting, 0)
        clock.advance(0.01)
        XCTAssertEqual(waiting, 1)
        clock.advance(30)
        XCTAssertEqual(attempts.last, 42)
        XCTAssertEqual(waiting, 1)
        signal?()
        XCTAssertEqual(attempts.count, 8)
        apply(.ok)
        XCTAssertFalse(recovery.isActive)
        XCTAssertEqual(observed, 0)
        XCTAssertEqual(clock.pending, 0)
    }

    func testSignalsDuringReadCoalesceWithoutOverlappingOrExtendingDeadline() {
        let clock = RecoveryClock()
        var attempts = 0
        var waiting = 0
        let recovery = DeviceKeyRecovery(now: { clock.time }, schedule: clock.schedule, observe: { _ in EmptyDisposable })
        func apply(_ status: AppEncryptionStatus) {
            _ = recovery.handle(status, retry: { attempts += 1 }, waiting: { waiting += 1 })
        }
        apply(.deviceKeyUnavailable)
        recovery.retryNow()
        recovery.retryNow()
        recovery.retryNow()
        XCTAssertEqual(attempts, 1)
        clock.advance(12)
        XCTAssertEqual(waiting, 1)
        apply(.deviceKeyUnavailable)
        XCTAssertEqual(attempts, 2)
        apply(.wrongPasscode)
        clock.advance(100)
        XCTAssertEqual(attempts, 2)
    }

    func testFirstSuccessAndTerminalStatusesDoNotScheduleOrObserve() {
        let clock = RecoveryClock()
        let recovery = DeviceKeyRecovery(now: { clock.time }, schedule: clock.schedule, observe: { _ in XCTFail("unexpected observation"); return EmptyDisposable })
        for status in [AppEncryptionStatus.ok, .wrongPasscode, .recoveryPending, .deviceKeyMissing, .deviceKeyMismatch, .deviceKeyDamaged, .damaged, .databaseUnavailable] {
            XCTAssertFalse(recovery.handle(status, retry: { XCTFail("unexpected retry") }, waiting: { XCTFail("unexpected waiting") }))
        }
        XCTAssertEqual(clock.pending, 0)
    }

    func testRecoveryLogsElapsedTimeAndCancellationDiscardsSignals() {
        let clock = RecoveryClock()
        var messages: [String] = []
        var stale: (() -> Void)?
        let recovery = DeviceKeyRecovery(now: { clock.time }, schedule: clock.schedule, observe: { stale = $0; return EmptyDisposable }, log: { messages.append($0) })
        var pending: (() -> AppEncryptionStatus)?
        _ = recovery.handle(.deviceKeyUnavailable, retry: { pending = recovery.loggingOutcome(of: { .wrongPasscode }) }, waiting: {})
        clock.advance(0.75)
        XCTAssertEqual(pending?(), .wrongPasscode)
        XCTAssertFalse(recovery.handle(.wrongPasscode, retry: {}, waiting: {}))
        XCTAssertTrue(messages.contains(where: { $0.contains("recovered") && $0.contains("0.750") }))
        stale?()
        _ = recovery.handle(.deviceKeyUnavailable, retry: { XCTFail("cancelled retry") }, waiting: { XCTFail("cancelled waiting") })
        recovery.cancel()
        stale?()
        clock.advance(60)
        XCTAssertEqual(clock.pending, 0)
    }

    func testAllAvailabilitySignalsRetryAndUnsubscribeAfterRecovery() {
        let workspace = NotificationCenter()
        let distributed = NotificationCenter()
        let clock = RecoveryClock()
        var attempts = 0
        let recovery = DeviceKeyRecovery(now: { clock.time }, schedule: clock.schedule, observe: {
            DeviceKeyRecovery.observe(workspace: { event, handler in
                let names: [PlatformWorkspaceEvent: Notification.Name] = [.sessionDidBecomeActive: NSWorkspace.sessionDidBecomeActiveNotification,
                                                                          .screensDidWake: NSWorkspace.screensDidWakeNotification, .didWake: NSWorkspace.didWakeNotification]
                let token = workspace.addObserver(forName: names[event]!, object: nil, queue: nil) { _ in handler() }
                return PlatformBlockObservation { workspace.removeObserver(token) }
            }, distributed: distributed, action: $0)
        })
        func apply(_ status: AppEncryptionStatus) {
            _ = recovery.handle(status, retry: { attempts += 1; apply(.deviceKeyUnavailable) }, waiting: {})
        }
        let signals = [(workspace, NSWorkspace.sessionDidBecomeActiveNotification), (workspace, NSWorkspace.screensDidWakeNotification), (workspace, NSWorkspace.didWakeNotification), (distributed, Notification.Name("com.apple.screenIsUnlocked"))]
        apply(.deviceKeyUnavailable)
        for (index, signal) in signals.enumerated() {
            signal.0.post(name: signal.1, object: nil)
            XCTAssertEqual(attempts, index + 1)
            XCTAssertEqual(clock.time, 0)
        }
        apply(.ok)
        for signal in signals { signal.0.post(name: signal.1, object: nil) }
        XCTAssertEqual(attempts, 4)
        XCTAssertEqual(clock.pending, 0)
    }

    func testDroppingRecoveryRemovesTimersAndObservers() {
        let clock = RecoveryClock()
        var observations = 0
        weak var weakRecovery: DeviceKeyRecovery?
        do {
            let recovery = DeviceKeyRecovery(now: { clock.time }, schedule: clock.schedule, observe: { _ in
                observations += 1
                return ActionDisposable { observations -= 1 }
            })
            weakRecovery = recovery
            _ = recovery.handle(.deviceKeyUnavailable, retry: {}, waiting: {})
        }
        XCTAssertNil(weakRecovery)
        XCTAssertEqual(observations, 0)
        XCTAssertEqual(clock.pending, 0)
    }
}
