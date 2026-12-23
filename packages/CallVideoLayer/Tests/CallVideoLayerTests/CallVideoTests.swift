import XCTest
@testable import CallVideoLayer

final class CallVideoTests: XCTestCase {
    func testEmptyUpdateKeepsFirstFrameHandler() {
        let video = CallVideo()
        var calls = 0
        video.firstFrameRendered = { calls += 1 }
        video.notifyFirstFrameIfReady()
        XCTAssertEqual(calls, 0)
        XCTAssertNotNil(video.firstFrameRendered)

        video.videoMetrics = CallVideoFrame(pixelLayout: .bgra(.init(width: 640, height: 480)))?.metrics
        video.notifyFirstFrameIfReady()
        video.notifyFirstFrameIfReady()
        XCTAssertEqual(calls, 1)
        XCTAssertNil(video.firstFrameRendered)
    }

    func testFirstFrameHandlerCanRegisterItsSuccessor() {
        let video = CallVideo()
        video.videoMetrics = CallVideoFrame(pixelLayout: .bgra(.init(width: 640, height: 480)))?.metrics
        var calls = 0
        video.firstFrameRendered = {
            calls += 1
            video.firstFrameRendered = { calls += 1 }
        }
        video.notifyFirstFrameIfReady()
        video.notifyFirstFrameIfReady()
        XCTAssertEqual(calls, 2)
    }

    func testRotatedFramePublishesMetricsOnlyWhenChanged() throws {
        let frame = try XCTUnwrap(CallVideoFrame(pixelLayout: .biPlanar(y: .init(width: 641, height: 481), uv: .init(width: 321, height: 241)), rotationAngle: .pi / 2, sourceId: 7))
        let video = CallVideo()
        var updates: [CallVideo.VideoMetrics?] = []
        video.videoMetricsDidUpdate = { updates.append($0) }
        video.videoMetrics = frame.metrics
        video.videoMetrics = frame.metrics
        video.videoMetrics = nil
        XCTAssertEqual(updates, [frame.metrics, nil])
        XCTAssertEqual(frame.metrics.displayResolution, CGSize(width: 481, height: 641))
        XCTAssertEqual(frame.metrics.sourceId, 7)
    }

    func testVerticalMirrorIsAHorizontalMirrorTurnedByHalf() {
        func metrics(_ quarter: Int, _ mirror: CallVideoFrame.MirrorDirection) -> CallVideo.VideoMetrics {
            .init(resolution: .zero, rotationAngle: .pi / 2 * Float(quarter), followsDeviceOrientation: false, sourceId: 0, mirrorDirection: mirror)
        }
        for quarter in 0 ..< 4 {
            XCTAssertEqual([[], .horizontal, .vertical, [.horizontal, .vertical]].map { metrics(quarter, $0).turns }, [quarter, quarter, (quarter + 2) % 4, (quarter + 2) % 4])
        }
        XCTAssertEqual([[], .horizontal, .vertical, [.horizontal, .vertical]].map { metrics(1, $0).isMirrored }, [false, true, true, false])
    }

    func testHiddenStreamWaitsForOneFrameThenRendersItOnceWhilePaused() {
        var state = CallVideoPlayback()
        XCTAssertTrue(state.wantsFrames(shown: false, playing: false, optimized: true))
        state.received = true
        XCTAssertFalse(state.wantsFrames(shown: false, playing: true, optimized: true))
        XCTAssertFalse(state.shouldRender(shown: false, playing: true, hasOutput: true, optimized: true))
        XCTAssertFalse(state.shouldRender(shown: true, playing: false, hasOutput: false, optimized: true))
        XCTAssertTrue(state.shouldRender(shown: true, playing: false, hasOutput: true, optimized: true))
        XCTAssertFalse(state.shouldRender(shown: true, playing: false, hasOutput: true, optimized: true))
        XCTAssertTrue(state.wantsFrames(shown: true, playing: true, optimized: true))
        XCTAssertTrue(state.shouldRender(shown: true, playing: true, hasOutput: true, optimized: true))
    }

    func testLegacyRenderingDoesNotGateHiddenStreams() {
        var state = CallVideoPlayback()
        XCTAssertTrue(state.wantsFrames(shown: false, playing: false, optimized: false))
        XCTAssertTrue(state.shouldRender(shown: false, playing: false, hasOutput: false, optimized: false))
    }
}
