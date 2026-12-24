import Foundation
import LoomCore
import LoomUI
import MediaDecodeXPC
import PlatformServices
import XCTest
#if LOOM_PORTABLE
@testable import GIFPlayback
#else
@testable import TelegramMedia
#endif

private final class StubVideoDisplay: PlatformSampleVideoLayer {
    private let lock = NSLock()
    var isReadyForMoreMediaData = true, clock: AnyObject?, gravity = PlatformSampleGravity.resize, preventsCapture = false
    let hasFailed = false, clockSeconds = 0.0
    private(set) var flushCount = 0, removals = 0, stopCount = 0
    private var count = 0, requestBlock: (() -> Void)?
    var enqueuedCount: Int { lock.withLock { count } }
    func enqueue(_ sample: AnyObject) { lock.withLock { count += 1 } }
    func mark(_ sample: AnyObject, display: PlatformSampleDisplay, resetsDecoder: Bool) {}
    func flush() { flushCount += 1 }
    func flushAndRemoveImage() { removals += 1 }
    func stopRequestingMediaData() { stopCount += 1; requestBlock = nil }
    func requestMediaDataWhenReady(on queue: DispatchQueue, using block: @escaping () -> Void) { requestBlock = block; queue.async(execute: block) }
}

private final class StubGIFPlaybackSource: GIFPlaybackSource {
    let duration: MediaTime, displayTransform = CGAffineTransform(rotationAngle: .pi / 2)
    private let lock = NSLock()
    private var outputs: [GIFFrameOutput], onAvailable: (() -> Void)?
    private(set) var seeks: [Double] = []
    var onSeek: ((StubGIFPlaybackSource) -> Void)?
    init(duration: MediaTime, outputs: [GIFFrameOutput]) { self.duration = duration; self.outputs = outputs }
    func takeNextFrame() -> GIFFrameOutput { lock.withLock { outputs.isEmpty ? .waiting : outputs.removeFirst() } }
    func push(_ items: [GIFFrameOutput]) {
        lock.withLock { outputs += items }
        lock.withLock { onAvailable }?()
    }
    func seek(toTimestamp time: MediaDecodeTimestamp?) { lock.withLock { seeks.append(seconds(time)) }; onSeek?(self) }
    func setOnAvailable(_ callback: (() -> Void)?) { lock.withLock { onAvailable = callback } }
}

private func seconds(_ time: MediaDecodeTimestamp?) -> Double { time.map { Double($0.value) / Double($0.timescale) } ?? -1 }

final class GIFPlaybackClockTests: XCTestCase {
    private func start(_ label: String, duration: MediaTime, outputs: [GIFFrameOutput], mirror: StubVideoDisplay? = nil, onSeek: ((StubGIFPlaybackSource) -> Void)? = nil) -> (queue: DispatchQueue, source: StubGIFPlaybackSource, video: StubVideoDisplay, display: GIFDisplay, playback: GIFPlaybackState) {
        let queue = DispatchQueue(label: label), source = StubGIFPlaybackSource(duration: duration, outputs: outputs), video = StubVideoDisplay(), playback = GIFPlaybackState()
        let display = GIFDisplay(layer: LoomEffects.videoLayer(), video: video)
        source.onSeek = onSeek; playback.stopped = false; playback.mirror = mirror.map { GIFDisplay(layer: LoomEffects.videoLayer(), video: $0) }
        queue.sync { startPlayback(playback, source: source, display: display, queue: queue, isCurrent: { true }, failure: { XCTFail() }) }
        queue.sync {}
        return (queue, source, video, display, playback)
    }

    private func wait(_ timeout: Double, until condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    func testClockStartResumeAndResetSuperseding() throws {
        var seeks: [Double] = [], needsRewind = false
        for _ in 0 ..< 12 { XCTAssertEqual(startGIFClock(nil, needsRewind: &needsRewind) { seeks.append(seconds($0)) }.rate, 1) }
        XCTAssertEqual(seeks, []); needsRewind = true
        _ = startGIFClock(nil, needsRewind: &needsRewind) { seeks.append(seconds($0)) }; XCTAssertEqual(seeks, [0])

        needsRewind = false; let supplied = Platform.current.audio.makeHostClock(); seeks.removeAll()
        for time in [0, 0.000001, 1.7] {
            supplied.setTime(time)
            let clock = startGIFClock(supplied, needsRewind: &needsRewind) { seeks.append(seconds($0)) }
            XCTAssertTrue(clock.nativeClock === supplied.nativeClock); XCTAssertEqual(clock.rate, 0)
        }
        XCTAssertEqual(seeks.count, 2); XCTAssertEqual(seeks[0], 0.000001, accuracy: 0.0000005); XCTAssertEqual(seeks[1], 1.7, accuracy: 0.000001)

        for paused in [true, false] {
            var rewind = false, resetSeeks: [Double] = []
            let clock = startGIFClock(nil, needsRewind: &rewind) { _ in XCTFail() }
            clock.setRate(0); clock.setTime(0.2)
            _ = startGIFClock(clock, needsRewind: &rewind) { resetSeeks.append(seconds($0)) }
            clock.setTime(0)
            for _ in 0 ..< 2 { _ = startGIFClock(paused ? clock : nil, needsRewind: &rewind) { resetSeeks.append(seconds($0)) } }
            XCTAssertEqual(resetSeeks.count, 2); XCTAssertEqual(resetSeeks[0], 0.2, accuracy: 0.000001); XCTAssertEqual(resetSeeks[1], 0)
        }
    }

    func testWaitingSourceLoopTimerResetAndRelease() {
        let frame = NSObject(), mirror = StubVideoDisplay()
        let waiting = start("test.gif.wait", duration: MediaTime(value: 1, timescale: 2), outputs: [.value(frame), .waiting], mirror: mirror)
        XCTAssertNotNil(mirror.clock); XCTAssertTrue(mirror.clock === waiting.video.clock); XCTAssertEqual(mirror.enqueuedCount, 1)
        XCTAssertEqual([waiting.video.gravity, mirror.gravity], [.resizeAspect, .resizeAspect])
        XCTAssertEqual(waiting.video.enqueuedCount, 1); waiting.source.push([.value(frame)])
        wait(0.5) { waiting.video.enqueuedCount >= 2 }; waiting.queue.sync { stopPlayback(waiting.playback, display: waiting.display) }; XCTAssertEqual(waiting.video.enqueuedCount, 2)
        XCTAssertEqual(mirror.enqueuedCount, 2); XCTAssertNil(mirror.clock); XCTAssertNil(waiting.video.clock); XCTAssertEqual([waiting.video.removals, mirror.removals, waiting.video.stopCount], [1, 1, 1])

        let looping = start("test.gif.loop", duration: MediaTime(value: 1, timescale: 20), outputs: [.value(frame), .end]) { source in
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.02) { source.push([.value(frame)]) }
        }
        XCTAssertEqual(looping.video.enqueuedCount, 1); XCTAssertTrue(looping.queue.sync { looping.playback.ended })
        wait(1) { looping.video.enqueuedCount >= 2 }; looping.queue.sync { stopPlayback(looping.playback, display: looping.display) }
        XCTAssertEqual(looping.source.seeks, [0]); XCTAssertEqual(looping.video.enqueuedCount, 2)

        let reset = start("test.gif.reset", duration: MediaTime(value: 10, timescale: 1), outputs: [.value(frame), .end]) { $0.push([.value(frame)]) }
        XCTAssertEqual(reset.video.enqueuedCount, 1); XCTAssertTrue(reset.queue.sync { reset.playback.ended })
        reset.queue.sync { resetPlayback(reset.playback, display: reset.display, clock: nil, resetImage: true) }; reset.queue.sync {}; reset.queue.sync { stopPlayback(reset.playback, display: reset.display) }
        XCTAssertEqual(reset.source.seeks, [0]); XCTAssertEqual(reset.video.enqueuedCount, 2)

        weak var playback: GIFPlaybackState?, source: StubGIFPlaybackSource?, display: GIFDisplay?
        let queue = autoreleasepool { () -> DispatchQueue in
            let released = start("test.gif.release", duration: MediaTime(value: 10, timescale: 1), outputs: [.value(frame), .end])
            (playback, source, display) = (released.playback, released.source, released.display)
            released.queue.sync { stopPlayback(released.playback, display: released.display) }
            return released.queue
        }
        queue.sync {}
        XCTAssertNil(playback); XCTAssertNil(source); XCTAssertNil(display)
    }
}
