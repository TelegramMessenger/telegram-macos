import PlatformServices
import XCTest
@testable import NewsUI

final class NewsFeedListMergeHoldTests: XCTestCase {
    func testNewPostsWaitWhileTheFingersRestOnTheTrackpadAfterTheGlideEnds() throws {
        let reader = try NewsFeedReader(rows: NewsFixtureRow.rows("old", count: 300), swipeArea: false)
        reader.settle(at: 1400)
        try reader.wheel(0, phase: 128)
        reader.frame()
        for index in 0 ..< 8 {
            try reader.wheel(30, phase: index == 0 ? 1 : 2)
            reader.frame()
        }
        try reader.wheel(0, phase: 4)
        reader.frame()
        XCTAssertTrue(reader.glides)
        reader.list.merge(NewsFixtureRow.prepend("new", count: 60))
        XCTAssertEqual(reader.list.count, 300, "new posts wait for the glide")
        var waited = 0
        while reader.glides, waited < 600 {
            reader.frame()
            waited += 1
        }
        XCTAssertFalse(reader.glides)
        try reader.wheel(0, phase: 128)
        let reading = try XCTUnwrap(reader.readingRow())
        reader.frames(72)
        XCTAssertEqual(reader.list.count, 300, "the fingers came down as the glide ended: the posts keep waiting while they rest")
        try reader.wheel(0, phase: 8)
        reader.frames(30)
        XCTAssertEqual(reader.list.count, 360, "the lift lets them in")
        let after = try XCTUnwrap(reader.readingRow())
        XCTAssertEqual(after.id, reading.id)
        XCTAssertEqual(after.top, reading.top, accuracy: 0.5)
    }

    func testNewPostsWaitForTheLiftDuringAPausedDrag() throws {
        let reader = try NewsFeedReader(rows: NewsFixtureRow.rows("old", count: 300), swipeArea: false)
        reader.settle(at: 1400)
        try reader.wheel(0, phase: 128)
        reader.frame()
        for index in 0 ..< 10 {
            try reader.wheel(8, phase: index == 0 ? 1 : 2)
            reader.frame()
        }
        reader.list.merge(NewsFixtureRow.prepend("new", count: 60))
        XCTAssertEqual(reader.list.count, 300, "new posts wait for the drag")
        reader.frames(60)
        XCTAssertEqual(reader.list.count, 300, "a paused drag keeps the fingers on the feed")
        for _ in 0 ..< 5 {
            try reader.wheel(2, phase: 2)
            reader.frame()
        }
        reader.frames(40)
        let reading = try XCTUnwrap(reader.readingRow())
        try reader.wheel(0, phase: 4)
        reader.frames(30)
        XCTAssertFalse(reader.glides, "a lift after a rest does not fling")
        XCTAssertEqual(reader.list.count, 360)
        let after = try XCTUnwrap(reader.readingRow())
        XCTAssertEqual(after.id, reading.id)
        XCTAssertEqual(after.top, reading.top, accuracy: 0.5)
    }

    func testNewPostsWaitForAScrollOfAFastDisplay() throws {
        let reader = try NewsFeedReader(rows: NewsFixtureRow.rows("old", count: 300), swipeArea: false)
        reader.settle(at: 1400)
        let start = PlatformClock.now
        for frame in 1 ... 43 {
            while PlatformClock.now - start < Double(frame) / 144 {}
            reader.view.scroll(reader.scroll, toOffset: 1400 + 450 * CGFloat(PlatformClock.now - start), animated: false)
            reader.step(1.0 / 144)
        }
        reader.list.merge(NewsFixtureRow.prepend("new", count: 60))
        XCTAssertEqual(reader.list.count, 300, "450 points a second is still a scroll")
        reader.frames(60)
        XCTAssertEqual(reader.list.count, 360, "the posts come in after it")
    }

    func testAMergeThatAnchorsTheFeedDoesNotReadAsAFling() throws {
        let reader = try NewsFeedReader(rows: NewsFixtureRow.rows("old", count: 300), swipeArea: false)
        reader.settle(at: 1400)
        let before = reader.scroll.scrollOffset.y
        let reading = try XCTUnwrap(reader.readingRow())
        reader.list.merge(NewsFixtureRow.prepend("new", count: 60))
        XCTAssertEqual(reader.list.count, 360)
        XCTAssertGreaterThan(reader.scroll.scrollOffset.y - before, 10000, "the anchor moved the offset by the inserted height")
        let after = try XCTUnwrap(reader.readingRow())
        XCTAssertEqual(after.id, reading.id)
        XCTAssertEqual(after.top, reading.top, accuracy: 0.5)
        reader.list.merge(NewsFixtureRow.prepend("newer", count: 26))
        XCTAssertEqual(reader.list.count, 386, "nothing moves on screen, so the next posts land at once instead of waiting for a fling that never happened")
    }
}
