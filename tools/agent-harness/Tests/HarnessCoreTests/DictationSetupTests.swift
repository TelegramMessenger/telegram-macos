import AVFoundation
import Speech
import XCTest
@testable import HarnessCore

final class DictationSetupTests: XCTestCase {
    func setup(mic: AVAuthorizationStatus = .authorized, trusted: Bool = true, preflight: Bool = false, speech: SFSpeechRecognizerAuthorizationStatus = .notDetermined, legacy: Bool = false) -> DictationSetup {
        DictationSetup(microphone: { mic }, accessibilityTrusted: { trusted }, postEventPreflight: { preflight }, speechRecognition: { speech }, usesSpeechRecognizer: { legacy })
    }

    func testPermissionStatesMapLikeHex() {
        XCTAssertEqual(DictationPermissionState.microphone(.notDetermined), .needsRequest)
        XCTAssertEqual(DictationPermissionState.microphone(.authorized), .ready)
        XCTAssertEqual(DictationPermissionState.microphone(.denied), .needsSettings)
        XCTAssertEqual(DictationPermissionState.microphone(.restricted), .needsSettings)
        XCTAssertEqual(DictationPermissionState.accessibility(trusted: false, postEventPreflight: true), .ready)
        XCTAssertEqual(DictationPermissionState.accessibility(trusted: true, postEventPreflight: false), .ready)
        XCTAssertEqual(DictationPermissionState.accessibility(trusted: false, postEventPreflight: false), .needsSettings)
    }

    func testReadinessIsOffNeedsSetupReadyOrDegraded() {
        let ready = setup().snapshot(engine: .ready)
        XCTAssertEqual(ready.readiness(enabled: false, tapsLive: false, tapFailure: false, secureInput: false), .off)
        XCTAssertEqual(ready.readiness(enabled: true, tapsLive: true, tapFailure: false, secureInput: false), .ready)
        XCTAssertEqual(ready.readiness(enabled: true, tapsLive: true, tapFailure: false, secureInput: true), .degraded(.secureInput))
        XCTAssertEqual(ready.readiness(enabled: true, tapsLive: false, tapFailure: true, secureInput: false), .degraded(.tapFailure))
        let missing = setup(mic: .notDetermined, trusted: false).snapshot(engine: .unsupported("x"))
        XCTAssertEqual(missing.readiness(enabled: true, tapsLive: false, tapFailure: false, secureInput: false), .needsSetup([.microphone, .accessibility, .engine]))
        XCTAssertEqual(missing.readiness(enabled: true, tapsLive: false, tapFailure: false, secureInput: false).statusLine, "Dictation: needs Microphone access")
        XCTAssertTrue(setup().snapshot(engine: .whisperOnly).isReady)
        XCTAssertFalse(setup().snapshot(engine: .downloading(0.4)).isReady)
    }

    func testSpeechRecognitionCountsOnlyOnTheLegacyPath() {
        XCTAssertNil(setup(speech: .denied).snapshot(engine: .ready).speechRecognition)
        let legacy = setup(speech: .denied, legacy: true).snapshot(engine: .unsupported("off"))
        XCTAssertEqual(legacy.missing, [.speechRecognition, .engine])
        XCTAssertTrue(setup(speech: .denied, legacy: true).snapshot(engine: .ready).isReady)
    }

    func testTheEngineStatusFollowsThePlan() {
        let downloading = [DictationEngineOption(kind: .speechTranscriber, locale: "en-US", readiness: .downloading(0.25))]
        XCTAssertEqual(DictationEngineStatus.from(DictationEnginePlan.choose(.apple, apple: downloading, whisperEligible: false), apple: downloading), .downloading(0.25))
        XCTAssertEqual(DictationEngineStatus.from(DictationEnginePlan.choose(.automatic, apple: downloading, whisperEligible: true), apple: downloading), .whisperOnly)
        let ready = [DictationEngineOption(kind: .dictationTranscriber, locale: "en-US", readiness: .ready)]
        XCTAssertEqual(DictationEngineStatus.from(DictationEnginePlan.choose(.automatic, apple: ready, whisperEligible: false), apple: ready), .ready)
        XCTAssertEqual(DictationEngineStatus.from(DictationEnginePlan.choose(.apple, apple: [], whisperEligible: false), apple: []), .unsupported(DictationEnginePlan.appleUnavailable))
    }
}
