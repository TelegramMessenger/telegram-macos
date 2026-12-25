import Foundation
import PlatformServices
import XCTest
@testable import MediaPlayerAudio

final class MediaPlayerAudioRendererHeadlessTests: XCTestCase {
    private final class Time {
        private let lock = NSLock()
        private var value = 0.0
        var now: Double { lock.withLock { value } }
        func advance(_ seconds: Double) { lock.withLock { value += seconds } }
    }

    private final class Frames {
        private let lock = NSLock()
        private var chunks: [PCMAudioChunk]
        private var endsStream: Bool
        private var next = 0
        var drained: XCTestExpectation?

        init(_ chunks: [PCMAudioChunk], endsStream: Bool = true) {
            self.chunks = chunks
            self.endsStream = endsStream
        }

        var taken: Int { lock.withLock { next } }

        func take() -> PCMAudioResult {
            lock.withLock {
                guard next < chunks.count else {
                    drained?.fulfill()
                    drained = nil
                    return endsStream ? .finished : .noFrames
                }
                defer { next += 1 }
                return .frame(chunks[next])
            }
        }
    }

    private final class Tap: MediaPlayerAudioTap {
        let tapIsActive = true
        var tapActivation = 1
        var indices: [Int64] = []
        var sizes: [Int] = []

        func feedAudioTap(_ data: Data, sampleIndex: Int64, restart: Bool) {
            indices.append(sampleIndex)
            sizes.append(data.count)
        }
    }

    private final class UnreportedDeviceAudio: PlatformAudio {
        private let base: HeadlessAudio
        private(set) var asked = 0

        init(_ base: HeadlessAudio) {
            self.base = base
        }

        func makeOutput(_ format: PlatformPCMFormat, speed: Double, gain: Float, source: PlatformPCMSource) -> PlatformPCMOutput? {
            base.makeOutput(format, speed: speed, gain: gain, source: source)
        }

        func makeOutputClock() -> PlatformMediaClock { base.makeOutputClock() }
        func makeHostClock() -> PlatformMediaClock { base.makeHostClock() }

        func observeDefaultOutput(_ changed: @escaping () -> Void) -> PlatformObservation? {
            asked += 1
            return nil
        }
    }

    private let time = Time()
    private lazy var audio = HeadlessAudio(now: { [time] in time.now })
    private let queue = DispatchQueue(label: "audio.frames")
    private var updates = 0
    private var renderers: [MediaPlayerAudioRenderer] = []

    override func tearDown() {
        renderers.forEach { $0.stop() }
        renderers = []
        super.tearDown()
    }

    private func makeRenderer(speed: Double = 1, volume: Float = 1, tap: Tap? = nil) -> MediaPlayerAudioRenderer {
        let renderer = MediaPlayerAudioRenderer(playAndRecord: false, forceAudioToSpeaker: false, baseRate: speed, volume: volume, audioFeatureTap: tap, audio: audio,
                                                updatedRate: { [weak self] in self?.updates += 1 }, audioPaused: {})
        renderers.append(renderer)
        return renderer
    }

    func testPlaysAndClosesWhenTheSystemCannotReportDeviceChanges() throws {
        let platform = UnreportedDeviceAudio(audio)
        let previous = Platform.current
        Platform.install(Platform.headless(audio: platform))
        defer { Platform.install(previous) }
        do {
            let first = makeRenderer()
            play(first)
            feed(first, Frames(chunks(from: 0, count: 8820)))
            XCTAssertEqual(try render(441), samples(0 ..< 441))
            play(first, at: 0)
            XCTAssertEqual(try render(64, elapses: false), [Int16](repeating: 0, count: 64))
            let second = makeRenderer()
            play(second)
            XCTAssertTrue(running(second))
            let outputs = audio.outputs
            first.stop()
            second.stop()
            XCTAssertFalse(running(first))
            XCTAssertFalse(running(second))
            XCTAssertEqual(outputs.map(\.isClosed), [true, true])
        }
        renderers = []
        XCTAssertEqual(platform.asked, 2)
    }

    private func value(at frame: Int) -> Int16 {
        Int16(truncatingIfNeeded: frame % 30000 + 1)
    }

    private func pcm(from start: Int, count: Int) -> Data {
        var data = Data(capacity: count * PCMAudioChunk.bytesPerFrame)
        for frame in start ..< start + count {
            let sample = UInt16(bitPattern: value(at: frame))
            let bytes = [UInt8(truncatingIfNeeded: sample), UInt8(truncatingIfNeeded: sample >> 8)]
            data.append(contentsOf: bytes + bytes)
        }
        return data
    }

    private func chunks(from start: Int, count: Int, size: Int = 441) -> [PCMAudioChunk] {
        stride(from: start, to: start + count, by: size).map { index in
            let frames = min(size, start + count - index)
            return PCMAudioChunk(samples: pcm(from: index, count: frames), sampleIndex: Int64(index),
                                 startSeconds: Double(index) / 44100, endSeconds: Double(index + frames) / 44100)
        }
    }

    private func settle(_ renderer: MediaPlayerAudioRenderer) {
        let settled = DispatchSemaphore(value: 0)
        renderer.isOutputRunning { _ in settled.signal() }
        XCTAssertEqual(settled.wait(timeout: .now() + 4), .success)
    }

    private func fill(_ renderer: MediaPlayerAudioRenderer, from frames: Frames) {
        var taken = -1
        var unchanged = 0
        while unchanged < 3 {
            queue.sync {}
            settle(renderer)
            unchanged = frames.taken == taken ? unchanged + 1 : 0
            taken = frames.taken
        }
    }

    private func running(_ renderer: MediaPlayerAudioRenderer) -> Bool {
        let settled = DispatchSemaphore(value: 0)
        var value = false
        renderer.isOutputRunning {
            value = $0
            settled.signal()
        }
        XCTAssertEqual(settled.wait(timeout: .now() + 4), .success)
        return value
    }

    private func feed(_ renderer: MediaPlayerAudioRenderer, _ frames: Frames) {
        let drained = expectation(description: "Frames taken")
        frames.drained = drained
        renderer.beginRequestingFrames(queue: queue, takeFrame: frames.take)
        wait(for: [drained], timeout: 4)
        queue.sync {}
        settle(renderer)
    }

    private func play(_ renderer: MediaPlayerAudioRenderer, at rate: Double = 1) {
        renderer.setRate(rate)
        settle(renderer)
    }

    private func output() throws -> HeadlessPCMOutput {
        try XCTUnwrap(audio.outputs.last)
    }

    private func render(_ frames: Int, at speed: Double = 1, elapses: Bool = true) throws -> [Int16] {
        let bytes = try output().render(frames: frames)
        if elapses { time.advance(Double(frames) / 44100 / speed) }
        return stride(from: 0, to: bytes.count, by: PCMAudioChunk.bytesPerFrame).map {
            Int16(bitPattern: UInt16(bytes[$0]) | UInt16(bytes[$0 + 1]) << 8)
        }
    }

    private func samples(_ range: Range<Int>) -> [Int16] {
        range.map(value)
    }

    func testPlaysTheStreamInOrderAndAnchorsTheClockToIt() throws {
        let renderer = makeRenderer()
        play(renderer)
        XCTAssertEqual(try output().format, PlatformPCMFormat(sampleRate: 44100, channels: 2))
        feed(renderer, Frames(chunks(from: 7 * 44100, count: 44100)))
        XCTAssertEqual(try render(1024), samples(7 * 44100 ..< 7 * 44100 + 1024))
        XCTAssertEqual(renderer.clock.seconds, 7 + 1024.0 / 44100, accuracy: 0.0001)
        XCTAssertEqual(renderer.clock.rate, 1)
        XCTAssertEqual(try render(4096), samples(7 * 44100 + 1024 ..< 7 * 44100 + 5120))
        XCTAssertEqual(renderer.clock.seconds, 7 + 5120.0 / 44100, accuracy: 0.0001)
        XCTAssertEqual(updates, 1)
    }

    func testSeekDropsBufferedSamplesAndRestartsTheClockAtTheTarget() throws {
        let renderer = makeRenderer()
        play(renderer)
        feed(renderer, Frames(chunks(from: 0, count: 8820)))
        _ = try render(441)
        renderer.endRequestingFrames()
        renderer.flushBuffers(at: 30) {}
        settle(renderer)
        XCTAssertEqual(try output().resets, 1)
        XCTAssertEqual(renderer.clock.seconds, 30, accuracy: 0.0001)
        XCTAssertEqual(try render(64), [Int16](repeating: 0, count: 64))
        XCTAssertEqual(renderer.clock.seconds, 30 + 64.0 / 44100, accuracy: 0.0001)
        feed(renderer, Frames(chunks(from: 30 * 44100, count: 8820)))
        XCTAssertEqual(try render(441), samples(30 * 44100 ..< 30 * 44100 + 441))
        XCTAssertEqual(renderer.clock.seconds, 30 + 441.0 / 44100, accuracy: 0.0001)
    }

    func testSpeedChangesReachTheOutputAndTheClock() throws {
        let renderer = makeRenderer(speed: 1.5)
        play(renderer, at: 1.5)
        feed(renderer, Frames(chunks(from: 0, count: 44100)))
        XCTAssertEqual(try output().speed, 1.5)
        XCTAssertEqual(try render(4410, elapses: false), samples(0 ..< 4410))
        time.advance(1)
        XCTAssertEqual(renderer.clock.seconds, 1.5, accuracy: 0.0001)
        renderer.setBaseRate(2)
        settle(renderer)
        XCTAssertEqual(try output().speed, 2)
        XCTAssertEqual(try render(4410, elapses: false), samples(4410 ..< 8820))
        time.advance(1)
        XCTAssertEqual(renderer.clock.rate, 2)
        XCTAssertEqual(renderer.clock.seconds, 0.1 + 2, accuracy: 0.0001)
    }

    func testPauseStopsTheClockAndResumeContinuesFromTheSameSample() throws {
        let renderer = makeRenderer()
        play(renderer)
        feed(renderer, Frames(chunks(from: 0, count: 44100)))
        _ = try render(4410)
        play(renderer, at: 0)
        XCTAssertEqual(renderer.clock.rate, 0)
        XCTAssertEqual(try render(441, elapses: false), [Int16](repeating: 0, count: 441))
        time.advance(2)
        XCTAssertEqual(renderer.clock.seconds, 0.1, accuracy: 0.0001)
        XCTAssertTrue(running(renderer))
        play(renderer)
        XCTAssertEqual(try render(441), samples(4410 ..< 4851))
        XCTAssertEqual(renderer.clock.seconds, 0.11, accuracy: 0.0001)
    }

    func testPausedOutputStopsAfterTheIdleDelayAndStartsAgain() throws {
        let renderer = makeRenderer()
        play(renderer)
        play(renderer, at: 0)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 3.5))
        XCTAssertFalse(running(renderer))
        play(renderer)
        XCTAssertTrue(running(renderer))
        XCTAssertEqual(audio.outputs.count, 1)
    }

    func testEndOfStreamLetsTheClockRunPastTheLastSample() throws {
        let renderer = makeRenderer()
        play(renderer)
        feed(renderer, Frames(chunks(from: 0, count: 441)))
        XCTAssertEqual(try render(1024), samples(0 ..< 441) + [Int16](repeating: 0, count: 583))
        XCTAssertEqual(renderer.clock.rate, 1)
        time.advance(1)
        XCTAssertEqual(renderer.clock.seconds, 1 + 1024.0 / 44100, accuracy: 0.0001)
        XCTAssertEqual(updates, 1)
    }

    func testRenderReportsHowManyBytesAreSamples() throws {
        let renderer = makeRenderer()
        play(renderer)
        feed(renderer, Frames(chunks(from: 0, count: 882), endsStream: false))
        _ = try render(441)
        XCTAssertEqual(try output().filled, 441 * PCMAudioChunk.bytesPerFrame)
        _ = try render(1024)
        XCTAssertEqual(try output().filled, 441 * PCMAudioChunk.bytesPerFrame)
        _ = try render(64)
        XCTAssertEqual(try output().filled, 0)
    }

    func testUnderrunHoldsTheClockAtTheBufferedEndUntilSamplesArrive() throws {
        let renderer = makeRenderer()
        play(renderer)
        feed(renderer, Frames(chunks(from: 0, count: 441), endsStream: false))
        XCTAssertEqual(try render(1024), samples(0 ..< 441) + [Int16](repeating: 0, count: 583))
        XCTAssertEqual(renderer.clock.rate, 0)
        time.advance(1)
        XCTAssertEqual(renderer.clock.seconds, 0.01, accuracy: 0.0001)
        feed(renderer, Frames(chunks(from: 441, count: 441), endsStream: false))
        XCTAssertEqual(try render(100), samples(441 ..< 541))
        XCTAssertEqual(renderer.clock.rate, 1)
        XCTAssertEqual(renderer.clock.seconds, 541.0 / 44100, accuracy: 0.0001)
        XCTAssertEqual(updates, 2)
    }

    func testDeviceChangeReopensTheOutputAtTheUnreadSample() throws {
        let renderer = makeRenderer(speed: 1.5, volume: 0.5)
        play(renderer, at: 1.5)
        feed(renderer, Frames(chunks(from: 0, count: 44100)))
        _ = try render(4410, at: 1.5)
        let previous = try output()
        NotificationCenter.default.post(name: AudioNotification.audioOutputDeviceDidChange.notificationName, object: nil)
        settle(renderer)
        XCTAssertTrue(previous.isClosed)
        let next = try output()
        XCTAssertFalse(next === previous)
        XCTAssertTrue(next.isRunning)
        XCTAssertEqual(next.speed, 1.5)
        XCTAssertEqual(next.gain, 0.125, accuracy: 0.0001)
        XCTAssertEqual(renderer.clock.rate, 0)
        XCTAssertEqual(try render(441, at: 1.5), samples(4410 ..< 4851))
        XCTAssertEqual(renderer.clock.rate, 1.5)
        XCTAssertEqual(renderer.clock.seconds, (4410 + 441) / 44100.0, accuracy: 0.0001)
    }

    func testResumeAfterFailedIdleRestartKeepsTheUnreadSamples() throws {
        let renderer = makeRenderer()
        play(renderer)
        feed(renderer, Frames(chunks(from: 0, count: 882), endsStream: false))
        XCTAssertEqual(try render(441), samples(0 ..< 441))
        play(renderer, at: 0)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 3.5))
        XCTAssertFalse(running(renderer))
        let previous = try output()
        audio.starts = false
        play(renderer)
        XCTAssertTrue(previous.isClosed)
        XCTAssertFalse(running(renderer))
        audio.starts = true
        NotificationCenter.default.post(name: AudioNotification.audioOutputDeviceDidChange.notificationName, object: nil)
        settle(renderer)
        XCTAssertTrue(running(renderer))
        XCTAssertEqual(try render(441), samples(441 ..< 882))
        XCTAssertEqual(renderer.clock.seconds, 0.02, accuracy: 0.0001)
    }

    func testOutputThatCannotStartIsReopenedOnTheNextStart() throws {
        audio.starts = false
        let renderer = makeRenderer()
        play(renderer)
        XCTAssertFalse(running(renderer))
        XCTAssertTrue(try output().isClosed)
        audio.starts = true
        renderer.stop()
        play(renderer)
        XCTAssertTrue(running(renderer))
    }

    func testResumeRetriesFailedOutputWithoutLosingBufferedSamples() throws {
        for failsToOpen in [true, false] {
            audio.opens = !failsToOpen
            audio.starts = false
            let renderer = makeRenderer()
            play(renderer)
            XCTAssertFalse(running(renderer))
            if !failsToOpen { XCTAssertTrue(try output().isClosed) }
            feed(renderer, Frames(chunks(from: 4410, count: 882), endsStream: false))
            play(renderer, at: 0)
            audio.opens = true
            audio.starts = true
            play(renderer)
            XCTAssertTrue(running(renderer))
            XCTAssertEqual(try render(441), samples(4410 ..< 4851))
            XCTAssertEqual(renderer.clock.seconds, 0.11, accuracy: 0.0001)
            renderer.stop()
            settle(renderer)
        }
    }

    func testStopDuringRenderingClosesTheOutputAndSilencesIt() throws {
        let renderer = makeRenderer()
        play(renderer)
        feed(renderer, Frames(chunks(from: 0, count: 2 * 44100), endsStream: false))
        let playing = try output()
        let rendering = DispatchSemaphore(value: 0)
        let finished = expectation(description: "Render thread finished")
        DispatchQueue.global().async {
            var rendered = 0
            while !playing.render(frames: 512).isEmpty {
                rendered += 1
                if rendered == 4 { rendering.signal() }
                if rendered == 100_000 { break }
            }
            finished.fulfill()
        }
        XCTAssertEqual(rendering.wait(timeout: .now() + 4), .success)
        renderer.stop()
        wait(for: [finished], timeout: 20)
        settle(renderer)
        XCTAssertTrue(playing.isClosed)
        XCTAssertEqual(playing.render(frames: 512), [])
        XCTAssertEqual(renderer.clock.rate, 0)
    }

    func testTapReceivesTheBufferedSamplesWhenItBecomesActiveAgain() throws {
        let tap = Tap()
        let renderer = makeRenderer(tap: tap)
        play(renderer, at: 0)
        feed(renderer, Frames(chunks(from: 700 * 441, count: 150 * 441)))
        XCTAssertEqual(tap.indices.count, 150)
        tap.tapActivation += 1
        renderer.primeAudioFeatures()
        settle(renderer)
        XCTAssertEqual(tap.indices.last, 700 * 441)
        XCTAssertEqual(tap.sizes.last, 150 * 441 * 4)
    }

    func testMoreThanTheBufferHoldsIsPlayedWithoutLossAcrossTheWrap() throws {
        let renderer = makeRenderer()
        play(renderer, at: 0)
        let total = 12 * 44100
        let frames = Frames(chunks(from: 0, count: total, size: 1000))
        renderer.beginRequestingFrames(queue: queue, takeFrame: frames.take)
        fill(renderer, from: frames)
        play(renderer)
        var played: [Int16] = []
        while played.count < total {
            fill(renderer, from: frames)
            played += try render(4096).filter { $0 != 0 }
        }
        XCTAssertEqual(played, samples(0 ..< total))
    }

    func testRingBufferKeepsOrderAcrossItsEnd() {
        var ring = PCMRingBuffer(size: 8)
        var out = [UInt8](repeating: 0, count: 8)
        ring.enqueue(Data([1, 2, 3, 4, 5, 6]), count: 6)
        XCTAssertEqual(ring.dequeue(into: &out, count: 4), 4)
        ring.enqueue(Data([0, 7, 8, 9, 10, 11, 12, 13]).dropFirst(), count: 7)
        XCTAssertEqual(ring.availableBytes, 8)
        XCTAssertEqual(PCMRingBuffer.copy(ring.storage, head: ring.unread.head, count: ring.unread.count), Data([5, 6, 7, 8, 9, 10, 11, 12]))
        XCTAssertEqual(ring.dequeue(into: &out, count: 8), 8)
        XCTAssertEqual(out, [5, 6, 7, 8, 9, 10, 11, 12])
        XCTAssertEqual(ring.dequeue(into: &out, count: 8), 0)
    }
}
