import XCTest
import StoryStripInput

final class StoryStripLayoutTests: XCTestCase {
    private func layout(_ count: Int, total: Int? = nil, compact: Int? = nil, hasAccount: Bool = false, progress: CGFloat = 1, scale: CGFloat = 2) -> StoryStripLayout {
        let total = total ?? count
        return StoryStripLayout(count: count, total: total, compact: compact ?? total, hasAccount: hasAccount, size: CGSize(width: 300, height: 66), progress: progress, scale: scale)
    }

    func testAnOpenStripSpreadsAFewStoriesAndScrollsMany() {
        let few = layout(3)
        XCTAssertEqual((0 ..< 3).map { few.frame($0).minX }, [37.5, 125, 212.5])
        XCTAssertEqual(few.frame(1).size, CGSize(width: 50, height: 66))
        XCTAssertEqual(few.width, 300)
        let many = layout(12)
        XCTAssertEqual(many.frame(1).minX - many.frame(0).maxX, 10)
        XCTAssertEqual(many.width, 12 * 60 + 10)
        XCTAssertEqual(layout(0).width, 300)
    }

    func testAnAvatarStandsInsideItsRing() {
        let strip = layout(4), closed = layout(4, progress: 0, scale: 1)
        XCTAssertEqual(strip.avatar(in: strip.frame(0)), CGRect(x: 3, y: 3, width: 44, height: 44))
        XCTAssertEqual(closed.avatar(in: closed.frame(0)), CGRect(x: 2, y: 2, width: 20, height: 20))
    }

    func testAClosedStripShowsThreePeopleWithoutTheOwnStory() {
        XCTAssertEqual(layout(2).focus, 0 ..< 2)
        XCTAssertEqual(layout(3, hasAccount: true).focus, 0 ..< 3)
        XCTAssertEqual(layout(6, hasAccount: true).focus, 1 ..< 4)
        XCTAssertEqual(layout(3, total: 3, compact: 2, hasAccount: true).focus, 1 ..< 3)
        let closed = layout(6, hasAccount: true, progress: 0)
        XCTAssertEqual((1 ..< 4).map { closed.frame($0).width }, [24, 24, 24])
        XCTAssertEqual(closed.frame(4).width, 12)
        XCTAssertEqual((1 ..< 4).map { closed.frame($0).minX }, [13, 25, 37])
    }

    func testOnlyStoriesNearTheViewportAreMade() {
        let strip = layout(40)
        XCTAssertEqual(strip.visible(in: CGRect(x: 0, y: 0, width: 300, height: 66)), 0 ..< 6)
        XCTAssertEqual(strip.visible(in: CGRect(x: 600, y: 0, width: 300, height: 66)), 8 ..< 16)
        XCTAssertEqual(strip.visible(in: CGRect(x: 9000, y: 0, width: 300, height: 66)), 0 ..< 40)
    }

    func testFramesKeepToPixels() {
        for scale in [1, 2, 3] as [CGFloat] {
            let strip = layout(4, progress: 0.37, scale: scale)
            for index in 0 ..< 4 {
                let frame = strip.frame(index)
                for value in [frame.minX, frame.minY, frame.width, frame.height] { XCTAssertEqual((value * scale).rounded(), value * scale, accuracy: 0.0001) }
            }
        }
    }
}
