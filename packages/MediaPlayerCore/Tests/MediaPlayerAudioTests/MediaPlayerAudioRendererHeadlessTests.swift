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
        var onFeed: (() -> Void)?

        func feedAudioTap(_ data: Data, sampleIndex: Int64, restart: Bool) {
            indices.append(sampleIndex)
            sizes.append(data.count)
            onFeed?()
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

    private final class SlowAudio: PlatformAudio {
        private let base: HeadlessAudio
        private let door = NSCondition()
        private var isShut = false
        private var waiting = 0
        var isAsked: Bool { door.withLock { waiting > 0 } }
        var isHeld: Bool {
            get { door.withLock { isShut } }
            set {
                door.withLock { isShut = newValue }
                door.broadcast()
            }
        }

        init(_ base: HeadlessAudio) { self.base = base }

        func makeOutput(_ format: PlatformPCMFormat, speed: Double, gain: Float, source: PlatformPCMSource) -> PlatformPCMOutput? {
            door.withLock {
                waiting += 1
                let limit = Date(timeIntervalSinceNow: 30)
                while isShut, door.wait(until: limit) {}
                waiting -= 1
            }
            return base.makeOutput(format, speed: speed, gain: gain, source: source)
        }

        func makeOutputClock() -> PlatformMediaClock { base.makeOutputClock() }
        func makeHostClock() -> PlatformMediaClock { base.makeHostClock() }
        func observeDefaultOutput(_ changed: @escaping () -> Void) -> PlatformObservation? { nil }
    }

    private final class DyingAudio: PlatformAudio {
        final class Output: PlatformPCMOutput {
            let starts: Bool
            let isRunning = false
            init(starts: Bool) { self.starts = starts }
            func start() -> Bool {
                NotificationCenter.default.post(name: AudioNotification.audioOutputDeviceDidChange.notificationName, object: nil)
                return starts
            }
            func stop() {}
            func close() {}
            func setSpeed(_ speed: Double) {}
            func setVolume(_ gain: Float) {}
        }

        private let base: HeadlessAudio
        private let starts: Bool
        private let lock = NSLock()
        private var count = 0
        var opened: Int { lock.withLock { count } }

        init(_ base: HeadlessAudio, starts: Bool) { (self.base, self.starts) = (base, starts) }

        func makeOutput(_ format: PlatformPCMFormat, speed: Double, gain: Float, source: PlatformPCMSource) -> PlatformPCMOutput? {
            let count = lock.withLock { () -> Int in
                self.count += 1
                return self.count
            }
            return count > 200 ? nil : Output(starts: starts)
        }

        func makeOutputClock() -> PlatformMediaClock { base.makeOutputClock() }
        func makeHostClock() -> PlatformMediaClock { base.makeHostClock() }
        func observeDefaultOutput(_ changed: @escaping () -> Void) -> PlatformObservation? { nil }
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

    private func makeRenderer(speed: Double = 1, volume: Float = 1, tap: Tap? = nil, on platform: PlatformAudio? = nil) -> MediaPlayerAudioRenderer {
        let renderer = MediaPlayerAudioRenderer(baseRate: speed, volume: volume, audioFeatureTap: tap, audio: platform ?? audio,
                                                updatedRate: { [weak self] in self?.updates += 1 })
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
        waitUntil { running(renderer) }
        XCTAssertEqual(try render(441), samples(441 ..< 882))
        XCTAssertEqual(renderer.clock.seconds, 0.02, accuracy: 0.0001)
    }

    private func begin(_ renderer: MediaPlayerAudioRenderer, _ frames: Frames, at rate: Double = 1) {
        renderer.flushBuffers(at: 0) {}
        renderer.start()
        renderer.beginRequestingFrames(queue: queue, takeFrame: frames.take)
        fill(renderer, from: frames)
        play(renderer, at: rate)
        silenceTicks(renderer)
    }

    private func silenceTicks(_ renderer: MediaPlayerAudioRenderer) {
        Thread.sleep(forTimeInterval: 0.25)
        settle(renderer)
    }

    private func outputChanged(_ renderer: MediaPlayerAudioRenderer) {
        NotificationCenter.default.post(name: AudioNotification.audioOutputDeviceDidChange.notificationName, object: nil)
        settle(renderer)
    }

    func testPlaybackGoesOnInSilenceToTheEndWithoutAnOutput() throws {
        for opens in [false, true] {
            (audio.opens, audio.starts) = (opens, false)
            let renderer = makeRenderer()
            let frames = Frames(chunks(from: 0, count: 44100 * 12, size: 4410))
            begin(renderer, frames)
            XCTAssertFalse(running(renderer))
            XCTAssertEqual(renderer.clock.seconds, 0, accuracy: 0.0001)
            XCTAssertLessThan(frames.taken, 60)
            for second in 1 ... 13 {
                time.advance(1)
                silenceTicks(renderer)
                fill(renderer, from: frames)
                XCTAssertEqual(renderer.clock.seconds, Double(second), accuracy: 0.0001)
                XCTAssertLessThanOrEqual(frames.taken, min(120, second * 10 + 52))
            }
            XCTAssertEqual(frames.taken, 120)
        }
    }

    func testSilentPlaybackFollowsPauseSeekAndSpeed() throws {
        audio.opens = false
        let renderer = makeRenderer()
        begin(renderer, Frames(chunks(from: 0, count: 44100 * 4)))
        time.advance(0.33)
        play(renderer, at: 0)
        time.advance(5)
        silenceTicks(renderer)
        XCTAssertEqual(renderer.clock.seconds, 0.33, accuracy: 0.0001)
        play(renderer)
        silenceTicks(renderer)
        XCTAssertEqual(renderer.clock.seconds, 0.33, accuracy: 0.0001)
        time.advance(0.27)
        renderer.setBaseRate(2)
        silenceTicks(renderer)
        XCTAssertEqual(renderer.clock.seconds, 0.6, accuracy: 0.0001)
        time.advance(0.5)
        XCTAssertEqual(renderer.clock.seconds, 1.6, accuracy: 0.0001)
        renderer.endRequestingFrames()
        renderer.flushBuffers(at: 0.1) {}
        feed(renderer, Frames(chunks(from: 4410, count: 44100)))
        silenceTicks(renderer)
        XCTAssertEqual(renderer.clock.seconds, 0.1, accuracy: 0.0001)
        time.advance(0.2)
        XCTAssertEqual(renderer.clock.seconds, 0.5, accuracy: 0.0001)
    }

    func testSoundReturnsAtTheClockWithoutAJumpOrOldSamples() throws {
        audio.starts = false
        let renderer = makeRenderer(volume: 0.5)
        begin(renderer, Frames(chunks(from: 0, count: 44100 * 4)))
        time.advance(0.5)
        silenceTicks(renderer)
        time.advance(0.03)
        audio.starts = true
        waitUntil { running(renderer) }
        XCTAssertEqual(try output().gain, 0.125)
        XCTAssertEqual(audio.outputs.count, 1)
        let first = Int((0.53 * 44100).rounded())
        XCTAssertEqual(Int(try XCTUnwrap(render(441, elapses: false).first)), Int(value(at: first)), accuracy: 1)
        XCTAssertEqual(renderer.clock.seconds, 0.53, accuracy: 0.0001)
        time.advance(0.01)
        silenceTicks(renderer)
        XCTAssertEqual(Int(try XCTUnwrap(render(441).first)), Int(value(at: first + 441)), accuracy: 1)
    }

    func testPlaybackGoesOnWhenTheOutputIsLostAndSoundReturnsByItself() throws {
        let renderer = makeRenderer()
        begin(renderer, Frames(chunks(from: 0, count: 44100 * 4)))
        XCTAssertEqual(try render(4410), samples(0 ..< 4410))
        (audio.opens, audio.starts) = (false, false)
        outputChanged(renderer)
        silenceTicks(renderer)
        time.advance(1)
        silenceTicks(renderer)
        XCTAssertEqual(renderer.clock.seconds, 1.1, accuracy: 0.0001)
        (audio.opens, audio.starts) = (true, true)
        waitUntil { running(renderer) }
        XCTAssertEqual(Int(try XCTUnwrap(render(441, elapses: false).first)), Int(value(at: 48510 % 30000)), accuracy: 1)
        XCTAssertEqual(renderer.clock.seconds, 1.1, accuracy: 0.0001)
    }

    func testAnOutputThatTakesLongHoldsNeitherTheClockNorOtherPlayers() throws {
        let slow = SlowAudio(audio)
        audio.opens = false
        let renderer = makeRenderer(on: slow)
        let frames = Frames(chunks(from: 0, count: 44100 * 20, size: 4410))
        begin(renderer, frames)
        let alsoSlow = SlowAudio(HeadlessAudio(now: { [time] in time.now }))
        (slow.isHeld, alsoSlow.isHeld) = (true, true)
        defer { (slow.isHeld, alsoSlow.isHeld) = (false, false) }
        waitUntil { slow.isAsked }
        let other = makeRenderer(on: alsoSlow)
        begin(other, Frames(chunks(from: 0, count: 44100 * 20, size: 4410)))
        for second in 1 ... 8 {
            time.advance(1)
            silenceTicks(renderer)
            fill(renderer, from: frames)
            XCTAssertEqual(renderer.clock.seconds, Double(second), accuracy: 0.0001)
        }
        play(other, at: 0)
        other.flushBuffers(at: 3) {}
        settle(other)
        XCTAssertEqual(other.clock.seconds, 3, accuracy: 0.0001)
        XCTAssertTrue(slow.isAsked && alsoSlow.isAsked)
        audio.opens = true
        renderer.setVolume(0.5)
        renderer.setBaseRate(2)
        settle(renderer)
        slow.isHeld = false
        waitUntil { running(renderer) }
        XCTAssertEqual(try output().speed, 2)
        XCTAssertEqual(try output().gain, 0.125)
        XCTAssertEqual(Int(try XCTUnwrap(render(441, elapses: false).first)), Int(value(at: 44100 * 8)), accuracy: 1)
        XCTAssertEqual(renderer.clock.seconds, 8, accuracy: 0.0001)
    }

    func testAnOutputThatComesTooLateIsClosedWithoutASound() throws {
        let endings: [(MediaPlayerAudioRenderer) -> Void] = [{ $0.setRate(0) }, { $0.stop() }, { [weak self] _ in self?.renderers = [] }]
        for (index, end) in endings.enumerated() {
            audio = HeadlessAudio(now: { [time] in time.now })
            let slow = SlowAudio(audio)
            audio.opens = false
            try { () throws in
                let renderer = makeRenderer(on: slow)
                begin(renderer, Frames(chunks(from: 0, count: 44100 * 4)))
                slow.isHeld = true
                waitUntil { slow.isAsked }
                time.advance(0.5)
                end(renderer)
                settle(renderer)
            }()
            audio.opens = true
            slow.isHeld = false
            waitUntil { audio.outputs.last?.isClosed == true }
            guard index == 0, let renderer = renderers.last else { continue }
            XCTAssertFalse(running(renderer))
            play(renderer)
            XCTAssertTrue(running(renderer))
            XCTAssertEqual(Int(try XCTUnwrap(render(441, elapses: false).first)), Int(value(at: 22050)), accuracy: 1)
            XCTAssertEqual(renderer.clock.seconds, 0.5, accuracy: 0.0001)
        }
    }

    func testASeekDuringALongAttemptIsHeardFromItsTarget() throws {
        let slow = SlowAudio(audio)
        audio.opens = false
        let renderer = makeRenderer(on: slow)
        begin(renderer, Frames(chunks(from: 0, count: 44100 * 4)))
        slow.isHeld = true
        waitUntil { slow.isAsked }
        audio.opens = true
        time.advance(0.5)
        renderer.endRequestingFrames()
        renderer.flushBuffers(at: 1.5) {}
        feed(renderer, Frames(chunks(from: 66150, count: 44100)))
        slow.isHeld = false
        waitUntil { running(renderer) }
        XCTAssertEqual(audio.outputs.count, 1)
        XCTAssertEqual(Int(try XCTUnwrap(render(441, elapses: false).first)), Int(value(at: 66150)), accuracy: 1)
        XCTAssertEqual(renderer.clock.seconds, 1.5, accuracy: 0.0001)
    }

    func testAnAttemptIsSilentUntilItsOutputIsTaken() {
        final class Source: PlatformPCMSource {
            var asked = 0
            func render(into bytes: inout [UInt8], count: Int) -> Int {
                asked += 1
                for index in 0 ..< count { bytes[index] = 7 }
                return count
            }
        }
        let (attempt, source) = (OutputAttempt(), Source())
        var bytes = [UInt8](repeating: 9, count: 8)
        XCTAssertEqual(attempt.render(into: &bytes, count: 8), 0)
        XCTAssertEqual(bytes, [UInt8](repeating: 0, count: 8))
        attempt.play(source)
        XCTAssertEqual(attempt.render(into: &bytes, count: 8), 8)
        XCTAssertEqual(bytes, [UInt8](repeating: 7, count: 8))
        XCTAssertEqual(source.asked, 1)
    }

    func testAnOutputThatDiesAtOnceIsNotOpenedOverAndOver() throws {
        for starts in [false, true] {
            let dying = DyingAudio(audio, starts: starts)
            let players = (0 ..< 2).map { _ in makeRenderer(on: dying) }
            players.forEach { begin($0, Frames(chunks(from: 0, count: 44100 * 4))) }
            Thread.sleep(forTimeInterval: 3)
            players.forEach(settle)
            XCTAssertLessThanOrEqual(dying.opened, 10)
            let before = players.map(\.clock.seconds)
            time.advance(0.5)
            players.forEach(silenceTicks)
            for (player, before) in zip(players, before) { XCTAssertEqual(player.clock.seconds, before + 0.5, accuracy: 0.0001) }
            players.forEach { $0.stop() }
            players.forEach(settle)
        }
    }

    func testAnOutputLostWhileItPlaysIsReopenedAtOnce() throws {
        let renderer = makeRenderer()
        begin(renderer, Frames(chunks(from: 0, count: 44100 * 4)))
        Thread.sleep(forTimeInterval: 1)
        let lost = try output()
        lost.stop()
        outputChanged(renderer)
        XCTAssertTrue(running(renderer))
        XCTAssertTrue(lost.isClosed)
        try output().stop()
        outputChanged(renderer)
        XCTAssertFalse(running(renderer))
        waitUntil { running(renderer) }
    }

    func testAStoppedOrDroppedRendererLeavesNothingRunning() throws {
        audio.opens = false
        for drops in [false, true] {
            weak var kept: Frames?
            do {
                let renderer = makeRenderer()
                let frames = Frames(chunks(from: 0, count: 44100 * 20, size: 4410))
                kept = frames
                begin(renderer, frames)
                if !drops {
                    renderer.stop()
                    silenceTicks(renderer)
                    let taken = frames.taken
                    let stopped = renderer.clock.seconds
                    time.advance(4)
                    silenceTicks(renderer)
                    XCTAssertEqual(frames.taken, taken)
                    XCTAssertEqual(renderer.clock.seconds, stopped)
                }
                renderers = []
            }
            Thread.sleep(forTimeInterval: 0.25)
            XCTAssertNil(kept)
        }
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

    func testClockObserverCanChangeOutputVolumeDuringReset() throws {
        let renderer = makeRenderer()
        play(renderer, at: 1)
        let observation = try XCTUnwrap(renderer.clock.observe { [weak renderer] in renderer?.setVolume(0.5) })
        defer { observation.cancel() }
        let reset = expectation(description: "Clock reset")
        renderer.flushBuffers(at: 3) { reset.fulfill() }
        wait(for: [reset], timeout: 4)
        settle(renderer)
        XCTAssertEqual(try output().gain, 0.125)
        XCTAssertEqual(renderer.clock.seconds, 3, accuracy: 0.0001)
    }

    func testReplacingTheReaderFromTheTapDoesNotIssueASecondRead() throws {
        let tap = Tap()
        let renderer = makeRenderer(tap: tap)
        play(renderer)
        let next = expectation(description: "New reader called")
        let queue = self.queue
        var reads = 0
        tap.onFeed = { [weak tap, weak renderer] in
            tap?.onFeed = nil
            renderer?.endRequestingFrames()
            renderer?.beginRequestingFrames(queue: queue) {
                reads += 1
                if reads == 1 { next.fulfill() }
                return .noFrames
            }
        }
        let sliced = (Data([0]) + pcm(from: 0, count: 441)).dropFirst()
        let frame = PCMAudioChunk(samples: sliced, sampleIndex: 0, startSeconds: 0, endSeconds: 0.01)
        let frames = Frames([frame])
        renderer.beginRequestingFrames(queue: queue, takeFrame: frames.take)
        wait(for: [next], timeout: 4)
        settle(renderer)
        queue.sync { XCTAssertEqual(reads, 1) }
        settle(renderer)
        XCTAssertEqual(tap.indices, [0])
        XCTAssertEqual(try render(441), samples(0 ..< 441))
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

}

extension XCTestCase {
    func waitUntil(_ line: UInt = #line, _ isDone: () -> Bool) {
        let limit = Date(timeIntervalSinceNow: 30)
        while !isDone(), Date() < limit { Thread.sleep(forTimeInterval: 0.02) }
        XCTAssertTrue(isDone(), line: line)
    }
}
