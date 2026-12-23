import Foundation
import PlatformServices
import PlatformWindows
import XCTest

final class WindowsGlobalShortcutsTests: XCTestCase {
    private final class FakeHost: WindowsHookHost {
        var refuses = false, down: Set<UInt32> = [], scanCodes: [UInt32: UInt32] = [:]
        var installed = 0, removed = 0, receivers: [(WindowsHookEvent) -> Void] = []

        func installHooks(_ receive: @escaping (WindowsHookEvent) -> Void) -> PlatformObservation? {
            guard !refuses else { return nil }
            installed += 1
            receivers.append(receive)
            return PlatformBlockObservation { [weak self] in self?.removed += 1 }
        }

        func scanCode(forVirtualKey virtualKey: UInt32) -> UInt32 { scanCodes[virtualKey] ?? 0 }
        func isKeyDown(_ virtualKey: UInt32) -> Bool { down.contains(virtualKey) }
    }

    private let host = FakeHost()
    private var checks: [(delay: TimeInterval, action: () -> Void)] = []
    private var cancelledChecks = 0
    private var events: [PlatformShortcutEvent] = []
    private lazy var shortcuts = WindowsGlobalShortcuts(host: host, schedule: { [unowned self] delay, action in
        self.checks.append((delay, action))
        return PlatformBlockObservation { [weak self] in self?.cancelledChecks += 1 }
    }, onMain: { $0() })

    private func monitor() throws -> PlatformObservation {
        try XCTUnwrap(shortcuts.monitorShortcuts { [unowned self] in self.events.append($0) })
    }

    private func key(_ virtualKey: UInt32, _ scanCode: UInt32, up: Bool = false, extended: Bool = false) {
        if up { host.down.remove(virtualKey) } else { host.down.insert(virtualKey) }
        host.receivers.last?(.keyboard(virtualKey: virtualKey, scanCode: scanCode, flags: (up ? 0x80 : 0) | (extended ? 0x01 : 0)))
    }

    private func runCheck() {
        let last = checks.removeLast()
        last.action()
    }

    func testAKeyIsReportedOnceUntilItIsReleased() throws {
        let observation = try monitor()
        key(0x20, 0x39)
        key(0x20, 0x39)
        key(0x20, 0x39, up: true)
        key(0x20, 0x39, up: true)
        key(0x20, 0x39)
        XCTAssertEqual(events, [.keyDown(49, isRepeat: false), .keyDown(49, isRepeat: true), .keyUp(49), .keyDown(49, isRepeat: false)])
        observation.cancel()
    }

    func testKeysKeepTheirPositionOnTheKeyboard() throws {
        let observation = try monitor()
        let cases: [(UInt32, UInt32, Bool, UInt16)] = [
            (0x41, 0x1E, false, 0), (0x51, 0x1E, false, 0), (0x5A, 0x2C, false, 6), (0x70, 0x3B, false, 122), (0x7B, 0x58, false, 111),
            (0x26, 0x48, true, 126), (0x68, 0x48, false, 91), (0x26, 0x48, false, 91), (0x0D, 0x1C, false, 36), (0x0D, 0x1C, true, 76),
            (0x13, 0x45, false, 113), (0x90, 0x45, true, 71), (0x2C, 0x37, true, 105), (0x6A, 0x37, false, 67), (0x2E, 0x53, true, 117),
        ]
        for (virtualKey, scanCode, isExtended, expected) in cases {
            events = []
            key(virtualKey, scanCode, extended: isExtended)
            key(virtualKey, scanCode, up: true, extended: isExtended)
            XCTAssertEqual(events, [.keyDown(expected, isRepeat: false), .keyUp(expected)], "\(virtualKey) \(scanCode) \(isExtended)")
        }
        observation.cancel()
    }

    func testAKeyReleasedAsAnotherVirtualKeyIsTheSameKey() throws {
        let observation = try monitor()
        key(0x67, 0x47)
        key(0x24, 0x47, up: true)
        XCTAssertEqual(events, [.keyDown(89, isRepeat: false), .keyUp(89)])
        observation.cancel()
    }

    func testModifiersReportTheirSideAndEverythingHeld() throws {
        let observation = try monitor()
        let control = PlatformModifierFlags.control.rawValue, shift = PlatformModifierFlags.shift.rawValue
        key(0xA2, 0x1D)
        key(0xA2, 0x1D)
        key(0xA1, 0x36, extended: true)
        key(0xA2, 0x1D, up: true)
        key(0xA1, 0x36, up: true, extended: true)
        XCTAssertEqual(events, [.modifierChanged(keyCode: 59, flags: control, isPressed: true),
                                .modifierChanged(keyCode: 60, flags: control | shift, isPressed: true),
                                .modifierChanged(keyCode: 59, flags: shift, isPressed: false),
                                .modifierChanged(keyCode: 60, flags: 0, isPressed: false)])
        for (virtualKey, code) in [(0xA0, 56), (0xA3, 62), (0xA4, 58), (0xA5, 61), (0x5B, 55), (0x5C, 54), (0x14, 57)] as [(UInt32, UInt16)] {
            events = []
            key(virtualKey, 0)
            key(virtualKey, 0, up: true)
            guard case let .modifierChanged(keyCode, flags, isPressed: true)? = events.first else { return XCTFail("\(virtualKey)") }
            XCTAssertEqual(keyCode, code)
            XCTAssertNotEqual(flags, 0)
        }
        observation.cancel()
    }

    func testAltGrIsNotAlsoControlAndTypedTextIsNotAKey() throws {
        let observation = try monitor()
        key(0xA2, 0x21D)
        key(0xA5, 0x38, extended: true)
        key(0xE7, 0x1E)
        key(0xE7, 0x1E, up: true)
        key(0xA2, 0x21D, up: true)
        key(0xA5, 0x38, up: true, extended: true)
        XCTAssertEqual(events, [.modifierChanged(keyCode: 61, flags: PlatformModifierFlags.option.rawValue, isPressed: true),
                                .modifierChanged(keyCode: 61, flags: 0, isPressed: false)])
        observation.cancel()
    }

    func testKeysSentWithoutAScanCodeAreLookedUp() throws {
        let observation = try monitor()
        host.scanCodes = [0x7C: 0x64, 0x25: 0xE04B]
        key(0x7C, 0)
        key(0x25, 0)
        key(0xFF, 0)
        XCTAssertEqual(events, [.keyDown(105, isRepeat: false), .keyDown(123, isRepeat: false)])
        observation.cancel()
    }

    func testExtraMouseButtons() throws {
        let observation = try monitor()
        for (message, data) in [(0x201, 0), (0x207, 0), (0x208, 0), (0x20B, 1 << 16), (0x20C, 1 << 16), (0x20B, 2 << 16), (0x20B, 3 << 16), (0x20C, 2 << 16), (0x20A, 120 << 16)] as [(UInt32, UInt32)] {
            host.receivers.last?(.mouse(message: message, data: data))
        }
        XCTAssertEqual(events, [.mouseDown(2), .mouseUp(2), .mouseDown(3), .mouseUp(3), .mouseDown(4), .mouseUp(4)])
        observation.cancel()
    }

    func testAMissedReleaseEndsTheHoldAndInstallsTheHooksAgain() throws {
        let observation = try monitor()
        key(0x20, 0x39)
        XCTAssertEqual(checks.map(\.delay), [WindowsGlobalShortcuts.checkInterval])
        runCheck()
        runCheck()
        XCTAssertEqual(events, [.keyDown(49, isRepeat: false)])
        host.down = []
        runCheck()
        XCTAssertEqual(events, [.keyDown(49, isRepeat: false), .interrupted])
        XCTAssertEqual([host.installed, host.removed], [2, 1])
        XCTAssertTrue(checks.isEmpty)

        host.receivers[0](.keyboard(virtualKey: 0x20, scanCode: 0x39, flags: 0))
        XCTAssertEqual(events.count, 2)
        key(0x20, 0x39)
        XCTAssertEqual(events.last, .keyDown(49, isRepeat: false))
        XCTAssertEqual(checks.count, 1)
        observation.cancel()
    }

    func testAPressThatWindowsHasNotCountedYetIsNotInterrupted() throws {
        let observation = try monitor()
        key(0x20, 0x39)
        host.down = []
        runCheck()
        XCTAssertEqual(events, [.keyDown(49, isRepeat: false)])
        host.down = [0x20]
        runCheck()
        XCTAssertEqual(events, [.keyDown(49, isRepeat: false)])
        observation.cancel()
    }

    func testKeysStillHeldAfterAnInterruptionStayRepeats() throws {
        let observation = try monitor()
        key(0x20, 0x39)
        key(0x41, 0x1E)
        runCheck()
        host.down.remove(0x41)
        runCheck()
        key(0x20, 0x39)
        XCTAssertEqual(events, [.keyDown(49, isRepeat: false), .keyDown(0, isRepeat: false), .interrupted, .keyDown(49, isRepeat: true)])
        XCTAssertEqual(checks.count, 1)
        observation.cancel()
    }

    func testChecksStopWhenNothingIsHeld() throws {
        let observation = try monitor()
        key(0x20, 0x39)
        key(0x20, 0x39, up: true)
        runCheck()
        XCTAssertTrue(checks.isEmpty)
        XCTAssertEqual(host.installed, 1)
        observation.cancel()
    }

    func testMonitorsShareTheHooksAndTheLastOneRemovesThem() throws {
        let first = try monitor()
        var others: [PlatformShortcutEvent] = []
        var second = shortcuts.monitorShortcuts { others.append($0) }
        XCTAssertNotNil(second)
        XCTAssertEqual(host.installed, 1)
        key(0x20, 0x39)
        XCTAssertEqual(others, events)
        second = nil
        XCTAssertEqual(host.removed, 0)
        key(0x20, 0x39, up: true)
        XCTAssertEqual(others.count, 1)
        XCTAssertEqual(events.count, 2)
        key(0x20, 0x39)
        let pending = checks
        first.cancel()
        first.cancel()
        XCTAssertEqual(host.removed, 1)
        XCTAssertEqual(cancelledChecks, 1)
        key(0x41, 0x1E)
        pending.forEach { $0.action() }
        XCTAssertEqual(events.count, 3)

        let again = try monitor()
        XCTAssertEqual(host.installed, 2)
        key(0x20, 0x39)
        XCTAssertEqual(events.last, .keyDown(49, isRepeat: false))
        again.cancel()
    }

    func testAMonitorCanEndItselfAndRefusedHooksGiveNone() throws {
        var observation: PlatformObservation?
        var count = 0
        observation = shortcuts.monitorShortcuts { _ in
            count += 1
            observation?.cancel()
        }
        XCTAssertNotNil(observation)
        key(0x20, 0x39)
        key(0x20, 0x39, up: true)
        XCTAssertEqual([count, host.removed], [1, 1])
        host.refuses = true
        XCTAssertNil(shortcuts.monitorShortcuts { _ in })
        host.refuses = false
        try monitor().cancel()
        XCTAssertEqual(host.installed, 2)
    }

    func testAnEventOnItsWayIsDroppedAfterTheMonitorEnds() throws {
        var pending: [() -> Void] = []
        shortcuts = WindowsGlobalShortcuts(host: host, schedule: { _, _ in PlatformBlockObservation {} }, onMain: { pending.append($0) })
        let observation = try monitor()
        key(0x20, 0x39)
        XCTAssertEqual(pending.count, 1)
        observation.cancel()
        pending.forEach { $0() }
        XCTAssertTrue(events.isEmpty)
    }

    func testReleasingTheMonitorRemovesTheHooks() throws {
        var owner: WindowsGlobalShortcuts? = WindowsGlobalShortcuts(host: host, onMain: { $0() })
        let observation = try XCTUnwrap(owner?.monitorShortcuts { _ in })
        owner = nil
        XCTAssertEqual(host.removed, 1)
        observation.cancel()
        XCTAssertEqual(host.removed, 1)
    }
}
