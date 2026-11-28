import CoreGraphics
import XCTest
@testable import HarnessCore

final class DictationEventTapTests: XCTestCase {
    private let option = ShortcutFlags.option
    private let shift = ShortcutFlags.shift

    private final class Recorder {
        var inputs: [(DictationInput, UInt64)] = []
        var posted: [CGEvent] = []
    }

    private func environment(_ recorder: Recorder, now: UInt64 = 60_000_000_000, flags: UInt64 = 0, agentPID: pid_t = 777) -> DictationTapEnvironment {
        DictationTapEnvironment(
            now: { now },
            flagsState: { _ in flags },
            keyState: { _, _ in false },
            post: { recorder.posted.append($0) },
            isTrusted: { false },
            processPath: { $0 == agentPID ? "/Apps/Dictator.app/Contents/MacOS/agent-desktop" : "/usr/bin/other" },
            helperDirectory: "/Apps/Dictator.app/Contents/MacOS"
        )
    }

    private func tap(_ recorder: Recorder, bindings: [ShortcutBinding] = [.option], running: Bool = true) -> DictationEventTap {
        let tap = DictationEventTap(environment: environment(recorder)) { recorder.inputs.append(($0, $1)) }
        tap.update {
            $0.bindings = bindings
            $0.cancel = .cancelDefault
            $0.listenerRunning = running
        }
        return tap
    }

    private func event(_ type: CGEventType, code: UInt16 = 0, flags: UInt64 = 0, timestamp: UInt64 = 60_000_000_000, marked: Bool = false, pid: pid_t = 0) -> CGEvent {
        let event = CGEvent(source: nil)!
        event.type = type
        event.flags = CGEventFlags(rawValue: flags)
        event.timestamp = timestamp
        event.setIntegerValueField(.keyboardEventKeycode, value: Int64(code))
        if marked {
            event.setIntegerValueField(.eventSourceUserData, value: DictationEventTap.marker)
        }
        if pid != 0 {
            event.setIntegerValueField(.eventSourceUnixProcessID, value: Int64(pid))
        }
        return event
    }

    private func swallowed(_ tap: DictationEventTap, _ kind: DictationTapKind, _ event: CGEvent) -> Bool {
        tap.handle(kind: kind, type: event.type, event: event) == nil
    }

    func testMarkedChordBreakerNeverReachesTheShortcutMachinesOrTheApp() {
        for (code, marked) in [(DictationEventTap.chordBreakerKeyCode, true), (DictationEventTap.chordBreakerKeyCode, false), (UInt16(9), true)] {
            let recorder = Recorder()
            let tap = tap(recorder)
            for type in [CGEventType.keyDown, .keyUp] {
                let key = event(type, code: code, flags: option, marked: marked)
                XCTAssertEqual(swallowed(tap, .key, key), marked && code == DictationEventTap.chordBreakerKeyCode)
                if type == .keyDown {
                    XCTAssertFalse(swallowed(tap, .hid, key))
                }
            }
            XCTAssertEqual(recorder.inputs.count, marked ? 0 : 3, "code \(code) marked \(marked)")
        }
    }

    func testChordBreakerEventsCarryTheMarkerAndTheHeldFlags() {
        let events = DictationEventTap.chordBreakerEvents(flags: option)
        XCTAssertEqual(events.map { DictationEventTap.keyCode($0) }, [0x44, 0x44])
        XCTAssertEqual(events.map(\.type), [.keyDown, .keyUp])
        XCTAssertTrue(events.allSatisfy { $0.getIntegerValueField(.eventSourceUserData) == DictationEventTap.marker && $0.flags.rawValue & option != 0 })
    }

    func testModifierOnlyShortcutsPassThroughAfterDelivery() {
        for binding in [ShortcutBinding.option, ShortcutBinding(modifiers: ShortcutModifiers(fn: true))] {
            let recorder = Recorder()
            let tap = tap(recorder, bindings: [binding])
            let flags = binding.modifiers.fn ? ShortcutFlags.function : option
            XCTAssertFalse(swallowed(tap, .flags, event(.flagsChanged, flags: flags)))
            XCTAssertFalse(swallowed(tap, .flags, event(.flagsChanged)))
            XCTAssertFalse(swallowed(tap, .key, event(.keyDown, code: 47, flags: flags)))
            XCTAssertFalse(swallowed(tap, .key, event(.keyUp, code: 47, flags: flags)))
            XCTAssertEqual(recorder.inputs.first?.0, .flags(flags))
            XCTAssertEqual(recorder.inputs.first?.1, 60_000_000_000)
        }
    }

    func testKeyChordDownRepeatsAndUpAreSwallowedWhileModifiersPass() {
        let recorder = Recorder()
        let shiftSpace = ShortcutBinding(modifiers: ShortcutModifiers(shift: .either), keyCode: 49, keyLabel: "Space")
        let tap = tap(recorder, bindings: [shiftSpace])
        XCTAssertFalse(swallowed(tap, .flags, event(.flagsChanged, flags: shift)))
        XCTAssertTrue(swallowed(tap, .key, event(.keyDown, code: 49, flags: shift)))
        XCTAssertTrue(swallowed(tap, .key, event(.keyDown, code: 49, flags: shift)))
        XCTAssertTrue(swallowed(tap, .key, event(.keyUp, code: 49, flags: 0)))
        XCTAssertFalse(swallowed(tap, .key, event(.keyDown, code: 49, flags: 0)))
        XCTAssertEqual(tap.inputRevision, 1)
        let stopped = self.tap(Recorder(), bindings: [shiftSpace], running: false)
        XCTAssertFalse(swallowed(stopped, .key, event(.keyDown, code: 49, flags: shift)))
    }

    func testEscapeIsSuppressedOnlyWhileTheCancelIsTaken() {
        let recorder = Recorder()
        let tap = tap(recorder)
        let down = event(.keyDown, code: 53)
        let up = event(.keyUp, code: 53)
        XCTAssertFalse(swallowed(tap, .key, down))
        XCTAssertFalse(swallowed(tap, .key, up))
        tap.update {
            $0.takesCancel = true
            $0.listenerRunning = false
        }
        XCTAssertFalse(swallowed(tap, .key, down))
        XCTAssertFalse(swallowed(tap, .key, up))
        tap.update { $0.listenerRunning = true }
        XCTAssertTrue(swallowed(tap, .key, down))
        tap.update { $0.takesCancel = false }
        XCTAssertTrue(swallowed(tap, .key, down))
        XCTAssertTrue(swallowed(tap, .key, up))
        XCTAssertFalse(swallowed(tap, .key, down))
    }

    func testAgentDesktopKeysAndTheRecorderPassWithoutReachingTheGesture() {
        let recorder = Recorder()
        let tap = tap(recorder, bindings: [ShortcutBinding(modifiers: ShortcutModifiers(shift: .either), keyCode: 49, keyLabel: "Space")])
        XCTAssertFalse(swallowed(tap, .key, event(.keyDown, code: 49, flags: shift, pid: 777)))
        XCTAssertFalse(swallowed(tap, .flags, event(.flagsChanged, flags: shift, pid: 777)))
        XCTAssertTrue(recorder.inputs.isEmpty)
        XCTAssertTrue(swallowed(tap, .key, event(.keyDown, code: 49, flags: shift, pid: 778)))
        XCTAssertEqual(recorder.inputs.count, 1)
        tap.update { $0.recorderActive = true }
        XCTAssertFalse(swallowed(tap, .key, event(.keyUp, code: 49, flags: shift)))
        XCTAssertFalse(swallowed(tap, .key, event(.keyDown, code: 49, flags: shift)))
        XCTAssertEqual(recorder.inputs.count, 1)
    }

    func testDisabledTapsReportAnInterruptionAndHIDEvidenceSkipsEscapeAndShortcuts() {
        let recorder = Recorder()
        let tap = tap(recorder)
        XCTAssertFalse(swallowed(tap, .key, event(.tapDisabledByTimeout)))
        XCTAssertFalse(swallowed(tap, .hid, event(.tapDisabledByUserInput)))
        XCTAssertEqual(recorder.inputs.map(\.0), [.tapDisabled])
        recorder.inputs.removeAll()
        XCTAssertFalse(swallowed(tap, .hid, event(.keyDown, code: 53, flags: option)))
        XCTAssertFalse(swallowed(tap, .hid, event(.keyDown, code: 18, flags: option, timestamp: 59_990_000_000)))
        XCTAssertEqual(recorder.inputs.map(\.0), [.physicalKeyDown(code: 18)])
        XCTAssertTrue(DictationEventTap.isChordEvidence(code: 18, flags: option, bindings: [.option]))
        XCTAssertFalse(DictationEventTap.isChordEvidence(code: 179, flags: ShortcutFlags.function, bindings: [ShortcutBinding(modifiers: ShortcutModifiers(fn: true))]))
        let optionSpace = ShortcutBinding(modifiers: ShortcutModifiers(option: .either), keyCode: 49, keyLabel: "Space")
        XCTAssertFalse(DictationEventTap.isChordEvidence(code: 49, flags: option, bindings: [optionSpace]))
        XCTAssertTrue(DictationEventTap.isChordEvidence(code: 49, flags: option | shift, bindings: [optionSpace]))
    }

    func testHIDTimestampsAcceptMachTicksOrNanoseconds() {
        let now: UInt64 = 120_000_000_000
        let earlier = now - 8 * DictationClock.millisecond
        XCTAssertEqual(DictationClock.hidInstant(raw: DictationClock.machTicks(nanoseconds: earlier), now: now).clock, .machTicks)
        XCTAssertLessThan(now - DictationClock.hidInstant(raw: DictationClock.machTicks(nanoseconds: earlier), now: now).at, 9 * DictationClock.millisecond)
        XCTAssertEqual(DictationClock.hidInstant(raw: earlier, now: now).at, earlier)
        XCTAssertEqual(DictationClock.hidInstant(raw: 1, now: now).clock, .arrival)
        XCTAssertEqual(DictationClock.hidInstant(raw: UInt64.max, now: now).at, now)
    }

    func testTheListenerStartsAndPostsTheChordBreakerAfterTheHoldThreshold() {
        let recorder = Recorder()
        let started = DictationClock.now()
        var actions: [DictationGestureAction] = []
        let environment = DictationTapEnvironment(
            now: DictationClock.now,
            flagsState: { _ in ShortcutFlags.option },
            keyState: { _, _ in false },
            post: { recorder.posted.append($0) },
            isTrusted: { false },
            processPath: { _ in nil },
            helperDirectory: nil
        )
        let listener = DictationShortcutListener(configuration: DictationGesture.Configuration(), environment: environment) { action, _ in
            actions.append(action)
        }
        XCTAssertEqual(listener.tap.snapshot.bindings, [.option])
        listener.queue.sync {
            listener.receive(.flags(ShortcutFlags.option), at: started)
        }
        let posted = expectation(description: "chord breaker")
        listener.queue.asyncAfter(deadline: DictationClock.dispatchTime(started + 400 * DictationClock.millisecond)) {
            posted.fulfill()
        }
        wait(for: [posted], timeout: 2)
        listener.queue.sync {
            XCTAssertEqual(actions, [.start])
            XCTAssertEqual(recorder.posted.map { DictationEventTap.keyCode($0) }, [0x44, 0x44])
            listener.receive(.flags(0), at: DictationClock.now())
            XCTAssertEqual(actions, [.start, .finish])
        }
    }
}
