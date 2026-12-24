import Foundation
import XCTest
@testable import StoryRules

final class StoryNoteTimingTests: XCTestCase {
    private struct Camera: Codable, Equatable {
        var name: String
    }

    private typealias Timing = StoryNoteTiming<Camera>

    private func timing(start: Double = 2, duration: Double = 10, trimStart: Double = 1, trimEnd: Double = 5) -> Timing {
        Timing(start: start, duration: duration, trimStart: trimStart, trimEnd: trimEnd)
    }

    func testTheNoteEndsAfterItsTrimmedLength() {
        XCTAssertTrue(timing().isValid)
        XCTAssertEqual(timing().end, 6)
    }

    func testBrokenTimingsAreInvalid() {
        XCTAssertFalse(timing(start: -1).isValid)
        XCTAssertFalse(timing(start: .nan).isValid)
        XCTAssertFalse(timing(duration: .infinity).isValid)
        XCTAssertFalse(timing(trimStart: -0.5).isValid)
        XCTAssertFalse(timing(trimStart: 5).isValid)
        XCTAssertFalse(timing(trimEnd: 11).isValid)
    }

    func testANoteFrameIsShownFromItsStartUntilJustBeforeItsEnd() {
        XCTAssertNil(timing().noteTime(at: 1.5))
        XCTAssertEqual(timing().noteTime(at: 2), 1)
        XCTAssertEqual(timing().noteTime(at: 4.5), 3.5)
        XCTAssertNil(timing().noteTime(at: 6))
    }

    func testAnInvalidNoteShowsNoFrame() {
        XCTAssertNil(timing(trimEnd: 11).noteTime(at: 3))
    }

    func testTheOverlapIsCutToTheStoryRange() {
        XCTAssertEqual(timing().overlap(from: 0, to: 20), StoryNoteOverlap(start: 2, end: 6))
        XCTAssertEqual(timing().overlap(from: 3, to: 5), StoryNoteOverlap(start: 3, end: 5))
        XCTAssertEqual(timing().overlap(from: 4, to: 20), StoryNoteOverlap(start: 4, end: 6))
    }

    func testANoteOutsideTheStoryRangeHasNoOverlap() {
        XCTAssertNil(timing().overlap(from: 6, to: 20))
        XCTAssertNil(timing().overlap(from: 0, to: 2))
    }

    func testDraftsKeepTheirStoredFormat() throws {
        let stored = #"{"start":2,"duration":10,"trimStart":1,"trimEnd":5,"placement":{"center":[0.25,0.75],"widthFraction":0.5,"rotation":0.125},"dualVideo":{"name":"front"}}"#
        var expected = timing()
        expected.placement = StoryNotePlacement(center: CGPoint(x: 0.25, y: 0.75), widthFraction: 0.5, rotation: 0.125)
        expected.dualVideo = Camera(name: "front")
        XCTAssertEqual(try JSONDecoder().decode(Timing.self, from: Data(stored.utf8)), expected)

        let written = try JSONSerialization.jsonObject(with: JSONEncoder().encode(expected)) as? NSDictionary
        let original = try JSONSerialization.jsonObject(with: Data(stored.utf8)) as? NSDictionary
        XCTAssertNotNil(written)
        XCTAssertEqual(written, original)
    }

    func testADraftWithoutPlacementOrSecondCameraOpens() throws {
        let stored = #"{"start":2,"duration":10,"trimStart":1,"trimEnd":5}"#
        XCTAssertEqual(try JSONDecoder().decode(Timing.self, from: Data(stored.utf8)), timing())
    }

    func testTheVideoIsSplitAroundTheNote() {
        XCTAssertEqual(StoryNoteSegment.around(note: 3, 7, from: 0, to: 10), [
            StoryNoteSegment(start: 0, end: 3, showsNote: false),
            StoryNoteSegment(start: 3, end: 7, showsNote: true),
            StoryNoteSegment(start: 7, end: 10, showsNote: false),
        ])
    }

    func testEmptySegmentsAreLeftOut() {
        XCTAssertEqual(StoryNoteSegment.around(note: 0, 10, from: 0, to: 10), [StoryNoteSegment(start: 0, end: 10, showsNote: true)])
        XCTAssertEqual(StoryNoteSegment.around(note: 0, 0, from: 0, to: 10), [StoryNoteSegment(start: 0, end: 10, showsNote: false)])
    }
}
