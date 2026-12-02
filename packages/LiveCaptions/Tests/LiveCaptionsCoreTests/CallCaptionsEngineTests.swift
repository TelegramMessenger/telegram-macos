import XCTest
import LiveCaptions

private final class FakeStream: CaptionStreamSink {
    var samples: [Float] = []
    var closed = false
    let handler: ([CaptionEvent]) -> Void

    init(handler: @escaping ([CaptionEvent]) -> Void) {
        self.handler = handler
    }

    func append(_ samples: [Float]) {
        self.samples.append(contentsOf: samples)
    }

    func close() {
        self.closed = true
    }
}

private final class FakeProvider: CaptionStreamProvider {
    var streams: [FakeStream] = []

    func openCaptionStream(languages: [String], handler: @escaping ([CaptionEvent]) -> Void) -> CaptionStreamSink {
        let stream = FakeStream(handler: handler)
        self.streams.append(stream)
        return stream
    }
}

private func tone(frequency: Double, rate: Int, seconds: Double, amplitude: Double) -> [Float] {
    let count = Int(Double(rate) * seconds)
    return (0 ..< count).map { Float(amplitude * sin(2 * Double.pi * frequency * Double($0) / Double(rate))) }
}

private func int16(_ samples: [Float]) -> Data {
    var values = samples.map { Int16(max(-32_768, min(32_767, ($0 * 32_768).rounded()))) }
    return Data(bytes: &values, count: values.count * 2)
}

final class CaptionResamplerTests: XCTestCase {
    func testDecimationKeepsSpeechBandAndRemovesAliases() {
        for rate in [48_000, 32_000, 44_100, 24_000] {
            let speech = self.resample(tone(frequency: 1_000, rate: rate, seconds: 1, amplitude: 0.5), rate: rate)
            XCTAssertEqual(Double(speech.count), 16_000, accuracy: 120, "\(rate)")
            let level = CaptionResampler.rms(Array(speech.dropFirst(400)))
            XCTAssertEqual(level, Float(0.5 / 2.0.squareRoot()), accuracy: 0.02, "\(rate)")
            let crossings = zip(speech.dropFirst(400), speech.dropFirst(401)).filter { $0.0 < 0 && $0.1 >= 0 }.count
            XCTAssertEqual(Double(crossings), 1_000 * Double(speech.count - 400) / 16_000, accuracy: 4, "\(rate)")
            if rate >= 32_000 {
                let alias = self.resample(tone(frequency: 11_000, rate: rate, seconds: 1, amplitude: 0.5), rate: rate)
                XCTAssertLessThan(CaptionResampler.rms(Array(alias.dropFirst(400))), 0.354 * 0.03, "\(rate)")
            }
        }
    }

    func testChunkedInputMatchesOneShot() {
        let input = tone(frequency: 700, rate: 48_000, seconds: 0.5, amplitude: 0.3)
        var whole = CaptionResampler(inputRate: 48_000)!
        let reference = whole.process(input)
        var chunked = CaptionResampler(inputRate: 48_000)!
        var output: [Float] = []
        var offset = 0
        while offset < input.count {
            let end = min(input.count, offset + 480)
            output.append(contentsOf: chunked.process(Array(input[offset ..< end])))
            offset = end
        }
        XCTAssertEqual(output.count, reference.count)
        XCTAssertEqual(output, reference)
    }

    func testInt16Conversion() {
        XCTAssertEqual(CaptionResampler.floats(fromInt16: int16([0, 0.5, -0.5, -1])), [0, 0.5, -0.5, -1])
    }

    private func resample(_ input: [Float], rate: Int) -> [Float] {
        var resampler = CaptionResampler(inputRate: rate)!
        var output: [Float] = []
        var offset = 0
        let step = rate / 100
        while offset < input.count {
            let end = min(input.count, offset + step)
            output.append(contentsOf: resampler.process(Array(input[offset ..< end])))
            offset = end
        }
        return output
    }
}

final class CallCaptionsEngineTests: XCTestCase {
    private var time: Double = 0
    private var updates: [[CallCaptionLine]] = []
    private let queue = DispatchQueue(label: "test.engine")

    private func makeEngine(_ provider: FakeProvider, configuration: CallCaptionsEngine.Configuration = .init()) -> CallCaptionsEngine {
        return CallCaptionsEngine(provider: provider, languages: ["en"], configuration: configuration, queue: self.queue, now: { [unowned self] in self.time }, update: { [unowned self] lines in self.updates.append(lines) })
    }

    private func feed(_ engine: CallCaptionsEngine, speaker: UInt32, seconds: Double, amplitude: Double) {
        let frames = Int(seconds * 100)
        for _ in 0 ..< frames {
            engine.push(speaker: speaker, sampleRate: 48_000, int16: int16(tone(frequency: 300, rate: 48_000, seconds: 0.01, amplitude: amplitude)))
            self.time += 0.01
        }
    }

    func testSilenceOpensNothingAndSpeechOpensWithPreroll() {
        let provider = FakeProvider()
        let engine = self.makeEngine(provider)
        self.queue.sync {
            self.feed(engine, speaker: 7, seconds: 2, amplitude: 0.0005)
            XCTAssertTrue(provider.streams.isEmpty)
            self.feed(engine, speaker: 7, seconds: 0.2, amplitude: 0.2)
            XCTAssertEqual(provider.streams.count, 1)
            XCTAssertGreaterThan(provider.streams[0].samples.count, 6_000)
            XCTAssertLessThanOrEqual(provider.streams[0].samples.count, Int(0.4 * 16_000) + 3_200)
        }
    }

    func testStreamsAreCappedAndTheOldestQuietOneIsEvicted() {
        let provider = FakeProvider()
        let engine = self.makeEngine(provider)
        self.queue.sync {
            for speaker in UInt32(1) ... 3 {
                self.feed(engine, speaker: speaker, seconds: 0.1, amplitude: 0.2)
            }
            XCTAssertEqual(engine.openStreamCount, 3)
            self.feed(engine, speaker: 4, seconds: 0.1, amplitude: 0.2)
            XCTAssertEqual(provider.streams.count, 3)
            self.time += 2.5
            self.feed(engine, speaker: 2, seconds: 0.1, amplitude: 0.2)
            self.feed(engine, speaker: 3, seconds: 0.1, amplitude: 0.2)
            self.feed(engine, speaker: 4, seconds: 0.1, amplitude: 0.2)
            XCTAssertEqual(provider.streams.count, 4)
            XCTAssertTrue(provider.streams[0].closed)
            XCTAssertEqual(engine.openStreamCount, 3)
        }
    }

    func testIdleStreamsClose() {
        let provider = FakeProvider()
        let engine = self.makeEngine(provider)
        self.queue.sync {
            self.feed(engine, speaker: 1, seconds: 0.1, amplitude: 0.2)
            self.feed(engine, speaker: 1, seconds: 5, amplitude: 0)
            engine.tick()
            XCTAssertFalse(provider.streams[0].closed)
            self.time += 8
            engine.tick()
            XCTAssertTrue(provider.streams[0].closed)
            XCTAssertEqual(engine.openStreamCount, 0)
        }
    }

    func testAMutedSpeakerGetsSilenceSoTheLastSentenceCloses() {
        let provider = FakeProvider()
        let engine = self.makeEngine(provider)
        self.queue.sync {
            self.feed(engine, speaker: 1, seconds: 0.5, amplitude: 0.2)
            let fed = provider.streams[0].samples.count
            self.time += 0.2
            engine.tick()
            XCTAssertEqual(provider.streams[0].samples.count, fed)
            self.time += 0.3
            engine.tick()
            let filled = provider.streams[0].samples.count - fed
            XCTAssertEqual(Double(filled), 0.51 * 16_000, accuracy: 20)
            XCTAssertTrue(provider.streams[0].samples.suffix(filled).allSatisfy { $0 == 0 })
            self.time += 5
            engine.tick()
            XCTAssertEqual(provider.streams[0].samples.count, fed + filled + 16_000)
        }
    }

    func testPartialsBecomeFinalLinesThatExpire() {
        let provider = FakeProvider()
        let engine = self.makeEngine(provider)
        let word = { (text: String) in CaptionWord(text: text, start: 0, end: 0, join: false) }
        self.queue.sync {
            self.feed(engine, speaker: 1, seconds: 0.1, amplitude: 0.2)
            self.feed(engine, speaker: 2, seconds: 0.1, amplitude: 0.2)
        }
        provider.streams[0].handler([.partial(open: [], tail: [word("Hello")])])
        provider.streams[1].handler([.partial(open: [word("Привет")], tail: [])])
        provider.streams[0].handler([.partial(open: [word("Hello"), word("there.")], tail: [])])
        provider.streams[0].handler([.commit([word("Hello"), word("there.")]), .partial(open: [], tail: [])])
        provider.streams[0].handler([.partial(open: [], tail: [word("Next")])])
        self.queue.sync {
            let lines = self.updates.last ?? []
            XCTAssertEqual(lines.map(\.text), ["Hello there.", "Привет", "Next"])
            XCTAssertEqual(lines.map(\.isFinal), [true, false, false])
            XCTAssertEqual(lines.map(\.speaker), [1, 2, 1])
            self.time += 5
            engine.tick()
            XCTAssertEqual(self.updates.last?.map(\.text), ["Hello there."])
            self.time += 2
            engine.tick()
            XCTAssertEqual(self.updates.last?.map(\.text), [])
        }
    }

    func testPrivateCaptionPrefersLatestWordsAndKeepsOneLinePerSpeaker() {
        let provider = FakeProvider()
        var configuration = CallCaptionsEngine.Configuration()
        configuration.presentation = .latestBySpeaker
        configuration.maximumLines = 2
        configuration.openLineLifetime = configuration.finalLineLifetime
        let engine = self.makeEngine(provider, configuration: configuration)
        let word = { CaptionWord(text: $0, start: 0, end: 0, join: false) }
        self.queue.sync {
            self.feed(engine, speaker: 0, seconds: 0.1, amplitude: 0.2)
            self.feed(engine, speaker: 1, seconds: 0.1, amplitude: 0.2)
        }
        provider.streams[1].handler([.commit([word("Remote")])])
        provider.streams[0].handler([.commit([word("Local")])])
        self.queue.sync {
            XCTAssertEqual(self.updates.last?.map(\.text), ["Local", "Remote"])
            self.time += 2
        }
        provider.streams[0].handler([.partial(open: [], tail: [word("Next")])])
        self.queue.sync {
            XCTAssertEqual(self.updates.last?.map(\.text), ["Next", "Remote"])
            self.time += 5
            engine.tick()
            XCTAssertEqual(self.updates.last?.map(\.text), ["Next"])
            self.time += 2
            engine.tick()
            XCTAssertEqual(self.updates.last?.map(\.text), [])
        }
    }

    func testReopenedStreamIgnoresLateFinalFromPreviousStream() {
        let provider = FakeProvider()
        var configuration = CallCaptionsEngine.Configuration()
        configuration.presentation = .latestBySpeaker
        configuration.idleCloseSeconds = 1
        let engine = self.makeEngine(provider, configuration: configuration)
        let word = { CaptionWord(text: $0, start: 0, end: 0, join: false) }
        self.queue.sync {
            self.feed(engine, speaker: 0, seconds: 0.1, amplitude: 0.2)
            self.time += 2
            engine.tick()
            XCTAssertTrue(provider.streams[0].closed)
        }
        provider.streams[0].handler([.commit([word("Final while closing")])])
        self.queue.sync {
            XCTAssertEqual(self.updates.last?.map(\.text), ["Final while closing"])
            self.feed(engine, speaker: 0, seconds: 0.1, amplitude: 0.2)
            XCTAssertEqual(provider.streams.count, 2)
        }
        provider.streams[1].handler([.partial(open: [], tail: [word("New stream")])])
        provider.streams[0].handler([.commit([word("Late final from old stream")])])
        self.queue.sync {
            XCTAssertEqual(self.updates.last?.map(\.text), ["New stream"])
        }
    }

    func testLongLinesKeepTheirEnd() {
        let provider = FakeProvider()
        let engine = self.makeEngine(provider)
        self.queue.sync {
            self.feed(engine, speaker: 1, seconds: 0.1, amplitude: 0.2)
        }
        let words = (0 ..< 120).map { CaptionWord(text: "w\($0)", start: 0, end: 0, join: false) }
        provider.streams[0].handler([.partial(open: words, tail: [])])
        self.queue.sync {
            let text = self.updates.last?.first?.text ?? ""
            XCTAssertTrue(text.hasPrefix("…w"))
            XCTAssertTrue(text.hasSuffix("w119"))
            XCTAssertLessThanOrEqual(text.count, 241)
        }
    }
}

final class CaptionArchiveTests: XCTestCase {
    func testGunzipStreamsAndHashesBothSides() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("caption-archive-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        var generator = SystemRandomNumberGenerator()
        let plain = Data((0 ..< 3_500_000).map { index in index % 7 == 0 ? UInt8.random(in: 0 ... 255, using: &generator) : UInt8(index % 251) })
        let source = directory.appendingPathComponent("model.bin")
        try plain.write(to: source)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/gzip")
        process.arguments = ["-k", "-9", source.path]
        try process.run()
        process.waitUntilExit()
        let packed = directory.appendingPathComponent("model.bin.gz")
        let unpacked = directory.appendingPathComponent("unpacked.bin")
        let result = try CaptionArchive.gunzip(from: packed, to: unpacked, maximumInputSize: 64 << 20, maximumOutputSize: 64 << 20)
        XCTAssertEqual(try Data(contentsOf: unpacked), plain)
        XCTAssertEqual(result.output, try CaptionArchive.digest(of: source, maximumSize: 64 << 20))
        XCTAssertEqual(result.input, try CaptionArchive.digest(of: packed, maximumSize: 64 << 20))
        XCTAssertThrowsError(try CaptionArchive.gunzip(from: packed, to: unpacked, maximumInputSize: 64 << 20, maximumOutputSize: 1 << 20)) { error in
            XCTAssertEqual(error as? CaptionArchiveError, .tooLarge)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: unpacked.path))
        var truncated = try Data(contentsOf: packed)
        truncated.count -= 100
        try truncated.write(to: packed)
        XCTAssertThrowsError(try CaptionArchive.gunzip(from: packed, to: unpacked, maximumInputSize: 64 << 20, maximumOutputSize: 64 << 20)) { error in
            XCTAssertEqual(error as? CaptionArchiveError, .corrupt)
        }
    }
}
