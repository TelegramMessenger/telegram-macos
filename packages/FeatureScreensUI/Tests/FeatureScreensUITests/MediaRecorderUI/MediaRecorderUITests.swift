import Foundation
import LoomCore
import MediaRecorder
import TelegramMedia
import XCTest
@testable import FeatureScreensUI

final class MediaRecorderUITests: XCTestCase {
    func testStatusCaseTrimParsingAndSeekClamping() {
        let paused = ChatRecordingPreviewData(path: "/tmp/p.mp4", duration: 2, waveform: nil, thumb: nil)
        for (status, exp) in [(.idle, "idle"), (.startingRecording, "startingRecording"), (.recording, "recording"), (.paused(info: paused), "paused"), (.madeThumbnail(testPixels(2)), "madeThumbnail"), (.stoppingRecording, "stoppingRecording"), (.finishRecording(path: "/tmp/f.mp4", duration: 3, id: nil, thumb: nil), "finishRecording"), (.stopped(thumb: nil), "stopped"), (.failed(.unavailable), "failed"), (.failed(.noCamera), "noCamera")] as [(VideoCameraRecordingStatus, String)] {
            XCTAssertEqual(VideoRecorderSession.statusCase(of: status), exp)
        }
        XCTAssertTrue(VideoRecorderSession.parseTrimRange(.list([.double(1.5), .double(4.5)])) == 1.5 ..< 4.5 && VideoRecorderSession.parseTrimRange(.list([.double(2), .double(2)])) == 2.0 ..< 2.0)
        for bad: Value in [.null, .list([.double(5), .double(2)]), .list([.double(1)]), .list([.double(.nan), .double(3)]), .list([.double(0), .double(.infinity)])] { XCTAssertNil(VideoRecorderSession.parseTrimRange(bad)) }
        for (sec, dur, exp) in [(3, 10, 3), (10, 10, 9.95), (-1, 10, 0), (4, .nan, 4)] as [(Double, Double, Double)] {
            XCTAssertEqual(VideoRecorderLoomPreview.clampedSeekTime(sec, duration: dur), exp, accuracy: 0.001)
        }
    }
}
