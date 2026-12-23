import Foundation
import PlatformServices
import XCTest
@testable import MediaRecorder

final class VideoCameraRecordingStatusTests: XCTestCase {
    private final class Storage: PlatformImageStorage {
        let identity: AnyObject
        init(_ identity: AnyObject) { self.identity = identity }
        func pixels() -> PlatformPixels? { nil }
    }

    private func image(_ identity: AnyObject) -> PlatformImage {
        PlatformImage(width: 2, height: 2, storage: Storage(identity))
    }

    func testStatusesAreEqualOnlyForTheSameThumbnail() {
        let first = NSObject(), second = NSObject()
        let statuses: [(PlatformImage?) -> VideoCameraRecordingStatus] = [
            { .madeThumbnail($0 ?? .empty) },
            { .stopped(thumb: $0) },
            { .finishRecording(path: "/tmp/video.mp4", duration: 3, id: 7, thumb: $0) },
        ]
        for status in statuses {
            XCTAssertTrue(status(image(first)).isValueEqual(to: status(image(first))))
            XCTAssertFalse(status(image(first)).isValueEqual(to: status(image(second))))
            XCTAssertFalse(status(image(first)).isValueEqual(to: status(nil)))
        }
        XCTAssertFalse(statuses[0](image(first)).isValueEqual(to: statuses[1](image(first))))
    }
}
