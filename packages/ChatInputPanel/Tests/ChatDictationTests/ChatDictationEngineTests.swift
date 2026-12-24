import Foundation
import PlatformServices
import XCTest
@testable import ChatDictation

private final class ScriptedTask: PlatformSpeechTask {
    let audioLimit: TimeInterval?, whileStarting: () -> Void
    var send: (PlatformSpeechEvent) -> Void = { _ in }
    var samples: [Float] = [], audioEnds = 0, cancels = 0

    init(limit: TimeInterval?, whileStarting: @escaping () -> Void) { (audioLimit, self.whileStarting) = (limit, whileStarting) }
    func start(_ handler: @escaping (PlatformSpeechEvent) -> Void) {
        whileStarting()
        send = handler
    }
    func append(_ samples: [Float]) { self.samples += samples }
    func endAudio() { audioEnds += 1 }
    func cancel() { cancels += 1 }
}

private final class ScriptedRecognizer: PlatformSpeechRecognizer {
    let limit: TimeInterval?
    var tasks: [ScriptedTask] = [], whileStarting: () -> Void = {}

    init(limit: TimeInterval?) { self.limit = limit }
    func makeTask(sampleRate: Double) -> PlatformSpeechTask {
        tasks.append(ScriptedTask(limit: limit, whileStarting: whileStarting))
        return tasks[tasks.count - 1]
    }
}

private final class ScriptedSpeech: PlatformSpeech {
    let isSupported = true
    let onDevice: [String: Bool]
    var limit: TimeInterval?, requests: [String] = [], recognizers: [ScriptedRecognizer] = []

    init(onDevice: [String: Bool]) { self.onDevice = onDevice }
    var supportedLocales: [String] { onDevice.keys.sorted() }
    func requestAuthorization(_ completion: @escaping (Bool) -> Void) { completion(true) }
    func isAvailable(locale: String, requiresOnDevice: Bool) -> Bool { onDevice[locale].map { $0 || !requiresOnDevice } ?? false }
    func makeRecognizer(locale: String, requiresOnDevice: Bool, punctuates: @escaping () -> Bool, completion: @escaping (PlatformSpeechRecognizer?) -> Void) {
        requests.append(locale + (requiresOnDevice ? " on device" : ""))
        guard isAvailable(locale: locale, requiresOnDevice: requiresOnDevice) else { return completion(nil) }
        recognizers.append(ScriptedRecognizer(limit: limit))
        completion(recognizers.last)
    }
}

private final class ScriptedSource: ChatDictationSource {
    let sampleRate: Double = 10
    var onLevel: ((CGFloat) -> Void)?, onEnded: (() -> Void)?
    var feed: ([Float]) -> Void = { _ in }, stops = 0

    func start(_ consume: @escaping ([Float]) -> Void) { feed = consume }
    func finish(_ completion: @escaping () -> Void) { completion() }
    func stop() { stops += 1 }
}

final class ChatDictationEngineTests: XCTestCase {
    private let source = ScriptedSource()
    private var transcripts: [String] = [], finishes: [ChatDictationError?] = []

    private func make(_ speech: ScriptedSpeech, selection: String? = nil, requiresOnDevice: Bool = false) -> Result<ChatDictationEngine, ChatDictationError>? {
        let previous = Platform.current
        Platform.install(Platform.headless(speech: speech))
        defer { Platform.install(previous) }
        var made: Result<ChatDictationEngine, ChatDictationError>?
        ChatDictationEngineFactory.make(selection: selection, chatLanguage: nil, suggestedLanguages: ["en-US", "ru-RU", "de-DE", "es-ES"], requiresOnDevice: requiresOnDevice, source: source) { made = $0 }
        return made
    }

    private func start(_ speech: ScriptedSpeech, selection: String? = nil) throws -> ChatDictationEngine {
        let engine = try XCTUnwrap(make(speech, selection: selection)).get()
        engine.onTranscript = { [weak self] in self?.transcripts.append($0) }
        engine.onFinish = { [weak self] in self?.finishes.append($0) }
        engine.start()
        return engine
    }

    private func failure(_ result: Result<ChatDictationEngine, ChatDictationError>?) -> ChatDictationError? {
        if case let .failure(error)? = result { return error }
        return nil
    }

    func testLanguagesAreTriedInOrderAndTheSecondMustRunOnDevice() {
        let speech = ScriptedSpeech(onDevice: ["en_US": false, "ru_RU": false, "de_DE": true, "es_ES": true])
        XCTAssertNil(failure(make(speech)))
        XCTAssertEqual(speech.requests, ["en_US", "ru_RU on device", "de_DE on device"])
        XCTAssertEqual(speech.recognizers.count, 2)

        speech.requests = []
        XCTAssertNil(failure(make(speech, requiresOnDevice: true)))
        XCTAssertEqual(speech.requests, ["en_US on device", "ru_RU on device", "de_DE on device", "es_ES on device"])
        XCTAssertEqual(speech.recognizers.count, 4)
        XCTAssertEqual(failure(make(speech, selection: "ru", requiresOnDevice: true)), .unavailable)
        XCTAssertEqual(failure(make(speech, selection: "fr")), .unsupportedLanguage)
        XCTAssertEqual(failure(make(ScriptedSpeech(onDevice: [:]))), .unsupportedLanguage)
    }

    func testAudioPastTheLimitWaitsForTheNextTask() throws {
        let speech = ScriptedSpeech(onDevice: ["en_US": false])
        speech.limit = 2
        let engine = try start(speech, selection: "en"), recognizer = speech.recognizers[0], first = recognizer.tasks[0]
        source.feed([Float](repeating: 1, count: 15))
        XCTAssertEqual(first.audioEnds, 0)
        source.feed([Float](repeating: 1, count: 5))
        source.feed([2, 3])
        XCTAssertEqual([first.samples.count, first.audioEnds], [20, 1])
        engine.stop()
        XCTAssertEqual(first.audioEnds, 1)
        first.send(.transcript("one", confidence: nil, isFinal: false))
        first.send(.transcript("one two", confidence: nil, isFinal: true))
        first.send(.ended(.completed))

        let second = recognizer.tasks[1]
        XCTAssertEqual(second.samples, [2, 3])
        XCTAssertEqual(second.audioEnds, 1)
        first.send(.transcript("late", confidence: nil, isFinal: true))
        second.send(.transcript("three", confidence: nil, isFinal: true))
        second.send(.ended(.completed))
        XCTAssertEqual(transcripts, ["one", "one two", "one two three"])
        XCTAssertEqual(finishes, [nil])
        XCTAssertEqual(recognizer.tasks.count, 2)
    }

    func testSilenceStartsANewTaskAtMostOnceASecond() throws {
        let speech = ScriptedSpeech(onDevice: ["en_US": true])
        let engine = try start(speech, selection: "en"), recognizer = speech.recognizers[0]
        recognizer.tasks[0].send(.transcript("one", confidence: nil, isFinal: false))
        recognizer.whileStarting = { [source] in source.feed([1]) }
        recognizer.tasks[0].send(.ended(.silence))
        source.feed([2])
        XCTAssertEqual(recognizer.tasks.map(\.samples), [[], [1, 2]], "audio that arrives while the next task starts belongs to it")
        recognizer.tasks[1].send(.transcript("two", confidence: nil, isFinal: false))
        XCTAssertEqual(transcripts, ["one", "one two"])
        recognizer.tasks[1].send(.ended(.silence))
        XCTAssertEqual(recognizer.tasks.count, 2)
        XCTAssertEqual(finishes, [nil])
        XCTAssertEqual(source.stops, 1)
        engine.cancel()
    }

    func testOnlyAFailureWithoutWordsIsReported() throws {
        for (words, end, expected) in [("", .failed, .failed), ("word", .failed, nil), ("", .stopped, nil)] as [(String, PlatformSpeechEnd, ChatDictationError?)] {
            let speech = ScriptedSpeech(onDevice: ["en_US": true]), engine = try start(speech, selection: "en")
            finishes = []
            speech.recognizers[0].tasks[0].send(.transcript(words, confidence: nil, isFinal: false))
            speech.recognizers[0].tasks[0].send(.ended(end))
            XCTAssertEqual(finishes, [expected])
            engine.cancel()
        }
    }

    func testTheRemainingLanguageGoesOnWhenTheOtherEnds() throws {
        let speech = ScriptedSpeech(onDevice: ["en_US": true, "ru_RU": true])
        let engine = try start(speech), english = speech.recognizers[0].tasks[0], russian = speech.recognizers[1].tasks[0]
        source.feed([1])
        russian.send(.transcript("привет", confidence: 0.9, isFinal: false))
        english.send(.ended(.failed))
        source.feed([2])
        XCTAssertEqual([english.samples, russian.samples], [[1], [1, 2]])
        XCTAssertEqual(transcripts, ["привет", "привет"])
        XCTAssertEqual(finishes, [])
        engine.cancel()
        XCTAssertEqual(russian.cancels, 1)
        russian.send(.transcript("поздно", confidence: nil, isFinal: true))
        russian.send(.ended(.completed))
        XCTAssertEqual(speech.recognizers[1].tasks.count, 1)
        XCTAssertEqual(transcripts.count, 2)
        XCTAssertEqual(finishes, [])
    }

    func testWordsStayWhenTheirLanguageEndsFirst() throws {
        for (end, other) in [(.failed, ""), (.stopped, "hell owe")] as [(PlatformSpeechEnd, String)] {
            let speech = ScriptedSpeech(onDevice: ["en_US": true, "ru_RU": true])
            let engine = try start(speech), english = speech.recognizers[0].tasks[0], russian = speech.recognizers[1].tasks[0]
            (transcripts, finishes) = ([], [])
            russian.send(.transcript(other, confidence: 0.1, isFinal: false))
            english.send(.transcript("hello", confidence: 0.9, isFinal: false))
            english.send(.ended(end))
            russian.send(.transcript("late", confidence: 0.9, isFinal: true))
            XCTAssertEqual(transcripts.last, "hello")
            XCTAssertEqual(finishes, [nil])
            XCTAssertEqual(russian.cancels, 1)
            engine.cancel()
        }
    }
}
