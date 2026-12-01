import XCTest
@testable import HarnessCore

final class DictationRaceSettleTests: XCTestCase {
    let ms = DictationClock.millisecond

    func testTheLanguageThatHeardTheSpeechWinsOverAnEmptyFirstLanguage() {
        var race = DictationLanguageRace(locales: ["ru-RU", "en-GB"])
        var now: UInt64 = 1_000 * ms
        for text in ["The", "The meeting", "The meeting starts", "The meeting starts at nine", "The meeting starts at nine in the morning"] {
            _ = race.update(1, committed: "", volatile: text, confidence: nil, at: now)
            now += 300 * ms
        }
        _ = race.update(1, committed: "The meeting starts at nine in the morning", volatile: "", confidence: 0.75, at: now)
        XCTAssertEqual(race.settle(finals: [0: "", 1: "The meeting starts at nine in the morning"]), 1)
    }

    func testEnglishTextFromTheRussianModelDoesNotBeatTheEnglishModel() {
        var race = DictationLanguageRace(locales: ["ru-RU", "en-GB"])
        var now: UInt64 = 1_000 * ms
        for text in ["The", "The meeting", "The meeting starts", "The meeting starts at nine", "The meeting starts at nine in the morning"] {
            _ = race.update(1, committed: "", volatile: text, confidence: nil, at: now)
            now += 100 * ms
        }
        _ = race.update(0, committed: "", volatile: "The meeting starts at nine in the morning", confidence: nil, at: now)
        XCTAssertEqual(race.settle(finals: [0: "The meeting starts at nine in the morning", 1: "The meeting starts at nine in the morning"]), 1)
    }

    func testTheMultiLocaleRecognizerKeepsEachFinalWithItsOwnLanguage() async throws {
        let words = ["The", "The meeting", "The meeting starts", "The meeting starts at nine", "The meeting starts at nine in the morning"]
        let russian = DictationLanguageTests.ScriptedRecognizer(script: [], final: "")
        let english = DictationLanguageTests.ScriptedRecognizer(script: words.map { DictationTranscriptUpdate(volatile: $0) } + [DictationTranscriptUpdate(committed: words[4], confidence: 0.75)], final: words[4])
        var clock: UInt64 = 1_000 * ms
        let lock = NSLock()
        let recognizer = DictationMultiLocaleRecognizer(kind: .dictationTranscriber, candidates: [(Locale(identifier: "ru-RU"), russian), (Locale(identifier: "en-GB"), english)], now: { lock.withLock { clock } })
        var lines: [String] = []
        recognizer.log = { line in lock.withLock { lines.append(line) } }
        try await recognizer.prepare(locale: Locale(identifier: "ru-RU"))
        recognizer.begin()
        for _ in 0..<6 {
            recognizer.append([0])
            lock.withLock { clock += 100 * ms }
        }
        let text = try await recognizer.finish()
        XCTAssertEqual(text, words[4])
        XCTAssertEqual(recognizer.detectedLanguage, "en")
        XCTAssertTrue(lock.withLock { lines }.contains { $0.contains("race → en") })
    }

    final class FinishingRecognizer: DictationRecognizer, @unchecked Sendable {
        let kind = DictationEngineKind.dictationTranscriber
        let relay = DictationUpdateRelay()
        let burst: [DictationTranscriptUpdate]
        let final: String
        let delay: UInt64
        let lock = NSLock()
        var cancelled = false

        init(burst: [DictationTranscriptUpdate], final: String, delay: UInt64) {
            self.burst = burst
            self.final = final
            self.delay = delay
        }

        var onUpdate: DictationUpdateHandler? {
            get { relay.value }
            set { relay.value = newValue }
        }

        func prepare(locale: Locale) async throws {
        }

        func begin() {
        }

        func append(_ samples: [Float]) {
        }

        func finish() async throws -> String {
            try? await Task.sleep(nanoseconds: delay)
            for update in burst {
                relay.send(update)
            }
            try? await Task.sleep(nanoseconds: delay)
            if lock.withLock({ cancelled }) {
                throw DictationRecognitionError.failed("cancelled")
            }
            return final
        }

        func cancel() async {
            lock.withLock { cancelled = true }
        }
    }

    func testARaceDecidedByTheFinalBurstReturnsTheWinnersText() async throws {
        let words = ["Завтра", "Завтра будет", "Завтра будет солнечно", "Завтра будет солнечно и тепло"]
        let english = FinishingRecognizer(burst: [], final: "", delay: 60_000_000)
        let russian = FinishingRecognizer(burst: words.map { DictationTranscriptUpdate(volatile: $0) } + [DictationTranscriptUpdate(committed: words[3], confidence: 0.73)], final: words[3], delay: 10_000_000)
        var clock: UInt64 = 1_000 * ms
        let lock = NSLock()
        let recognizer = DictationMultiLocaleRecognizer(kind: .dictationTranscriber, candidates: [(Locale(identifier: "en-GB"), english), (Locale(identifier: "ru-RU"), russian)], now: { lock.withLock { clock += 600 * self.ms; return clock } })
        var lines: [String] = []
        recognizer.log = { line in lock.withLock { lines.append(line) } }
        try await recognizer.prepare(locale: Locale(identifier: "en-GB"))
        recognizer.begin()
        recognizer.append([0])
        do {
            let text = try await recognizer.finish()
            XCTAssertEqual(text, words[3])
        } catch {
            XCTFail("finish threw \(error)")
        }
        XCTAssertEqual(recognizer.detectedLanguage, "ru")
        XCTAssertTrue(lock.withLock { lines }.contains { $0.contains("race → ru") })
    }

    func testFinalsStayWithTheirOwnLanguageWhenNothingWasDecidedWhileSpeaking() async throws {
        let text = "The meeting starts at nine in the morning"
        let russian = FinishingRecognizer(burst: [], final: "", delay: 5_000_000)
        let english = FinishingRecognizer(burst: [DictationTranscriptUpdate(committed: text, confidence: 0.88)], final: text, delay: 20_000_000)
        let lock = NSLock()
        let recognizer = DictationMultiLocaleRecognizer(kind: .dictationTranscriber, candidates: [(Locale(identifier: "ru-RU"), russian), (Locale(identifier: "en-GB"), english)], now: { 1_000 * self.ms })
        var lines: [String] = []
        recognizer.log = { line in lock.withLock { lines.append(line) } }
        try await recognizer.prepare(locale: Locale(identifier: "ru-RU"))
        recognizer.begin()
        recognizer.append([0])
        let result = try await recognizer.finish()
        XCTAssertEqual(result, text)
        XCTAssertEqual(recognizer.detectedLanguage, "en")
        XCTAssertTrue(lock.withLock { lines }.contains { $0.contains("finals ru=0 en=41") })
    }

    func testARaceThatHeardNothingDetectsNoLanguage() async throws {
        let russian = FinishingRecognizer(burst: [], final: "", delay: 1_000_000)
        let english = FinishingRecognizer(burst: [], final: "", delay: 2_000_000)
        let recognizer = DictationMultiLocaleRecognizer(kind: .dictationTranscriber, candidates: [(Locale(identifier: "ru-RU"), russian), (Locale(identifier: "en-GB"), english)], now: { 1_000 * self.ms })
        try await recognizer.prepare(locale: Locale(identifier: "ru-RU"))
        recognizer.begin()
        recognizer.append([0])
        _ = try? await recognizer.finish()
        XCTAssertNil(recognizer.detectedLanguage)
    }
}
