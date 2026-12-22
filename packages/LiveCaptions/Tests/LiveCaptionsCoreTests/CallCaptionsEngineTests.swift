import XCTest
@testable import LiveCaptions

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
    func testUnevenChunksPreserveFilterHistoryAndPhase() throws {
        for rate in [8_000, 16_000, 44_100, 48_000, 192_000] {
            let input = tone(frequency: 700, rate: rate, seconds: 0.1, amplitude: 0.3)
            var whole = try XCTUnwrap(CaptionResampler(inputRate: rate))
            let expected = whole.process(input)
            var chunked = try XCTUnwrap(CaptionResampler(inputRate: rate))
            var output: [Float] = []
            var offset = 0
            for size in [1, 7, 45, 193, 479, input.count] {
                let end = min(offset + size, input.count)
                output += chunked.process(Array(input[offset ..< end]))
                offset = end
            }
            XCTAssertEqual(output.count, expected.count, "\(rate)")
            for (a, b) in zip(output, expected) {
                XCTAssertEqual(a, b, accuracy: 0.00001, "\(rate)")
            }
        }
    }

    func testFractionalRatesWaitForTheNextInterpolationWindow() throws {
        for (rate, lookahead, expected) in [(44_100, 49, 480), (22_050, 33, 960), (11_025, 1, 1_920)] {
            let input = [Float](repeating: 0.25, count: 3 * 441 + lookahead)
            var whole = try XCTUnwrap(CaptionResampler(inputRate: rate))
            var chunked = try XCTUnwrap(CaptionResampler(inputRate: rate))
            let reference = whole.process(input)
            var output: [Float] = []
            for start in stride(from: 0, to: input.count, by: 441) {
                output += chunked.process(Array(input[start...].prefix(441)))
            }
            XCTAssertEqual(reference.count, expected, "\(rate)")
            XCTAssertEqual(output.count, expected, "\(rate)")
            let nextCount = rate < CaptionResampler.outputRate ? 2 : 1
            XCTAssertEqual(whole.process([0]).count, nextCount, "\(rate)")
            XCTAssertEqual(chunked.process([0]).count, nextCount, "\(rate)")
        }
    }

    func testRMSIncludesSilenceAndBothPolarities() {
        XCTAssertEqual(CaptionResampler.rms([]), 0)
        XCTAssertEqual(CaptionResampler.rms([0, 0, 0]), 0)
        XCTAssertEqual(CaptionResampler.rms([-0.5, 0, 0.5, 0]), Float(0.125).squareRoot(), accuracy: 0.000001)
    }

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

    func testOpeningBufferFollowsTheFullPreroll() {
        for limit in [0, 2] {
            let provider = FakeProvider()
            var configuration = CallCaptionsEngine.Configuration()
            configuration.prerollSeconds = Double(limit) / 16_000
            let engine = self.makeEngine(provider, configuration: configuration)
            self.queue.sync {
                engine.push(speaker: 7, sampleRate: 16_000, int16: int16([0, 0, 0]))
                engine.push(speaker: 7, sampleRate: 16_000, int16: int16([0.5, -0.5, 0.25]))
                engine.push(speaker: 7, sampleRate: 16_000, int16: int16([-0.25]))
                XCTAssertEqual(provider.streams.first?.samples, [Float](repeating: 0, count: limit) + [0.5, -0.5, 0.25, -0.25])
            }
        }
    }

    func testExpiredPrerollIsNotReplayedButRecentPrerollIsKept() {
        let provider = FakeProvider()
        var configuration = CallCaptionsEngine.Configuration()
        configuration.idleCloseSeconds = 2
        let engine = self.makeEngine(provider, configuration: configuration)
        self.queue.sync {
            let quiet = int16([0.001953125])
            engine.push(speaker: 1, sampleRate: 16_000, int16: quiet)
            self.time = 1
            engine.push(speaker: 2, sampleRate: 16_000, int16: quiet)
            self.time = 2
            engine.tick()
            XCTAssertTrue(provider.streams.isEmpty)
            for speaker: UInt32 in [1, 2] {
                engine.push(speaker: speaker, sampleRate: 16_000, int16: int16([0.25]))
            }
            XCTAssertEqual(provider.streams.map(\.samples), [[0.25], [0.001953125, 0.25]])
        }
    }

    func testExpiredPrerollIsNotRevivedJustBeforeTheNextTick() {
        let provider = FakeProvider()
        var configuration = CallCaptionsEngine.Configuration()
        configuration.idleCloseSeconds = 2
        let engine = self.makeEngine(provider, configuration: configuration)
        self.queue.sync {
            engine.push(speaker: 1, sampleRate: 16_000, int16: int16([0.001953125]))
            self.time = 1.9
            engine.tick()
            self.time = 2.1
            engine.push(speaker: 1, sampleRate: 16_000, int16: int16([0.25]))
            XCTAssertEqual(provider.streams.first?.samples, [0.25])
        }
    }

    func testTickKeepsFreshInputWaitingForInterpolation() {
        let provider = FakeProvider()
        let engine = self.makeEngine(provider)
        self.queue.sync {
            engine.push(speaker: 1, sampleRate: 8_000, int16: int16([0.5]))
            self.time = 0.1
            engine.tick()
            engine.push(speaker: 1, sampleRate: 8_000, int16: int16([0.25]))
            XCTAssertEqual(provider.streams.first?.samples, [0.5, 0.375])
        }
    }

    func testEvictedSpeakerDropsExpiredSpeechButKeepsTheClosingFinal() throws {
        let provider = FakeProvider()
        var configuration = CallCaptionsEngine.Configuration()
        configuration.maximumStreams = 1
        configuration.evictAfterSeconds = 1
        configuration.idleCloseSeconds = 2
        let engine = self.makeEngine(provider, configuration: configuration)
        self.queue.sync {
            engine.push(speaker: 1, sampleRate: 16_000, int16: int16([0.25]))
            self.time = 1
            engine.push(speaker: 2, sampleRate: 16_000, int16: int16([0.5]))
            XCTAssertEqual(provider.streams.first?.closed, true)
            engine.push(speaker: 1, sampleRate: 16_000, int16: int16([0.375]))
            XCTAssertEqual(provider.streams.count, 2)
            self.time = 3
            engine.tick()
        }
        let word = CaptionWord(text: "Final", start: 0, end: 0, join: false)
        try XCTUnwrap(provider.streams.first).handler([.commit([word])])
        self.queue.sync {
            XCTAssertEqual(self.updates.last?.map(\.text), ["Final"])
            engine.push(speaker: 1, sampleRate: 16_000, int16: int16([0.001953125]))
            engine.push(speaker: 1, sampleRate: 16_000, int16: int16([0.75]))
            XCTAssertEqual(provider.streams.count, 3)
            XCTAssertEqual(provider.streams.last?.samples, [0.001953125, 0.75])
        }
    }

    func testIdleSpeakerRestartsWithFreshResamplingHistory() throws {
        let provider = FakeProvider()
        var configuration = CallCaptionsEngine.Configuration()
        configuration.idleCloseSeconds = 2
        let engine = self.makeEngine(provider, configuration: configuration)
        let next = int16([0.25, 0.25, 0.25])
        var fresh = try XCTUnwrap(CaptionResampler(inputRate: 8_000))
        self.queue.sync {
            engine.push(speaker: 1, sampleRate: 8_000, int16: int16([0.5, 0.5, 0.5]))
            self.time = 1.5
            engine.tick()
            self.time = 2
            engine.tick()
            XCTAssertEqual(provider.streams.first?.closed, true)
            engine.push(speaker: 1, sampleRate: 8_000, int16: next)
            XCTAssertEqual(provider.streams.count, 2)
            XCTAssertEqual(provider.streams.last?.samples, fresh.process(int16: next))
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
