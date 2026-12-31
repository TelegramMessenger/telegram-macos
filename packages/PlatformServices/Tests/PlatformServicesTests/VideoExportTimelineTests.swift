import PlatformServices
import XCTest

final class VideoExportTimelineTests: XCTestCase {
    private func decodeTimes(_ presentationTimes: [Int64], probe: Int, frameRate: Double = 30) -> [Int64] {
        var timeline = VideoExportTimeline(timescale: 90000, frameRate: frameRate)
        timeline.resolve(presentationTimes: Array(presentationTimes.prefix(probe)))
        return presentationTimes.map { timeline.decodeTime(presentationTime: $0) }
    }

    func testFramesInOrderDecodeWhenTheyAreShown() {
        XCTAssertEqual(decodeTimes([0, 3000, 6000, 9000], probe: 4), [0, 3000, 6000, 9000])
    }

    func testReorderedFramesDecodeBeforeTheyAreShown() {
        XCTAssertEqual(decodeTimes([0, 9000, 3000, 6000, 18000, 12000, 15000], probe: 7), [-3000, 0, 3000, 6000, 9000, 12000, 15000])
        XCTAssertEqual(decodeTimes([0, 12000, 6000, 3000, 9000], probe: 5), [-6000, -3000, 0, 3000, 6000])
    }

    func testDecodeTimesAlwaysGrowWhenReorderingStartsAfterTheProbe() {
        let times = decodeTimes([0, 3000, 6000, 18000, 9000, 12000, 15000], probe: 3)
        XCTAssertEqual(times, [0, 3000, 6000, 18000, 18001, 18002, 18003])
    }

    func testAnUnresolvedTimelineKeepsTheFirstReorderDepth() {
        var timeline = VideoExportTimeline(timescale: 90000, frameRate: 30)
        XCTAssertFalse(timeline.isResolved)
        timeline.resolve(presentationTimes: [3000, 9000, 6000])
        XCTAssertTrue(timeline.isResolved)
        timeline.resolve(presentationTimes: [])
        XCTAssertEqual(timeline.decodeTime(presentationTime: 3000), 0)
    }

    func testFrameTicksFollowTheFrameRate() {
        let expected: [(Double, Int64)] = [(24, 3750), (24000.0 / 1001, 3754), (30, 3000), (30000.0 / 1001, 3003), (60, 1500), (0, 3000), (-1, 3000), (.nan, 3000), (.infinity, 3000), (1e-30, 2147483647), (1e9, 1)]
        for (rate, ticks) in expected { XCTAssertEqual(VideoExportTimeline(timescale: 90000, frameRate: rate).frameTicks, ticks, "\(rate)") }
    }

    func testHeaderReservationGrowsWithTheDuration() {
        XCTAssertEqual(VideoExportTimeline.reservedHeaderSize(duration: 0.001, frameRate: 30, audioSampleRate: 44100), 65915)
        XCTAssertEqual(VideoExportTimeline.reservedHeaderSize(duration: 60, frameRate: 240, audioSampleRate: 44100), 402001)
    }

    func testAACDecoderConfiguration() {
        XCTAssertEqual(VideoExportTimeline.aacDecoderConfiguration(sampleRate: 44100, channels: 2), [0x12, 0x10])
        XCTAssertEqual(VideoExportTimeline.aacDecoderConfiguration(sampleRate: 48000, channels: 1), [0x11, 0x88])
        XCTAssertEqual(VideoExportTimeline.aacDecoderConfiguration(sampleRate: 1, channels: 2), [0x12, 0x10])
    }

    func testVideoAndAudioStayWithinOneSecond() {
        var state = VideoExportInterleaving()
        state.lastVideoTime = 5
        XCTAssertTrue(state.acceptsVideo)
        state.hasAudio = true
        XCTAssertFalse(state.acceptsVideo)
        XCTAssertTrue(state.acceptsAudio)
        state.lastAudioTime = 4
        XCTAssertTrue(state.acceptsVideo)
        state.lastAudioTime = 6.5
        XCTAssertFalse(state.acceptsAudio)
        state.videoFinished = true
        XCTAssertTrue(state.acceptsAudio)
        state.lastAudioTime = 0
        state.audioFinished = true
        XCTAssertTrue(state.acceptsVideo)
    }

    func testAStalledEncoderGetsOneMoreFrame() {
        var state = VideoExportInterleaving()
        for frame in 0 ..< 8 {
            XCTAssertFalse(state.isEncoderFull)
            state.submitFrame(at: Double(frame))
        }
        XCTAssertEqual(state.lastVideoTime, 7)
        XCTAssertFalse(state.acceptsVideo)
        state.raiseLimit(ifStalledSince: state.encodedFrames)
        XCTAssertTrue(state.acceptsVideo)
        state.submitFrame(at: 8)
        let encoded = state.encodedFrames
        state.finishFrame()
        state.submitFrame(at: 9)
        state.raiseLimit(ifStalledSince: encoded)
        XCTAssertTrue(state.isEncoderFull)
        state.withdrawFrame()
        XCTAssertTrue(state.acceptsVideo)
        for time in 8 ..< 64 {
            state.submitFrame(at: Double(time))
            state.raiseLimit(ifStalledSince: state.encodedFrames)
        }
        XCTAssertTrue(state.isEncoderFull)
    }
}
