import XCTest
@testable import GalleryRules

final class GalleryHistoryTests: XCTestCase {
    private struct Entry: Equatable {
        let index: Int
        var version = 0
    }

    private typealias History = GalleryHistory<Entry, Int>

    private func entries(_ indexes: [Int], version: Int = 0) -> [Entry] {
        indexes.map { Entry(index: $0, version: version) }
    }

    private func emptyHistory() -> History { History(index: { $0.index }) }

    private func loadedHistory() -> History {
        var history = emptyHistory()
        history.merge(entries([10, 20, 30]), edges: (9, 31), window: (10, 30))
        return history
    }

    private func assertEdges(_ history: History, _ earlier: Int?, _ later: Int?, line: UInt = #line) {
        XCTAssertEqual(history.edge(atStart: true, reversed: false), earlier, line: line)
        XCTAssertEqual(history.edge(atStart: false, reversed: false), later, line: line)
    }

    func testTheFirstPortionIsTakenAsItCame() {
        var history = emptyHistory()
        history.merge(entries([20, 10, 30]), edges: (9, 31), window: (10, 30))
        XCTAssertEqual(history.entries, entries([20, 10, 30]))
        assertEdges(history, 9, 31)
    }

    func testEarlierAndLaterPortionsJoinInOrder() {
        var history = loadedHistory()
        history.merge(entries([1, 5]), edges: (0, 6), window: (1, 5))
        history.merge(entries([40, 50]), edges: (39, 51), window: (40, 50))
        XCTAssertEqual(history.entries, entries([1, 5, 10, 20, 30, 40, 50]))
        assertEdges(history, 0, 51)
    }

    func testAnOverlappingPortionReplacesItsWindowWithoutRepeats() {
        var history = loadedHistory()
        history.merge(entries([20, 30, 40], version: 1), edges: (19, 41), window: (20, 40))
        XCTAssertEqual(history.entries, entries([10]) + entries([20, 30, 40], version: 1))
    }

    func testAnEntryThatLeftTheWindowIsRemovedAndTheRestStay() {
        var history = loadedHistory()
        history.merge([], edges: (14, 26), window: (15, 25))
        XCTAssertEqual(history.entries, entries([10, 30]))
    }

    func testEntriesOnTheBordersOfTheWindowComeOnlyFromTheNewPortion() {
        var lower = loadedHistory()
        lower.merge([], edges: (19, 26), window: (20, 25))
        XCTAssertEqual(lower.entries, entries([10, 30]))
        var upper = loadedHistory()
        upper.merge([], edges: (14, 21), window: (15, 20))
        XCTAssertEqual(upper.entries, entries([10, 30]))
    }

    func testOnlyTheEdgeThatThePortionMovesChanges() {
        var earlier = loadedHistory()
        earlier.merge(entries([5, 10, 20]), edges: (4, 21), window: (5, 20))
        assertEdges(earlier, 4, 31)
        earlier.merge(entries([7, 10, 20]), edges: (6, 21), window: (7, 20))
        assertEdges(earlier, 4, 31)

        var later = loadedHistory()
        later.merge(entries([20, 30, 40]), edges: (19, 41), window: (20, 40))
        assertEdges(later, 9, 41)
        later.merge(entries([20, 30, 35]), edges: (19, 36), window: (20, 35))
        assertEdges(later, 9, 41)

        var inside = loadedHistory()
        inside.merge(entries([20]), edges: (14, 26), window: (15, 25))
        inside.merge(entries([20]), edges: (11, 29), window: (12, 28))
        inside.merge(entries([10, 20, 30]), edges: (1, 2), window: (10, 30))
        assertEdges(inside, 9, 31)
    }

    func testAPortionWithoutAWindowSetsTheEdgesOnlyBeforeAWindowIsLoaded() {
        var history = emptyHistory()
        history.merge(entries([3]), edges: (2, 4), window: nil)
        XCTAssertEqual(history.entries, entries([3]))
        assertEdges(history, 2, 4)
        history.merge([], edges: (nil, 7), window: nil)
        XCTAssertEqual(history.entries, [])
        assertEdges(history, nil, 7)

        var loaded = loadedHistory()
        loaded.merge(entries([20], version: 1), edges: (2, 4), window: nil)
        XCTAssertEqual(loaded.entries, entries([20], version: 1))
        assertEdges(loaded, 9, 31)
    }

    func testTheFirstPortionDropsTheEntriesShownBeforeIt() {
        var history = emptyHistory()
        history.replace(with: entries([1, 15]))
        XCTAssertEqual(history.entries, entries([1, 15]))
        assertEdges(history, nil, nil)
        history.merge(entries([10, 20]), edges: (9, 21), window: (10, 20))
        XCTAssertEqual(history.entries, entries([10, 20]))
        history.replace(with: entries([12]))
        XCTAssertEqual(history.entries, entries([12]))
        assertEdges(history, 9, 21)
    }

    func testTheEdgeToLoadFromFollowsTheOrderOnTheScreen() {
        let history = loadedHistory()
        XCTAssertEqual(history.edge(atStart: true, reversed: false), 9)
        XCTAssertEqual(history.edge(atStart: false, reversed: false), 31)
        XCTAssertEqual(history.edge(atStart: true, reversed: true), 31)
        XCTAssertEqual(history.edge(atStart: false, reversed: true), 9)
        for (atStart, reversed) in [(true, false), (false, false), (true, true), (false, true)] {
            XCTAssertNil(emptyHistory().edge(atStart: atStart, reversed: reversed))
        }
    }

    func testMoreIsLoadedWithinTenPagesOfTheEndThatIsApproached() {
        XCTAssertEqual(galleryLoadsAtStart(from: 10, to: 9, count: 100), true)
        XCTAssertNil(galleryLoadsAtStart(from: 11, to: 10, count: 100))
        XCTAssertEqual(galleryLoadsAtStart(from: 89, to: 90, count: 100), false)
        XCTAssertNil(galleryLoadsAtStart(from: 88, to: 89, count: 100))
        XCTAssertNil(galleryLoadsAtStart(from: 5, to: 5, count: 100))
        XCTAssertNil(galleryLoadsAtStart(from: 95, to: 95, count: 100))
    }

    func testAShortListLoadsInTheDirectionOfTheStep() {
        XCTAssertEqual(galleryLoadsAtStart(from: 3, to: 2, count: 5), true)
        XCTAssertEqual(galleryLoadsAtStart(from: 2, to: 3, count: 5), false)
    }

    private struct Page {
        let id: Int?
        let index: Int
    }

    private func pages(_ indexes: [Int]) -> [Page] { indexes.map { Page(id: $0, index: $0) } }

    private func select(_ pages: [Page], shown: Int, wasSelected: Bool = true, current: Int? = nil, reversed: Bool = false) -> (index: Int?, isKept: Bool) {
        gallerySelection(in: pages, shown: (shown, shown), wasSelected: wasSelected, current: current, reversed: reversed, id: { $0.id }, index: { $0.index })
    }

    func testTheSelectionFollowsTheShownMessage() {
        for wasSelected in [true, false] {
            let result = select([Page(id: nil, index: 20)] + pages([5, 10, 20, 30]), shown: 20, wasSelected: wasSelected, current: 0)
            XCTAssertEqual(result.index, 3)
            XCTAssertTrue(result.isKept)
        }
    }

    func testARemovedMessageGivesWayToTheNextOneInOrder() {
        let forward = select(pages([10, 20, 30, 40]), shown: 25, current: 0)
        XCTAssertEqual(forward.index, 2)
        XCTAssertTrue(forward.isKept)
        XCTAssertEqual(select(pages([40, 30, 20, 10]), shown: 25, current: 0, reversed: true).index, 2)
        XCTAssertEqual(select(pages([10, 20, 30, 40]), shown: 50, current: 0).index, 3)
        XCTAssertEqual(select(pages([40, 30, 20, 10]), shown: 5, current: 0, reversed: true).index, 3)

        let replaced = [Page(id: 1, index: 10), Page(id: 2, index: 25), Page(id: 3, index: 40)]
        XCTAssertEqual(select(replaced, shown: 25, current: 0).index, 1)
        XCTAssertEqual(select(replaced.reversed(), shown: 25, current: 0, reversed: true).index, 1)
    }

    func testAnEmptyListKeepsThePositionAndAMissingFirstMessageIsNotRemembered() {
        let empty = select([], shown: 25, wasSelected: false, current: 4)
        XCTAssertEqual(empty.index, 4)
        XCTAssertTrue(empty.isKept)
        XCTAssertNil(select([], shown: 25, wasSelected: false).index)

        let missing = select(pages([10, 20, 30, 40]), shown: 25, wasSelected: false, current: 0)
        XCTAssertEqual(missing.index, 2)
        XCTAssertFalse(missing.isKept)
    }
}
