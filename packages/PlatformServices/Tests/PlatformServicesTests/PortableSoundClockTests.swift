import Foundation
import PlatformServices
import XCTest

private final class Time {
    private let lock = NSLock()
    private var value = 0.0

    var now: Double {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}

final class PortableSoundClockTests: XCTestCase {
    private let format = PlatformPCMFormat(sampleRate: 48000, channels: 1)

    func testTheClockRunsAtItsRateAndNeverBackwardsByItself() {
        let time = Time()
        let clock = PortableMediaClock(now: { time.now })
        XCTAssertEqual(clock.seconds, 0)
        XCTAssertTrue(clock.setRate(2, anchoredAt: 10))
        time.now = 1
        XCTAssertEqual(clock.seconds, 12)
        XCTAssertTrue(clock.setRate(0.5))
        time.now = 3
        XCTAssertEqual(clock.seconds, 13)
        clock.setTime(4)
        XCTAssertEqual(clock.seconds, 4)
        XCTAssertFalse(clock.setRate(.nan))
        XCTAssertEqual(clock.rate, 0.5)
        XCTAssertTrue(clock.setRate(-1))
        time.now = 9
        XCTAssertEqual(clock.seconds, 4)
    }

    func testSoundMovesTheClockByWhatWasPlayed() throws {
        let time = Time()
        let audio = HeadlessAudio(now: { time.now })
        let queue = DispatchQueue(label: "sound.clock.test")
        let clock = PortableSoundClock(audio: audio, queue: queue, interval: nil, now: { time.now })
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
            time.now += 0.01
        }
        XCTAssertEqual(clock.seconds, 3.5, accuracy: 0.011)
        XCTAssertTrue(sound.hasRoom)
        time.now += 0.1
        XCTAssertEqual(clock.seconds, 3.5, accuracy: 0.011)
        clock.setRate(0, atSeconds: nil)
        queue.sync {}
        XCTAssertFalse(output.isRunning)
        clock.removeSound(sound)
        queue.sync {}
        XCTAssertTrue(output.isClosed)
        clock.shutdown()
        XCTAssertNil(clock.addSound(format, muted: false, volume: 1))
    }

    func testWithoutSoundToPlayTheClockWaitsAndThenGoesOn() throws {
        let time = Time()
        let audio = HeadlessAudio(now: { time.now })
        let queue = DispatchQueue(label: "sound.clock.wait")
        let clock = PortableSoundClock(audio: audio, queue: queue, interval: nil, now: { time.now })
        var moves = 0
        clock.onMove = { moves += 1 }
        XCTAssertNotNil(clock.addSound(format, muted: false, volume: 1))
        clock.setRate(1, atSeconds: 0)
        time.now = 0.2
        clock.tick()
        queue.sync {}
        XCTAssertEqual(clock.seconds, 0)
        time.now = 0.35
        clock.tick()
        queue.sync {}
        time.now = 1.35
        XCTAssertEqual(clock.seconds, 1, accuracy: 0.001)
        XCTAssertEqual(moves, 2)
        clock.shutdown()
        queue.sync {}
        XCTAssertTrue(audio.outputs.allSatisfy(\.isClosed))
        XCTAssertEqual(clock.rate, 0)
    }
}
