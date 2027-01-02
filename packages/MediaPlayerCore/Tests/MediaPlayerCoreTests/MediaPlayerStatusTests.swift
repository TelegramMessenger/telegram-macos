import XCTest
@testable import MediaPlayerCore

final class MediaPlayerStatusTests: XCTestCase {
    func testPlaybackStatusEqualityUsesBothBufferingFlags() {
        typealias Status = MediaPlayerPlaybackStatus
        XCTAssertEqual(Status.playing, .playing)
        XCTAssertEqual(Status.paused, .paused)
        XCTAssertEqual(Status.buffering(initial: true, whilePlaying: false), .buffering(initial: true, whilePlaying: false))
        XCTAssertNotEqual(Status.playing, .paused)
        XCTAssertNotEqual(Status.playing, .buffering(initial: false, whilePlaying: true))
        XCTAssertNotEqual(Status.paused, .buffering(initial: false, whilePlaying: false))
        XCTAssertNotEqual(Status.buffering(initial: true, whilePlaying: false), .buffering(initial: false, whilePlaying: false))
        XCTAssertNotEqual(Status.buffering(initial: true, whilePlaying: false), .buffering(initial: true, whilePlaying: true))
    }
}
