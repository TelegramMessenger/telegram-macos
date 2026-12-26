import Foundation
import PlatformServices
import PlatformWindows
import XCTest

final class WindowsSpeechTests: XCTestCase {
    private final class FakeStream: WindowsSpeechStream {
        let sampleRate: UInt32, receive: (WindowsSpeechEvent) -> Void
        var samples: [Int16] = [], calls: [String] = [], whileWriting: () -> Void = {}

        init(sampleRate: UInt32, receive: @escaping (WindowsSpeechEvent) -> Void) { (self.sampleRate, self.receive) = (sampleRate, receive) }

        func write(_ samples: [Int16]) {
            self.samples += samples
            calls.append("write")
            whileWriting()
        }

        func finish() { calls.append("finish") }
        func close() { calls.append("close") }
        func send(_ kind: WindowsSpeechEventKind, _ text: String = "", status: Int32 = 0) {
            receive(WindowsSpeechEvent(kind: kind.rawValue, text: text, status: status))
        }
    }

    private final class FakeHost: WindowsSpeechHost {
        var installed = [WindowsSpeechEngine(token: "english", attributes: ["Language": "409;9", "Dictation": ""])]
        var names: [UInt32: String] = [0x409: "en-US", 0x809: "en-GB", 0x407: "de-DE", 0x9: "en"]
        var refuses = false, opened: [String] = [], streams: [FakeStream] = []
        var whileOpening: (FakeStream) -> Void = { _ in }

        func engines() -> [WindowsSpeechEngine] { installed }
        func localeName(_ language: UInt32) -> String? { names[language] }

        func open(_ engine: WindowsSpeechEngine, sampleRate: UInt32, receive: @escaping (WindowsSpeechEvent) -> Void) -> WindowsSpeechStream? {
            opened.append(engine.token)
            guard !refuses else { return nil }
            let stream = FakeStream(sampleRate: sampleRate, receive: receive)
            streams.append(stream)
            whileOpening(stream)
            return stream
        }
    }

    private let host = FakeHost()
    private var events: [PlatformSpeechEvent] = []
    private lazy var speech = WindowsSpeech(host: host, onMain: { $0() })

    private func makeTask(sampleRate: Double = 48_000) throws -> PlatformSpeechTask {
        var made: PlatformSpeechRecognizer?
        speech.makeRecognizer(locale: "en-US", requiresOnDevice: true, punctuates: { true }) { made = $0 }
        return try XCTUnwrap(made).makeTask(sampleRate: sampleRate)
    }

    private func startTask(sampleRate: Double = 48_000) throws -> PlatformSpeechTask {
        let task = try makeTask(sampleRate: sampleRate)
        task.start { [unowned self] in self.events.append($0) }
        return task
    }

    private func transcript(_ text: String, isFinal: Bool = false) -> PlatformSpeechEvent { .transcript(text, confidence: nil, isFinal: isFinal) }

    func testValuesMatchWindows() {
        XCTAssertEqual([WindowsSpeechEventKind.endOfStream, .recognition, .hypothesis, .falseRecognition].map(\.rawValue), [34, 38, 39, 43])
    }

    func testOnlyDictationEnginesOfferTheirLanguages() {
        host.installed = [
            WindowsSpeechEngine(token: "commands", attributes: ["Language": "407", "CommandAndControl": "", "Alternates": "CC;Dictation"]),
            WindowsSpeechEngine(token: "english", attributes: ["language": "409; 9;809", "DICTATION": ""]),
            WindowsSpeechEngine(token: "duplicate", attributes: ["Language": "409", "Dictation": ""]),
            WindowsSpeechEngine(token: "generic", attributes: ["Language": "9", "Dictation": ""]),
            WindowsSpeechEngine(token: "unknown", attributes: ["Language": "40c;0;x;", "Dictation": ""]),
            WindowsSpeechEngine(token: "missing", attributes: ["Dictation": ""]),
        ]
        XCTAssertEqual(speech.supportedLocales, ["en-US", "en-GB", "en"])
        XCTAssertTrue(speech.isSupported)
        XCTAssertFalse(speech.punctuates)
        host.installed.removeAll { $0.token != "commands" }
        XCTAssertEqual(speech.supportedLocales, [])
        XCTAssertFalse(speech.isSupported)
    }

    func testAccessNeedsAnInstalledLanguage() {
        var answers: [Bool] = []
        speech.requestAuthorization { answers.append($0) }
        host.installed = []
        speech.requestAuthorization { answers.append($0) }
        XCTAssertEqual(answers, [true, false])
    }

    func testALocaleOpensItsOwnEngine() {
        host.installed.append(WindowsSpeechEngine(token: "german", attributes: ["Language": "407", "Dictation": ""]))
        let cases: [(String, String?)] = [("en-US", "english"), ("DE_de", "german"), ("en-GB", nil), ("de", nil), ("", nil)]
        for (locale, token) in cases {
            XCTAssertEqual(speech.isAvailable(locale: locale, requiresOnDevice: true), token != nil, locale)
            host.opened = []
            speech.makeRecognizer(locale: locale, requiresOnDevice: false, punctuates: { false }) { $0?.makeTask(sampleRate: 16_000).start { _ in } }
            XCTAssertEqual(host.opened.first, token, locale)
        }
    }

    func testHypothesesBecomeFinalPhrases() throws {
        let task = try startTask()
        XCTAssertNil(task.audioLimit)
        host.streams[0].send(.hypothesis, "good")
        host.streams[0].send(.hypothesis, "good morning")
        host.streams[0].send(.recognition, "Good morning")
        host.streams[0].receive(WindowsSpeechEvent(kind: 35, text: "sound"))
        host.streams[0].send(.hypothesis, "how")
        XCTAssertEqual(events, [transcript("good"), transcript("good morning"), transcript("Good morning", isFinal: true), transcript("how")])
        task.cancel()
    }

    func testARejectedPhraseIsRemovedOnce() throws {
        let task = try startTask()
        host.streams[0].send(.falseRecognition)
        host.streams[0].send(.hypothesis, "noise")
        host.streams[0].send(.falseRecognition, "noise")
        host.streams[0].send(.falseRecognition)
        host.streams[0].send(.recognition, "Yes")
        host.streams[0].send(.falseRecognition)
        XCTAssertEqual(events, [transcript("noise"), transcript(""), transcript("Yes", isFinal: true)])
        task.cancel()
    }

    func testSamplesAreConvertedWithinTheRangeOfPCM() throws {
        let task = try startTask(sampleRate: 44_100)
        task.append([])
        task.append([0, 0.5, -0.5, 1, -1, 2, -2, .infinity, -.infinity, .nan])
        XCTAssertEqual(host.streams[0].samples, [0, 16_384, -16_384, 32_767, -32_767, 32_767, -32_767, 32_767, -32_767, 0])
        XCTAssertEqual(host.streams[0].calls, ["write"])
        XCTAssertEqual(host.streams[0].sampleRate, 44_100)
        task.cancel()
    }

    func testAudioFromBeforeTheStartIsWrittenFirst() throws {
        let task = try makeTask()
        task.append([1])
        task.append([-1])
        host.whileOpening = { _ in task.append([0]) }
        task.start { _ in }
        task.append([1])
        XCTAssertEqual(host.streams[0].samples, [32_767, -32_767, 0, 32_767])

        let short = try makeTask()
        short.append([1])
        short.endAudio()
        short.append([1])
        host.whileOpening = { _ in }
        short.start { _ in }
        XCTAssertEqual(host.streams[1].calls, ["write", "finish"])
        XCTAssertEqual(host.streams[1].samples, [32_767])
        [task, short].forEach { $0.cancel() }
    }

    func testTheLastPhraseArrivesAfterTheAudioEnds() throws {
        let task = try startTask()
        task.append([1])
        task.endAudio()
        task.endAudio()
        task.append([1])
        host.streams[0].send(.recognition, "Bye")
        host.streams[0].send(.endOfStream)
        host.streams[0].send(.endOfStream)
        host.streams[0].send(.hypothesis, "late")
        XCTAssertEqual(events, [transcript("Bye", isFinal: true), .ended(.stopped)])
        XCTAssertEqual(host.streams[0].calls, ["write", "finish", "close"])
    }

    func testAnUnexpectedEndIsAFailure() throws {
        var tasks = [try startTask()]
        host.streams[0].send(.endOfStream)
        tasks.append(try startTask())
        tasks[1].endAudio()
        host.streams[1].send(.endOfStream, status: -2_147_201_012)
        XCTAssertEqual(events, [.ended(.failed), .ended(.failed)])
        XCTAssertEqual(host.streams.map(\.calls), [["close"], ["finish", "close"]])
    }

    func testAnEngineThatDoesNotOpenIsAFailure() throws {
        host.refuses = true
        let refused = try startTask()
        refused.append([1])
        refused.endAudio()
        XCTAssertEqual(events, [.ended(.failed)])
        host.refuses = false
        for rate in [0, 7_999, 192_001, -1, Double.nan, .infinity] { _ = try startTask(sampleRate: rate) }
        XCTAssertEqual(events, [PlatformSpeechEvent](repeating: .ended(.failed), count: 7))
        XCTAssertTrue(host.streams.isEmpty)
    }

    func testCancellingIsSilentAndFinal() throws {
        var pending: [() -> Void] = []
        speech = WindowsSpeech(host: host, onMain: { pending.append($0) })
        let task = try startTask()
        host.streams[0].send(.hypothesis, "one")
        task.cancel()
        task.cancel()
        task.append([1])
        task.endAudio()
        task.start { [unowned self] in self.events.append($0) }
        host.streams[0].send(.recognition, "One")
        host.streams[0].send(.endOfStream)
        pending.forEach { $0() }
        XCTAssertEqual(pending.count, 3)
        XCTAssertTrue(events.isEmpty)
        XCTAssertEqual(host.streams.map(\.calls), [["close"]])
    }

    func testEndingWhileTheEngineOpensClosesItsStream() throws {
        let task = try makeTask()
        host.whileOpening = { _ in task.cancel() }
        task.start { [unowned self] in self.events.append($0) }
        XCTAssertTrue(events.isEmpty)
        host.whileOpening = { $0.send(.endOfStream, status: -1) }
        let failing = try startTask()
        failing.append([1])
        XCTAssertEqual(events, [.ended(.failed)])
        XCTAssertEqual(host.streams.map(\.calls), [["close"], ["close"]])
    }

    func testDroppingATaskClosesItsStream() throws {
        var task: PlatformSpeechTask? = try startTask()
        XCTAssertNotNil(task)
        task = nil
        XCTAssertEqual(host.streams[0].calls, ["close"])
        host.streams[0].send(.recognition, "late")
        XCTAssertTrue(events.isEmpty)
    }

    func testAnAnswerDuringAWriteIsDelivered() throws {
        let task = try startTask(), stream = host.streams[0]
        stream.whileWriting = { stream.send(.endOfStream, status: -1) }
        task.append([1])
        XCTAssertEqual(events, [.ended(.failed)])
        XCTAssertEqual(stream.calls, ["write", "close"])
        stream.whileWriting = {}
    }

    func testNothingIsWrittenAfterTheEndFromAnotherThread() throws {
        let task = try startTask()
        DispatchQueue.concurrentPerform(iterations: 200) { index in
            if index == 100 { task.endAudio() } else { task.append([1]) }
        }
        let calls = host.streams[0].calls
        XCTAssertEqual(calls.filter { $0 == "finish" }.count, 1)
        XCTAssertEqual(calls.last, "finish")
        XCTAssertEqual(host.streams[0].samples.count, calls.count - 1)
        task.cancel()
    }
}
