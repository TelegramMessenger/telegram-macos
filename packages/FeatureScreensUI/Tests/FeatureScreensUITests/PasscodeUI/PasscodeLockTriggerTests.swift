import XCTest
import SwiftSignalKit
@testable import FeatureScreensUI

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
