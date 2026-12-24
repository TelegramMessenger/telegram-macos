import XCTest
@testable import NewsUI

final class NewsFeedListTouchStopTests: XCTestCase {
    func testTwoFingersThatStopAFlingLeaveTheFeedWhereItWasShown() throws {
        let reader = try NewsFeedReader(rows: NewsFixtureRow.rows("old", count: 400), swipeArea: true)
        reader.settle(at: 1400)
        try reader.flingWithSystemMomentum(momentumFrames: 30)
        try reader.wheel(0, momentum: 3)
        try reader.wheel(0, phase: 128)
        reader.frame()
        let reading = try XCTUnwrap(reader.readingRow()), model = reader.scroll.scrollOffset.y, shown = reader.shown
        reader.frames(12)
        try reader.wheel(0, phase: 8)
        reader.frames(60)
        let after = try XCTUnwrap(reader.readingRow())
        XCTAssertEqual(after.id, reading.id, "the post under the fingers stays")
        XCTAssertEqual(after.top, reading.top, accuracy: 0.5)
        XCTAssertEqual(reader.scroll.scrollOffset.y, model, accuracy: 0.5, "the lift does not replay the system momentum the glide absorbed")
        XCTAssertEqual(reader.shown, shown, accuracy: 0.5)
        XCTAssertFalse(reader.glides, "and does not fling again")
    }

    func testFingersThatTouchDuringTheGlideStopItAtTheTouch() throws {
        let reader = try NewsFeedReader(rows: NewsFixtureRow.rows("old", count: 400), swipeArea: true)
        reader.settle(at: 1400)
        try reader.flingWithSystemMomentum(momentumFrames: 6)
        XCTAssertTrue(reader.glides)
        try reader.wheel(0, phase: 128)
        XCTAssertFalse(reader.glides, "the touch stops the glide even though the swipe area waits for a direction")
        let model = reader.scroll.scrollOffset.y
        let reading = try XCTUnwrap(reader.readingRow())
        for _ in 0 ..< 4 {
            reader.frame()
            try reader.wheel(-30, momentum: 2)
        }
        try reader.wheel(0, momentum: 3)
        reader.frames(20)
        try reader.wheel(0, phase: 8)
        reader.frames(60)
        let after = try XCTUnwrap(reader.readingRow())
        XCTAssertEqual(after.id, reading.id)
        XCTAssertEqual(after.top, reading.top, accuracy: 0.5)
        XCTAssertEqual(reader.scroll.scrollOffset.y, model, accuracy: 0.5)
    }

    func testNewPostsWaitWhileTheFingersRestOnTheReaderSwipeArea() throws {
        let reader = try NewsFeedReader(rows: NewsFixtureRow.rows("old", count: 300), swipeArea: true)
        reader.settle(at: 1400)
        try reader.flingWithSystemMomentum(momentumFrames: 4)
        try reader.wheel(0, momentum: 3)
        try reader.wheel(0, phase: 128)
        let reading = try XCTUnwrap(reader.readingRow())
        reader.list.merge(NewsFixtureRow.prepend("new", count: 60))
        reader.frames(72)
        XCTAssertEqual(reader.list.count, 300, "the fingers rest on the feed, so the posts wait")
        try reader.wheel(0, phase: 8)
        reader.frames(30)
        XCTAssertEqual(reader.list.count, 360, "the lift lets them in")
        let after = try XCTUnwrap(reader.readingRow())
        XCTAssertEqual(after.id, reading.id)
        XCTAssertEqual(after.top, reading.top, accuracy: 0.5)
    }
}

private extension NewsFeedReader {
    func flingWithSystemMomentum(momentumFrames: Int) throws {
        try wheel(0, phase: 128)
        frame()
        for index in 0 ..< 8 {
            try wheel(-60, phase: index == 0 ? 1 : 2)
            frame()
        }
        try wheel(0, phase: 4)
        XCTAssertTrue(glides)
        try wheel(-50, momentum: 1)
        for _ in 0 ..< momentumFrames {
            frame()
            try wheel(-40, momentum: 2)
        }
    }
}
