import XCTest
@testable import HarnessCore

final class DictationLanguageTests: XCTestCase {
    let ms = DictationClock.millisecond

    func testScoreMixesStabilityAndConfidenceAndFavoursTheFirstCandidate() {
        XCTAssertEqual(DictationLanguageText.score(stability: 0.8, confidence: 0.6, priority: 0), 0.74, accuracy: 1e-9)
        XCTAssertEqual(DictationLanguageText.score(stability: 0.8, confidence: 0.6, priority: 1), 0.70, accuracy: 1e-9)
        XCTAssertEqual(DictationLanguageText.score(stability: 0.5, confidence: nil, priority: 1), 0.5, accuracy: 1e-9)
    }

    func testStabilityMeasuresWordPrefixAgreement() {
        var stability = DictationStability()
        XCTAssertEqual(stability.value, 0.5)
        stability.update(previous: "", current: "hello")
        XCTAssertEqual(stability.value, 0.5)
        stability.update(previous: "hello there", current: "hello there general")
        XCTAssertEqual(stability.value, 1)
        stability.update(previous: "hello there general", current: "yellow dare general kenobi")
        XCTAssertEqual(stability.value, 0.5, accuracy: 1e-9)
    }

    func testJoinAndRemainderKeepWordsApart() {
        XCTAssertEqual(DictationLanguageText.join("Hello", "world"), "Hello world")
        XCTAssertEqual(DictationLanguageText.join("Hello", ", world"), "Hello, world")
        XCTAssertEqual(DictationLanguageText.join("Hello ", "world"), "Hello world")
        XCTAssertEqual(DictationLanguageText.join("", "world"), "world")
        XCTAssertEqual(DictationLanguageText.remainder("Hello there friend", after: "Hello there"), " friend")
        XCTAssertEqual(DictationLanguageText.remainder("Hello, there friend", after: "Hello there"), " friend")
        XCTAssertEqual(DictationLanguageText.remainder("Hi", after: "Hello there"), "")
    }

    func testCandidatesComeFromTheLastLanguageThenPreferredThenKeyboards() {
        let supported = ["en-US", "en-GB", "ru-RU", "de-DE", "fr-FR"]
        XCTAssertEqual(DictationLanguageCandidates.build(explicit: nil, last: nil, preferred: ["en-GB", "ru-GB"], keyboards: ["en", "ru"], supported: supported), ["en-GB", "ru-RU"])
        XCTAssertEqual(DictationLanguageCandidates.build(explicit: nil, last: "ru", preferred: ["en-GB", "ru-GB"], keyboards: ["en", "ru"], supported: supported), ["ru-RU", "en-GB"])
        XCTAssertEqual(DictationLanguageCandidates.build(explicit: nil, last: nil, preferred: ["en-GB"], keyboards: ["de", "fr", "ru"], supported: supported), ["en-GB", "de-DE", "fr-FR"])
        XCTAssertEqual(DictationLanguageCandidates.build(explicit: nil, last: nil, preferred: ["en-GB"], keyboards: ["de", "fr"], supported: supported, limit: 2), ["en-GB", "de-DE"])
        XCTAssertEqual(DictationLanguageCandidates.build(explicit: "de-AT", last: "ru", preferred: ["en-GB"], keyboards: ["ru"], supported: supported), ["de-DE"])
        XCTAssertEqual(DictationLanguageCandidates.build(explicit: "uk-UA", last: nil, preferred: ["en-GB"], keyboards: [], supported: supported), [])
        XCTAssertEqual(DictationLanguageCandidates.build(explicit: nil, last: nil, preferred: ["ru-GB"], keyboards: [], supported: ["ru-RU", "ru-KZ"], equivalents: ["ru-GB": "ru-KZ"]), ["ru-KZ"])
        XCTAssertEqual(DictationLanguageCandidates.build(explicit: nil, last: nil, preferred: ["ja-JP"], keyboards: ["zz"], supported: supported), [])
    }

    func testOrderingPutsTheLastDetectedLanguageFirst() {
        XCTAssertEqual(DictationLanguageCandidates.ordered(["en-GB", "ru-RU"], last: "ru"), ["ru-RU", "en-GB"])
        XCTAssertEqual(DictationLanguageCandidates.ordered(["en-GB", "ru-RU"], last: "en"), ["en-GB", "ru-RU"])
        XCTAssertEqual(DictationLanguageCandidates.ordered(["en-GB", "ru-RU"], last: "de"), ["en-GB", "ru-RU"])
        XCTAssertEqual(DictationLanguageCandidates.title(["en-GB", "ru-RU"], in: Locale(identifier: "en_US")), "English, Russian")
    }

    func testThePlanRacesUpToTwoReadyLanguagesAndTheStatusNamesThem() {
        let options = DictationEngineSurvey.options([
            DictationEngineProbe(kind: .dictationTranscriber, available: true, locale: "en-GB", readiness: .ready),
            DictationEngineProbe(kind: .dictationTranscriber, available: true, locale: "ru-RU", readiness: .ready),
            DictationEngineProbe(kind: .dictationTranscriber, available: true, locale: "de-DE", readiness: .ready)
        ])
        let plan = DictationEnginePlan.choose(.automatic, apple: options, whisperEligible: false)
        XCTAssertEqual(plan.primary, .dictationTranscriber)
        XCTAssertEqual(plan.locale, "en-GB")
        XCTAssertEqual(plan.locales, ["en-GB", "ru-RU"])
        XCTAssertEqual(DictationEngineSurvey.statusLine(plan, explicit: nil, display: Locale(identifier: "en_US")), "Automatic: English, Russian")
        XCTAssertEqual(DictationEngineSurvey.statusLine(DictationEnginePlan(choice: .apple, primary: .dictationTranscriber, locale: "ru-RU"), explicit: "ru-RU", display: Locale(identifier: "en_US")), "Russian")
        XCTAssertNil(DictationEngineSurvey.statusLine(DictationEnginePlan(choice: .whisper, primary: .whisper), explicit: nil))
        XCTAssertNil(DictationEngineSurvey.downloadCandidate(options))
    }

    func testAMissingSecondLanguageIsDownloadedWhileTheFirstIsInUse() {
        let options = DictationEngineSurvey.options([
            DictationEngineProbe(kind: .dictationTranscriber, available: true, locale: "en-GB", readiness: .ready),
            DictationEngineProbe(kind: .dictationTranscriber, available: true, locale: "ru-RU", readiness: .needsDownload)
        ])
        XCTAssertEqual(DictationEnginePlan.choose(.automatic, apple: options, whisperEligible: false).locales, ["en-GB"])
        XCTAssertEqual(DictationEngineSurvey.downloadCandidate(options)?.locale, "ru-RU")
    }

    func testSpeechTranscriberIsOnlyForAnExplicitLanguageDictationLacks() {
        XCTAssertEqual(DictationEngineSurvey.kinds(osMajor: 26).first, .dictationTranscriber)
        XCTAssertEqual(DictationEngineSurvey.analyzerKind(explicit: nil, dictationSupports: true), .dictationTranscriber)
        XCTAssertEqual(DictationEngineSurvey.analyzerKind(explicit: "fr-FR", dictationSupports: true), .dictationTranscriber)
        XCTAssertEqual(DictationEngineSurvey.analyzerKind(explicit: "ga-IE", dictationSupports: false), .speechTranscriber)
    }

    func testTheRaceDecidesAfterSpeechWhenTheLeaderIsClearlyAhead() {
        var race = DictationLanguageRace(locales: ["en-GB", "ru-RU"])
        let t0: UInt64 = 10 * DictationClock.second
        XCTAssertNil(race.winner)
        XCTAssertTrue(race.update(0, committed: "", volatile: "pre vet", confidence: 0.3, at: t0).publish)
        XCTAssertTrue(race.update(1, committed: "", volatile: "Привет", confidence: 0.9, at: t0 + 100 * ms).publish)
        XCTAssertEqual(race.leader, 1)
        XCTAssertNil(race.update(1, committed: "Привет,", volatile: "как", confidence: 0.9, at: t0 + 1_000 * ms).decided)
        let step = race.update(1, committed: "Привет, как дела?", volatile: "", confidence: 0.9, at: t0 + 1_600 * ms)
        XCTAssertEqual(step.decided, 1)
        XCTAssertEqual(step.losers, [0])
        XCTAssertEqual(race.winner, 1)
        XCTAssertEqual(race.current?.language, "ru")
        XCTAssertFalse(race.update(0, committed: "", volatile: "garbage", confidence: 1, at: t0 + 1_700 * ms).publish)
    }

    func testTheRaceWaitsWhileCloseAndForcesADecisionAtThreeSeconds() {
        var race = DictationLanguageRace(locales: ["en-GB", "ru-RU"])
        let t0: UInt64 = 10 * DictationClock.second
        _ = race.update(0, committed: "", volatile: "hello", confidence: 0.8, at: t0)
        _ = race.update(1, committed: "", volatile: "хелло", confidence: 0.8, at: t0)
        XCTAssertNil(race.update(1, committed: "", volatile: "хелло вам", confidence: 0.8, at: t0 + 2_000 * ms).decided)
        XCTAssertNil(race.winner)
        let step = race.update(1, committed: "", volatile: "хелло вам там", confidence: 0.8, at: t0 + 3_000 * ms)
        XCTAssertNotNil(step.decided)
        XCTAssertEqual(race.winner, race.leader)
    }

    func testTheRaceSettlesOnWhatWasHeardWhenAudioEndsEarly() {
        var race = DictationLanguageRace(locales: ["en-GB", "ru-RU"])
        XCTAssertEqual(race.settle(finals: [0: "", 1: "Да"]), 1)
        var single = DictationLanguageRace(locales: ["en-GB"])
        XCTAssertEqual(single.winner, 0)
        XCTAssertTrue(single.update(0, committed: "Hi", volatile: "", confidence: nil, at: 0).publish)
        var dropped = DictationLanguageRace(locales: ["en-GB", "ru-RU"])
        XCTAssertEqual(dropped.drop(0).decided, 1)
        XCTAssertEqual(dropped.winner, 1)
    }

    final class ScriptedRecognizer: DictationRecognizer, @unchecked Sendable {
        let kind = DictationEngineKind.dictationTranscriber
        let relay = DictationUpdateRelay()
        let script: [DictationTranscriptUpdate]
        let final: String
        let failsToPrepare: Bool
        let lock = NSLock()
        var samples = 0
        var cancelled = false
        var preparedLocale: Locale?

        init(script: [DictationTranscriptUpdate], final: String, failsToPrepare: Bool = false) {
            self.script = script
            self.final = final
            self.failsToPrepare = failsToPrepare
        }

        var onUpdate: DictationUpdateHandler? {
            get { relay.value }
            set { relay.value = newValue }
        }

        func prepare(locale: Locale) async throws {
            lock.withLock { preparedLocale = locale }
            if failsToPrepare {
                throw DictationRecognitionError.unavailable("no model")
            }
        }

        func begin() {
        }

        func append(_ samples: [Float]) {
            let index = lock.withLock { () -> Int in
                self.samples += 1
                return self.samples - 1
            }
            if index < script.count {
                relay.send(script[index])
            }
        }

        func finish() async throws -> String {
            final
        }

        func cancel() async {
            lock.withLock { cancelled = true }
        }
    }

    final class Clock: @unchecked Sendable {
        let lock = NSLock()
        var value: UInt64 = 0
        func now() -> UInt64 { lock.withLock { value } }
        func advance(_ by: UInt64) { lock.withLock { value += by } }
    }

    func testTheMultiLocaleRecognizerPicksTheConfidentLanguageAndCancelsTheOther() async throws {
        let english = ScriptedRecognizer(script: (0..<6).map { DictationTranscriptUpdate(volatile: ["pre", "pre vet", "pre vet cock", "pre vet cock the la", "free bet cook dela", "free bet cook dela see"][$0], confidence: 0.3) }, final: "free bet")
        let russian = ScriptedRecognizer(script: (0..<6).map { DictationTranscriptUpdate(committed: $0 >= 3 ? "Привет, как дела?" : "", volatile: ["При", "Привет", "Привет, как", "", "Сегодня", "Сегодня хорошая"][$0], confidence: 0.9) }, final: "Привет, как дела? Сегодня хорошая погода.")
        let clock = Clock()
        let recognizer = DictationMultiLocaleRecognizer(kind: .dictationTranscriber, candidates: [(Locale(identifier: "en-GB"), english), (Locale(identifier: "ru-RU"), russian)], now: { clock.now() })
        let updates = UpdateLog()
        recognizer.onUpdate = { updates.append($0) }
        try await recognizer.prepare(locale: Locale(identifier: "en-US"))
        XCTAssertEqual(english.preparedLocale?.identifier(.bcp47), "en-GB")
        XCTAssertEqual(russian.preparedLocale?.identifier(.bcp47), "ru-RU")
        recognizer.begin()
        for _ in 0..<6 {
            recognizer.append([0])
            clock.advance(400 * ms)
        }
        let text = try await recognizer.finish()
        XCTAssertEqual(text, "Привет, как дела? Сегодня хорошая погода.")
        XCTAssertEqual(recognizer.detectedLanguage, "ru")
        XCTAssertEqual(english.samples, 5)
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertTrue(english.lock.withLock { english.cancelled })
        let seen = updates.all
        XCTAssertTrue(seen.contains { !$0.decided && $0.committed.isEmpty })
        XCTAssertTrue(seen.filter { !$0.decided }.allSatisfy { $0.committed.isEmpty })
        XCTAssertEqual(seen.last?.committed, "Привет, как дела? Сегодня хорошая погода.")
        XCTAssertEqual(seen.last?.language, "ru")
    }

    func testTheMultiLocaleRecognizerCarriesOnWhenOneLanguageFailsToPrepare() async throws {
        let english = ScriptedRecognizer(script: [DictationTranscriptUpdate(committed: "Hello", confidence: 0.8)], final: "Hello there")
        let russian = ScriptedRecognizer(script: [], final: "", failsToPrepare: true)
        let recognizer = DictationMultiLocaleRecognizer(kind: .dictationTranscriber, candidates: [(Locale(identifier: "en-GB"), english), (Locale(identifier: "ru-RU"), russian)])
        try await recognizer.prepare(locale: .current)
        recognizer.begin()
        recognizer.append([0])
        let text = try await recognizer.finish()
        XCTAssertEqual(text, "Hello there")
        XCTAssertEqual(recognizer.detectedLanguage, "en")
        XCTAssertEqual(russian.samples, 0)
        let none = DictationMultiLocaleRecognizer(kind: .dictationTranscriber, candidates: [(Locale(identifier: "ru-RU"), ScriptedRecognizer(script: [], final: "", failsToPrepare: true))])
        do {
            try await none.prepare(locale: .current)
            XCTFail("expected a failure")
        } catch {
            XCTAssertEqual(error as? DictationRecognitionError, .unavailable("no model"))
        }
    }

    func testTheJournalRecordsOnlyTheLanguageCode() {
        let entry = DictationJournalEntry(outcome: .inserted(.pasted), engine: .dictationTranscriber, characters: 12, language: "ru-RU")
        XCTAssertTrue(entry.line.hasSuffix("chars=12 lang=ru"), entry.line)
    }

    func testSettingsKeepTheLastLanguageAndTypingChoice() throws {
        var settings = DictationSettings()
        XCTAssertTrue(settings.typesAsYouSpeak)
        settings.lastDetectedLanguage = "ru"
        settings.typeAsYouSpeak = false
        let decoded = try JSONDecoder().decode(DictationSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(decoded.lastDetectedLanguage, "ru")
        XCTAssertFalse(decoded.typesAsYouSpeak)
        var learned = DictationSettings()
        learned.lastDetectedLanguage = "ru"
        XCTAssertTrue(DictationSettingsDelta.between(DictationSettings(), learned).isEmpty)
        XCTAssertTrue(DictationSettingsDelta.between(DictationSettings(), settings).pasting)
    }

    final class UpdateLog: @unchecked Sendable {
        let lock = NSLock()
        var items: [DictationTranscriptUpdate] = []
        func append(_ update: DictationTranscriptUpdate) { lock.withLock { items.append(update) } }
        var all: [DictationTranscriptUpdate] { lock.withLock { items } }
    }
}

final class DictationRangeTranscriptTests: XCTestCase {
    func testAnEmptyFinalKeepsTheWordsItsRangeShowed() {
        var transcript = DictationRangeTranscript()
        transcript.add("please send the report", start: 0, end: 2, final: false, confidence: nil)
        transcript.add("to the team", start: 2, end: 3.5, final: false, confidence: nil)
        transcript.add("", start: 0, end: 2, final: true, confidence: 0.3)
        transcript.add("before the meeting", start: 2, end: 4.5, final: false, confidence: nil)
        transcript.add("before the meeting starts tomorrow", start: 2, end: 5, final: true, confidence: 0.8)
        XCTAssertEqual(transcript.text, "please send the report before the meeting starts tomorrow")
        XCTAssertEqual(transcript.committed, "please send the report before the meeting starts tomorrow")
    }

    func testVolatileResultsReplaceTheirOwnRangeOnly() {
        var transcript = DictationRangeTranscript()
        transcript.add("Hello", start: 0, end: 1, final: false, confidence: nil)
        transcript.add("Hello there", start: 0, end: 1.5, final: false, confidence: nil)
        XCTAssertEqual(transcript.volatile, "Hello there")
        transcript.add("Hello there.", start: 0, end: 1.5, final: true, confidence: 0.9)
        transcript.add("How are", start: 1.5, end: 2.2, final: false, confidence: nil)
        XCTAssertEqual(transcript.committed, "Hello there.")
        XCTAssertEqual(transcript.volatile, "How are")
        XCTAssertEqual(transcript.text, "Hello there. How are")
    }

    func testAFinalReplacesTheVolatileTextOfItsRange() {
        var transcript = DictationRangeTranscript()
        transcript.add("wether is nice", start: 0, end: 2, final: false, confidence: nil)
        transcript.add("weather is nice", start: 0, end: 2, final: true, confidence: 0.95)
        XCTAssertEqual(transcript.text, "weather is nice")
    }
}

final class DictationRangeTranscriptShrinkTests: XCTestCase {
    func testAFinalThatDropsMostOfItsWordsKeepsTheShownText() {
        var transcript = DictationRangeTranscript()
        transcript.add("please send a report to the team", start: 0, end: 2.5, final: false, confidence: nil)
        transcript.add("report", start: 0, end: 2.5, final: true, confidence: 0.2)
        XCTAssertEqual(transcript.text, "please send a report to the team")
    }
}

final class DictationAnchoredRemainderTests: XCTestCase {
    func testTheRemainderFollowsTheLastTypedWordsEvenWhenTheFinalDroppedAnEarlierWord() {
        XCTAssertEqual(DictationLanguageText.remainder("Send a report to the team before the meeting starts tomorrow", after: "Please send a report to the team before the meeting"), " starts tomorrow")
        XCTAssertEqual(DictationLanguageText.remainder("Please record the team before the meeting starts tomorrow", after: "Please send a report to the team before the meeting"), " starts tomorrow")
    }

    func testNothingIsAddedWhenTheFinalEndsWithTheTypedWords() {
        XCTAssertEqual(DictationLanguageText.remainder("send a report to the team", after: "Please send the report to the team"), "")
    }

    func testRussianAnchors() {
        XCTAssertEqual(DictationLanguageText.remainder("Завтра утром я поеду в офис а вечером мы встретимся с друзьями", after: "Завтра утром я поеду в офис а вечером"), " мы встретимся с друзьями")
    }
}

final class DictationRangeTranscriptEdgeTests: XCTestCase {
    func testAVolatileTailRepeatingTheFinalIsDropped() {
        var transcript = DictationRangeTranscript()
        transcript.add("before the meeting starts", start: 2, end: 4.6, final: false, confidence: nil)
        transcript.add("tomorrow", start: 4.7, end: 5.3, final: false, confidence: nil)
        transcript.add("before the meeting starts tomorrow", start: 2, end: 5.2, final: true, confidence: 0.9)
        XCTAssertEqual(transcript.text, "before the meeting starts tomorrow")
    }

    func testARepeatedTrailingVolatileWordIsNotJoinedTwice() {
        var transcript = DictationRangeTranscript()
        transcript.add("starts tomorrow", start: 0, end: 2, final: true, confidence: 0.9)
        transcript.add("tomorrow", start: 2.6, end: 3, final: false, confidence: nil)
        XCTAssertEqual(transcript.text, "starts tomorrow")
        XCTAssertEqual(transcript.volatile, "")
    }
}
