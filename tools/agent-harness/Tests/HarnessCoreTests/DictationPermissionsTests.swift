import XCTest
@testable import HarnessCore

final class DictationPermissionsTests: XCTestCase {
    func testPermissionStatesFollowTheSystemAnswers() {
        XCTAssertEqual(DictationPermissions.microphone(authorizationStatus: 0), .needsRequest)
        XCTAssertEqual(DictationPermissions.microphone(authorizationStatus: 1), .needsSettings)
        XCTAssertEqual(DictationPermissions.microphone(authorizationStatus: 2), .needsSettings)
        XCTAssertEqual(DictationPermissions.microphone(authorizationStatus: 3), .ready)
        XCTAssertEqual(DictationPermissions.speechRecognition(authorizationStatus: 0), .needsRequest)
        XCTAssertEqual(DictationPermissions.accessibility(trusted: true, postEventPreflight: true), .ready)
        XCTAssertEqual(DictationPermissions.accessibility(trusted: false, postEventPreflight: true), .ready)
        XCTAssertEqual(DictationPermissions.accessibility(trusted: true, postEventPreflight: false), .ready)
        XCTAssertEqual(DictationPermissions.accessibility(trusted: false, postEventPreflight: false), .needsSettings)
    }

    func testSetupNeedsTheMicrophoneAccessibilityAndAnEngine() {
        let ready = DictationPermissionStatus(microphone: .ready, accessibility: .ready)
        XCTAssertTrue(ready.ready(engineReady: true))
        XCTAssertFalse(ready.ready(engineReady: false))
        XCTAssertEqual(ready.missing, [])
        let fresh = DictationPermissionStatus(microphone: .needsRequest, accessibility: .needsSettings, speechRecognition: .needsRequest)
        XCTAssertEqual(fresh.missing, [.microphone, .accessibility, .speechRecognition])
        XCTAssertFalse(fresh.ready(engineReady: true))
        let restart = DictationPermissionStatus(microphone: .ready, accessibility: .needsRestart)
        XCTAssertFalse(restart.ready(engineReady: true))
        XCTAssertFalse(DictationPermissionState.needsRestart.grantable)
        XCTAssertTrue(DictationPermissionState.needsSettings.grantable)
    }

    func testTccutilExitCodesDistinguishClearedAbsentAndFailedBundles() {
        XCTAssertEqual(DictationTCCResetOutcome.classify(code: 0, stderr: ""), .cleared)
        XCTAssertEqual(DictationTCCResetOutcome.classify(code: 64, stderr: "tccutil: No such bundle identifier \"org.telegram.agent-harness\": The operation couldn’t be completed. (OSStatus error -10814.)"), .nothingToClear)
        XCTAssertEqual(DictationTCCResetOutcome.classify(code: 1, stderr: "OSStatus error -10814"), .nothingToClear)
        XCTAssertEqual(DictationTCCResetOutcome.classify(code: 1, stderr: "tccutil: Failed to reset Accessibility"), .failed)
        XCTAssertEqual(DictationTCCResetOutcome.classify(code: nil, stderr: ""), .failed)
        XCTAssertEqual(DictationPermissions.tccutilArguments(bundleIdentifier: "org.telegram.agent-harness"), ["reset", "Accessibility", "org.telegram.agent-harness"])
    }

    func testStaleTrackerWaitsForTheReturnFromSystemSettingsAndIgnoresTouchIDFocus() {
        var tracker = DictationStalePermissionTracker()
        let inSettings = DictationSettingsFocus(settingsOpen: true, settingsFrontmost: true, teleharnessActive: false)
        let touchIDOverSettings = DictationSettingsFocus(settingsOpen: true, settingsFrontmost: false, teleharnessActive: false)
        let back = DictationSettingsFocus(settingsOpen: true, settingsFrontmost: false, teleharnessActive: true)
        let closed = DictationSettingsFocus()
        XCTAssertFalse(tracker.poll(at: 0, untrusted: true, focus: back))
        tracker.noteAsked(at: 0)
        XCTAssertTrue(tracker.isWaiting)
        XCTAssertFalse(tracker.poll(at: 1, untrusted: true, focus: inSettings))
        XCTAssertFalse(tracker.poll(at: 12, untrusted: true, focus: touchIDOverSettings))
        XCTAssertFalse(tracker.poll(at: 13, untrusted: true, focus: back))
        XCTAssertFalse(tracker.poll(at: 14.9, untrusted: true, focus: back))
        XCTAssertTrue(tracker.poll(at: 15, untrusted: true, focus: back))
        XCTAssertFalse(tracker.poll(at: 16, untrusted: false, focus: back))
        XCTAssertFalse(tracker.isWaiting)
        tracker.noteAsked(at: 0)
        XCTAssertFalse(tracker.poll(at: 1, untrusted: true, focus: inSettings))
        XCTAssertFalse(tracker.poll(at: 2, untrusted: true, focus: closed))
        XCTAssertTrue(tracker.poll(at: 4, untrusted: true, focus: closed))
        tracker.noteAsked(at: 0)
        XCTAssertFalse(tracker.poll(at: 5, untrusted: true, focus: back))
        XCTAssertTrue(tracker.poll(at: DictationPermissions.staleSideBySideDelay, untrusted: true, focus: back))
    }

    func testAChangedSigningIdentityMakesAnUntrustedRowStaleAtOnce() {
        XCTAssertTrue(DictationPermissions.staleAtLaunch(savedRequirement: "identifier a and anchor apple generic", currentRequirement: "identifier a and certificate leaf = H\"1\"", trusted: false))
        XCTAssertFalse(DictationPermissions.staleAtLaunch(savedRequirement: "same", currentRequirement: "same", trusted: false))
        XCTAssertFalse(DictationPermissions.staleAtLaunch(savedRequirement: "old", currentRequirement: "new", trusted: true))
        XCTAssertFalse(DictationPermissions.staleAtLaunch(savedRequirement: nil, currentRequirement: "new", trusted: false))
        var tracker = DictationStalePermissionTracker()
        tracker.markStale(at: 3)
        XCTAssertTrue(tracker.poll(at: 3, untrusted: true, focus: DictationSettingsFocus(teleharnessActive: true)))
    }

    func testGuideTextNamesTheListMacOSShows() {
        XCTAssertEqual(DictationPermissions.guideText(.accessibility, appName: "Dictator", osMajor: 26), "↑  Drag Dictator into the Accessibility list above")
        XCTAssertEqual(DictationPermissions.guideText(.accessibility, appName: "Dictator", osMajor: 27), "↑  Drag Dictator into the Device Control and Data Access list above")
        XCTAssertEqual(DictationPermissions.guideText(.microphone, appName: "Dictator", osMajor: 26), "↑  Switch on Dictator in the Microphone list above")
        XCTAssertTrue(DictationPermissions.settingsURL(.accessibility).hasSuffix("PrivacySecurity.extension?Privacy_Accessibility"))
        XCTAssertTrue(DictationPermissions.legacySettingsURL(.microphone).hasSuffix("preference.security?Privacy_Microphone"))
    }

    func testSymbolicHotKeysBecomeEitherSideBindings() {
        let spotlight = ShortcutValidation.symbolicHotKey(keyCode: 49, carbonModifiers: 1 << 8, enabled: true)
        XCTAssertEqual(spotlight, ShortcutBinding(modifiers: ShortcutModifiers(command: .either), keyCode: 49, keyLabel: "Space"))
        XCTAssertNil(ShortcutValidation.symbolicHotKey(keyCode: 49, carbonModifiers: 1 << 8, enabled: false))
        XCTAssertNil(ShortcutValidation.symbolicHotKey(keyCode: 0xFFFF, carbonModifiers: 0, enabled: true))
        let all = ShortcutValidation.symbolicHotKey(keyCode: 3, carbonModifiers: (1 << 9) | (1 << 11) | (1 << 12), enabled: true)
        XCTAssertEqual(all?.modifiers, ShortcutModifiers(control: .either, option: .either, shift: .either))
        let optionSpace = ShortcutBinding(modifiers: ShortcutModifiers(option: .either), keyCode: 49, keyLabel: "Space")
        let systemOptionSpace = ShortcutValidation.symbolicHotKey(keyCode: 49, carbonModifiers: 1 << 11, enabled: true).map { [$0] } ?? []
        XCTAssertEqual(ShortcutValidation.warnings(for: optionSpace, systemShortcuts: systemOptionSpace), ["macOS uses this shortcut"])
    }
}
