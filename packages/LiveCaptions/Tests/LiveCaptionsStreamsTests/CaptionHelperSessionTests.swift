import XCTest
import LiveCaptionsContract
@testable import LiveCaptionsStreams

private final class ScriptedDecoder: CaptionStreamDecoder {
    let started = DispatchSemaphore(value: 0)
    var hold: DispatchSemaphore?
    var output: Data?
    private(set) var received: [[Float]] = []

    func pushRaw(_ samples: [Float]) -> Data {
        started.signal()
        hold?.wait()
        received.append(samples)
        return output ?? Data(#"[{"type":"partial","open":[{"text":"\#(received.count)"}]},{"type":"unknown"}]"#.utf8)
    }

    func finishRaw() -> Data { Data(#"[{"type":"commit","words":[{"text":"done","start":0.5,"end":1}]}]"#.utf8) }
}

private final class ScriptedModels: CaptionStreamModels {
    let languages = ["en", "ru"]
    var decoders: [ScriptedDecoder] = []

    func openDecoder(languages: [String]) -> CaptionStreamDecoder? {
        decoders.append(ScriptedDecoder())
        return decoders.last
    }
}

final class CaptionHelperSessionTests: XCTestCase {
    private let models = ScriptedModels()
    private var loads: [([UInt8], [UInt8], Int)] = []
    private let loading = DispatchQueue(label: "loading")
    private lazy var session = CaptionHelperSession(streams: CaptionStreams { [unowned self] recognizer, voiceDetector, threads in
        guard recognizer.first == 7 else { throw CaptionRecognizerError.loadFailed("not a model") }
        loads.append((recognizer, voiceDetector, threads))
        return models
    }, loading: loading)
    private let half = LiveCaptionsXPCInterface.encode([0.5])
    private let done: [CaptionEvent] = [.commit([CaptionWord(text: "done", start: 0.5, end: 1, join: false)])]

    private func start(_ request: CaptionRequest) -> () -> CaptionReply? {
        let replied = expectation(description: "\(request)")
        var reply: CaptionReply?
        session.receive(request.operation.rawValue, request.encode() ?? Data()) {
            reply = CaptionReply($0, answering: request)
            replied.fulfill()
        }
        return { [self] in
            wait(for: [replied], timeout: 10)
            return reply
        }
    }

    private func send(_ request: CaptionRequest) -> CaptionReply? { start(request)() }

    private func partial(_ text: String) -> [CaptionEvent] {
        [.partial(open: [CaptionWord(text: text, start: 0, end: 0, join: false)], tail: [])]
    }

    private func load(_ recognizer: [UInt8] = [7, 8, 9], _ voiceDetector: [UInt8] = [1]) -> CaptionReply? {
        XCTAssertEqual(send(.beginLoad(recognizerBytes: recognizer.count, voiceDetectorBytes: voiceDetector.count, threads: 2)), .accepted)
        XCTAssertEqual(send(.modelPart(.voiceDetector, offset: 0, bytes: Data(voiceDetector))), .accepted)
        for (offset, byte) in recognizer.enumerated() { XCTAssertEqual(send(.modelPart(.recognizer, offset: offset, bytes: Data([byte]))), .accepted) }
        return send(.finishLoad)
    }

    func testAShortSequenceGivesTheKnownTranscript() {
        XCTAssertEqual(load(), .languages(["en", "ru"]))
        XCTAssertEqual(loads.map(\.0), [[7, 8, 9]])
        XCTAssertEqual(loads.map(\.1), [[1]])
        XCTAssertEqual(loads.map(\.2), [2])
        XCTAssertEqual(send(.open(1, languages: "ru,de")), .accepted)
        XCTAssertEqual(send(.append(1, sequence: 0, samples: LiveCaptionsXPCInterface.encode([0.25, 2, .nan]))), .transcript(1, sequence: 0, events: partial("1")))
        XCTAssertEqual(send(.append(1, sequence: 1, samples: half)), .transcript(1, sequence: 1, events: partial("2")))
        XCTAssertEqual(send(.finish(1, sequence: 2)), .transcript(1, sequence: 2, events: done))
        XCTAssertEqual(models.decoders[0].received, [[0.25, 1, 0], [0.5]])
        XCTAssertEqual(send(.append(1, sequence: 3, samples: half)), .refused(.streamUnavailable))
    }

    func testATruncatedOrMisorderedModelIsNeverLoaded() {
        XCTAssertEqual(send(.finishLoad), .refused(.outOfOrder))
        XCTAssertEqual(send(.modelPart(.recognizer, offset: 0, bytes: Data([7]))), .refused(.outOfOrder))
        let begin = CaptionRequest.beginLoad(recognizerBytes: 2, voiceDetectorBytes: 1, threads: 1)
        for parts in [[(0, [7])], [(1, [7])], [(0, [7]), (0, [7])], [(0, [7, 7, 7])]] as [[(Int, [UInt8])]] {
            XCTAssertEqual(send(begin), .accepted)
            XCTAssertEqual(send(.modelPart(.voiceDetector, offset: 0, bytes: Data([1]))), .accepted)
            for (offset, bytes) in parts { _ = send(.modelPart(.recognizer, offset: offset, bytes: Data(bytes))) }
            XCTAssertEqual(send(.finishLoad), .refused(.outOfOrder))
        }
        XCTAssertEqual(loads.count, 0)
        XCTAssertEqual(send(.open(1, languages: "en")), .refused(.modelMissing))
        XCTAssertEqual(load([1, 2]), .loadFailed("the model didn't load: not a model"))
        XCTAssertEqual(send(.open(1, languages: "en")), .refused(.modelMissing))
        XCTAssertEqual(load(), .languages(["en", "ru"]))
    }

    func testMalformedAndOversizedRequestsDoNotDisturbTheStream() {
        XCTAssertEqual(load(), .languages(["en", "ru"]))
        XCTAssertEqual(send(.open(1, languages: "en")), .accepted)
        var oversized = Data(count: 12) + Data([0, 0, 0xfa, 4])
        oversized[7] = 1
        oversized.append(Data(count: 64_004))
        for (operation, data) in [(0, Data()), (99, Data()), (5, Data([1])), (5, oversized), (4, Data(count: 12))] as [(UInt16, Data)] {
            var reply: Data?
            session.receive(operation, data) { reply = $0 }
            XCTAssertEqual(reply, CaptionReply.refused(.malformed).encode())
        }
        XCTAssertEqual(send(.append(1, sequence: 1, samples: half)), .refused(.outOfOrder))
        XCTAssertEqual(send(.append(1, sequence: 0, samples: half)), .transcript(1, sequence: 0, events: partial("1")))
        XCTAssertEqual(send(.append(1, sequence: 0, samples: half)), .refused(.outOfOrder))
        XCTAssertEqual(send(.finish(1, sequence: 3)), .refused(.outOfOrder))
        XCTAssertEqual(models.decoders[0].received, [[0.5]])
    }

    func testClosingDuringDecodingWaitsAndFreesTheSlot() {
        XCTAssertEqual(load(), .languages(["en", "ru"]))
        let limit = Int64(LiveCaptionsXPCInterface.maximumStreams)
        for stream in 1 ... limit { XCTAssertEqual(send(.open(stream, languages: "en")), .accepted) }
        XCTAssertEqual(send(.open(1, languages: "en")), .refused(.streamUnavailable))
        XCTAssertEqual(send(.open(limit + 1, languages: "en")), .refused(.streamUnavailable))
        let release = DispatchSemaphore(value: 0)
        models.decoders[0].hold = release
        let append = start(.append(1, sequence: 0, samples: half))
        models.decoders[0].started.wait()
        let close = start(.close(1))
        XCTAssertEqual(send(.open(limit + 1, languages: "en")), .accepted)
        XCTAssertEqual(send(.append(limit + 1, sequence: 0, samples: half)), .transcript(limit + 1, sequence: 0, events: partial("1")))
        release.signal()
        XCTAssertEqual(append(), .transcript(1, sequence: 0, events: partial("1")))
        XCTAssertEqual(close(), .accepted)
        XCTAssertEqual(send(.close(1)), .accepted)
    }

    func testATranscriptOverTheLimitIsRefusedAndTheStreamGoesOn() {
        XCTAssertEqual(load(), .languages(["en", "ru"]))
        XCTAssertEqual(send(.open(1, languages: "en")), .accepted)
        models.decoders[0].output = Data(#"[{"type":"language","lang":"\#(String(repeating: "e", count: 300))"}]"#.utf8)
        XCTAssertEqual(send(.append(1, sequence: 0, samples: half)), .refused(.resultTooLarge))
        models.decoders[0].output = Data()
        XCTAssertEqual(send(.append(1, sequence: 1, samples: half)), .transcript(1, sequence: 1, events: []))
    }

    func testANewModelClosesTheOldStreams() {
        XCTAssertEqual(load(), .languages(["en", "ru"]))
        XCTAssertEqual(send(.open(1, languages: "en")), .accepted)
        XCTAssertEqual(load(), .languages(["en", "ru"]))
        XCTAssertEqual(send(.append(1, sequence: 0, samples: half)), .refused(.streamUnavailable))
        XCTAssertEqual(send(.open(1, languages: "en")), .accepted)
        XCTAssertEqual(send(.append(1, sequence: 0, samples: half)), .transcript(1, sequence: 0, events: partial("1")))
    }

    func testRequestsWaitForTheModelAndADisconnectDropsIt() {
        XCTAssertEqual(send(.beginLoad(recognizerBytes: 1, voiceDetectorBytes: 1, threads: 1)), .accepted)
        XCTAssertEqual(send(.modelPart(.recognizer, offset: 0, bytes: Data([7]))), .accepted)
        XCTAssertEqual(send(.modelPart(.voiceDetector, offset: 0, bytes: Data([1]))), .accepted)
        loading.suspend()
        let finish = start(.finishLoad)
        XCTAssertEqual(send(.open(1, languages: "en")), .refused(.modelMissing))
        XCTAssertEqual(send(.beginLoad(recognizerBytes: 1, voiceDetectorBytes: 1, threads: 1)), .refused(.busy))
        session.disconnect()
        loading.resume()
        XCTAssertEqual(finish(), .refused(.busy))
        XCTAssertEqual(send(.open(1, languages: "en")), .refused(.modelMissing))
        XCTAssertEqual(send(.beginLoad(recognizerBytes: 1, voiceDetectorBytes: 1, threads: 1)), .refused(.busy))
    }

    func testTheLedgerAndTheSessionAgree() throws {
        XCTAssertEqual(load(), .languages(["en", "ru"]))
        var ledger = CaptionStreamLedger()
        func exchange(_ request: CaptionRequest?) throws -> [CaptionEvent]? {
            let request = try XCTUnwrap(request)
            return ledger.receive(send(request)?.encode(), answering: request)
        }
        for _ in 0 ... LiveCaptionsXPCInterface.maximumStreams {
            let open = try XCTUnwrap(ledger.open(languages: "en"))
            XCTAssertEqual(try exchange(open), [])
            guard case let .open(stream, _) = open else { return XCTFail("\(open)") }
            XCTAssertEqual(try exchange(ledger.append(stream, samples: [0.5])), partial("1"))
            XCTAssertEqual(try exchange(ledger.append(stream, samples: [0.5])), partial("2"))
            XCTAssertEqual(try exchange(ledger.finish(stream)), done)
        }
        XCTAssertEqual(ledger.count, 0)
    }
}
