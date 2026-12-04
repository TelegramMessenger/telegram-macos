import XCTest
@testable import LocalAgent

final class AIAssistantCallRecorderTests: LocalAgentTestCase {
    func testWavIsDownsampledMonoPCM() throws {
        let samples = (0 ..< 48000).map { Float(sin(Double($0) / 10)) * 0.5 }
        let data = try XCTUnwrap(AIAssistantCallRecorder.wav(samples, sampleRate: 48000))
        XCTAssertEqual(String(data: data.prefix(4), encoding: .ascii), "RIFF")
        XCTAssertEqual(String(data: data.subdata(in: 8 ..< 16), encoding: .ascii), "WAVEfmt ")
        let rate = data.subdata(in: 24 ..< 28).withUnsafeBytes { $0.load(as: UInt32.self) }
        XCTAssertEqual(rate, 16000)
        XCTAssertEqual(data.count, 44 + 16000 * 2)
    }

    func testSilenceIsSkipped() {
        XCTAssertFalse(AIAssistantCallRecorder.hasSpeech([Float](repeating: 0.0001, count: 1000)))
        XCTAssertTrue(AIAssistantCallRecorder.hasSpeech((0 ..< 1000).map { Float(sin(Double($0))) * 0.2 }))
        XCTAssertFalse(AIAssistantCallRecorder.hasSpeech([]))
    }

    func testSpeakerTurnsCutAfterASustainedChange() {
        var segmenter = AIAssistantSpeakerSegmenter()
        XCTAssertEqual(AIAssistantSpeakerSegmenter.label(mic: 0.05, remote: 0.001), AIAssistantSpeakerSegmenter.me)
        XCTAssertEqual(AIAssistantSpeakerSegmenter.label(mic: 0.001, remote: 0.05), AIAssistantSpeakerSegmenter.remote)
        XCTAssertNil(AIAssistantSpeakerSegmenter.label(mic: 0.001, remote: 0.001))
        XCTAssertNil(AIAssistantSpeakerSegmenter.label(mic: 0.05, remote: 0.05))
        var position = 0
        for _ in 0 ..< 20 {
            XCTAssertNil(segmenter.add("Alice", at: position))
            position += 100
        }
        for _ in 0 ..< 3 {
            XCTAssertNil(segmenter.add("Bob", at: position))
            position += 100
        }
        XCTAssertNil(segmenter.add(nil, at: position))
        position += 100
        XCTAssertNil(segmenter.add("Alice", at: position))
        position += 100
        let switchAt = position
        var cut: (position: Int, speaker: String?)?
        for _ in 0 ..< AIAssistantSpeakerSegmenter.switchBlocks {
            cut = cut ?? segmenter.add("Bob", at: position)
            position += 100
        }
        XCTAssertEqual(cut?.position, switchAt)
        XCTAssertEqual(cut?.speaker, "Alice")
        XCTAssertEqual(segmenter.current, "Bob")
    }
}

final class AIAssistantDominantSpeakerTests: LocalAgentTestCase {
    private func run(_ tracker: inout AIAssistantDominantSpeaker, _ levels: [String: Double], from start: Double, seconds: Double) -> String? {
        var time = start
        var result: String?
        while time < start + seconds {
            result = tracker.update(levels, at: time)
            time += 0.1
        }
        return result
    }

    func testPicksOneLoudestSpeakerAndIgnoresBackgroundNoise() {
        var tracker = AIAssistantDominantSpeaker()
        XCTAssertEqual(run(&tracker, ["Alex": 0.5, "Igor": 0.08], from: 0, seconds: 1), "Alex")
        XCTAssertEqual(run(&tracker, ["Alex": 0.4, "Igor": 0.3], from: 1, seconds: 2), "Alex", "a similar level never takes over")
        XCTAssertEqual(run(&tracker, ["Igor": 0.02], from: 3, seconds: 0.5), "Alex", "short pauses keep the speaker")
        XCTAssertNil(run(&tracker, ["Igor": 0.02], from: 3.5, seconds: 2), "noise below the threshold is nobody")
    }

    func testSwitchesOnlyAfterTheOtherIsClearlyLouderForAMoment() {
        var tracker = AIAssistantDominantSpeaker()
        _ = run(&tracker, ["Alex": 0.5], from: 0, seconds: 1)
        XCTAssertEqual(run(&tracker, ["Alex": 0.05, "Igor": 0.6], from: 1, seconds: 0.2), "Alex", "a blip doesn't switch")
        XCTAssertEqual(run(&tracker, ["Igor": 0.6], from: 1.2, seconds: 1.5), "Igor")
    }

    func testDropsKnownWhisperHallucinations() {
        XCTAssertTrue(AIAssistantDominantSpeaker.isHallucination("субтитров."))
        XCTAssertTrue(AIAssistantDominantSpeaker.isHallucination("Продолжение следует..."))
        XCTAssertTrue(AIAssistantDominantSpeaker.isHallucination("Thank you for watching!"))
        XCTAssertTrue(AIAssistantDominantSpeaker.isHallucination("..."))
        XCTAssertFalse(AIAssistantDominantSpeaker.isHallucination("закончиться, я могу выкатить."))
        XCTAssertFalse(AIAssistantDominantSpeaker.isHallucination("You should ship it today"))
    }
}

final class AIAssistantCallLanguageTests: LocalAgentTestCase {
    func testStartsWithTheRememberedLanguageAndIgnoresOneOffMisdetections() {
        var language = AIAssistantCallLanguage(initial: "ru")
        XCTAssertFalse(language.shouldProbe())
        XCTAssertEqual((1 ... 3).map { _ in language.shouldProbe() }, [false, false, false])
        XCTAssertTrue(language.shouldProbe(), "every fifth chunk is checked")
        XCTAssertFalse(language.observe("en", textLength: 120), "a single English guess is redone in Russian")
        XCTAssertEqual(language.current, "ru")
        XCTAssertTrue(language.observe("ru", textLength: 80))
        XCTAssertFalse(language.observe("en", textLength: 80))
        XCTAssertTrue(language.observe("en", textLength: 80), "two in a row switch the call")
        XCTAssertEqual(language.current, "en")
    }

    func testLocksOnlyAfterThreeVotesWhenNothingIsRemembered() {
        var language = AIAssistantCallLanguage(initial: nil)
        XCTAssertTrue(language.shouldProbe())
        XCTAssertTrue(language.observe("en", textLength: 50))
        XCTAssertTrue(language.observe("ru", textLength: 50))
        XCTAssertTrue(language.observe("ru", textLength: 5), "short text doesn't vote")
        XCTAssertNil(language.current)
        _ = language.observe("ru", textLength: 50)
        _ = language.observe("ru", textLength: 50)
        XCTAssertEqual(language.current, "ru")
    }
}
