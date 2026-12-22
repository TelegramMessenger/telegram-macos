import XCTest
@testable import AvatarEditorUI

final class AvatarVideoFrameSequenceTests: XCTestCase {
    func testRejectsInvalidRanges() {
        for (start, end, fps) in [(-1, 10, 30), (10, 10, 30), (11, 10, 30), (0, 10, 0), (0, 10, -30), (0, 10, Int(Int32.max) + 1)] as [(Int32, Int32, Int)] {
            XCTAssertNil(AvatarVideoFrameSequence(startFrame: start, endFrame: end, fps: fps), "\(start)..<\(end) at \(fps)")
        }
    }

    func testSelectsFramesFromTrimStart() throws {
        let cases: [(start: Int32, end: Int32, fps: Int, frames: [Int32], timescale: Int32)] = [
            (0, 1, 30, [0], 30),
            (7, 8, 60, [7], 30),
            (10, 14, 24, [10, 11, 12, 13], 24),
            (10, 17, 60, [10, 12, 14, 16], 30),
            (.max - 4, .max, 60, [.max - 4, .max - 2], 30),
            (5, 11, 50, [5, 6, 8, 10], 30),
        ]
        for item in cases {
            var sequence = try XCTUnwrap(AvatarVideoFrameSequence(startFrame: item.start, endFrame: item.end, fps: item.fps))
            XCTAssertEqual(sequence.duration, AvatarVideoTime(ticks: Int64(item.end - item.start), timescale: Int32(item.fps)))
            var progress: Float = 0
            for (tick, frame) in item.frames.enumerated() {
                let sample = try XCTUnwrap(sequence.next())
                XCTAssertEqual(sample.frame, frame)
                XCTAssertEqual(sample.time, AvatarVideoTime(ticks: Int64(tick), timescale: item.timescale))
                XCTAssertGreaterThan(sample.progress, progress)
                progress = sample.progress
            }
            XCTAssertEqual(progress, 1)
            XCTAssertNil(sequence.next(), "Unexpected frame after the trim range")
            XCTAssertNil(sequence.next(), "Sequence resumed after completion")
        }
    }
}
