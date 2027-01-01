import PlatformServices
import XCTest

final class VideoExportInterleavingTests: XCTestCase {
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
        state.finishFrame()
        XCTAssertTrue(state.acceptsVideo)
    }
}
