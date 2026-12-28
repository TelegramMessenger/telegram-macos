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

    func testInvalidTimings() {
        let invalid = [timing(start: -1), timing(start: .nan), timing(duration: .infinity),
                       timing(trimStart: -0.5), timing(trimStart: 5), timing(trimEnd: 11)]
        for note in invalid {
            XCTAssertFalse(note.isValid, "\(note)")
            XCTAssertNil(note.noteTime(at: 3), "\(note)")
        }
    }

    func testTrimmedNoteIncludesItsStartAndExcludesItsEnd() {
        let note = timing()
        XCTAssertTrue(note.isValid)
        XCTAssertEqual(note.end, 6)
        XCTAssertEqual([1.5, 2, 4.5, 6].map(note.noteTime), [nil, 1, 3.5, nil])
        let ranges = [0.0...20, 3...5, 4...20, 6...20, 0...2]
        XCTAssertEqual(ranges.map { note.overlap(from: $0.lowerBound, to: $0.upperBound) }, [
            .init(start: 2, end: 6), .init(start: 3, end: 5), .init(start: 4, end: 6), nil, nil
        ])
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
