import XCTest
@testable import MediaPlayerCore

final class DecodedFrameBufferTests: XCTestCase {
    func testSynchronousPrimeCanReenterStatus() {
        let video = DecodedFrameBuffer<Double>(video: true, capacity: 4)
        func tick() {
            let status = video.status(at: 7, duration: 30, frameDuration: { $0 }) { target in
                XCTAssertEqual(target, 7.15)
                XCTAssertTrue(video.append(0.04, endTime: 7.04))
                tick()
            }
            XCTAssertEqual(status, .full(until: 7.04 - 0.03))
        }
        tick()
        XCTAssertEqual(video.take(), 0.04)
        XCTAssertNil(video.take())
    }

    func testAudioWaitsForLowWaterAfterStalling() {
        let audio = DecodedFrameBuffer<Double>(video: false, capacity: 256)
        func tick() -> DecodedFrameBuffer<Double>.Status {
            audio.status(at: 0, duration: 30, frameDuration: { $0 }) { XCTAssertEqual($0, 3) }
        }
        XCTAssertTrue(audio.append(0.01, endTime: 0.01))
        XCTAssertEqual(tick(), .buffering(progress: 1.0 / 128))
        XCTAssertTrue(audio.append(0.01, endTime: 1.0))
        XCTAssertEqual(tick(), .buffering(progress: 1.0 / 1.28))
        XCTAssertTrue(audio.append(0.01, endTime: 3))
        XCTAssertEqual(tick(), .full(until: 3 - 1.28))
        XCTAssertEqual(audio.status(at: 2, duration: 30, frameDuration: { $0 }) { XCTAssertEqual($0, 5) }, .full(until: 3))
    }

    func testQueueWrapsAndKeepsAbsoluteEnd() {
        let video = DecodedFrameBuffer<Int>(video: true, capacity: 2)
        XCTAssertTrue(video.append(1, endTime: 10))
        XCTAssertTrue(video.append(2, endTime: 12))
        XCTAssertFalse(video.append(3, endTime: 99))
        XCTAssertEqual(video.take(), 1)
        XCTAssertTrue(video.append(3, endTime: 11))
        video.finish()
        XCTAssertEqual(video.take(), 2)
        XCTAssertEqual(video.take(), 3)
        XCTAssertNil(video.take())
        XCTAssertEqual(video.status(at: 10, duration: 30, frameDuration: Double.init) { _ in XCTFail() }, .finished(at: 12))
    }

    func testRepeatedRefillPreservesOrderAcrossWraps() {
        for capacity in [1, 3, 4, 256] {
            let queue = DecodedFrameBuffer<Int>(video: capacity == 4, capacity: capacity)
            for i in 0 ..< capacity {
                XCTAssertTrue(queue.append(i, endTime: Double(i)))
            }
            for i in 0 ..< 3 * capacity {
                XCTAssertFalse(queue.append(-1, endTime: -1))
                XCTAssertEqual(queue.take(), i)
                XCTAssertTrue(queue.append(i + capacity, endTime: Double(i + capacity)))
            }
            for i in 3 * capacity ..< 4 * capacity { XCTAssertEqual(queue.take(), i) }
            XCTAssertNil(queue.take())
        }
    }

    func testThresholdTracksFirstRemainingFrame() {
        let video = DecodedFrameBuffer<Double>(video: true, capacity: 4)
        let short = 1.0 / 240, long = 1.0 / 30, end = short + long
        XCTAssertTrue(video.append(short, endTime: short))
        XCTAssertTrue(video.append(long, endTime: end))
        func tick() -> DecodedFrameBuffer<Double>.Status {
            video.status(at: 0, duration: 30, frameDuration: { $0 }) { _ in XCTFail() }
        }
        XCTAssertEqual(tick(), .full(until: end - 2 * short))
        XCTAssertEqual(video.take(), short)
        XCTAssertEqual(tick(), .full(until: end - 0.03))
    }

    func testFailureDropsFramesAndStopsRequests() {
        let audio = DecodedFrameBuffer<Int>(video: false, capacity: 0)
        XCTAssertTrue(audio.append(1, endTime: 1))
        XCTAssertFalse(audio.append(2, endTime: 2))
        audio.finish()
        audio.fail()
        XCTAssertTrue(audio.hasFailed)
        XCTAssertFalse(audio.ended)
        XCTAssertNil(audio.take())
        XCTAssertEqual(audio.status(at: 0, duration: 30, frameDuration: Double.init) { _ in XCTFail() }, .buffering(progress: 0))
    }

    func testCapacityLimitAndPromptRelease() {
        final class Frame {}
        let video = DecodedFrameBuffer<Frame>(video: true, capacity: .max)
        weak var first: Frame?
        do {
            let frame = Frame()
            first = frame
            XCTAssertTrue(video.append(frame, endTime: 1))
        }
        for _ in 1 ..< 256 { XCTAssertTrue(video.append(Frame(), endTime: 1)) }
        XCTAssertFalse(video.append(Frame(), endTime: 2))
        XCTAssertNotNil(first)
        _ = video.take()
        XCTAssertNil(first)
        XCTAssertTrue(video.append(Frame(), endTime: 3))
        video.fail()
        XCTAssertEqual(video.count, 0)
        XCTAssertFalse(video.append(Frame(), endTime: 4))
    }

    func testEmptyStreamAndSynchronousFailure() {
        let video = DecodedFrameBuffer<Int>(video: true, capacity: 4)
        XCTAssertEqual(video.status(at: 7, duration: 30, frameDuration: Double.init) { _ in video.finish() }, .finished(at: 30))
        let audio = DecodedFrameBuffer<Int>(video: false, capacity: 4)
        XCTAssertEqual(audio.status(at: 0, duration: 30, frameDuration: Double.init) { _ in audio.fail() }, .buffering(progress: 0))
    }

    func testInvalidDurationUsesTrackThreshold() {
        for duration in [0, -1, .nan, Double.infinity] {
            let video = DecodedFrameBuffer<Double>(video: true, capacity: 4)
            XCTAssertTrue(video.append(duration, endTime: 2))
            XCTAssertEqual(video.status(at: 0, duration: 30, frameDuration: { $0 }) { _ in XCTFail() }, .full(until: 2 - 0.03))
        }
    }
}
