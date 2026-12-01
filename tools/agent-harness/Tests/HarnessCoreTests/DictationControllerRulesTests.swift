import HarnessCore
import XCTest

final class DictationControllerRulesTests: XCTestCase {
    func testSettingsDeltaNamesWhatChanged() {
        let base = DictationSettings()
        XCTAssertTrue(DictationSettingsDelta.between(base, base).isEmpty)
        var requirement = base
        requirement.onboarding.designatedRequirement = "identifier x"
        XCTAssertTrue(DictationSettingsDelta.between(base, requirement).isEmpty)
        var shortcut = base
        shortcut.mode = .tap
        let gesture = DictationSettingsDelta.between(base, shortcut)
        XCTAssertTrue(gesture.gesture)
        XCTAssertFalse(gesture.engine)
        var locale = base
        locale.locale = "de-DE"
        XCTAssertTrue(DictationSettingsDelta.between(base, locale).engine)
        var ready = base
        ready.releaseMicrophoneWhileIdle.toggle()
        let mic = DictationSettingsDelta.between(base, ready)
        XCTAssertTrue(mic.microphone)
        XCTAssertTrue(mic.session)
        var volume = base
        volume.soundVolume = 0.2
        let sounds = DictationSettingsDelta.between(base, volume)
        XCTAssertTrue(sounds.sounds)
        XCTAssertFalse(sounds.session)
        var hud = base
        hud.processingLook = .pulse
        XCTAssertTrue(DictationSettingsDelta.between(base, hud).hud)
        var enabled = base
        enabled.enabled = true
        XCTAssertTrue(DictationSettingsDelta.between(base, enabled).enabled)
        var paste = base
        paste.copyOnly = true
        XCTAssertTrue(DictationSettingsDelta.between(base, paste).pasting)
    }

    func testTurningTheIndicatorOffClearsWhatItWasShowing() {
        var shown = DictationSettings()
        shown.hudPosition = .top
        var off = shown
        off.hudPosition = .hidden
        XCTAssertTrue(DictationSettingsDelta.between(shown, off).hudTurnedOff, "events stop reaching the indicator once it is off, so a recording pill or a job it was showing must be cleared then, or it stays on screen")
        XCTAssertFalse(DictationSettingsDelta.between(off, shown).hudTurnedOff)
        var bottom = shown
        bottom.hudPosition = .bottom
        XCTAssertFalse(DictationSettingsDelta.between(shown, bottom).hudTurnedOff)
        XCTAssertFalse(DictationSettingsDelta.between(off, off).hudTurnedOff)
    }

    func testSurveyKindsFollowTheSystem() {
        XCTAssertEqual(DictationEngineSurvey.kinds(osMajor: 26), [.dictationTranscriber, .speechTranscriber])
        XCTAssertEqual(DictationEngineSurvey.kinds(osMajor: 15), [.speechRecognizer])
        XCTAssertEqual(DictationEngineSurvey.kinds(osMajor: 14), [.speechRecognizer])
    }

    func testSurveyOptionsAndPlan() {
        let probes = [
            DictationEngineProbe(kind: .speechTranscriber, available: false, locale: nil, readiness: .ready),
            DictationEngineProbe(kind: .dictationTranscriber, available: true, locale: "en-US", readiness: .ready)
        ]
        let options = DictationEngineSurvey.options(probes)
        XCTAssertEqual(options[0].readiness, .unsupported(DictationEnginePlan.appleUnavailable))
        XCTAssertEqual(options[1].readiness, .ready)
        let plan = DictationEnginePlan.choose(.automatic, apple: options, whisperEligible: true)
        XCTAssertEqual(plan.primary, .dictationTranscriber)
        XCTAssertEqual(plan.locale, "en-US")
        XCTAssertEqual(plan.fallback, .whisper)
    }

    func testSurveyShowsDownloadProgressAndPicksTheDownload() {
        let probes = [DictationEngineProbe(kind: .speechTranscriber, available: true, locale: "fr-FR", readiness: .needsDownload)]
        let pending = DictationEngineSurvey.options(probes)
        XCTAssertEqual(DictationEngineSurvey.downloadCandidate(pending)?.kind, .speechTranscriber)
        let key = DictationEngineSurvey.downloadKey(.speechTranscriber, locale: "fr-FR")
        let downloading = DictationEngineSurvey.options(probes, downloads: [key: 0.4])
        XCTAssertEqual(downloading[0].readiness, .downloading(0.4))
        let plan = DictationEnginePlan.choose(.apple, apple: downloading, whisperEligible: false)
        XCTAssertEqual(DictationEngineStatus.from(plan, apple: downloading), .downloading(0.4))
        let ready = DictationEngineSurvey.options([DictationEngineProbe(kind: .speechTranscriber, available: true, locale: "fr-FR", readiness: .ready)], downloads: [key: 0.4])
        XCTAssertEqual(ready[0].readiness, .ready)
        XCTAssertNil(DictationEngineSurvey.downloadCandidate(ready))
        XCTAssertNil(DictationEngineSurvey.downloadCandidate(DictationEngineSurvey.options([DictationEngineProbe(kind: .speechRecognizer, available: true, locale: "fr-FR", readiness: .needsDownload)])))
    }

    func testLegacyProbeFailureMakesTheEngineUnusable() {
        let probes = [DictationEngineProbe(kind: .speechRecognizer, available: true, locale: "en-US", readiness: .ready)]
        XCTAssertEqual(DictationEngineSurvey.options(probes)[0].readiness, .ready)
        let failed = DictationEngineSurvey.options(probes, probeFailed: true)
        XCTAssertEqual(failed[0].readiness, .unsupported(LegacySpeechRecognizer.dictationOff))
        let plan = DictationEnginePlan.choose(.automatic, apple: failed, whisperEligible: false)
        XCTAssertNil(plan.primary)
        XCTAssertEqual(plan.unavailableReason, LegacySpeechRecognizer.dictationOff)
    }

    func testWhisperEligibility() {
        XCTAssertTrue(DictationEngineSurvey.whisperEligible(harness: true, installed: true, running: true))
        XCTAssertFalse(DictationEngineSurvey.whisperEligible(harness: false, installed: true, running: true))
        XCTAssertFalse(DictationEngineSurvey.whisperEligible(harness: true, installed: false, running: true))
        XCTAssertFalse(DictationEngineSurvey.whisperEligible(harness: true, installed: true, running: false))
    }

    func testReadinessFromSetup() {
        let ready = DictationSetupSnapshot(microphone: .ready, accessibility: .ready, speechRecognition: nil, engine: .ready)
        XCTAssertEqual(ready.readiness(enabled: false, tapsLive: true, tapFailure: false, secureInput: false), .off)
        XCTAssertEqual(ready.readiness(enabled: true, tapsLive: true, tapFailure: false, secureInput: false), .ready)
        XCTAssertEqual(ready.readiness(enabled: true, tapsLive: true, tapFailure: false, secureInput: true), .degraded(.secureInput))
        XCTAssertEqual(ready.readiness(enabled: true, tapsLive: false, tapFailure: true, secureInput: false), .degraded(.tapFailure))
        let noMic = DictationSetupSnapshot(microphone: .needsRequest, accessibility: .ready, speechRecognition: nil, engine: .whisperOnly)
        XCTAssertEqual(noMic.readiness(enabled: true, tapsLive: false, tapFailure: false, secureInput: false), .needsSetup([.microphone]))
        let noEngine = DictationSetupSnapshot(microphone: .ready, accessibility: .ready, speechRecognition: .needsRequest, engine: .unsupported("x"))
        XCTAssertEqual(noEngine.readiness(enabled: true, tapsLive: true, tapFailure: false, secureInput: false), .needsSetup([.speechRecognition, .engine]))
    }

    func testMenuStatusLines() {
        var settings = DictationSettings()
        XCTAssertEqual(DictationMenuStatus.line(readiness: .ready, settings: settings, recording: false), "Dictation: hold ⌥ to talk")
        XCTAssertEqual(DictationMenuStatus.line(readiness: .off, settings: settings, recording: false), "Dictation: off")
        XCTAssertEqual(DictationMenuStatus.line(readiness: .needsSetup([.microphone, .accessibility]), settings: settings, recording: false), "Dictation: needs Microphone access")
        XCTAssertEqual(DictationMenuStatus.line(readiness: .needsSetup([.accessibility]), settings: settings, recording: false), "Dictation: needs Accessibility access")
        XCTAssertEqual(DictationMenuStatus.line(readiness: .degraded(.secureInput), settings: settings, recording: false), "Dictation: a password field is blocking the shortcut")
        XCTAssertEqual(DictationMenuStatus.line(readiness: .ready, settings: settings, recording: true), "Dictation: listening")
        settings.mode = .tap
        XCTAssertEqual(DictationMenuStatus.line(readiness: .ready, settings: settings, recording: false), "Dictation: tap ⌥ to talk")
        settings.mode = .doubleTap
        XCTAssertEqual(DictationMenuStatus.line(readiness: .ready, settings: settings, recording: false), "Dictation: hold ⌥ to talk")
    }

    func testRelaunchOnlyOnceInTwoMinutes() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertTrue(DictationRelaunchGate.allows(lastRelaunch: nil, now: now))
        XCTAssertFalse(DictationRelaunchGate.allows(lastRelaunch: now.addingTimeInterval(-119), now: now))
        XCTAssertTrue(DictationRelaunchGate.allows(lastRelaunch: now.addingTimeInterval(-120), now: now))
        XCTAssertTrue(DictationRelaunchGate.allows(lastRelaunch: now.addingTimeInterval(600), now: now))
        let arguments = DictationRelaunchGate.arguments(pid: 42, bundlePath: "/Applications/Dictator.app")
        XCTAssertEqual(arguments.first, "-c")
        XCTAssertEqual(Array(arguments.suffix(3)), ["teleharness-relaunch", "42", "/Applications/Dictator.app"])
    }

    func testTryHints() {
        XCTAssertEqual(DictationTryHint.from(.discarded), .holdLonger)
        XCTAssertEqual(DictationTryHint.from(.silent), .louder)
        XCTAssertEqual(DictationTryHint.from(.empty), .louder)
        XCTAssertNil(DictationTryHint.from(.cancelled))
        XCTAssertEqual(DictationTryHint.from(.failed("x")), .failed)
        XCTAssertEqual(DictationTryHint.from(.inserted(.pasted)), .success)
        XCTAssertEqual(DictationTryHint.from(.inserted(.skipped("x"))), .failed)
    }

    func testJournalLinesCarryMetadataOnly() {
        let entry = DictationJournalEntry(outcome: .inserted(.pasted), engine: .speechTranscriber, held: 2_310_000_000, waited: 420_000_000, characters: 57)
        XCTAssertEqual(entry.line, "dictation pasted engine=SpeechTranscriber held=2.31s waited=0.42s chars=57")
        XCTAssertEqual(DictationJournalEntry(outcome: .discarded).line, "dictation discarded")
        XCTAssertEqual(DictationJournalEntry(outcome: .failed("The microphone stopped."), engine: .whisper).line, "dictation failed engine=Whisper reason=\"The microphone stopped.\"")
    }
}
