import XCTest
@testable import HarnessCore

final class DictationGestureTests: XCTestCase {
    private let base: UInt64 = 60_000_000_000
    private let option = ShortcutFlags.option
    private let shift = ShortcutFlags.shift
    private let fn = ShortcutFlags.function
    private let rightCommand = ShortcutFlags.command | ShortcutFlags.rightCommand

    private func ms(_ value: UInt64) -> UInt64 {
        base + value * DictationClock.millisecond
    }

    private var shiftSpace: ShortcutBinding {
        ShortcutBinding(modifiers: ShortcutModifiers(shift: .either), keyCode: 49, keyLabel: "Space")
    }

    private var rightCommandOnly: ShortcutBinding {
        ShortcutBinding(modifiers: ShortcutModifiers(command: .right))
    }

    private var rightCommandSpace: ShortcutBinding {
        ShortcutBinding(modifiers: ShortcutModifiers(command: .right), keyCode: 49, keyLabel: "Space")
    }

    private var fnOnly: ShortcutBinding {
        ShortcutBinding(modifiers: ShortcutModifiers(fn: true))
    }

    private func gesture(_ binding: ShortcutBinding = .option, mode: DictationShortcutMode = .holdOrDoubleTap, cancel: ShortcutBinding? = .cancelDefault) -> DictationGesture {
        DictationGesture(configuration: DictationGesture.Configuration(binding: binding, mode: mode, cancel: cancel))
    }

    private func shiftSpaceKey(_ down: Bool) -> DictationInput {
        .key(code: 49, down: down, flags: shift)
    }

    private func escape(_ down: Bool, flags: UInt64 = 0) -> DictationInput {
        .key(code: 53, down: down, flags: flags)
    }

    private func edges(_ binding: ShortcutBinding, flags: UInt64) -> (press: DictationInput, release: DictationInput) {
        guard let code = binding.keyCode else {
            return (.flags(flags), .flags(0))
        }
        return (.key(code: code, down: true, flags: flags), .key(code: code, down: false, flags: flags))
    }

    func testDoubleTapLocksForModifierAndKeyBindings() {
        for (binding, flags) in [(ShortcutBinding.option, option), (rightCommandOnly, rightCommand), (fnOnly, fn), (rightCommandSpace, rightCommand)] {
            var hotkey = gesture(binding)
            let (press, release) = edges(binding, flags: flags)
            let actions = [
                hotkey.process(press, at: ms(0)),
                hotkey.process(release, at: ms(80)),
                hotkey.process(press, at: ms(180)),
                hotkey.process(release, at: ms(260)),
                hotkey.process(press, at: ms(1_000)),
                hotkey.process(release, at: ms(1_080))
            ]
            XCTAssertEqual(actions, [.start, .finish, .start, nil, .finish, nil], binding.display)
            XCTAssertFalse(hotkey.isRecording)
            XCTAssertFalse(DictationGesture.keepsClip(pressedAt: ms(0), releasedAt: ms(80)))
            XCTAssertTrue(DictationGesture.keepsClip(pressedAt: ms(180), releasedAt: ms(1_000)))
        }
    }

    func testHoldAndDoubleTapBoundariesAreMilliseconds() {
        for duration: UInt64 in [299, 300, 301] {
            XCTAssertEqual(DictationGesture.keepsClip(pressedAt: ms(0), releasedAt: ms(duration)), duration >= 300)
            var hotkey = gesture()
            _ = hotkey.process(.flags(option), at: ms(0))
            _ = hotkey.process(.flags(0), at: ms(80))
            _ = hotkey.process(.flags(option), at: ms(180))
            _ = hotkey.process(.flags(0), at: ms(80 + duration))
            XCTAssertEqual(hotkey.isRecording, duration < 300, "\(duration) ms")
        }
        XCTAssertFalse(DictationGesture.keepsClip(pressedAt: ms(10), releasedAt: ms(0)))
    }

    func testToggleModeStartsOnAPressAndFinishesOnTheNext() {
        for (binding, flags) in [(ShortcutBinding.option, option), (fnOnly, fn), (rightCommandSpace, rightCommand)] {
            var hotkey = gesture(binding, mode: .tap)
            let (press, release) = edges(binding, flags: flags)
            XCTAssertEqual(hotkey.process(press, at: ms(0)), .start)
            XCTAssertNil(hotkey.process(release, at: ms(80)))
            XCTAssertTrue(hotkey.isRecording)
            XCTAssertEqual(hotkey.process(press, at: ms(3_000)), .finish)
            XCTAssertNil(hotkey.process(release, at: ms(3_080)))
            XCTAssertFalse(hotkey.isRecording)
        }
    }

    func testDoubleTapOnlyWaitsForTwoCompleteKeyChordTaps() {
        var hotkey = gesture(shiftSpace, mode: .doubleTap)
        XCTAssertNil(hotkey.process(shiftSpaceKey(true), at: ms(0)))
        XCTAssertFalse(hotkey.isRecording)
        XCTAssertNil(hotkey.process(shiftSpaceKey(false), at: ms(50)))
        XCTAssertNil(hotkey.process(shiftSpaceKey(true), at: ms(150)))
        XCTAssertEqual(hotkey.process(shiftSpaceKey(false), at: ms(200)), .start)
        XCTAssertTrue(hotkey.isRecording)
        XCTAssertEqual(hotkey.process(shiftSpaceKey(true), at: ms(1_000)), .finish)
    }

    func testDoubleTapOnlyNeedsAKeyAndFallsBackToHoldOrDoubleTap() {
        var hotkey = gesture(.option, mode: .doubleTap)
        XCTAssertEqual(hotkey.process(.flags(option), at: ms(0)), .start)
    }

    func testHeldModifierOnlyShortcutPlusAnyKeyDiscardsAfterTheHoldThreshold() {
        for chord: UInt64 in [300, 450, 2_000] {
            for (key, hidden) in [(UInt16(18), true), (19, true), (20, true), (49, true), (18, false)] {
                var hotkey = gesture()
                _ = hotkey.process(.flags(option), at: ms(0))
                let event: DictationInput = hidden ? .physicalKeyDown(code: key) : .key(code: key, down: true, flags: option)
                XCTAssertEqual(hotkey.process(event, at: ms(chord)), .discard(hidden ? .hidKey : .key), "key \(key) hidden \(hidden) at \(chord) ms")
                if !hidden {
                    _ = hotkey.process(.key(code: key, down: false, flags: option), at: ms(chord))
                }
                XCTAssertNil(hotkey.process(.flags(0), at: ms(chord + 50)))
                XCTAssertFalse(hotkey.isRecording)
            }
        }
        var toggled = gesture(mode: .tap)
        _ = toggled.process(.flags(option), at: ms(0))
        XCTAssertNil(toggled.process(.physicalKeyDown(code: 18), at: ms(500)))
        XCTAssertTrue(toggled.isRecording)
        var keyed = gesture(shiftSpace)
        _ = keyed.process(shiftSpaceKey(true), at: ms(0))
        XCTAssertNil(keyed.process(.key(code: 0, down: true, flags: shift), at: ms(500)))
        XCTAssertTrue(keyed.isRecording)
    }

    func testEscapeNeverEndsAHeldCapture() {
        var hotkey = gesture()
        XCTAssertEqual(hotkey.process(.flags(option), at: ms(0)), .start)
        for at in [ms(0), ms(300_000)] {
            for down in [true, false] {
                XCTAssertNil(hotkey.process(escape(down, flags: option), at: at))
            }
            XCTAssertTrue(hotkey.isRecording)
        }
        XCTAssertEqual(hotkey.process(.flags(0), at: ms(301_000)), .finish)
    }

    func testTheCancelShortcutDiscardsOnlyAToggledRecording() {
        var hotkey = gesture(shiftSpace, mode: .tap)
        XCTAssertNil(hotkey.process(escape(true), at: ms(0)))
        XCTAssertNil(hotkey.process(escape(false), at: ms(20)))
        XCTAssertEqual(hotkey.process(shiftSpaceKey(true), at: ms(100)), .start)
        XCTAssertNil(hotkey.process(shiftSpaceKey(false), at: ms(160)))
        XCTAssertTrue(hotkey.isLocked)
        XCTAssertEqual(hotkey.process(escape(true), at: ms(1_000)), .cancelShortcut)
        XCTAssertFalse(hotkey.isRecording)
        XCTAssertNil(hotkey.process(escape(false), at: ms(1_050)))
        XCTAssertNil(hotkey.process(.flags(0), at: ms(1_060)))
        XCTAssertEqual(hotkey.process(shiftSpaceKey(true), at: ms(2_000)), .start)

        var held = gesture(shiftSpace, mode: .tap)
        _ = held.process(shiftSpaceKey(true), at: ms(0))
        XCTAssertEqual(held.process(escape(true), at: ms(500)), .cancelShortcut)

        var hold = gesture(mode: .holdOrDoubleTap, cancel: .cancelDefault)
        _ = hold.process(.flags(option), at: ms(0))
        XCTAssertNil(hold.process(escape(true, flags: option), at: ms(500)))
        XCTAssertTrue(hold.isRecording)
    }

    func testKeyChordStartsOnKeyDownAndFinishesOnKeyUp() {
        var hotkey = gesture(shiftSpace)
        XCTAssertEqual(hotkey.process(shiftSpaceKey(true), at: ms(0)), .start)
        XCTAssertEqual(hotkey.process(shiftSpaceKey(false), at: ms(1_000)), .finish)
    }

    func testKeyChordDoubleTapLocksUntilTheChordIsPressedAgain() {
        var hotkey = gesture(shiftSpace)
        XCTAssertEqual(hotkey.process(shiftSpaceKey(true), at: ms(0)), .start)
        XCTAssertEqual(hotkey.process(shiftSpaceKey(false), at: ms(70)), .finish)
        XCTAssertEqual(hotkey.process(shiftSpaceKey(true), at: ms(150)), .start)
        XCTAssertNil(hotkey.process(shiftSpaceKey(false), at: ms(230)))
        XCTAssertTrue(hotkey.isRecording)
        XCTAssertEqual(hotkey.process(shiftSpaceKey(true), at: ms(1_000)), .finish)
    }

    func testFunctionKeysMatchDespiteTheFnFlagMacOSAdds() {
        let bare = ShortcutBinding(keyCode: 107, keyLabel: "F14")
        let command = ShortcutBinding(modifiers: ShortcutModifiers(command: .either), keyCode: 107, keyLabel: "F14")
        for (binding, held) in [(bare, UInt64(0)), (command, ShortcutFlags.command)] {
            let flags = held | fn
            XCTAssertTrue(binding.matchesKeyPress(code: 107, flags: flags))
            XCTAssertFalse(binding.matchesKeyPress(code: 107, flags: held | shift | fn))
            var hotkey = gesture(binding, mode: .hold)
            if held != 0 {
                XCTAssertNil(hotkey.process(.flags(held), at: ms(0)))
            }
            XCTAssertEqual(hotkey.process(.key(code: 107, down: true, flags: flags), at: ms(10)), .start)
            XCTAssertNil(hotkey.process(.key(code: 107, down: true, flags: flags), at: ms(100)))
            XCTAssertEqual(hotkey.process(.key(code: 107, down: false, flags: flags), at: ms(1_000)), .finish)
        }
    }

    func testAHeldModifierOnlyShortcutBreaksTheChordOnceAfterTheHoldThreshold() {
        var hotkey = gesture()
        for press in [0, 5_000] as [UInt64] {
            XCTAssertEqual(hotkey.process(.flags(option), at: ms(press)), .start)
            XCTAssertEqual(hotkey.chordBreakDeadline, ms(press + 300))
            XCTAssertFalse(hotkey.takeChordBreak(at: ms(press + 299)))
            XCTAssertTrue(hotkey.takeChordBreak(at: ms(press + 300)))
            XCTAssertFalse(hotkey.takeChordBreak(at: ms(press + 2_000)))
            XCTAssertEqual(hotkey.process(.flags(0), at: ms(press + 3_000)), .finish)
            XCTAssertFalse(hotkey.takeChordBreak(at: ms(press + 4_000)))
        }
    }

    func testShortTapsChordsAndOtherBindingsNeverBreakTheChord() {
        let later = ms(1_000)
        var tap = gesture()
        _ = tap.process(.flags(option), at: ms(0))
        _ = tap.process(.flags(0), at: ms(200))
        XCTAssertFalse(tap.takeChordBreak(at: later))

        let chords: [(DictationInput, DictationDiscardCause)] = [
            (.key(code: 0, down: true, flags: option), .key),
            (.physicalKeyDown(code: 18), .hidKey),
            (.mouseDown, .mouse),
            (.flags(option | shift), .extraModifier)
        ]
        for (chord, cause) in chords {
            var hotkey = gesture()
            _ = hotkey.process(.flags(option), at: ms(0))
            XCTAssertEqual(hotkey.process(chord, at: ms(100)), .discard(cause))
            XCTAssertFalse(hotkey.takeChordBreak(at: later), cause.rawValue)
        }

        var heldKey = gesture()
        _ = heldKey.process(.flags(option), at: ms(0))
        _ = heldKey.process(.key(code: 0, down: true, flags: option), at: ms(400))
        XCTAssertFalse(heldKey.takeChordBreak(at: later))

        var keyed = gesture(shiftSpace)
        XCTAssertEqual(keyed.process(shiftSpaceKey(true), at: ms(0)), .start)
        var globe = gesture(fnOnly)
        XCTAssertEqual(globe.process(.flags(fn), at: ms(0)), .start)
        XCTAssertFalse(keyed.takeChordBreak(at: later))
        XCTAssertFalse(globe.takeChordBreak(at: later))

        var suspended = gesture()
        _ = suspended.process(.flags(option), at: ms(0))
        XCTAssertEqual(suspended.suspend(at: ms(10)), .cancel)
        XCTAssertFalse(suspended.takeChordBreak(at: later))
    }

    func testLockedAndToggleCapturesBreakTheChordOnlyForPressesTheyOwn() {
        var locked = gesture()
        _ = locked.process(.flags(option), at: ms(0))
        _ = locked.process(.flags(0), at: ms(100))
        _ = locked.process(.flags(option), at: ms(200))
        _ = locked.process(.flags(0), at: ms(300))
        XCTAssertTrue(locked.isLocked)
        XCTAssertFalse(locked.takeChordBreak(at: ms(2_000)))
        XCTAssertEqual(locked.process(.flags(option), at: ms(3_000)), .finish)
        XCTAssertTrue(locked.takeChordBreak(at: ms(3_000)))
        XCTAssertFalse(locked.takeChordBreak(at: ms(3_050)))

        var programmatic = gesture()
        XCTAssertTrue(programmatic.lock())
        _ = programmatic.process(.flags(option), at: ms(1_000))
        _ = programmatic.process(.flags(0), at: ms(1_060))
        XCTAssertFalse(programmatic.takeChordBreak(at: ms(1_060)))

        var toggle = gesture(mode: .tap)
        _ = toggle.process(.flags(option), at: ms(0))
        XCTAssertFalse(toggle.takeChordBreak(at: ms(0)))
        XCTAssertFalse(toggle.takeChordBreak(at: ms(39)))
        XCTAssertTrue(toggle.takeChordBreak(at: ms(40)))
        _ = toggle.process(.flags(0), at: ms(80))
        XCTAssertTrue(toggle.isLocked)
        XCTAssertFalse(toggle.takeChordBreak(at: ms(1_000)))
        _ = toggle.process(.flags(option), at: ms(2_000))
        XCTAssertTrue(toggle.takeChordBreak(at: ms(2_000)))

        var chord = gesture(mode: .tap)
        _ = chord.process(.flags(option), at: ms(0))
        XCTAssertEqual(chord.process(.flags(option | shift), at: ms(20)), .discard(.extraModifier))
        XCTAssertFalse(chord.takeChordBreak(at: ms(1_000)))
        XCTAssertTrue(chord.chordBreakApplies(physicalFlags: option) && !chord.chordBreakApplies(physicalFlags: option | shift))
    }

    func testABindingHeldAtStartupWaitsInDirtyForARelease() {
        var hotkey = DictationGesture(configuration: DictationGesture.Configuration(), triggerHeld: true)
        XCTAssertEqual(hotkey.state, .dirty)
        XCTAssertNil(hotkey.process(.flags(option), at: ms(0)))
        XCTAssertFalse(hotkey.isRecording)
        XCTAssertNil(hotkey.process(.flags(0), at: ms(500)))
        XCTAssertEqual(hotkey.process(.flags(option), at: ms(1_000)), .start)
    }

    func testADisabledTapCancelsARecordingAndWaitsForNeutral() {
        var hotkey = gesture()
        _ = hotkey.process(.flags(option), at: ms(0))
        XCTAssertEqual(hotkey.process(.tapDisabled, at: ms(500)), .cancel)
        XCTAssertEqual(hotkey.state, .dirty)
        XCTAssertNil(hotkey.process(.tapDisabled, at: ms(600)))
        XCTAssertNil(hotkey.process(.flags(0), at: ms(700)))
        XCTAssertEqual(hotkey.process(.flags(option), at: ms(2_000)), .start)
    }

    func testBindingAndModeChangesWaitUntilTheMachineIsIdle() {
        var hotkey = gesture()
        XCTAssertEqual(hotkey.process(.flags(option), at: ms(0)), .start)
        hotkey.apply(DictationGesture.Configuration(binding: shiftSpace, mode: .tap))
        XCTAssertTrue(hotkey.hasPendingConfiguration)
        XCTAssertEqual(hotkey.configuration.binding, .option)
        XCTAssertEqual(hotkey.process(.flags(0), at: ms(1_000)), .finish)
        XCTAssertFalse(hotkey.hasPendingConfiguration)
        XCTAssertEqual(hotkey.configuration.binding, shiftSpace)
        XCTAssertNil(hotkey.process(.flags(option), at: ms(2_000)))
        XCTAssertNil(hotkey.process(.flags(0), at: ms(2_100)))
        XCTAssertEqual(hotkey.process(shiftSpaceKey(true), at: ms(3_000)), .start)
        XCTAssertNil(hotkey.process(shiftSpaceKey(false), at: ms(3_100)))
        XCTAssertTrue(hotkey.isLocked)
    }

    func testBothSidesMustGoDownWithinEightyMilliseconds() {
        let both = ShortcutBinding(modifiers: ShortcutModifiers(option: .both))
        let left = option | ShortcutFlags.leftOption
        let bothDown = left | ShortcutFlags.rightOption
        var together = gesture(both)
        XCTAssertNil(together.process(.flags(left), at: ms(0)))
        XCTAssertEqual(together.process(.flags(bothDown), at: ms(80)), .start)
        var apart = gesture(both)
        XCTAssertNil(apart.process(.flags(left), at: ms(0)))
        XCTAssertNil(apart.process(.flags(bothDown), at: ms(81)))
        XCTAssertFalse(apart.isRecording)
    }

    func testTheMenuStopEndsALockWithoutASecondFinish() {
        var hotkey = gesture()
        XCTAssertTrue(hotkey.lock())
        XCTAssertTrue(hotkey.stopRecording())
        XCTAssertFalse(hotkey.isRecording)
        XCTAssertEqual(hotkey.process(.flags(option), at: ms(1_000)), .start)
        XCTAssertTrue(hotkey.stopRecording())
        XCTAssertEqual(hotkey.state, .dirty)
        XCTAssertNil(hotkey.process(.flags(0), at: ms(1_500)))
        XCTAssertFalse(hotkey.stopRecording())
        XCTAssertEqual(hotkey.process(.flags(option), at: ms(3_000)), .start)
    }

    func testStaleKeysRecoverAfterANeutralWindowAndALockStaysLocked() {
        var hotkey = gesture()
        _ = hotkey.process(.flags(option), at: ms(0))
        _ = hotkey.process(.flags(0), at: ms(100))
        _ = hotkey.process(.flags(option), at: ms(200))
        _ = hotkey.process(.flags(0), at: ms(260))
        XCTAssertTrue(hotkey.isLocked)
        _ = hotkey.process(.flags(ShortcutFlags.command), at: ms(1_000))
        _ = hotkey.process(.key(code: 48, down: true, flags: ShortcutFlags.command), at: ms(1_050))
        _ = hotkey.process(.flags(0), at: ms(1_100))
        XCTAssertTrue(hotkey.needsStaleKeyPoll)
        hotkey.recoverStaleKeys(now: { self.ms(1_200) }, flags: { 0 }, keyDown: { _ in false })
        XCTAssertTrue(hotkey.needsStaleKeyPoll)
        hotkey.recoverStaleKeys(now: { self.ms(1_300) }, flags: { 0 }, keyDown: { _ in false })
        XCTAssertFalse(hotkey.needsStaleKeyPoll)
        XCTAssertTrue(hotkey.isLocked)
        XCTAssertEqual(hotkey.process(.flags(option), at: ms(2_000)), .finish)
    }
}
