import XCTest
@testable import HarnessCore

final class DictationVoicedTests: XCTestCase {
    let automatic = DictationEnginePlan(choice: .automatic, primary: .dictationTranscriber, fallback: .whisper)

    func noise(_ seconds: Double, level: Float, seed: UInt64) -> [Float] {
        var state = seed
        return (0..<Int(seconds * DictationAudioFormat.sampleRate)).map { _ in
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return (Float(state >> 40) / Float(1 << 24) - 0.5) * 2 * level
        }
    }

    func tone(_ seconds: Double, level: Float) -> [Float] {
        (0..<Int(seconds * DictationAudioFormat.sampleRate)).map { level * sin(Float($0) * 2 * .pi * 220 / Float(DictationAudioFormat.sampleRate)) }
    }

    func testSilenceAndRoomNoiseHaveNoVoicedTime() {
        XCTAssertEqual(DictationLevels.voicedSeconds(noise(4, level: 0.001, seed: 1)[...]), 0, accuracy: 0.1)
        XCTAssertEqual(DictationLevels.voicedSeconds(noise(4, level: 0.01, seed: 2)[...]), 0, accuracy: 0.1)
    }

    func testSpeechLoudEnoughOverTheFloorCounts() {
        let clip = noise(1, level: 0.003, seed: 3) + tone(1.5, level: 0.05) + noise(1, level: 0.003, seed: 4)
        XCTAssertEqual(DictationLevels.voicedSeconds(clip[...]), 1.5, accuracy: 0.1)
    }

    func testAClickIsNotSpeech() {
        let clip = noise(1.5, level: 0.002, seed: 5) + tone(0.1, level: 0.2) + noise(1.5, level: 0.002, seed: 6)
        XCTAssertLessThan(DictationLevels.voicedSeconds(clip[...]), DictationFallback.retryVoicedSeconds)
    }

    func testWhisperRunsAfterAnEmptyAppleResultOnlyWhenThereWasVoice() {
        XCTAssertEqual(DictationFallback.decide(engine: .dictationTranscriber, result: .success(""), loudestDBFS: -30, plan: automatic, retried: false, voicedSeconds: 1.4), .retry(.whisper))
        XCTAssertEqual(DictationFallback.decide(engine: .dictationTranscriber, result: .success(""), loudestDBFS: -30, plan: automatic, retried: false, voicedSeconds: 0.1), .discard)
        XCTAssertEqual(DictationFallback.decide(engine: .dictationTranscriber, result: .failure(.noSpeech), loudestDBFS: -30, plan: automatic, retried: false, voicedSeconds: 0.2), .discard)
        XCTAssertEqual(DictationFallback.decide(engine: .dictationTranscriber, result: .failure(.failed("x")), loudestDBFS: -30, plan: automatic, retried: false, voicedSeconds: 0.1), .retry(.whisper))
    }
}
