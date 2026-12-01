import AVFoundation
import Speech
import XCTest
@testable import HarnessCore

final class DictationEngineTests: XCTestCase {
    func testWhisperGetsTheWholeClipAsAWAVWithTheLanguagesAndAScaledTimeout() async throws {
        var calls: [(Data, [String], TimeInterval)] = []
        let lock = NSLock()
        let whisper = WhisperVMRecognizer(languages: WhisperVMRecognizer.languages(locale: "en-US", extra: ["de", "en"])) { data, languages, timeout in
            lock.withLock { calls.append((data, languages, timeout)) }
            return .success(HarnessTranscript(text: " Hallo Welt. ", language: "de"))
        }
        whisper.begin()
        whisper.append([Float](repeating: 0.1, count: 16_000))
        whisper.append([Float](repeating: 0.1, count: 16_000))
        let text = try await whisper.finish()
        XCTAssertEqual(text, "Hallo Welt.")
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(calls[0].0.count, 44 + 64_000)
        XCTAssertEqual(String(decoding: calls[0].0.prefix(4), as: UTF8.self), "RIFF")
        XCTAssertEqual(calls[0].1, ["en", "de"])
        XCTAssertEqual(calls[0].2, 20)
        XCTAssertEqual(WhisperVMRecognizer.timeout(samples: 16_000 * 60), 30)
    }

    func testWhisperFailuresBecomeDictationErrors() async {
        let whisper = WhisperVMRecognizer(languages: []) { _, _, _ in .failure(HarnessFailure("The agent isn't running. Start it in Dictator.")) }
        whisper.begin()
        whisper.append([0.2, 0.1])
        do {
            _ = try await whisper.finish()
            XCTFail("expected a failure")
        } catch {
            XCTAssertEqual(error as? DictationRecognitionError, .failed("The agent isn't running. Start it in Dictator."))
        }
    }

    func synthesizedSpeech() throws -> [Float] {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("dictation-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let output = directory.appendingPathComponent("speech.aiff")
        let say = Process()
        say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = ["-o", output.path, "hello world this is a dictation test"]
        try say.run()
        say.waitUntilExit()
        guard say.terminationStatus == 0 else {
            throw XCTSkip("say failed with \(say.terminationStatus)")
        }
        let file = try AVAudioFile(forReading: output)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let resampler = try XCTUnwrap(DictationResampler(input: file.processingFormat))
        let silence = [Float](repeating: 0, count: 8_000)
        return silence + resampler.convert(buffer) + resampler.convert(mono: [Float](repeating: 0, count: Int(file.processingFormat.sampleRate))) + silence
    }

    func words(_ text: String) -> String {
        text.lowercased().unicodeScalars.filter { CharacterSet.letters.contains($0) || $0 == " " }.map(String.init).joined()
    }

    func testARealEngineHearsSynthesizedSpeech() async throws {
        let samples = try synthesizedSpeech()
        let recognizer: DictationRecognizer
        let locale: Locale
        if #available(macOS 26.0, *) {
            let kind: DictationEngineKind = SpeechTranscriber.isAvailable ? .speechTranscriber : .dictationTranscriber
            guard let picked = await AppleAnalyzerRecognizer.pickLocale(kind, preferred: "en-US"), picked.language.languageCode == .english else {
                throw XCTSkip("no English locale for \(kind.title)")
            }
            guard await AssetInventory.status(forModules: [AppleAnalyzerRecognizer.module(kind, locale: picked)]) == .installed else {
                throw XCTSkip("\(kind.title) assets for \(picked.identifier) aren't installed")
            }
            recognizer = AppleAnalyzerRecognizer(kind: kind)
            locale = picked
        } else {
            guard SFSpeechRecognizer.authorizationStatus() == .authorized else {
                throw XCTSkip("Speech Recognition isn't authorized for the test process")
            }
            locale = Locale(identifier: "en-US")
            guard LegacySpeechRecognizer.readiness(locale: locale) == .ready else {
                throw XCTSkip("on-device recognition isn't available for en-US")
            }
            recognizer = LegacySpeechRecognizer()
        }
        do {
            try await recognizer.prepare(locale: locale)
        } catch let error as DictationRecognitionError {
            throw XCTSkip("\(recognizer.kind.title) isn't ready: \(error.message)")
        }
        recognizer.begin()
        var index = 0
        while index < samples.count {
            recognizer.append(Array(samples[index..<min(index + 1_920, samples.count)]))
            index += 1_920
        }
        let text = try await recognizer.finish()
        print("\(recognizer.kind.title) heard: \(text)")
        let heard = words(text)
        XCTAssertTrue(heard.contains("hello world"), text)
        XCTAssertTrue(heard.contains("dictation test"), text)
    }
}
