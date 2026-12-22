import InstantPageState
import XCTest

final class InstantPageStateTests: XCTestCase {
    private final class Page {}

    func testPagesKeepTheOrderTheDocumentShows() {
        var history = InstantPageHistory<Int>()
        let keys = [10, 20, 30].map { history.add($0) }
        XCTAssertEqual(keys, ["p1", "p2", "p3"])
        XCTAssertEqual(history.stack, [])
        history.show(["p1"])
        history.show(["p1", "p2", "p3"])
        XCTAssertEqual(history.stack, [10, 20, 30])
        history.show(["p2", "p3", "p1"])
        XCTAssertEqual(history.stack, [20, 30, 10])
        history.show(["p2", "p9"])
        XCTAssertEqual(history.stack, [20])
        XCTAssertNil(history["p9"])
    }

    func testBackKeepsThePageUntilItsSlideReleasesIt() {
        var history = InstantPageHistory<Page>()
        weak var left: Page?
        let root = history.add(Page())
        let next: String = {
            let page = Page()
            left = page
            return history.add(page)
        }()
        history.show([root, next])
        history.show([root])
        XCTAssertNotNil(left)
        XCTAssertTrue(history[next] === left)
        history.release(next)
        XCTAssertNil(left)
        XCTAssertNil(history[next])
        XCTAssertNil(history.release(next))
        XCTAssertEqual(history.stack.count, 1)
        XCTAssertEqual(history.add(Page()), "p3")
    }

    func testOnlyThePageThatNeverOpenedIsDroppedByTheNextRequest() {
        var history = InstantPageHistory<Int>()
        history.show([history.add(1)])
        let second = history.add(2)
        XCTAssertNil(history.wait(for: second))
        XCTAssertNil(history.wait(for: second))
        let third = history.add(3)
        XCTAssertEqual(history.wait(for: third), 2)
        XCTAssertNil(history[second])
        history.stopWaiting()
        XCTAssertNil(history.wait(for: "p1"))
        XCTAssertEqual(history[third], 3)
        history.show(["p1", third])
        XCTAssertNil(history.wait(for: third))
        XCTAssertNil(history.wait(for: history.add(4)))
        XCTAssertEqual(history.stack, [1, 3])
    }

    func testTheArticleOpensOnceAtTheSavedBlock() {
        var reading = InstantPageReading()
        XCTAssertNil(reading.position)
        reading.open(at: (block: 7, offset: 12.5))
        reading.open(at: (block: 9, offset: 0))
        XCTAssertEqual(reading.position?.block, 7)
        XCTAssertEqual(reading.position?.offset, 12.5)

        var fresh = InstantPageReading()
        fresh.open(at: nil)
        fresh.open(at: (block: 9, offset: 0))
        XCTAssertNil(fresh.position)
    }

    func testStoredDetailsReplaceOnlyTheirOwnBlocks() {
        var reading = InstantPageReading()
        reading.restore([(0, true), (3, false), (0, false)])
        XCTAssertEqual(reading.details, [0: false, 3: false])
        reading.restore([])
        reading.restore([(3, true)])
        XCTAssertEqual(reading.details, [0: false, 3: true])
        XCTAssertNil(reading.position)
    }
}
