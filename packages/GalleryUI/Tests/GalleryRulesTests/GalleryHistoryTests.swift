import XCTest
@testable import GalleryRules

final class GalleryHistoryTests: XCTestCase {
    private struct Entry: Equatable {
        let index: Int
        var version = 0
        var isContinuation = false
    }

    private typealias History = GalleryHistory<Entry, Int>

    private func entries(_ indexes: [Int], version: Int = 0) -> [Entry] {
        indexes.map { Entry(index: $0, version: version) }
    }

    private func emptyHistory() -> History { History(index: { $0.index }, isContinuation: { $0.isContinuation }) }

    private func loadedHistory(_ first: [Entry]? = nil, edges: (Int?, Int?) = (9, 31), window: (Int, Int) = (10, 30)) -> History {
        var history = emptyHistory()
        history.merge(first ?? entries([10, 20, 30]), edges: edges, window: window)
        return history
    }

    private func assertEdges(_ history: History, _ earlier: Int?, _ later: Int?, line: UInt = #line) {
        XCTAssertEqual(history.edge(atStart: true, reversed: false), earlier, line: line)
        XCTAssertEqual(history.edge(atStart: false, reversed: false), later, line: line)
    }

    private func assertMerge(_ history: inout History, _ portion: [Entry], edges: (Int?, Int?), window: (Int, Int)?, gives expected: [Entry], line: UInt = #line) {
        history.merge(portion, edges: edges, window: window)
        XCTAssertEqual(history.entries, expected, line: line)
    }

    func testTheFirstPortionIsTakenAsItCame() {
        let history = loadedHistory(entries([20, 10, 30]))
        XCTAssertEqual(history.entries, entries([20, 10, 30]))
        assertEdges(history, 9, 31)
    }

    func testEarlierAndLaterPortionsJoinInOrder() {
        var history = loadedHistory()
        history.merge(entries([1, 5]), edges: (0, 6), window: (1, 5))
        assertMerge(&history, entries([40, 50]), edges: (39, 51), window: (40, 50), gives: entries([1, 5, 10, 20, 30, 40, 50]))
        assertEdges(history, 0, 51)
    }

    func testAnOverlappingPortionReplacesItsWindowWithoutRepeats() {
        var history = loadedHistory()
        assertMerge(&history, entries([20, 30, 40], version: 1), edges: (19, 41), window: (20, 40), gives: entries([10]) + entries([20, 30, 40], version: 1))
    }

    func testAnEntryThatLeftTheWindowIsRemovedAndTheRestStay() {
        var history = loadedHistory()
        assertMerge(&history, [], edges: (14, 26), window: (15, 25), gives: entries([10, 30]))
    }

    func testEntriesOnTheBordersOfTheWindowComeOnlyFromTheNewPortion() {
        var lower = loadedHistory()
        assertMerge(&lower, [], edges: (19, 26), window: (20, 25), gives: entries([10, 30]))
        var upper = loadedHistory()
        assertMerge(&upper, [], edges: (14, 21), window: (15, 20), gives: entries([10, 30]))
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
        assertMerge(&history, entries([3]), edges: (2, 4), window: nil, gives: entries([3]))
        assertEdges(history, 2, 4)
        assertMerge(&history, [], edges: (nil, 7), window: nil, gives: [])
        assertEdges(history, nil, 7)

        var loaded = loadedHistory()
        assertMerge(&loaded, entries([20], version: 1), edges: (2, 4), window: nil, gives: entries([20], version: 1))
        assertEdges(loaded, 9, 31)
    }

    func testTheFirstPortionDropsTheEntriesShownBeforeIt() {
        var history = emptyHistory()
        history.replace(with: entries([1, 15]))
        XCTAssertEqual(history.entries, entries([1, 15]))
        assertEdges(history, nil, nil)
        assertMerge(&history, entries([10, 20]), edges: (9, 21), window: (10, 20), gives: entries([10, 20]))
        history.replace(with: entries([12]))
        XCTAssertEqual(history.entries, entries([12]))
        assertEdges(history, 9, 21)
    }

    private func article(_ index: Int, _ continuations: [Int], version: Int = 0) -> [Entry] {
        [Entry(index: index, version: version)] + continuations.map { Entry(index: $0, version: version, isContinuation: true) }
    }

    func testAnArticleOnTheUpperBorderIsNotRepeatedByAnUpdate() {
        var history = loadedHistory(entries([10, 20]) + article(30, [35, 36]))
        for version in 1 ... 2 {
            let update = entries([10, 20], version: version) + article(30, [35, 36], version: version)
            assertMerge(&history, update, edges: (9, 31), window: (10, 30), gives: update)
        }
        assertMerge(&history, article(30, [35, 36], version: 3), edges: (29, 31), window: (30, 30), gives: entries([10, 20], version: 2) + article(30, [35, 36], version: 3))
    }

    func testAnArticleThatBecameShorterLosesItsOldPictures() {
        var history = loadedHistory(entries([10, 20]) + article(30, [35, 36]))
        assertMerge(&history, entries([10, 20]) + article(30, [35], version: 1), edges: (9, 31), window: (10, 30), gives: entries([10, 20]) + article(30, [35], version: 1))
        assertMerge(&history, entries([10, 20]), edges: (9, 31), window: (10, 30), gives: entries([10, 20]))
    }

    func testAnArticleOnTheLowerBorderIsNotRepeatedByAnUpdateOrAnEarlierPortion() {
        var history = loadedHistory(article(10, [15, 16]) + entries([20, 30]))
        let update = article(10, [15, 16], version: 1) + entries([20, 30], version: 1)
        assertMerge(&history, update, edges: (9, 31), window: (10, 30), gives: update)
        assertMerge(&history, entries([1]) + article(10, [15, 16], version: 2), edges: (0, 11), window: (1, 10), gives: entries([1]) + article(10, [15, 16], version: 2) + entries([20, 30], version: 1))
    }

    func testAMessageBetweenAnArticleAndItsPicturesInTheOrderOfIndexesKeepsItsPlace() {
        var history = loadedHistory(article(10, [15, 16]) + entries([12]), edges: (9, 13), window: (10, 12))
        assertMerge(&history, article(10, [15, 16], version: 1) + entries([12], version: 1), edges: (9, 13), window: (10, 12), gives: article(10, [15, 16], version: 1) + entries([12], version: 1))
        assertMerge(&history, entries([1]) + article(10, [15, 16], version: 2), edges: (0, 12), window: (1, 10), gives: entries([1]) + article(10, [15, 16], version: 2) + entries([12], version: 1))
        assertMerge(&history, entries([12, 30], version: 3), edges: (10, 31), window: (12, 30), gives: entries([1]) + article(10, [15, 16], version: 2) + entries([12, 30], version: 3))
    }

    func testAPortionWhoseWindowDoesNotCoverItStaysInOrder() {
        var history = loadedHistory(entries([14, 16]), edges: (nil, 17), window: (14, 100))
        assertMerge(&history, entries([13, 16], version: 1), edges: (12, nil), window: (16, 100), gives: entries([13], version: 1) + entries([14]) + entries([16], version: 1))
    }

    func testSortingKeepsTheOrderOfThePicturesOfAnArticle() {
        let pictures = Array((200 ..< 240).reversed())
        var history = loadedHistory(entries([14, 16]), edges: (nil, 17), window: (14, 100))
        assertMerge(&history, article(13, pictures, version: 1) + entries([16], version: 1), edges: (12, nil), window: (16, 100), gives: article(13, pictures, version: 1) + entries([14]) + entries([16], version: 1))
    }

    func testTheEdgeToLoadFromFollowsTheOrderOnTheScreen() {
        let history = loadedHistory()
        assertEdges(history, 9, 31)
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

    private func assertSelection(_ pages: [Page], shown: Int, wasSelected: Bool = true, current: Int? = nil, reversed: Bool = false, is index: Int?, isKept: Bool = true, line: UInt = #line) {
        let result = gallerySelection(in: pages, shown: (shown, shown), wasSelected: wasSelected, current: current, reversed: reversed, id: { $0.id }, index: { $0.index })
        XCTAssertEqual(result.index, index, line: line)
        XCTAssertEqual(result.isKept, isKept, line: line)
    }

    func testTheSelectionFollowsTheShownMessage() {
        for wasSelected in [true, false] {
            assertSelection([Page(id: nil, index: 20)] + pages([5, 10, 20, 30]), shown: 20, wasSelected: wasSelected, current: 0, is: 3)
        }
    }

    func testARemovedMessageGivesWayToTheNextOneInOrder() {
        assertSelection(pages([10, 20, 30, 40]), shown: 25, current: 0, is: 2)
        assertSelection(pages([40, 30, 20, 10]), shown: 25, current: 0, reversed: true, is: 2)
        assertSelection(pages([10, 20, 30, 40]), shown: 50, current: 0, is: 3)
        assertSelection(pages([40, 30, 20, 10]), shown: 5, current: 0, reversed: true, is: 3)

        let replaced = [Page(id: 1, index: 10), Page(id: 2, index: 25), Page(id: 3, index: 40)]
        assertSelection(replaced, shown: 25, current: 0, is: 1)
        assertSelection(replaced.reversed(), shown: 25, current: 0, reversed: true, is: 1)
    }

    func testAnEmptyListKeepsThePositionAndAMissingFirstMessageIsNotRemembered() {
        assertSelection([], shown: 25, wasSelected: false, current: 4, is: 4)
        assertSelection([], shown: 25, wasSelected: false, is: nil)
        assertSelection(pages([10, 20, 30, 40]), shown: 25, wasSelected: false, current: 0, is: 2, isKept: false)
    }
}
