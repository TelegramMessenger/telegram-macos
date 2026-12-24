import Foundation
import XCTest
@testable import StoryRules

final class StoryClipRangeTests: XCTestCase {
    private struct Dual: Codable, Equatable {}

    func testPlaybackGoesOnWhereItStopped() {
        let clip = 2.0...8.0
        XCTAssertEqual(clip.resumeTime(5), 5)
        XCTAssertEqual(clip.resumeTime(7.94), 7.94)
        XCTAssertEqual([1.9, 7.96, 8, 9].map(clip.resumeTime), [2, 2, 2, 2])
    }

    func testAFrameIsTakenBeforeTheEnd() {
        let clip = 2.0...8.0
        XCTAssertEqual([0, 2, 5, 8, 9].map(clip.frameTime), [2, 2, 5, 7.99, 7.99])
        XCTAssertEqual((3.0...3.0).frameTime(3), 3)
        XCTAssertEqual([0, 2, 5, 8, 9].map(clip.nearest), [2, 2, 5, 8, 8])
    }

    func testTheTrackOfASoundtrackFollowsTheStory() {
        let audio = StoryAudioTiming(start: 4, trim: 10...13)
        XCTAssertEqual([0, 4, 5.5, 7, 20].map(audio.trackTime), [10, 10, 11.5, 13, 13])
    }

    func testTheTrackOfANoteFollowsTheStory() {
        let note = StoryNoteTiming<Dual>(start: 4, duration: 20, trimStart: 10, trimEnd: 13)
        XCTAssertEqual([0, 4, 5.5, 7, 20].map(note.trackTime), [10, 10, 11.5, 13, 13])
        XCTAssertEqual([3.99, 4, 6.99, 7].map(note.covers), [false, true, true, false])
    }

    func testAMovedNoteStaysInTheStory() {
        func start(_ seconds: Double, in story: ClosedRange<Double> = 2...12) -> Double {
            var note = StoryNoteTiming<Dual>(start: 4, duration: 20, trimStart: 10, trimEnd: 13)
            note.move(by: seconds, in: story)
            return note.start
        }
        XCTAssertEqual([1.5, -1, -9, 5, 9].map { start($0) }, [5.5, 3, 2, 9, 9])
        XCTAssertEqual([-9, 0, 9].map { start($0, in: 3...5) }, [3, 3, 3])
    }
}
