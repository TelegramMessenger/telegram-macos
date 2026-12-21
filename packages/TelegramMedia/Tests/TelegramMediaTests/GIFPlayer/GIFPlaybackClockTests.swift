import CoreMedia
import CoreVideo
import XCTest
@testable import TelegramMedia

private final class StubGIFDisplayTarget: GIFDisplayTarget {
    private let lock = NSLock()
    var isReadyForMoreMediaData = true, controlTimebase: CMTimebase?, flushCount = 0, stopCount = 0
    private var _count = 0, requestBlock: (() -> Void)?
    var enqueuedCount: Int { lock.lock(); defer { lock.unlock() }; return _count }
    func enqueue(_ sampleBuffer: CMSampleBuffer) { lock.lock(); _count += 1; lock.unlock() }
    func flush() { flushCount += 1 }
    func flushAndRemoveImage() { flushCount += 1 }
    func stopRequestingMediaData() { stopCount += 1; requestBlock = nil }
    func requestMediaDataWhenReady(on queue: DispatchQueue, using block: @escaping @Sendable () -> Void) { requestBlock = block; queue.async { block() } }
    func setAffineTransform(_ m: CGAffineTransform) {}
}

private final class StubGIFPlaybackSource: GIFPlaybackSource {
    let duration: CMTime, displayTransform: CGAffineTransform = .identity
    private let lock = NSLock()
    private var outputs: [GIFFrameOutput], onAvailable: (() -> Void)?
    private(set) var seeks: [CMTime] = []
    var onSeek: ((CMTime, StubGIFPlaybackSource) -> Void)?
    init(duration: CMTime, outputs: [GIFFrameOutput]) { self.duration = duration; self.outputs = outputs }
    func takeNextFrame() -> GIFFrameOutput { lock.lock(); defer { lock.unlock() }; return outputs.isEmpty ? .waiting : outputs.removeFirst() }
    func push(_ items: [GIFFrameOutput]) { lock.lock(); outputs.append(contentsOf: items); let cb = onAvailable; lock.unlock(); cb?() }
    func seek(to time: CMTime) { lock.lock(); seeks.append(time); lock.unlock(); onSeek?(time, self) }
    func setOnAvailable(_ callback: (() -> Void)?) { lock.lock(); onAvailable = callback; lock.unlock() }
}

final class GIFPlaybackClockTests: XCTestCase {
    private func frame() throws -> CMSampleBuffer { try makeTestVideoSampleBuffer(width: 4, height: 4) }

    private func start(_ label: String, duration: CMTime, outputs: [GIFFrameOutput], mirror: StubGIFDisplayTarget? = nil, onSeek: ((CMTime, StubGIFPlaybackSource) -> Void)? = nil) -> (DispatchQueue, StubGIFPlaybackSource, StubGIFDisplayTarget, GIFPlaybackState) {
        let q = DispatchQueue(label: label), src = StubGIFPlaybackSource(duration: duration, outputs: outputs), target = StubGIFDisplayTarget(), pb = GIFPlaybackState()
        src.onSeek = onSeek; pb.stopped = false; pb.mirror = mirror
        q.sync { startPlayback(pb, source: src, layer: target, queue: q, isCurrent: { true }, failure: { XCTFail() }) }
        q.sync {}
        return (q, src, target, pb)
    }

    func testTimebaseStartResumeAndResetSuperseding() throws {
        var seeks: [CMTime] = [], needsRewind = false
        for _ in 0 ..< 12 { XCTAssertEqual(CMTimebaseGetRate(try XCTUnwrap(startGIFTimebase(nil, needsRewind: &needsRewind) { seeks.append($0) })), 1) }
        XCTAssertEqual(seeks, []); needsRewind = true
        _ = try XCTUnwrap(startGIFTimebase(nil, needsRewind: &needsRewind) { seeks.append($0) }); XCTAssertEqual(seeks, [.zero])

        needsRewind = false; let supplied = try XCTUnwrap(startGIFTimebase(nil, needsRewind: &needsRewind) { _ in }); CMTimebaseSetRate(supplied, rate: 0); seeks.removeAll()
        for t in [CMTime.zero, CMTime(value: 1, timescale: 1_000_000), CMTime(value: 17, timescale: 10)] {
            CMTimebaseSetTime(supplied, time: t)
            let c = try XCTUnwrap(startGIFTimebase(supplied, needsRewind: &needsRewind) { seeks.append($0) })
            XCTAssertTrue(c === supplied); XCTAssertEqual(CMTimebaseGetRate(c), 0)
        }
        XCTAssertEqual(seeks, [CMTime(value: 1, timescale: 1_000_000), CMTime(value: 17, timescale: 10)])

        let pos = CMTime(value: 6, timescale: 30)
        for paused in [true, false] {
            var rewind = false; let c = try XCTUnwrap(startGIFTimebase(nil, needsRewind: &rewind) { _ in XCTFail() })
            CMTimebaseSetRate(c, rate: 0); CMTimebaseSetTime(c, time: pos); var resetSeeks: [CMTime] = []
            _ = try XCTUnwrap(startGIFTimebase(c, needsRewind: &rewind) { resetSeeks.append($0) })
            CMTimebaseSetTime(c, time: .zero)
            for _ in 0 ..< 2 { _ = try XCTUnwrap(startGIFTimebase(paused ? c : nil, needsRewind: &rewind) { resetSeeks.append($0) }) }
            XCTAssertEqual(resetSeeks, [pos, .zero])
        }
    }

    func testWaitingSourceLoopTimerResetAndRelease() throws {
        let f1 = try frame(), f2 = try frame(), mirror = StubGIFDisplayTarget()
        let (wq, ws, wt, wp) = start("test.gif.wait", duration: CMTime(value: 1, timescale: 2), outputs: [.value(f1), .waiting], mirror: mirror)
        XCTAssertTrue(mirror.controlTimebase === wt.controlTimebase); XCTAssertEqual(mirror.enqueuedCount, 1)
        XCTAssertEqual(wt.enqueuedCount, 1); ws.push([.value(f2)])
        _ = waitUntil(timeout: 0.5) { wt.enqueuedCount >= 2 }; wq.sync { stopPlayback(wp, layer: wt) }; XCTAssertEqual(wt.enqueuedCount, 2)
        XCTAssertEqual(mirror.enqueuedCount, 2); XCTAssertNil(mirror.controlTimebase)

        let (lq, ls, lt, lp) = start("test.gif.loop", duration: CMTime(value: 1, timescale: 20), outputs: [.value(f1), .end]) { _, s in
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.02) { s.push([.value(f2)]) }
        }
        XCTAssertEqual(lt.enqueuedCount, 1); XCTAssertTrue(lq.sync { lp.ended })
        _ = waitUntil(timeout: 1.0) { lt.enqueuedCount >= 2 }; lq.sync { stopPlayback(lp, layer: lt) }
        XCTAssertEqual(ls.seeks, [.zero]); XCTAssertEqual(lt.enqueuedCount, 2)

        let (rq, rs, rt, rp) = start("test.gif.reset", duration: CMTime(value: 10, timescale: 1), outputs: [.value(f1), .end]) { _, s in s.push([.value(f2)]) }
        XCTAssertEqual(rt.enqueuedCount, 1); XCTAssertTrue(rq.sync { rp.ended })
        rq.sync { resetPlayback(rp, layer: rt, timebase: nil, resetImage: true) }; rq.sync {}; rq.sync { stopPlayback(rp, layer: rt) }
        XCTAssertEqual(rs.seeks, [.zero]); XCTAssertEqual(rt.enqueuedCount, 2)

        weak var weakPB: GIFPlaybackState?, weakSrc: StubGIFPlaybackSource?, weakTarget: StubGIFDisplayTarget?
        let relQ = autoreleasepool { () -> DispatchQueue in
            let (queue, src, target, pb) = start("test.gif.release", duration: CMTime(value: 10, timescale: 1), outputs: [.value(f1), .end])
            weakPB = pb; weakSrc = src; weakTarget = target
            queue.sync { stopPlayback(pb, layer: target) }
            return queue
        }
        relQ.sync {}
        XCTAssertNil(weakPB); XCTAssertNil(weakSrc); XCTAssertNil(weakTarget)
    }
}
