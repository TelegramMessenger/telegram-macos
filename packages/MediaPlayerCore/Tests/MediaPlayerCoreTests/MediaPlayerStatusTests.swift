import TelegramMediaPlayer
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

    func testLimitingTrackSetsTheNextPlaybackDeadline() {
        typealias Status = MediaTrackFrameBufferStatus
        let early = Status.full(until: 1)
        let late = Status.full(until: 2)
        let short = Status.finished(at: 3)
        let long = Status.finished(at: 4)
        let waiting = Status.buffering(progress: 0.5)
        let pairs: [(Status?, Status?, Status)] = [
            (nil, early, early), (nil, short, short), (nil, waiting, waiting),
            (early, late, early), (short, long, long), (early, short, early),
            (long, late, late), (waiting, long, waiting), (waiting, early, waiting)
        ]
        func check(_ video: Status?, _ audio: Status?, _ expected: Status) {
            switch (mediaPlayerLimitingStatus(video: video, audio: audio), expected) {
            case let (.full(value), .full(end)), let (.finished(value), .finished(end)), let (.buffering(value), .buffering(end)):
                XCTAssertEqual(value, end)
            default:
                XCTFail("Wrong playback state")
            }
        }
        XCTAssertNil(mediaPlayerLimitingStatus(video: nil, audio: nil))
        for (first, second, expected) in pairs {
            check(first, second, expected)
            check(second, first, expected)
        }
        check(.buffering(progress: 0.1), waiting, waiting)
    }
}
