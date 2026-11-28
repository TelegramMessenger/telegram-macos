import XCTest
@testable import HarnessCore

final class DictationSettingsTests: XCTestCase {
    private let option = ShortcutFlags.option
    private let command = ShortcutFlags.command
    private let shift = ShortcutFlags.shift
    private let fn = ShortcutFlags.function

    private func temporaryFile() -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("dictation-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("dictation.json")
    }

    func testDefaultsMatchTheSpec() {
        let settings = DictationSettings()
        XCTAssertFalse(settings.enabled)
        XCTAssertEqual(settings.shortcut, ShortcutBinding(modifiers: ShortcutModifiers(option: .either)))
        XCTAssertEqual(settings.mode, .holdOrDoubleTap)
        XCTAssertFalse(settings.tapOrHold)
        XCTAssertEqual(settings.cancel.keyCode, 53)
        XCTAssertTrue(settings.cancel.modifiers.isEmpty)
        XCTAssertEqual(settings.engine, .automatic)
        XCTAssertNil(settings.locale)
        XCTAssertEqual(settings.whisperLanguages, [])
        XCTAssertNil(settings.microphone)
        XCTAssertTrue(settings.avoidBluetoothMicrophone)
        XCTAssertTrue(settings.releaseMicrophoneWhileIdle, "the mic opens only when the shortcut starts a dictation")
        XCTAssertTrue(settings.sounds)
        XCTAssertEqual(settings.soundVolume, 0.5)
        XCTAssertEqual(settings.hudPosition, .top)
        XCTAssertEqual(settings.hudPlacement, .below)
        XCTAssertEqual(settings.processingLook, .flow)
        XCTAssertTrue(settings.restoreClipboard)
        XCTAssertFalse(settings.copyOnly)
        XCTAssertFalse(settings.onboarding.complete)
        XCTAssertEqual(HarnessPaths(root: URL(fileURLWithPath: "/tmp/h")).dictation.path, "/tmp/h/dictation.json")
    }

    func testSettingsRoundTripThroughAPrivateFile() throws {
        let url = temporaryFile()
        var settings = DictationSettings()
        settings.enabled = true
        settings.shortcut = ShortcutBinding(modifiers: ShortcutModifiers(option: .right, command: .both), keyCode: 49, keyLabel: "Space")
        settings.mode = .tap
        settings.engine = .whisper
        settings.locale = "en-GB"
        settings.whisperLanguages = ["ru", "en"]
        settings.soundVolume = 0.25
        settings.hudPlacement = .notch
        settings.processingLook = .sweep
        settings.onboarding.complete = true
        settings.onboarding.step = .tryIt
        settings.onboarding.relaunchAt = Date(timeIntervalSince1970: 1_800_000_000)
        settings.onboarding.designatedRequirement = "identifier \"org.telegram.agent-harness\""
        try settings.save(to: url)
        XCTAssertEqual(DictationSettings.load(from: url), settings)
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
    }

    func testOldAndOddFilesKeepTheirKnownValuesAndDefaultTheRest() throws {
        let url = temporaryFile()
        let json = """
        {"enabled": true, "shortcut": {"option": true, "command": "left", "keyCode": 49}, "mode": "someday", "soundVolume": 4, "sounds": "loud", "hudPosition": "bottom", "extra": 1}
        """
        try Data(json.utf8).write(to: url)
        let settings = DictationSettings.load(from: url)
        XCTAssertTrue(settings.enabled)
        XCTAssertEqual(settings.shortcut.modifiers, ShortcutModifiers(option: .either, command: .left))
        XCTAssertEqual(settings.shortcut.keyCode, 49)
        XCTAssertEqual(settings.shortcut.keyLabel, "")
        XCTAssertEqual(settings.mode, .holdOrDoubleTap)
        XCTAssertEqual(settings.soundVolume, 1)
        XCTAssertTrue(settings.sounds)
        XCTAssertEqual(settings.hudPosition, .bottom)
        XCTAssertEqual(settings.cancel, .cancelDefault)
        XCTAssertEqual(DictationSettings.load(from: url.deletingLastPathComponent().appendingPathComponent("missing.json")), DictationSettings())
    }

    func testTheOldAlwaysOnMicrophoneDefaultIsDroppedButANewChoiceIsKept() throws {
        let old = try JSONDecoder().decode(DictationSettings.self, from: Data(#"{"enabled": true, "releaseMicrophoneWhileIdle": false}"#.utf8))
        XCTAssertTrue(old.releaseMicrophoneWhileIdle, "files saved with the old default switch to the mic opening only for a dictation")
        var keepsReady = old
        keepsReady.releaseMicrophoneWhileIdle = false
        let saved = try JSONEncoder().encode(keepsReady)
        XCTAssertTrue(String(decoding: saved, as: UTF8.self).contains("microphoneOnlyWhileDictating"))
        XCTAssertFalse(try JSONDecoder().decode(DictationSettings.self, from: saved).releaseMicrophoneWhileIdle, "someone who turns the ready mic back on keeps it")
    }

    func testAnUnreadableFileIsQuarantinedAndStartsFromDefaults() throws {
        let url = temporaryFile()
        try Data("{not json".utf8).write(to: url)
        XCTAssertEqual(DictationSettings.load(from: url), DictationSettings())
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testModesMapToHexSwitchesAndCaptions() {
        XCTAssertEqual(DictationShortcutMode.holdOrDoubleTap.toggle, false)
        XCTAssertEqual(DictationShortcutMode.holdOrDoubleTap.doubleTapLock, true)
        XCTAssertEqual(DictationShortcutMode.holdOrDoubleTap.doubleTapOnly, false)
        XCTAssertEqual([DictationShortcutMode.hold.toggle, DictationShortcutMode.hold.doubleTapLock, DictationShortcutMode.hold.doubleTapOnly], [false, false, false])
        XCTAssertEqual([DictationShortcutMode.tap.toggle, DictationShortcutMode.tap.doubleTapLock, DictationShortcutMode.tap.doubleTapOnly], [true, true, false])
        XCTAssertEqual([DictationShortcutMode.doubleTap.toggle, DictationShortcutMode.doubleTap.doubleTapLock, DictationShortcutMode.doubleTap.doubleTapOnly], [false, true, true])
        XCTAssertEqual(DictationShortcutMode.hold.caption, "Hold to talk, let go to paste")
        XCTAssertEqual(DictationShortcutMode.doubleTap.unavailableReason(for: .option), "Needs a shortcut with a key, like ⌥Space")
        XCTAssertNil(DictationShortcutMode.doubleTap.unavailableReason(for: ShortcutBinding(modifiers: ShortcutModifiers(option: .either), keyCode: 49, keyLabel: "Space")))
        XCTAssertEqual(DictationShortcutMode.doubleTap.effective(for: .option), .holdOrDoubleTap)
    }

    func testSidesReadFromDeviceFlags() {
        XCTAssertEqual(ShortcutModifiers(flags: option | ShortcutFlags.leftOption).option, .left)
        XCTAssertEqual(ShortcutModifiers(flags: option | ShortcutFlags.rightOption).option, .right)
        XCTAssertEqual(ShortcutModifiers(flags: option | ShortcutFlags.leftOption | ShortcutFlags.rightOption).option, .both)
        XCTAssertEqual(ShortcutModifiers(flags: option).option, .either)
        XCTAssertNil(ShortcutModifiers(flags: 0x10000).option)
        XCTAssertEqual(ShortcutModifiers(flags: 0x10000 | option), ShortcutModifiers(option: .either))
    }

    func testExactAndRequiredModifiersRespectSides() {
        let either = ShortcutBinding.option
        let left = ShortcutBinding(modifiers: ShortcutModifiers(option: .left))
        let both = ShortcutBinding(modifiers: ShortcutModifiers(option: .both))
        let leftOption = option | ShortcutFlags.leftOption
        let rightOption = option | ShortcutFlags.rightOption
        let bothOptions = leftOption | ShortcutFlags.rightOption
        XCTAssertTrue(either.exactModifiers(leftOption))
        XCTAssertTrue(either.exactModifiers(bothOptions))
        XCTAssertTrue(either.exactModifiers(option))
        XCTAssertFalse(either.exactModifiers(option | shift))
        XCTAssertTrue(either.requiredModifiersDown(option | shift))
        XCTAssertTrue(left.exactModifiers(leftOption))
        XCTAssertFalse(left.exactModifiers(rightOption))
        XCTAssertFalse(left.exactModifiers(bothOptions))
        XCTAssertTrue(left.requiredModifiersDown(bothOptions))
        XCTAssertFalse(left.requiredModifiersDown(rightOption))
        XCTAssertTrue(both.exactModifiers(bothOptions))
        XCTAssertFalse(both.exactModifiers(leftOption))
        XCTAssertFalse(both.requiredModifiersDown(rightOption))
        XCTAssertFalse(either.exactModifiers(option | fn))
        XCTAssertTrue(ShortcutBinding(modifiers: ShortcutModifiers(fn: true)).exactModifiers(fn))
        XCTAssertEqual(both.bothSidesMasks.map(\.left), [ShortcutFlags.leftOption])
    }

    func testFunctionKeysDropTheImpliedFnFlagOnlyForThemselves() {
        let f14 = ShortcutBinding(keyCode: 107, keyLabel: "F14")
        let commandF14 = ShortcutBinding(modifiers: ShortcutModifiers(command: .either), keyCode: 107, keyLabel: "F14")
        XCTAssertTrue(f14.matchesKeyPress(code: 107, flags: fn))
        XCTAssertTrue(commandF14.matchesKeyPress(code: 107, flags: command | fn))
        XCTAssertFalse(commandF14.matchesKeyPress(code: 107, flags: command | shift | fn))
        let commandSpace = ShortcutBinding(modifiers: ShortcutModifiers(command: .either), keyCode: 49, keyLabel: "Space")
        XCTAssertFalse(commandSpace.matchesKeyPress(code: 49, flags: command | fn))
        XCTAssertTrue(commandSpace.matchesKeyPress(code: 49, flags: command))
        let fnF14 = ShortcutBinding(modifiers: ShortcutModifiers(fn: true), keyCode: 107, keyLabel: "F14")
        XCTAssertTrue(fnF14.matchesKeyPress(code: 107, flags: fn))
        XCTAssertFalse(fnF14.matchesKeyPress(code: 107, flags: 0))
        XCTAssertEqual(ShortcutKeys.reportingFunctionFlag.count, 30)
    }

    func testOverlapsFollowHexSideRules() {
        let either = ShortcutBinding.option
        let left = ShortcutBinding(modifiers: ShortcutModifiers(option: .left))
        let right = ShortcutBinding(modifiers: ShortcutModifiers(option: .right))
        let both = ShortcutBinding(modifiers: ShortcutModifiers(option: .both))
        XCTAssertTrue(either.overlaps(left))
        XCTAssertTrue(left.overlaps(either))
        XCTAssertFalse(left.overlaps(right))
        XCTAssertTrue(both.overlaps(either))
        XCTAssertTrue(both.overlaps(both))
        XCTAssertFalse(both.overlaps(left))
        let optionSpace = ShortcutBinding(modifiers: ShortcutModifiers(option: .either), keyCode: 49, keyLabel: "Space")
        XCTAssertFalse(optionSpace.overlaps(either))
        XCTAssertFalse(ShortcutBinding(modifiers: ShortcutModifiers(option: .either, fn: true)).overlaps(either))
        XCTAssertEqual(ShortcutValidation.error(for: left, role: .dictation, others: [either]), "Already in use")
        XCTAssertEqual(ShortcutValidation.error(for: ShortcutBinding(modifiers: ShortcutModifiers(control: .either)), role: .cancel, others: []), "Add a key")
        XCTAssertNil(ShortcutValidation.error(for: .cancelDefault, role: .cancel, others: [either]))
    }

    func testTheRecorderKeepsThePeakAndRecordsSidesLikeHex() {
        var capture = ShortcutCapture()
        XCTAssertEqual(capture.flagsChanged(option | ShortcutFlags.rightOption), .held(ShortcutModifiers(option: .right)))
        XCTAssertEqual(capture.flagsChanged(0), .captured(ShortcutBinding(modifiers: ShortcutModifiers(option: .right))))
        XCTAssertEqual(capture.flagsChanged(option | ShortcutFlags.leftOption), .held(ShortcutModifiers(option: .left)))
        XCTAssertEqual(capture.flagsChanged(option | ShortcutFlags.leftOption | ShortcutFlags.rightOption), .held(ShortcutModifiers(option: .both)))
        XCTAssertEqual(capture.flagsChanged(option | ShortcutFlags.rightOption), .held(ShortcutModifiers(option: .both)))
        XCTAssertEqual(capture.flagsChanged(0), .captured(ShortcutBinding(modifiers: ShortcutModifiers(option: .both))))
        XCTAssertEqual(capture.flagsChanged(option | ShortcutFlags.leftOption | command | ShortcutFlags.rightCommand), .held(ShortcutModifiers(option: .either, command: .either)))
        XCTAssertEqual(capture.flagsChanged(command | ShortcutFlags.rightCommand), .held(ShortcutModifiers(option: .either, command: .either)))
        XCTAssertEqual(capture.flagsChanged(0), .captured(ShortcutBinding(modifiers: ShortcutModifiers(option: .either, command: .either))))
        XCTAssertEqual(capture.flagsChanged(option | ShortcutFlags.leftOption), .held(ShortcutModifiers(option: .left)))
        XCTAssertEqual(capture.keyDown(code: 49, isRepeat: false, characters: " ", flags: option | ShortcutFlags.leftOption | fn), .captured(ShortcutBinding(modifiers: ShortcutModifiers(option: .either), keyCode: 49, keyLabel: "Space")))
        XCTAssertNil(capture.keyDown(code: 49, isRepeat: true, characters: " ", flags: option))
        XCTAssertNil(capture.flagsChanged(0))
        XCTAssertEqual(capture.keyDown(code: 0, isRepeat: false, characters: "a", flags: 0), .rejected("Add a modifier"))
        XCTAssertEqual(capture.keyDown(code: 105, isRepeat: false, characters: nil, flags: fn), .captured(ShortcutBinding(keyCode: 105, keyLabel: "F13")))
        XCTAssertEqual(capture.keyDown(code: 0, isRepeat: false, characters: "a", flags: command), .captured(ShortcutBinding(modifiers: ShortcutModifiers(command: .either), keyCode: 0, keyLabel: "A")))
        XCTAssertEqual(capture.keyDown(code: 200, isRepeat: false, characters: nil, flags: command), .rejected("Unsupported key"))
        XCTAssertEqual(capture.keyDown(code: 53, isRepeat: false, characters: nil, flags: 0), .cancelled)
    }

    func testTheSidePickerOnlyMovesALoneModifier() {
        var binding = ShortcutBinding(modifiers: ShortcutModifiers(option: .right))
        XCTAssertEqual(binding.standaloneSide, .right)
        binding.setStandaloneSide(.either)
        XCTAssertEqual(binding.modifiers.option, .either)
        binding.setStandaloneSide(.both)
        XCTAssertEqual(binding.modifiers.option, .either)
        var chord = ShortcutBinding(modifiers: ShortcutModifiers(option: .either), keyCode: 49, keyLabel: "Space")
        XCTAssertNil(chord.standaloneSide)
        chord.setStandaloneSide(.left)
        XCTAssertEqual(chord.modifiers.option, .either)
    }

    func testWarningsNeverBlockAndNameSystemShortcuts() {
        let commandSpace = ShortcutBinding(modifiers: ShortcutModifiers(command: .left), keyCode: 49, keyLabel: "Space")
        XCTAssertEqual(ShortcutValidation.warnings(for: commandSpace, systemShortcuts: []), ["macOS uses this shortcut"])
        let controlF2 = ShortcutBinding(modifiers: ShortcutModifiers(control: .either), keyCode: 120, keyLabel: "F2")
        XCTAssertEqual(ShortcutValidation.warnings(for: controlF2, systemShortcuts: [controlF2]), ["macOS uses this shortcut"])
        XCTAssertEqual(ShortcutValidation.warnings(for: .option, systemShortcuts: [controlF2]), [])
        XCTAssertEqual(ShortcutValidation.warnings(for: ShortcutBinding(modifiers: ShortcutModifiers(fn: true)), systemShortcuts: []), ["Press 🌐 key to: Do Nothing"])
    }
}
