import XCTest
@testable import MediaRecorder

final class VideoRecordingStatusTests: XCTestCase {
    private final class Picture: Equatable {
        static func == (lhs: Picture, rhs: Picture) -> Bool { lhs === rhs }
    }

    func testStatusesWithTheSamePictureAreEqual() {
        let first = Picture(), second = Picture()
        XCTAssertEqual(VideoRecordingStatus.madeThumbnail(first), .madeThumbnail(first))
        XCTAssertNotEqual(VideoRecordingStatus.madeThumbnail(first), .madeThumbnail(second))
        XCTAssertEqual(VideoRecordingStatus.stopped(thumb: first), .stopped(thumb: first))
        XCTAssertNotEqual(VideoRecordingStatus.stopped(thumb: first), .stopped(thumb: nil))
    }

    func testFinishedRecordingComparesEveryField() {
        let picture = Picture()
        let finished = VideoRecordingStatus.finishRecording(path: "/a", duration: 3, id: 1, thumb: picture)
        XCTAssertEqual(finished, .finishRecording(path: "/a", duration: 3, id: 1, thumb: picture))
        for other: VideoRecordingStatus<Picture> in [
            .finishRecording(path: "/b", duration: 3, id: 1, thumb: picture),
            .finishRecording(path: "/a", duration: 4, id: 1, thumb: picture),
            .finishRecording(path: "/a", duration: 3, id: nil, thumb: picture),
            .finishRecording(path: "/a", duration: 3, id: 1, thumb: Picture()),
            .stoppingRecording,
        ] {
            XCTAssertNotEqual(finished, other)
        }
    }
}
