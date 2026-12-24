import XCTest
@testable import GalleryRules

final class PlaybackStoredPositionTests: XCTestCase {
    func testPositionNearTheEndIsCleared() {
        XCTAssertEqual(galleryPlaybackStoredPosition(timestamp: 55, duration: 60, isPlaying: true), .clear)
        XCTAssertEqual(galleryPlaybackStoredPosition(timestamp: 60, duration: 60, isPlaying: false), .clear)
    }

    func testEarlierPositionIsSavedOnlyWhilePlaying() {
        XCTAssertEqual(galleryPlaybackStoredPosition(timestamp: 30, duration: 60, isPlaying: true), .save(30))
        XCTAssertEqual(galleryPlaybackStoredPosition(timestamp: 30, duration: 60, isPlaying: false), .keep)
    }

    func testShortVideoIsNotTracked() {
        XCTAssertEqual(galleryPlaybackStoredPosition(timestamp: 8, duration: 9, isPlaying: true), .keep)
    }
}
