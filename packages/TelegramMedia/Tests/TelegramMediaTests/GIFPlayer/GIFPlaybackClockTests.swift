import LoomUI
import MediaDecodeXPC
import MediaPlayerCore
import PlatformServices
#if canImport(PlatformMac)
import PlatformMac
#endif
import XCTest
@testable import TelegramMedia

private final class StubGIFDisplayTarget: GIFDisplayTarget {
    private let lock = NSLock()
    var isReadyForMoreMediaData = true, controlTimebase: MediaPlayerClock?, flushCount = 0, stopCount = 0
    private var _count = 0, requestBlock: (() -> Void)?
    var enqueuedCount: Int { lock.lock(); defer { lock.unlock() }; return _count }
    func enqueue(_ sampleBuffer: MediaDecodeSampleBuffer) { lock.lock(); _count += 1; lock.unlock() }
    func flush() { flushCount += 1 }
    func flushAndRemoveImage() { flushCount += 1 }
    func stopRequestingMediaData() { stopCount += 1; requestBlock = nil }
    func requestMediaDataWhenReady(on queue: DispatchQueue, using block: @escaping @Sendable () -> Void) { requestBlock = block; queue.async { block() } }
    func setAffineTransform(_ m: CGAffineTransform) {}
    func protect() {}
}

private final class StubGIFPlaybackSource: GIFPlaybackSource {
    let duration: MediaTime, displayTransform: CGAffineTransform = .identity
    private let lock = NSLock()
    private var outputs: [GIFFrameOutput], onAvailable: (() -> Void)?
    private(set) var seeks: [MediaTime] = []
    var onSeek: ((MediaTime, StubGIFPlaybackSource) -> Void)?
    init(duration: MediaTime, outputs: [GIFFrameOutput]) { self.duration = duration; self.outputs = outputs }
    func takeNextFrame() -> GIFFrameOutput { lock.lock(); defer { lock.unlock() }; return outputs.isEmpty ? .waiting : outputs.removeFirst() }
    func push(_ items: [GIFFrameOutput]) { lock.lock(); outputs.append(contentsOf: items); let cb = onAvailable; lock.unlock(); cb?() }
    func seek(to time: MediaTime) { lock.lock(); seeks.append(time); lock.unlock(); onSeek?(time, self) }
    func setOnAvailable(_ callback: (() -> Void)?) { lock.lock(); onAvailable = callback; lock.unlock() }
}

final class GIFPlaybackClockTests: XCTestCase {
    private func frame() throws -> MediaDecodeSampleBuffer {
        #if canImport(CoreMedia)
        return try makeTestVideoSampleBuffer(width: 4, height: 4)
        #else
        let picture = try XCTUnwrap(MediaPlaneBuffer(format: .bgra, width: 4, height: 4, bytes: [UInt8](repeating: 0, count: 64)))
        return MediaDecodeSampleBuffer(.video(picture), position: .zero, duration: MediaTime(value: 1, timescale: 30))
        #endif
    }

    private func start(_ label: String, duration: MediaTime, outputs: [GIFFrameOutput], mirror: StubGIFDisplayTarget? = nil, onSeek: ((MediaTime, StubGIFPlaybackSource) -> Void)? = nil) -> (DispatchQueue, StubGIFPlaybackSource, StubGIFDisplayTarget, GIFPlaybackState) {
        let q = DispatchQueue(label: label), src = StubGIFPlaybackSource(duration: duration, outputs: outputs), target = StubGIFDisplayTarget(), pb = GIFPlaybackState()
        src.onSeek = onSeek; pb.stopped = false; pb.mirror = mirror
        q.sync { startPlayback(pb, source: src, layer: target, queue: q, isCurrent: { true }, failure: { XCTFail() }) }
        q.sync {}
        return (q, src, target, pb)
    }

    func testTimebaseStartResumeAndResetSuperseding() throws {
        var seeks: [MediaTime] = [], needsRewind = false
        for _ in 0 ..< 12 { XCTAssertEqual(startGIFTimebase(nil, needsRewind: &needsRewind) { seeks.append($0) }.rate, 1) }
        XCTAssertEqual(seeks, []); needsRewind = true
        _ = startGIFTimebase(nil, needsRewind: &needsRewind) { seeks.append($0) }; XCTAssertEqual(seeks, [.zero])

        needsRewind = false; let supplied = startGIFTimebase(nil, needsRewind: &needsRewind) { _ in }; supplied.setRate(0); seeks.removeAll()
        for t in [MediaTime.zero, MediaTime(value: 1, timescale: 48_000), MediaTime(value: 17, timescale: 10)] {
            supplied.setTime(t.seconds)
            let c = startGIFTimebase(supplied, needsRewind: &needsRewind) { seeks.append($0) }
            XCTAssertTrue(c === supplied); XCTAssertEqual(c.rate, 0)
        }
        XCTAssertEqual(seeks, [MediaTime(value: 1, timescale: 48_000), MediaTime(value: 17, timescale: 10)])

        let pos = MediaTime(value: 6, timescale: 30)
        for paused in [true, false] {
            var rewind = false; let c = startGIFTimebase(nil, needsRewind: &rewind) { _ in XCTFail() }
            c.setRate(0); c.setTime(pos.seconds); var resetSeeks: [MediaTime] = []
            _ = startGIFTimebase(c, needsRewind: &rewind) { resetSeeks.append($0) }
            c.setTime(0)
            for _ in 0 ..< 2 { _ = startGIFTimebase(paused ? c : nil, needsRewind: &rewind) { resetSeeks.append($0) } }
            XCTAssertEqual(resetSeeks, [pos, .zero])
        }
    }

    func testWaitingSourceLoopTimerResetAndRelease() throws {
        let f1 = try frame(), f2 = try frame(), mirror = StubGIFDisplayTarget()
        let (wq, ws, wt, wp) = start("test.gif.wait", duration: MediaTime(value: 1, timescale: 2), outputs: [.value(f1), .waiting], mirror: mirror)
        XCTAssertTrue(mirror.controlTimebase === wt.controlTimebase); XCTAssertEqual(mirror.enqueuedCount, 1)
        XCTAssertEqual(wt.enqueuedCount, 1); ws.push([.value(f2)])
        _ = waitUntil(timeout: 0.5) { wt.enqueuedCount >= 2 }; wq.sync { stopPlayback(wp, layer: wt) }; XCTAssertEqual(wt.enqueuedCount, 2)
        XCTAssertEqual(mirror.enqueuedCount, 2); XCTAssertNil(mirror.controlTimebase)

        let (lq, ls, lt, lp) = start("test.gif.loop", duration: MediaTime(value: 1, timescale: 20), outputs: [.value(f1), .end]) { _, s in
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.02) { s.push([.value(f2)]) }
        }
        XCTAssertEqual(lt.enqueuedCount, 1); XCTAssertTrue(lq.sync { lp.ended })
        _ = waitUntil(timeout: 1.0) { lt.enqueuedCount >= 2 }; lq.sync { stopPlayback(lp, layer: lt) }
        XCTAssertEqual(ls.seeks, [.zero]); XCTAssertEqual(lt.enqueuedCount, 2)

        let (rq, rs, rt, rp) = start("test.gif.reset", duration: MediaTime(value: 10, timescale: 1), outputs: [.value(f1), .end]) { _, s in s.push([.value(f2)]) }
        XCTAssertEqual(rt.enqueuedCount, 1); XCTAssertTrue(rq.sync { rp.ended })
        rq.sync { resetPlayback(rp, layer: rt, timebase: nil, resetImage: true) }; rq.sync {}; rq.sync { stopPlayback(rp, layer: rt) }
        XCTAssertEqual(rs.seeks, [.zero]); XCTAssertEqual(rt.enqueuedCount, 2)

        weak var weakPB: GIFPlaybackState?, weakSrc: StubGIFPlaybackSource?, weakTarget: StubGIFDisplayTarget?
        let relQ = autoreleasepool { () -> DispatchQueue in
            let (queue, src, target, pb) = start("test.gif.release", duration: MediaTime(value: 10, timescale: 1), outputs: [.value(f1), .end])
            weakPB = pb; weakSrc = src; weakTarget = target
            queue.sync { stopPlayback(pb, layer: target) }
            return queue
        }
        relQ.sync {}
        XCTAssertNil(weakPB); XCTAssertNil(weakSrc); XCTAssertNil(weakTarget)
    }
}
