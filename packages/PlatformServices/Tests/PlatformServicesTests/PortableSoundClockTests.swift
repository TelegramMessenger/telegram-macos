import Foundation
@testable import PlatformServices
import PlatformTestSupport
import XCTest

private final class WatchedAudio: PlatformAudio {
    private final class Output: PlatformPCMOutput {
        let isRunning = false
        private let starts: Bool
        private let died: () -> Void
        init(starts: Bool, died: @escaping () -> Void) { (self.starts, self.died) = (starts, died) }
        func start() -> Bool {
            died()
            return starts
        }
        func stop() {}
        func close() {}
        func setSpeed(_ speed: Double) {}
        func setVolume(_ gain: Float) {}
    }

    let base: HeadlessAudio
    var dyingStart: Bool?
    private(set) var opened = 0
    private(set) var changed: () -> Void = {}

    init(_ base: HeadlessAudio) { self.base = base }

    func makeOutput(_ format: PlatformPCMFormat, speed: Double, gain: Float, source: PlatformPCMSource) -> PlatformPCMOutput? {
        opened += 1
        guard let dyingStart else { return base.makeOutput(format, speed: speed, gain: gain, source: source) }
        return Output(starts: dyingStart, died: changed)
    }

    func makeOutputClock() -> PlatformMediaClock { base.makeOutputClock() }
    func makeHostClock() -> PlatformMediaClock { base.makeHostClock() }
    func observeDefaultOutput(_ changed: @escaping () -> Void) -> PlatformObservation? {
        self.changed = changed
        return nil
    }
}

final class PortableSoundClockTests: XCTestCase {
    private let format = PlatformPCMFormat(sampleRate: 48000, channels: 1)

    private func makeClock<A: PlatformAudio>(_ label: String, _ make: (@escaping () -> Double) -> A) -> (Locked<Double>, A, DispatchQueue, PortableSoundClock) {
        let time = Locked(0.0), queue = DispatchQueue(label: label), audio = make { time.value }
        return (time, audio, queue, PortableSoundClock(audio: audio, queue: queue, interval: nil, now: { time.value }))
    }

    func testTheClockRunsAtItsRateAndNeverBackwardsByItself() {
        let time = Locked(0.0)
        let clock = PortableMediaClock(now: { time.value })
        XCTAssertEqual(clock.seconds, 0)
        XCTAssertTrue(clock.setRate(2, anchoredAt: 10))
        time.value = 1
        XCTAssertEqual(clock.seconds, 12)
        XCTAssertTrue(clock.setRate(0.5))
        time.value = 3
        XCTAssertEqual(clock.seconds, 13)
        clock.setTime(4)
        XCTAssertEqual(clock.seconds, 4)
        XCTAssertFalse(clock.setRate(.nan))
        XCTAssertEqual(clock.rate, 0.5)
        XCTAssertTrue(clock.setRate(-1))
        time.value = 9
        XCTAssertEqual(clock.seconds, 4)
    }

    func testSoundMovesTheClockByWhatWasPlayed() throws {
        let (time, audio, queue, clock) = makeClock("sound.clock.test", HeadlessAudio.init(now:))
        let sound = try XCTUnwrap(clock.addSound(format, muted: false, volume: 0.5))
        sound.append(Data(repeating: 1, count: 48000 * 2), at: 3)
        clock.setRate(1, atSeconds: 3)
        queue.sync {}
        let output = try XCTUnwrap(audio.outputs.last)
        XCTAssertEqual(output.gain, 0.5)
        XCTAssertEqual(clock.seconds, 3)
        XCTAssertFalse(sound.hasRoom)
        for _ in 0 ..< 50 {
            _ = output.render(frames: 480)
            XCTAssertEqual(output.filled, 960)
            time.value += 0.01
        }
        XCTAssertEqual(clock.seconds, 3.5, accuracy: 0.011)
        XCTAssertTrue(sound.hasRoom)
        time.value += 0.1
        XCTAssertEqual(clock.seconds, 3.5, accuracy: 0.011)
        clock.setRate(0, atSeconds: nil)
        queue.sync {}
        XCTAssertFalse(output.isRunning)
        clock.removeSound(sound)
        queue.sync {}
        XCTAssertTrue(output.isClosed)
        clock.setRate(1, atSeconds: 4)
        XCTAssertFalse(sound.hold())
        time.value += 1
        XCTAssertEqual(clock.seconds, 5, accuracy: 0.001)
        clock.shutdown()
        XCTAssertNil(clock.addSound(format, muted: false, volume: 1))
    }

    func testAnOutputThatDiesAtOnceIsOpenedOnceASecondAndOneThatPlayedIsReopenedAtOnce() throws {
        for starts in [false, true] {
            let (time, audio, queue, clock) = makeClock("sound.clock.dying") { WatchedAudio(HeadlessAudio(now: $0)) }
            func run(for seconds: Double) {
                for _ in 0 ..< Int(seconds * 50) {
                    time.value += 0.02
                    clock.tick()
                    for _ in 0 ..< 3 { queue.sync {} }
                }
            }
            audio.dyingStart = starts
            XCTAssertNotNil(clock.addSound(format, muted: false, volume: 1))
            clock.setRate(1, atSeconds: 0)
            run(for: 3.5)
            XCTAssertLessThanOrEqual(audio.opened, 5)
            audio.dyingStart = nil
            run(for: 1.1)
            for (wait, dies) in [(1.0, true), (0.2, false)] {
                run(for: wait)
                let (playing, opened) = (try XCTUnwrap(audio.base.outputs.last), audio.opened)
                XCTAssertTrue(playing.isRunning)
                if dies { playing.stop() }
                audio.changed()
                queue.sync {}
                XCTAssertTrue(playing.isClosed)
                XCTAssertEqual(audio.opened, opened + 1)
                XCTAssertEqual(audio.base.outputs.last?.isRunning, true)
            }
            clock.shutdown()
            queue.sync {}
        }
    }

    func testWithoutSoundToPlayTheClockWaitsAndThenGoesOn() throws {
        let (time, audio, queue, clock) = makeClock("sound.clock.wait", HeadlessAudio.init(now:))
        var moves = 0
        let observation = clock.clock.observe { moves += 1 }
        defer { observation?.cancel() }
        XCTAssertNotNil(clock.addSound(format, muted: false, volume: 1))
        clock.setRate(1, atSeconds: 0)
        time.value = 0.2
        clock.tick()
        queue.sync {}
        XCTAssertEqual(clock.seconds, 0)
        time.value = 0.35
        clock.tick()
        queue.sync {}
        time.value = 1.35
        XCTAssertEqual(clock.seconds, 1, accuracy: 0.001)
        XCTAssertEqual(moves, 2)
        clock.shutdown()
        queue.sync {}
        XCTAssertTrue(audio.outputs.allSatisfy(\.isClosed))
        XCTAssertEqual(clock.rate, 0)
    }
}
