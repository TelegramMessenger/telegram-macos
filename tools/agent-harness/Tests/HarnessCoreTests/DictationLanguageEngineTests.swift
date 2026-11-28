import AVFoundation
import Speech
import XCTest
@testable import HarnessCore

final class DictationLanguageEngineTests: XCTestCase {
    func speech(_ text: String, voice: String) throws -> [Float] {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("dictation-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let output = directory.appendingPathComponent("speech.aiff")
        let say = Process()
        say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = ["-v", voice, "-o", output.path, text]
        try say.run()
        say.waitUntilExit()
        guard say.terminationStatus == 0 else {
            throw XCTSkip("say -v \(voice) failed with \(say.terminationStatus)")
        }
        let file = try AVAudioFile(forReading: output)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let resampler = try XCTUnwrap(DictationResampler(input: file.processingFormat))
        let silence = [Float](repeating: 0, count: 8_000)
        return silence + resampler.convert(buffer) + resampler.convert(mono: [Float](repeating: 0, count: Int(file.processingFormat.sampleRate))) + silence
    }

    func words(_ text: String) -> [String] {
        DictationLanguageText.words(text)
    }

    func race(_ text: String, voice: String) async throws -> (text: String, language: String?, updates: Int) {
        guard #available(macOS 26.0, *) else {
            throw XCTSkip("DictationTranscriber needs macOS 26")
        }
        let locales = [Locale(identifier: "en-GB"), Locale(identifier: "ru-RU")]
        let onDisk = await DictationTranscriber.installedLocales.map { $0.identifier(.bcp47) }
        var reserved: [Locale] = []
        for locale in locales {
            let module = AppleAnalyzerRecognizer.module(.dictationTranscriber, locale: locale)
            if await AssetInventory.status(forModules: [module]) == .supported, onDisk.contains(locale.identifier(.bcp47)) {
                try? await DictationAssets.shared.install(.dictationTranscriber, locale: locale) { _ in }
                reserved.append(locale)
            }
            guard await AssetInventory.status(forModules: [module]) == .installed else {
                throw XCTSkip("DictationTranscriber assets for \(locale.identifier) aren't installed")
            }
        }
        let release = reserved
        addTeardownBlock {
            for locale in release {
                await DictationAssets.shared.release(locale)
            }
        }
        let samples = try speech(text, voice: voice)
        let recognizer = DictationMultiLocaleRecognizer(kind: .dictationTranscriber, candidates: locales.map { (locale: $0, recognizer: AppleAnalyzerRecognizer(kind: .dictationTranscriber)) })
        let counter = Counter()
        recognizer.onUpdate = { _ in counter.bump() }
        do {
            try await recognizer.prepare(locale: .current)
        } catch let error as DictationRecognitionError {
            throw XCTSkip("DictationTranscriber isn't ready: \(error.message)")
        }
        recognizer.begin()
        var index = 0
        while index < samples.count {
            recognizer.append(Array(samples[index..<min(index + 1_920, samples.count)]))
            index += 1_920
            try await Task.sleep(nanoseconds: 30_000_000)
        }
        let heard = try await recognizer.finish()
        print("multi-locale race heard [\(recognizer.detectedLanguage ?? "?")] \(heard) after \(counter.value) updates")
        return (heard, recognizer.detectedLanguage, counter.value)
    }

    func testDictationRaceHearsRussianSpeechAsRussian() async throws {
        let result = try await race("Привет, как дела? Сегодня хорошая погода.", voice: "Milena")
        XCTAssertEqual(result.language, "ru")
        let heard = words(result.text)
        for word in ["привет", "как", "дела", "сегодня", "хорошая", "погода"] {
            XCTAssertTrue(heard.contains(word), "\(word) missing from \(result.text)")
        }
        XCTAssertGreaterThan(result.updates, 1)
    }

    func testDictationRaceHearsEnglishSpeechAsEnglish() async throws {
        let result = try await race("Hello, how are you? The weather is nice today.", voice: "Daniel")
        XCTAssertEqual(result.language, "en")
        let heard = words(result.text)
        for word in ["hello", "how", "are", "you", "weather", "nice", "today"] {
            XCTAssertTrue(heard.contains(word), "\(word) missing from \(result.text)")
        }
        XCTAssertGreaterThan(result.updates, 1)
    }

    final class Counter: @unchecked Sendable {
        let lock = NSLock()
        var count = 0
        func bump() { lock.withLock { count += 1 } }
        var value: Int { lock.withLock { count } }
    }
}
