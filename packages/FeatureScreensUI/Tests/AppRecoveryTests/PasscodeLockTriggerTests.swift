import XCTest
import SwiftSignalKit
@testable import AppRecovery

final class PasscodeLockTriggerTests: XCTestCase {
    private func locks(_ use: (PasscodeLockTrigger, ValuePipe<Bool>) -> Void) -> [Bool] {
        let idle = ValuePipe<Bool>()
        let trigger = PasscodeLockTrigger()
        trigger.installIdleTrigger(idle.signal())
        var values: [Bool] = []
        let disposable = trigger.signal.start(next: { values.append($0) })
        use(trigger, idle)
        disposable.dispose()
        return values
    }

    func testIdleTriggerFiresBeforeAnyManualLock() {
        XCTAssertEqual(locks { _, idle in
            idle.putNext(false)
            idle.putNext(true)
        }, [false, true])
    }

    func testManualLockFiresImmediately() {
        XCTAssertEqual(locks { trigger, _ in trigger.trigger(.single(true)) }, [true])
    }

    func testIdleTriggerStillFiresAfterManualLock() {
        XCTAssertEqual(locks { trigger, idle in
            trigger.trigger(.single(true))
            idle.putNext(false)
            idle.putNext(true)
        }, [true, false, true])
    }

    func testIdleTriggerStillFiresAfterRepeatedManualLocks() {
        XCTAssertEqual(locks { trigger, idle in
            trigger.trigger(.single(true))
            trigger.trigger(.single(true))
            idle.putNext(true)
        }, [true, true, true])
    }
}

final class PasscodeAbsenceTests: XCTestCase {
    private func locks(idle: TimeInterval = 0, _ steps: (awake: TimeInterval, slept: TimeInterval, idle: TimeInterval)...) -> [Bool] {
        var now: PasscodeAbsence.Moment = (idle, 500, 9000), absence = PasscodeAbsence(now)
        return steps.map { step in
            now = (step.idle, now.awake + step.awake, now.withSleep + step.awake + step.slept)
            return absence.isOver(60, at: now)
        }
    }

    func testAKeyThatWakesTheComputerDoesNotHideTheSleep() {
        XCTAssertEqual(locks((10, 0, 2), (3, 61, 0)), [false, true])
        XCTAssertEqual(locks((10, 0, 2), (3, 40, 0), (10, 0, 1)), [false, false, false])
    }

    func testTheTimeBeforeTheSleepCounts() {
        XCTAssertEqual(locks(idle: 40, (5, 0, 45), (0, 20, 0)), [false, true])
        XCTAssertEqual(locks(idle: 40, (5, 0, 1), (0, 20, 0)), [false, false])
    }

    func testShortSleepsWithNobodyBetweenThemAddUp() {
        XCTAssertEqual(locks((1, 25, 1), (1, 25, 2), (1, 25, 3)), [false, false, true])
        XCTAssertEqual(locks((1, 25, 1), (10, 0, 1), (1, 25, 2), (10, 0, 1), (1, 25, 2)), [false, false, false, false, false])
    }

    func testASystemWhoseIdleTimeCountsSleepCountsItOnce() {
        XCTAssertEqual(locks((1, 40, 41), (10, 0, 51), (11, 0, 62)), [false, false, true])
    }

    func testTheLockIsNotTakenBackByTheNextCheck() {
        XCTAssertEqual(locks((1, 90, 0), (0.1, 0, 0), (10, 0, 1)), [true, true, true])
    }

    func testAPersonAtTheComputerIsNotLockedOut() {
        XCTAssertEqual(locks((10, 0, 9), (10, 0, 9), (50, 0, 0), (59, 0, 59), (10, 0, 0), (300, 0, 5)), Array(repeating: false, count: 6))
    }
}
