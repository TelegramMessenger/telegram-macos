import XCTest
@testable import ImageCanvasUI

final class AvatarVideoFrameSequenceTests: XCTestCase {
    func testRejectsInvalidRanges() {
        for (start, end, fps) in [(-1, 10, 30), (10, 10, 30), (11, 10, 30), (0, 10, 0), (0, 10, -30), (0, 10, Int(Int32.max) + 1)] as [(Int32, Int32, Int)] {
            XCTAssertNil(AvatarVideoFrameSequence(startFrame: start, endFrame: end, fps: fps), "\(start)..<\(end) at \(fps)")
        }
    }

    func testSelectsFramesFromTrimStart() throws {
        var sequence = try XCTUnwrap(AvatarVideoFrameSequence(startFrame: 10, endFrame: 17, fps: 60))
        XCTAssertEqual(sequence.duration, AvatarVideoTime(ticks: 7, timescale: 60))
        var progress: Float = 0
        for (tick, frame) in [10, 12, 14, 16].enumerated() {
            let sample = try XCTUnwrap(sequence.next())
            XCTAssertEqual(sample.frame, Int32(frame))
            XCTAssertEqual(sample.time, AvatarVideoTime(ticks: Int64(tick), timescale: 30))
            XCTAssertGreaterThan(sample.progress, progress)
            progress = sample.progress
        }
        XCTAssertEqual(progress, 1)
        XCTAssertNil(sequence.next())
        XCTAssertNil(sequence.next())
    }
}
