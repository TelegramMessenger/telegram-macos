import XCTest
@testable import HarnessCore

final class DictationRecognizerTests: XCTestCase {
    let supported = ["en-US", "en-GB", "de-DE", "fr-FR", "pt-BR"].map(Locale.init(identifier:))

    func identifier(_ locale: Locale?) -> String? {
        locale?.identifier(.bcp47)
    }

    func testTheSettingWinsByMaximalLanguage() {
        XCTAssertEqual(identifier(DictationLocalePicker.pick(preferred: "de", supported: supported, equivalent: Locale(identifier: "en-US"), current: Locale(identifier: "en_US"))), "de-DE")
        XCTAssertEqual(identifier(DictationLocalePicker.pick(preferred: "pt-BR", supported: supported, equivalent: nil, current: Locale(identifier: "en_US"))), "pt-BR")
    }

    func testTheEquivalentCountsOnlyWhenItIsReallySupported() {
        XCTAssertEqual(identifier(DictationLocalePicker.pick(preferred: nil, supported: supported, equivalent: Locale(identifier: "en-GB"), current: Locale(identifier: "en_IE"))), "en-GB")
        let none: [Locale] = []
        XCTAssertNil(DictationLocalePicker.pick(preferred: nil, supported: none, equivalent: Locale(identifier: "en-US"), current: Locale(identifier: "en_US")))
        let german = [Locale(identifier: "de-DE"), Locale(identifier: "de-AT")]
        XCTAssertEqual(identifier(DictationLocalePicker.pick(preferred: nil, supported: german, equivalent: Locale(identifier: "en-US"), current: Locale(identifier: "de_AT"))), "de-AT")
    }

    func testTheSameLanguageAndRegionThenTheSameLanguageThenEnglish() {
        XCTAssertEqual(identifier(DictationLocalePicker.pick(preferred: nil, supported: supported, equivalent: nil, current: Locale(identifier: "en_GB"))), "en-GB")
        XCTAssertEqual(identifier(DictationLocalePicker.pick(preferred: nil, supported: supported, equivalent: nil, current: Locale(identifier: "fr_CA"))), "fr-FR")
        XCTAssertEqual(identifier(DictationLocalePicker.pick(preferred: "ja", supported: supported, equivalent: nil, current: Locale(identifier: "ja_JP"))), "en-US")
        XCTAssertNil(DictationLocalePicker.pick(preferred: nil, supported: [Locale(identifier: "de-DE")], equivalent: nil, current: Locale(identifier: "ja_JP")))
    }

    func testThePlanFollowsTheEngineChoice() {
        let speech = DictationEngineOption(kind: .speechTranscriber, locale: "en-US", readiness: .needsDownload)
        let dictation = DictationEngineOption(kind: .dictationTranscriber, locale: "en-US", readiness: .ready)
        let automatic = DictationEnginePlan.choose(.automatic, apple: [speech, dictation], whisperEligible: true)
        XCTAssertEqual(automatic.primary, .dictationTranscriber)
        XCTAssertEqual(automatic.fallback, .whisper)
        XCTAssertNil(DictationEnginePlan.choose(.apple, apple: [speech, dictation], whisperEligible: true).fallback)
        XCTAssertEqual(DictationEnginePlan.choose(.automatic, apple: [speech], whisperEligible: true).primary, .whisper)
        let nothing = DictationEnginePlan.choose(.automatic, apple: [speech], whisperEligible: false)
        XCTAssertNil(nothing.primary)
        XCTAssertEqual(nothing.unavailableReason, "The speech model isn't downloaded yet.")
        XCTAssertEqual(DictationEnginePlan.choose(.whisper, apple: [dictation], whisperEligible: true).primary, .whisper)
        XCTAssertEqual(DictationEnginePlan.choose(.whisper, apple: [dictation], whisperEligible: false).unavailableReason, DictationEnginePlan.whisperUnavailable)
        XCTAssertEqual(DictationEnginePlan.choose(.apple, apple: [], whisperEligible: true).unavailableReason, DictationEnginePlan.appleUnavailable)
    }

    func testFallbackRules() {
        let automatic = DictationEnginePlan(choice: .automatic, primary: .speechTranscriber, fallback: .whisper)
        let apple = DictationEnginePlan(choice: .apple, primary: .speechTranscriber)
        XCTAssertEqual(DictationFallback.decide(engine: .speechTranscriber, result: .success(" Hi. "), loudestDBFS: -20, plan: automatic, retried: false), .accept("Hi."))
        XCTAssertEqual(DictationFallback.decide(engine: .speechTranscriber, result: .failure(.failed("x")), loudestDBFS: -20, plan: automatic, retried: false), .retry(.whisper))
        XCTAssertEqual(DictationFallback.decide(engine: .speechTranscriber, result: .failure(.failed("x")), loudestDBFS: -20, plan: apple, retried: false), .fail(.failed("x")))
        XCTAssertEqual(DictationFallback.decide(engine: .whisper, result: .failure(.failed("x")), loudestDBFS: -20, plan: automatic, retried: true), .fail(.failed("x")))
        XCTAssertEqual(DictationFallback.decide(engine: .speechTranscriber, result: .success(""), loudestDBFS: -40, plan: automatic, retried: false), .retry(.whisper))
        XCTAssertEqual(DictationFallback.decide(engine: .speechTranscriber, result: .success(""), loudestDBFS: -40.1, plan: automatic, retried: false), .discard)
        XCTAssertEqual(DictationFallback.decide(engine: .speechTranscriber, result: .success(""), loudestDBFS: -10, plan: apple, retried: false), .discard)
        XCTAssertEqual(DictationFallback.decide(engine: .whisper, result: .success(""), loudestDBFS: -10, plan: DictationEnginePlan(choice: .automatic, primary: .whisper), retried: false), .discard)
        XCTAssertEqual(DictationFallback.decide(engine: .speechRecognizer, result: .failure(.noSpeech), loudestDBFS: -45, plan: automatic, retried: false), .discard)
        XCTAssertEqual(DictationFallback.decide(engine: .speechRecognizer, result: .failure(.permissionUndetermined), loudestDBFS: -45, plan: automatic, retried: false), .retry(.whisper))
        XCTAssertEqual(DictationFallback.decide(engine: .speechRecognizer, result: .failure(.permissionUndetermined), loudestDBFS: -45, plan: apple, retried: false), .fail(.permissionUndetermined))
    }
}
