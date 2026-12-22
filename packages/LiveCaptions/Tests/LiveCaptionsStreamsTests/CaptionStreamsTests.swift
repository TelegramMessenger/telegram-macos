import XCTest
import LiveCaptionsContract
import LiveCaptionsStreams

private final class Log {
    private let lock = NSLock()
    private var entries: [String] = []

    func add(_ entry: String) {
        lock.lock()
        entries.append(entry)
        lock.unlock()
    }

    var all: [String] {
        lock.lock()
        defer { lock.unlock() }
        return entries
    }
}

private final class FakeDecoder: CaptionStreamDecoder {
    let started = DispatchSemaphore(value: 0)
    var hold: DispatchSemaphore?
    private(set) var received: [[Float]] = []

    func pushRaw(_ samples: [Float]) -> Data {
        started.signal()
        hold?.wait()
        received.append(samples)
        return Data("partial \(received.count)".utf8)
    }

    func finishRaw() -> Data {
        return Data("commit \(received.count)".utf8)
    }
}

private final class FakeModels: CaptionStreamModels {
    let languages = ["en", "ru"]
    var opened: [[String]] = []
    var decoders: [FakeDecoder] = []

    func openDecoder(languages: [String]) -> CaptionStreamDecoder? {
        opened.append(languages)
        decoders.append(FakeDecoder())
        return decoders.last
    }
}

final class CaptionStreamsTests: XCTestCase {
    private let models = FakeModels()
    private let log = Log()
    private var threads: [Int] = []
    private lazy var streams = CaptionStreams { [unowned self] _, _, threads in
        self.threads.append(threads)
        return self.models
    }

    private func load(recognizer: Int = 1, voiceDetector: Int = 1, threads: Int32 = 1) -> String? {
        var failure: String?
        streams.load(recognizer: [UInt8](repeating: 0, count: recognizer), voiceDetector: [UInt8](repeating: 0, count: voiceDetector), threads: threads) { error, languages in
            failure = error
            XCTAssertEqual(languages, error == nil ? ["en", "ru"] : [])
        }
        return failure
    }

    private func open(_ stream: Int64, _ languages: String = "en") -> Bool {
        var opened = false
        streams.open(stream, languages: languages) { opened = $0 }
        return opened
    }

    private func append(_ stream: Int64, _ samples: Data) {
        streams.append(stream, samples: samples) { [log] in log.add(String(decoding: $0, as: UTF8.self)) }
    }

    private func close(_ stream: Int64) -> XCTestExpectation {
        let closed = expectation(description: "close \(stream)")
        streams.close(stream, deliver: { [log] in log.add(String(decoding: $0, as: UTF8.self)) }, reply: { [log] in
            log.add("closed")
            closed.fulfill()
        })
        return closed
    }

    private func ordered(_ call: (@escaping (Data?) -> Void) -> Void) -> String? {
        let done = expectation(description: "ordered")
        var result: String?
        call { json in
            result = json.map { String(decoding: $0, as: UTF8.self) }
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        return result
    }

    private let half = LiveCaptionsXPCInterface.encode([0.5])

    func testAShortSequenceGivesOrderedEventsAndNormalizedSamples() {
        XCTAssertNil(load())
        XCTAssertTrue(open(1, "ru,de,en"))
        XCTAssertEqual(models.opened, [["ru", "en"]])
        append(1, LiveCaptionsXPCInterface.encode([0.25, 2, -2, .nan, .infinity]))
        append(1, half)
        XCTAssertEqual(ordered { streams.decodeOrdered(1, samples: half, reply: $0) }, "partial 3")
        wait(for: [close(1)], timeout: 10)
        XCTAssertEqual(log.all, ["partial 1", "partial 2", "commit 3", "closed"])
        XCTAssertEqual(models.decoders[0].received, [[0.25, 1, -1, 0, 0], [0.5], [0.5]])
    }

    func testOversizedMisalignedAndEmptyBlocksNeverReachTheDecoder() {
        XCTAssertNil(load())
        XCTAssertTrue(open(1))
        let limit = LiveCaptionsXPCInterface.maximumAppendSamples
        for block in [Data(count: 4 * (limit + 1)), Data(count: 5), Data()] {
            append(1, block)
            XCTAssertNil(ordered { streams.decodeOrdered(1, samples: block, reply: $0) })
        }
        XCTAssertEqual(ordered { streams.decodeOrdered(1, samples: Data(count: 4 * limit), reply: $0) }, "partial 1")
        XCTAssertEqual(ordered { streams.finishOrdered(1, reply: $0) }, "commit 1")
        XCTAssertEqual(models.decoders[0].received.map(\.count), [limit])
        XCTAssertEqual(log.all, [])
    }

    func testAClosedStreamGivesNoStaleEvents() {
        XCTAssertNil(load())
        XCTAssertTrue(open(1))
        wait(for: [close(1)], timeout: 10)
        append(1, half)
        XCTAssertNil(ordered { streams.decodeOrdered(1, samples: half, reply: $0) })
        XCTAssertNil(ordered { streams.finishOrdered(1, reply: $0) })
        wait(for: [close(1)], timeout: 10)
        XCTAssertEqual(log.all, ["commit 0", "closed", "closed"])
        XCTAssertEqual(models.decoders[0].received, [])
    }

    func testCloseDuringDecodeWaitsForItAndFreesTheSlotAtOnce() {
        XCTAssertNil(load())
        for stream in 1 ... Int64(LiveCaptionsXPCInterface.maximumStreams) { XCTAssertTrue(open(stream)) }
        XCTAssertFalse(open(100))
        XCTAssertTrue(open(1), "an open stream can be replaced when every slot is taken")
        let decoder = models.decoders[LiveCaptionsXPCInterface.maximumStreams]
        let release = DispatchSemaphore(value: 0)
        decoder.hold = release
        append(1, half)
        decoder.started.wait()
        let closed = close(1)
        XCTAssertEqual(log.all, [])
        XCTAssertTrue(open(100))
        XCTAssertFalse(open(101))
        XCTAssertEqual(ordered { streams.decodeOrdered(100, samples: half, reply: $0) }, "partial 1")
        XCTAssertEqual(log.all, [])
        release.signal()
        wait(for: [closed], timeout: 10)
        XCTAssertEqual(log.all, ["partial 1", "commit 1", "closed"])
    }

    func testClosingEverythingDropsStreamsAndModels() {
        XCTAssertFalse(open(1))
        XCTAssertNil(load())
        XCTAssertTrue(open(1))
        streams.closeAll()
        XCTAssertNil(ordered { streams.decodeOrdered(1, samples: half, reply: $0) })
        XCTAssertFalse(open(1))
        XCTAssertNil(load())
        XCTAssertTrue(open(1))
        XCTAssertNil(load())
        XCTAssertNil(ordered { streams.decodeOrdered(1, samples: half, reply: $0) }, "a new model closes the streams of the old one")
    }

    func testOpenReplyCanRetryAndFinishTheStream() {
        XCTAssertNil(load())
        let finished = expectation(description: "finish from the retry reply")
        DispatchQueue.global().async { [streams] in
            streams.open(1, languages: "de") { opened in
                XCTAssertFalse(opened)
                streams.open(1, languages: "en") { retried in
                    XCTAssertTrue(retried)
                    streams.finishOrdered(1) { result in
                        XCTAssertEqual(result, Data("commit 0".utf8))
                        finished.fulfill()
                    }
                }
            }
        }
        wait(for: [finished], timeout: 2)
    }

    func testLanguagesAreFilteredAndBounded() {
        XCTAssertNil(load())
        let limit = LiveCaptionsXPCInterface.maximumLanguagesLength
        for languages in ["", "de", String(repeating: ",", count: limit - 1) + "en"] { XCTAssertFalse(open(1, languages), languages) }
        XCTAssertTrue(open(1, String(repeating: ",", count: limit - 2) + "en"))
    }

    func testModelAndThreadBudgetsAndLoadFailures() {
        for count in [-1, 0, 1, 8, 9] as [Int32] { XCTAssertNil(load(threads: count)) }
        XCTAssertEqual(threads, [1, 1, 1, 8, 8])
        XCTAssertEqual(load(recognizer: 0), "the model file can't be read")
        XCTAssertEqual(load(voiceDetector: 0), "the model file can't be read")
        XCTAssertEqual(load(voiceDetector: LiveCaptionsXPCInterface.maximumVoiceDetectorBytes + 1), "the model file can't be read")
        XCTAssertEqual(threads.count, 5)
        struct Unknown: Error {}
        for (error, message) in [(CaptionRecognizerError.loadFailed("bad file"), "the model didn't load: bad file"), (CaptionRecognizerError.loadFailed(""), "the model didn't load"), (Unknown(), "the model didn't load")] as [(Error, String)] {
            var result: String?
            CaptionStreams { _, _, _ in throw error }.load(recognizer: [1], voiceDetector: [1], threads: 1) { reason, _ in result = reason }
            XCTAssertEqual(result, message)
        }
    }
}
