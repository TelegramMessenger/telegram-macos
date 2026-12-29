import XCTest
import NamedPipeFixtures
import TelegramCore
@testable import OnDeviceSpeech

final class SpeechRecognitionTests: XCTestCase {
    func testSpeechEventDecodingAcceptsValidDataAndRejectsMalformedData() {
        let commit = Data(#"[{"type":"commit","words":[{"text":"é","start":0.0,"end":0.4,"join":true}]}]"#.utf8)
        XCTAssertEqual(SpeechSession.decode(commit).count, 1)
        guard case .commit(let words)? = SpeechSession.decode(commit).first else {
            return XCTFail("expected a commit event")
        }
        XCTAssertEqual(words.first?.text, "é")
        XCTAssertEqual(words.first?.start, 0)
        XCTAssertEqual(words.first?.end, 0.4)
        XCTAssertEqual(words.first?.join, true)
        XCTAssertTrue(SpeechSession.decode(Data("not json".utf8)).isEmpty)
    }

    func testSpeakerLanguagesRoundTripThroughAccountPreferences() {
        let history = CaptionLanguages.History(entries: [.init(peer: 7, language: "no"), .init(peer: 8, language: "en")])
        XCTAssertEqual(EnginePreferencesEntry(history)?.get(CaptionLanguages.History.self), history)
    }

    private var directory: URL!

    override func setUpWithError() throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("SpeechRecognitionTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func file(_ name: String, _ bytes: [UInt8]) throws -> URL {
        let url = directory.appendingPathComponent(name)
        try Data(bytes).write(to: url)
        return url
    }

    private func damagedFiles() throws -> [URL] {
        return [
            try file("empty", []),
            try file("one-byte", [0x08]),
            try file("onnx-header", [0x08, 0x08, 0x12, 0x06] + [UInt8](repeating: 0, count: 60)),
            try file("tinylid-header", Array("TLID".utf8) + [1, 0, 0, 0, 0x50, 0, 0, 0]),
            try file("tzf-header", Array("TZF3".utf8) + [0x42, 0, 0, 0]),
            try file("garbage", (0 ..< 4096).map { UInt8(truncatingIfNeeded: $0 &* 131 &+ 7) }),
            directory.appendingPathComponent("missing"),
        ]
    }

    func testDamagedSpeechAssetsAreRejected() throws {
        let files = try damagedFiles()
        for model in files {
            XCTAssertFalse(validateSpeechVAD(model), model.lastPathComponent)
            XCTAssertNil(SpeechLanguageModel(url: model), model.lastPathComponent)
            for vad in files {
                XCTAssertNil(SpeechRecognizer(model: model, vad: vad), "\(model.lastPathComponent) \(vad.lastPathComponent)")
            }
        }
    }

    func testPackedModelsUnpackWithinTheLimitAndNeverReplaceAFile() throws {
        let packed: [UInt8] = [
            0x1f, 0x8b, 0x08, 0x00, 0x00, 0x00, 0x00, 0x00, 0x02, 0xff, 0xed, 0xc7, 0xb1, 0x09, 0x00, 0x20,
            0x0c, 0x00, 0xb0, 0x57, 0xfa, 0x9b, 0x16, 0x1c, 0x94, 0x0a, 0xfd, 0x1f, 0xbc, 0xc0, 0x0f, 0x92,
            0x2d, 0x7d, 0x33, 0xc7, 0x8a, 0x53, 0x33, 0x77, 0xb4, 0x88, 0x88, 0x88, 0x88, 0x88, 0x88, 0x88,
            0x88, 0x88, 0xc8, 0x3f, 0x0f, 0xc2, 0xc4, 0x4a, 0x51, 0x50, 0x14, 0x00, 0x00,
        ]
        let model = Data(String(repeating: "speech model ", count: 400).utf8)
        let source = try file("модель.gz", packed)
        let stage = directory.appendingPathComponent("модель.stage")
        XCTAssertFalse(SpeechModelFiles.unpack(source, to: stage, maximumSize: model.count - 1))
        XCTAssertFalse(FileManager.default.fileExists(atPath: stage.path))
        XCTAssertTrue(SpeechModelFiles.unpack(source, to: stage, maximumSize: model.count))
        XCTAssertEqual(try Data(contentsOf: stage), model)
        XCTAssertFalse(SpeechModelFiles.unpack(source, to: stage))
        XCTAssertEqual(try Data(contentsOf: stage), model)

        var damaged = packed
        damaged[damaged.count - 5] ^= 1
        for (name, bytes) in [("damaged", damaged), ("short", Array(packed.dropLast(9))), ("empty", [])] {
            let target = directory.appendingPathComponent(name + ".stage")
            XCTAssertFalse(SpeechModelFiles.unpack(try file(name + ".gz", bytes), to: target), name)
            XCTAssertFalse(FileManager.default.fileExists(atPath: target.path), name)
        }
        XCTAssertFalse(SpeechModelFiles.unpack(directory.appendingPathComponent("missing"), to: directory.appendingPathComponent("missing.stage")))
    }

    func testModelFilesAreIdentifiedByFileAndNotByPath() throws {
        let first = try file("первая.model", [1, 2, 3])
        let second = try file("second.model", [1, 2, 3])
        let moved = directory.appendingPathComponent("moved.model")
        let identity = try SpeechModelFiles(recognizer: first, voiceDetector: second).identity
        XCTAssertNotEqual(try SpeechModelFiles(recognizer: second, voiceDetector: first).identity, identity)
        try FileManager.default.moveItem(at: first, to: moved)
        XCTAssertEqual(try SpeechModelFiles(recognizer: moved, voiceDetector: second).identity, identity)
        XCTAssertThrowsError(try SpeechModelFiles(recognizer: try file("empty", []), voiceDetector: second))
        XCTAssertThrowsError(try SpeechModelFiles(recognizer: directory.appendingPathComponent("missing"), voiceDetector: second))
    }

    func testAPipeIsNotWaitedFor() throws {
        let second = try file("second.model", [1, 2, 3])
        XCTAssertFalse(NamedPipe.blocks(in: directory) { _ = try? SpeechModelFiles(recognizer: URL(fileURLWithPath: $0), voiceDetector: second) })
    }

    private static let recordedSpeech: [(name: String, language: String, samples: Int, session: String, file: String)] = [
        ("en-Daniel", "en", 149_535,
         "The weather in London was gray this morning, but by noon the sun came out, we walked along the river and talked about the new project, then we had lunch near the station.",
         "The weather in London was gray this morning, but by noon the sun came out, we walked along the river and talked about the new project, then we had lunch near the station."),
        ("ru-first", "ru", 126_446,
         "Сегодня утром в Москве шёл снег. Мы встретились у метро и пошли в кафе. Там мы долго говорили о новой работе и о планах на лето.",
         "Сегодня утром в Москве шёл снег. Мы встретились у метро и пошли в кафе, там мы долго говорили о новой работе и о планах на лето."),
        ("uk-Lesya", "uk", 128_325,
         "Сьогодні в Києві тепла погода. Ми гуляли парком і розмовляли про нову книжку. Увечері ми повернулися додому.",
         "Сьогодні в Києві тепла погода. Ми гуляли парком і розмовляли про нову книжку. Увечері ми повернулися додому..."),
    ]

    private func samples(_ url: URL) throws -> [Float] {
        let bytes = [UInt8](try Data(contentsOf: url))
        return stride(from: 0, to: bytes.count - 3, by: 4).map { index in
            let bits = UInt32(bytes[index]) | UInt32(bytes[index + 1]) << 8 | UInt32(bytes[index + 2]) << 16 | UInt32(bytes[index + 3]) << 24
            return Float(bitPattern: bits)
        }
    }

    func testPublicModelsRecognizeAPublicRecording() throws {
        guard let corpus = ProcessInfo.processInfo.environment["ON_DEVICE_SPEECH_CORPUS"].map({ URL(fileURLWithPath: $0) }) else { throw XCTSkip("ON_DEVICE_SPEECH_CORPUS is not set") }
        let recording = corpus.appendingPathComponent("en-jfk.f32"), languages = corpus.appendingPathComponent("tinylid.bin")
        guard FileManager.default.fileExists(atPath: recording.path) else { throw XCTSkip("en-jfk.f32 is not in the corpus") }
        let recognizer = try XCTUnwrap(SpeechRecognizer(model: corpus.appendingPathComponent("en-ru-uk.tzf"), vad: corpus.appendingPathComponent("silero_vad.onnx")))
        let pcm = try samples(recording), route = SpeechRoute(key: "en", candidates: ["en"], languages: ["en"], variants: [:])
        let session = try XCTUnwrap(recognizer.session(route: route))
        var spoken: [SpeechWord] = [], replayed: [SpeechWord] = []
        for case let .commit(words) in stride(from: 0, to: pcm.count, by: 5_120).flatMap({ session.push(pcm[$0...].prefix(5_120)) }) + session.finish() { spoken += words }
        XCTAssertTrue(recognizer.transcribe(pcm, route: route) { words, _ in
            replayed += words
            return true
        })
        let words = "and so my fellow americans ask not what your country can do for you ask what you can do for your country"
        for heard in [spoken, replayed] {
            XCTAssertEqual(SpeechWord.text(heard).lowercased().split { !$0.isLetter }.joined(separator: " "), words)
        }
        XCTAssertEqual(try XCTUnwrap(SpeechLanguageModel(url: languages)?.predict(pcm)).language(minimum: 0.6), "en")
    }

    func testRecordedSpeechMatchesTheKnownTranscripts() throws {
        guard let path = ProcessInfo.processInfo.environment["ON_DEVICE_SPEECH_CORPUS"] else {
            throw XCTSkip("ON_DEVICE_SPEECH_CORPUS is not set")
        }
        let corpus = URL(fileURLWithPath: path)
        guard Self.recordedSpeech.contains(where: { FileManager.default.fileExists(atPath: corpus.appendingPathComponent("\($0.name).f32").path) }) else { throw XCTSkip("none of the recordings is in the corpus") }
        XCTAssertTrue(validateSpeechVAD(corpus.appendingPathComponent("silero_vad.onnx")))
        let recognizer = try XCTUnwrap(SpeechRecognizer(model: corpus.appendingPathComponent("en-ru-uk.tzf"), vad: corpus.appendingPathComponent("silero_vad.onnx")))
        for speech in Self.recordedSpeech {
            let pcm = try samples(corpus.appendingPathComponent("\(speech.name).f32"))
            XCTAssertEqual(pcm.count, speech.samples, speech.name)
            let route = SpeechRoute(key: speech.language, candidates: [speech.language], languages: [speech.language], variants: [:])
            for chunk in [160, 1_600, 5_120] {
                let session = try XCTUnwrap(recognizer.session(route: route))
                var events: [SpeechEvent] = []
                for cursor in stride(from: 0, to: pcm.count, by: chunk) {
                    events += session.push(pcm[cursor...].prefix(chunk))
                }
                events += session.finish()
                XCTAssertTrue(session.push(pcm[0 ..< 0]).isEmpty)
                var committed: [SpeechWord] = []
                for event in events {
                    if case let .commit(words) = event { committed += words }
                }
                XCTAssertEqual(SpeechWord.text(committed), speech.session, "\(speech.name) \(chunk)")
            }
            var words: [SpeechWord] = []
            var progress: [Float] = []
            let completed = recognizer.transcribe(pcm, route: route) { piece, done in
                words += piece
                progress.append(done)
                return true
            }
            XCTAssertTrue(completed, speech.name)
            XCTAssertEqual(SpeechWord.text(words), speech.file, speech.name)
            XCTAssertEqual(progress.last, 1, speech.name)
            let stopped = recognizer.transcribe(pcm, route: route) { _, _ in false }
            XCTAssertFalse(stopped, speech.name)
        }
        let empty = recognizer.transcribe([], route: SpeechRoute(key: "en", candidates: ["en"], languages: ["en"], variants: [:])) { _, _ in false }
        XCTAssertTrue(empty)
        XCTAssertNil(recognizer.session(route: SpeechRoute(key: "xx", candidates: ["xx"], languages: ["xx"], variants: [:])))

        if FileManager.default.fileExists(atPath: corpus.appendingPathComponent("tinylid.bin").path) {
            let identifier = try XCTUnwrap(SpeechLanguageModel(url: corpus.appendingPathComponent("tinylid.bin")))
            let english = try samples(corpus.appendingPathComponent("en-Daniel.f32"))
            var long = english
            while long.count < 40 * 16_000 { long += english }
            for input in [english, long] {
                let verdict = try XCTUnwrap(identifier.predict(input))
                XCTAssertFalse(verdict.probabilities.isEmpty)
                XCTAssertTrue(verdict.probabilities.values.allSatisfy(\.isFinite))
                XCTAssertEqual(verdict.speechSeconds, Double(input.count) / 16_000)
            }
        }
    }
}
