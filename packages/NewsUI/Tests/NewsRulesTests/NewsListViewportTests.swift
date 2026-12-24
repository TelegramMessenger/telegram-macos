import XCTest
import NewsRules

final class NewsListViewportTests: XCTestCase {
    private func viewport(_ velocity: CGFloat = 0, top: CGFloat = 1000, height: CGFloat = 400) -> NewsListViewport {
        NewsListViewport(top: top, height: height, velocity: velocity)
    }

    func testRowsAreBuiltAroundTheScreenAndKeptFartherAhead() {
        XCTAssertEqual(viewport().visible, 1000 ..< 1400)
        XCTAssertEqual(viewport().build, 800 ..< 1600)
        XCTAssertEqual(viewport().kept(dormant: false), -600 ..< 3000)
        XCTAssertEqual(viewport(1000).kept(dormant: false), -600 ..< 3350)
        XCTAssertEqual(viewport(-1000).kept(dormant: false), -950 ..< 3000)
        XCTAssertEqual(viewport(0.5).kept(dormant: false)?.lowerBound, -600)
        XCTAssertEqual(viewport(1000).kept(dormant: true), 600 ..< 1800)
        XCTAssertEqual([viewport(height: 1).visible, viewport(height: 1).build, viewport(height: 1).kept(dormant: false)], [1000 ..< 1001, 999.5 ..< 1001.5, 996 ..< 1005])
        XCTAssertNil(viewport(height: 0).visible)
        XCTAssertNil(viewport(height: 0).build)
        XCTAssertNil(viewport(height: 0).kept(dormant: false))
    }

    func testAnUrgentRowIsWithinOneScreen() {
        XCTAssertTrue(viewport().isNear(top: 1799, bottom: 1900))
        XCTAssertFalse(viewport().isNear(top: 1800, bottom: 1900))
        XCTAssertTrue(viewport().isNear(top: 500, bottom: 601))
        XCTAssertFalse(viewport().isNear(top: 500, bottom: 600))
    }

    func testPayloadsLoadFirstOnScreenThenInTheDirectionOfTheScroll() {
        let rows = NewsListRows.placed(Array(repeating: 100, count: 40))
        func order(_ velocity: CGFloat, _ wanted: Set<Int>) -> [Int] {
            viewport(velocity).prefetchOrder(rows) { wanted.contains($0.index) }.map(\.index)
        }
        XCTAssertEqual(order(0, [8, 12, 14, 16, 30]), [12, 14, 16, 8])
        XCTAssertEqual(order(-1, [6, 8, 12, 14, 15]), [12, 14, 8, 6, 15])
        XCTAssertEqual(order(-1, [9, 12]), [12, 9])
        XCTAssertEqual(order(-1, [4, 15]), [15, 4])
        XCTAssertEqual(viewport(top: 1050).prefetchOrder(rows) { [8, 21].contains($0.index) }.map(\.index), [8, 21])
        XCTAssertEqual(order(0, [1, 2, 21, 22]), [21, 2])
        XCTAssertEqual(order(1000, [1, 2, 25, 26]), [25, 2])
        XCTAssertEqual(order(-1000, [0, 21, 22]), [0, 21])
        XCTAssertEqual(order(0, []), [])
        XCTAssertEqual(viewport().prefetchOrder(NewsListRows()) { _ in true }.count, 0)
    }

    func testPlaceholdersAreFilledFromTheScreenOutwards() {
        func order(_ velocity: CGFloat, lazy: Set<Int> = [], stubbed: Set<Int> = [], waits: Set<Int> = []) -> [Int] {
            viewport(velocity).fillOrder(lazy: lazy, stubbed: stubbed, place: { $0 < 40 ? (CGFloat($0) * 100, CGFloat($0) * 100 + 100) : nil }, waits: waits.contains)
        }
        XCTAssertEqual(order(0, stubbed: [8, 12, 14, 16, 40]), [12, 14, 16, 8])
        XCTAssertEqual(order(-1, stubbed: [6, 8, 12, 14, 15]), [12, 14, 8, 6, 15])
        XCTAssertEqual(order(0, stubbed: [1, 2, 21, 22]), [21, 2])
        XCTAssertEqual(order(1000, stubbed: [21, 22]), [21])
        XCTAssertEqual(order(0, stubbed: [12, 15], waits: [12]), [15])
        XCTAssertEqual(order(0, lazy: [5, 6, 17, 18, 40]), [6, 17])
        XCTAssertEqual(order(-1, lazy: [6, 17]), [17, 6])
        XCTAssertEqual(order(0, lazy: [16], stubbed: [15]), [15, 16])
        XCTAssertEqual(order(0, lazy: [14], stubbed: [15]), [14, 15])
        XCTAssertEqual(order(0, lazy: [16], stubbed: [12]), [12, 16])
        XCTAssertEqual(order(-1, lazy: [7], stubbed: [8]), [8, 7])
        XCTAssertEqual(viewport().fillOrder(lazy: [1], stubbed: [2], place: { $0 == 1 ? (1000, 1410) : (1390, 1500) }, waits: { _ in false }).count, 2)
    }

    func testARowLeavesMemoryOnlyFarFromTheScreen() {
        var reach = NewsRowReach()
        XCTAssertFalse(reach.evicts(top: 9000, height: 100, at: 0))
        reach.kept = 1000 ..< 2000
        XCTAssertTrue(reach.evicts(top: 0, height: 100, at: 0))
        reach.headHeight = 400
        XCTAssertTrue(reach.evicts(top: 899, height: 100, at: 0))
        XCTAssertFalse(reach.evicts(top: 900, height: 100, at: 0))
        XCTAssertFalse(reach.evicts(top: 2000, height: 100, at: 0))
        XCTAssertTrue(reach.evicts(top: 2001, height: 100, at: 0))
        XCTAssertFalse(reach.evicts(top: 399, height: 100, at: 0))
        XCTAssertTrue(reach.evicts(top: 400, height: 100, at: 0))
    }

    func testRowsPreparedForAJumpStayForTenSeconds() {
        var reach = NewsRowReach()
        reach.kept = 0 ..< 1000
        reach.prepare(5000 ..< 6000, at: 50)
        XCTAssertFalse(reach.evicts(top: 4901, height: 100, at: 59.9))
        XCTAssertTrue(reach.evicts(top: 4900, height: 100, at: 59.9))
        XCTAssertFalse(reach.evicts(top: 5999, height: 100, at: 59.9))
        XCTAssertTrue(reach.evicts(top: 6000, height: 100, at: 59.9))
        XCTAssertTrue(reach.evicts(top: 5500, height: 100, at: 60))
    }

    func testARowIsBuiltWhenItTouchesTheBuiltRange() {
        var reach = NewsRowReach()
        XCTAssertFalse(reach.isVisible(top: 0, height: 100))
        XCTAssertFalse(reach.isOutsideBuild(top: 9000, height: 100))
        XCTAssertEqual(reach.buildDistance(top: 9000, height: 100), 0)
        reach.visible = 1000 ..< 1400
        XCTAssertEqual([900, 901, 1399, 1400].map { reach.isVisible(top: $0, height: 100) }, [false, true, true, false])
        reach.build = 800 ..< 1600
        XCTAssertEqual([699, 700, 1600, 1601].map { reach.isOutsideBuild(top: $0, height: 100) }, [true, false, false, true])
    }

    func testBuildingPrefersRowsAheadOfTheScroll() {
        var reach = NewsRowReach()
        reach.build = 800 ..< 1600
        XCTAssertEqual([600, 1650].map { reach.buildDistance(top: $0, height: 100) }, [400, 50])
        reach.leadsDown = false
        XCTAssertEqual([600, 1650].map { reach.buildDistance(top: $0, height: 100) }, [100, 200])
    }
}
