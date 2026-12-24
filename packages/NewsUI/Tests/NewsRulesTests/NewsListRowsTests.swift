import XCTest
import NewsRules

final class NewsTestRow: NewsRow {
    var tall: CGFloat
    override var height: CGFloat { tall }

    init(_ id: String, _ tall: CGFloat) {
        self.tall = tall
        super.init(NSSize(width: 320, height: 480), stableId: id)
    }
}

extension NewsListRows {
    static func placed(_ heights: [CGFloat]) -> NewsListRows {
        var rows = NewsListRows()
        rows.apply(.change(inserted: heights.enumerated().map { ($0.offset, NewsTestRow("\($0.offset)", $0.element)) }))
        _ = rows.place()
        return rows
    }

    var ids: [String] { items.map { "\($0.stableId)" } }
}

extension NewsFeedUpdate {
    static func change(deleted: [Int] = [], inserted: [(Int, NewsRow)] = [], updated: [(Int, NewsRow)] = [], scroll: NewsFeedScroll = .keep) -> NewsFeedUpdate {
        NewsFeedUpdate(deleted: deleted, inserted: inserted, updated: updated, scroll: scroll)
    }
}

func newsName(_ scroll: NewsFeedScroll) -> String {
    switch scroll {
    case .keep: return "keep"
    case .saveVisible: return "saveVisible"
    case .top: return "top"
    case let .bottom(id): return "bottom \(id)"
    }
}

final class NewsListRowsTests: XCTestCase {
    private let frame = NewsListFrame(height: 400, topInset: 100, bottomInset: 20)

    func testARowReportsItsInitialWidthUntilItIsMeasured() {
        let row = NewsRow(NSSize(width: 320, height: 480), stableId: "row")
        XCTAssertEqual([row.width, row.height], [320, 0])
        XCTAssertEqual(row.index, -1)
        XCTAssertFalse(row.isMeasured)
        XCTAssertTrue(row.makeSize(400))
        XCTAssertEqual(row.width, 400)
        XCTAssertTrue(row.isMeasured)
    }

    func testScrollFollowsTheRequestedAnchor() {
        let ids: [AnyHashable] = ["a", "b", "c"]
        XCTAssertEqual(newsName(newsFeedScroll(.initial, leftIds: [], rightIds: ids, preservesPrepends: true)), "keep")
        XCTAssertEqual(newsName(newsFeedScroll(.top, leftIds: ids, rightIds: ids, preservesPrepends: true)), "top")
        XCTAssertEqual(newsName(newsFeedScroll(.bottom("b"), leftIds: ids, rightIds: ids, preservesPrepends: true)), "bottom b")
    }

    func testKeepingTheScrollSavesTheVisibleRowsOnlyWhenRowsArePrependedOrReordered() {
        let old: [AnyHashable] = ["a", "b", "c"]
        XCTAssertEqual(newsName(newsFeedScroll(.keep, leftIds: old, rightIds: old + ["d"], preservesPrepends: true)), "keep")
        XCTAssertEqual(newsName(newsFeedScroll(.keep, leftIds: old, rightIds: ["n"] + old, preservesPrepends: true)), "saveVisible")
        XCTAssertEqual(newsName(newsFeedScroll(.keep, leftIds: old, rightIds: ["c", "b", "a"], preservesPrepends: true)), "saveVisible")
        XCTAssertEqual(newsName(newsFeedScroll(.keep, leftIds: old, rightIds: ["n"] + old, preservesPrepends: false)), "keep")
        XCTAssertEqual(newsName(newsFeedScroll(.keep, leftIds: old, rightIds: ["x", "y"], preservesPrepends: true)), "keep")
    }

    func testAnUpdateKnowsWhetherItMovesRows() {
        let row = NewsTestRow("a", 10)
        let updates: [NewsFeedUpdate] = [.change(), .change(updated: [(0, row)]), .change(deleted: [0]), .change(inserted: [(0, row)], scroll: .top)]
        XCTAssertEqual(updates.map(\.onlyUpdates), [true, true, false, false])
        XCTAssertEqual(updates.map(\.changesRows), [false, true, true, true])
        let kept = NewsFeedUpdate.change(deleted: [1], inserted: [(0, row)], updated: [(2, row)], scroll: .top).keepingScroll()
        XCTAssertEqual(newsName(kept.scroll), "keep")
        XCTAssertEqual([kept.deleted, kept.inserted.map(\.0), kept.updated.map(\.0)], [[1], [0], [2]])
        XCTAssertEqual([NewsFeedScroll.keep, .saveVisible, .top, .bottom("a")].map(\.keepsPosition), [true, true, false, false])
    }

    func testAnUpdateDeletesByOldPlacesAndInsertsAndReplacesByNewOnes() {
        var rows = NewsListRows.placed([10, 20, 30, 40])
        let revision = rows.revision
        let swapped = NewsTestRow("2", 35)
        rows.apply(.change(deleted: [0, 9, 4, 3], inserted: [(9, NewsTestRow("end", 7)), (0, NewsTestRow("new", 5))], updated: [(2, swapped), (4, NewsTestRow("lost", 1)), (9, NewsTestRow("lost", 1))]))
        XCTAssertEqual(rows.ids, ["new", "1", "2", "end"])
        XCTAssertEqual(rows.items.map(\.index), [0, 1, 2, 3])
        XCTAssertTrue(rows.item(stableId: "2") === swapped)
        XCTAssertEqual(rows.index(of: swapped), 2)
        XCTAssertNil(rows.index(of: NewsTestRow("2", 35)))
        XCTAssertNil(rows.item(stableId: "0"))
        XCTAssertEqual(rows.revision, revision + 1)
        var pair = NewsListRows.placed([10, 20])
        pair.apply(.change(inserted: [(2, NewsTestRow("y", 1)), (1, NewsTestRow("x", 1))]))
        XCTAssertEqual(pair.ids, ["0", "x", "y", "1"])
    }

    func testPlacingReportsOnlyRealMoves() {
        var rows = NewsListRows()
        XCTAssertFalse(rows.place())
        let row = NewsTestRow("a", 10), last = NewsTestRow("b", 20)
        rows.apply(.change(inserted: [(0, row), (1, last)]))
        XCTAssertFalse(rows.isPlaced)
        XCTAssertEqual(["a", "b"].map { rows.top(stableId: $0) }, [nil, nil])
        XCTAssertTrue(rows.place())
        XCTAssertTrue(rows.isPlaced)
        XCTAssertEqual(rows.offsets, [0, 10])
        XCTAssertEqual(rows.totalHeight, 30)
        let placed = rows.revision
        XCTAssertFalse(rows.place())
        XCTAssertEqual(rows.revision, placed)
        last.tall = 25
        XCTAssertTrue(rows.place())
        XCTAssertEqual(rows.offsets, [0, 10])
        XCTAssertEqual(rows.totalHeight, 35)
        row.tall = 12
        last.tall = 23
        XCTAssertTrue(rows.place())
        XCTAssertEqual(rows.top(stableId: "b"), 12)
        XCTAssertEqual(rows.totalHeight, 35)
        XCTAssertEqual(rows.revision, placed + 2)
        rows.apply(.change(deleted: [0]))
        XCTAssertTrue(rows.place())
        XCTAssertEqual(rows.offsets, [0])
        XCTAssertEqual(rows.totalHeight, 23)
        let before = rows.revision
        rows.removeAll()
        XCTAssertTrue(rows.items.isEmpty && rows.offsets.isEmpty && rows.item(stableId: "b") == nil)
        XCTAssertEqual(rows.totalHeight, 0)
        XCTAssertEqual(rows.revision, before + 1)
    }

    func testRowsAreShownWhenTheyCrossTheScreenEdges() {
        let rows = NewsListRows.placed([10, 20, 30, 40])
        XCTAssertEqual([-1, 0, 9, 10, 29, 30, 99, 100].map(rows.firstRow(endingAfter:)), [0, 0, 0, 1, 1, 2, 3, 4])
        XCTAssertEqual(rows.range(from: 10, to: 30), 1 ..< 2)
        XCTAssertEqual(rows.range(from: 9, to: 31), 0 ..< 3)
        XCTAssertEqual(rows.range(from: 50, to: 5000), 2 ..< 4)
        XCTAssertEqual(rows.visible(from: 10, to: 31), NSRange(location: 1, length: 2))
        let nothing = NSRange(location: NSNotFound, length: 0)
        XCTAssertEqual([rows.visible(from: 100, to: 200), rows.visible(from: -20, to: 0), NewsListRows().visible(from: 0, to: 100)], [nothing, nothing, nothing])
        var waiting = rows
        waiting.apply(.change(deleted: [3]))
        XCTAssertEqual(waiting.visible(from: 0, to: 100), nothing)
        XCTAssertEqual(waiting.firstRow(endingAfter: 1000), 3)
    }

    func testARowThatGrewIsFoundBeforeTheRowsArePlacedAgain() {
        let rows = NewsListRows.placed([100, 100, 100])
        func overlapping(_ top: CGFloat, _ bottom: CGFloat) -> [String] { rows.overlapping(top ..< bottom).map { "\($0.stableId)" } }
        XCTAssertEqual([overlapping(100, 200), overlapping(99, 201), overlapping(300, 400), overlapping(-50, 0)], [["1"], ["0", "1", "2"], [], []])
        (rows.items[0] as? NewsTestRow)?.tall = 250
        XCTAssertEqual(overlapping(210, 240), ["0", "2"])
        XCTAssertEqual(overlapping(250, 260), ["2"])
        XCTAssertEqual(NewsListRows().overlapping(0 ..< 100).count, 0)
    }

    func testNewRowsAreAnimatedInUnbrokenRuns() {
        let rows = NewsListRows.placed([10, 20, 30, 40, 50])
        func runs(_ ids: [AnyHashable], _ bottom: CGFloat?) -> [[String]] { rows.runs(of: ids, startingBefore: bottom).map { $0.map { "\($0.stableId)" } } }
        XCTAssertEqual(runs(["4", "1", "0", "gone", "1", "3"], nil), [["0", "1"], ["3", "4"]])
        XCTAssertEqual(runs(["4", "1", "0", "3"], 60), [["0", "1"]])
        XCTAssertEqual(runs(["0", "3"], 61), [["0"], ["3"]])
        XCTAssertEqual(runs([], nil), [])
    }

    func testOnlyRowsThatResizeHoldTheVisibleRows() {
        let rows = NewsListRows.placed([10, 20, 30])
        func resized(_ index: Int, _ height: CGFloat) -> NewsFeedUpdate { .change(updated: [(index, NewsTestRow("x", height))]) }
        XCTAssertFalse(rows.changesHeights(.change()))
        XCTAssertEqual([20.25, 20.5].map { rows.changesHeights(resized(1, $0)) }, [false, false])
        XCTAssertTrue(rows.changesHeights(resized(1, 19)))
        XCTAssertEqual([3, 4].map { rows.changesHeights(resized($0, 30)) }, [true, true])
        XCTAssertTrue(rows.changesHeights(.change(deleted: [2])))

        let shown = NSRange(location: 0, length: 2)
        XCTAssertTrue(rows.touches(.change(deleted: [1]), shown: shown))
        XCTAssertFalse(rows.touches(.change(deleted: [2, 7]), shown: shown))
        XCTAssertTrue(rows.touches(.change(inserted: [(1, NewsTestRow("x", 1))]), shown: shown))
        XCTAssertFalse(rows.touches(.change(inserted: [(2, NewsTestRow("x", 1)), (7, NewsTestRow("y", 1))]), shown: shown))
        XCTAssertTrue(rows.touches(resized(1, 21), shown: shown))
        XCTAssertFalse(rows.touches(resized(1, 20.5), shown: shown))
        XCTAssertEqual([1, 2].map { rows.touches(resized(2, 90), shown: NSRange(location: 0, length: $0)) }, [false, false])
        XCTAssertEqual([3, 4].map { rows.touches(resized($0, 90), shown: NSRange(location: 1, length: 4)) }, [false, false])
        XCTAssertTrue(rows.touches(resized(2, 90), shown: NSRange(location: 1, length: 2)))
        XCTAssertFalse(rows.touches(.change(deleted: [0]), shown: NSRange(location: NSNotFound, length: 0)))
    }

    func testAHeldRowStaysInsideTheScrollLimits() {
        let rows = NewsListRows.placed([300, 300, 300])
        XCTAssertEqual(rows.scrollOffset(showing: 300, at: 150, in: frame), 250)
        XCTAssertEqual(rows.scrollOffset(showing: 0, at: 150, in: frame), 0)
        XCTAssertEqual(rows.scrollOffset(showing: 600, at: 0, in: frame), 620)
        XCTAssertEqual(NewsListRows.placed([50]).scrollOffset(showing: 40, at: 0, in: frame), 0)
        XCTAssertEqual([(300, 150), (0, 150), (600, 0), (0.1, 0)].map { rows.documentOffset(showing: $0.0, at: $0.1, in: frame) }, [150, -100, 520, 0.1])
        XCTAssertEqual(NewsListRows.placed([50]).documentOffset(showing: 40, at: 0, in: frame), -100)
    }

    func testAMergeLandsOnTheHeldRowOrOnTheRequestedEnd() {
        var rows = NewsListRows.placed([300, 200, 100])
        rows.apply(.change(inserted: [(0, NewsTestRow("new", 50))]))
        XCTAssertFalse(rows.isPlaced)
        XCTAssertEqual(rows.landingTop(.top, held: ("1", 120), viewportTop: 77, in: frame), 330)
        XCTAssertEqual(rows.landingTop(.top, held: ("gone", 120), viewportTop: 77, in: frame), 0)
        XCTAssertEqual(rows.landingTop(.bottom("1"), held: nil, viewportTop: 77, in: frame), 250)
        XCTAssertEqual(rows.landingTop(.bottom("gone"), held: nil, viewportTop: 77, in: frame), 77)
        XCTAssertEqual(rows.landingTop(.keep, held: nil, viewportTop: 77, in: frame), 77)
        XCTAssertEqual(rows.landingTop(.saveVisible, held: nil, viewportTop: 77, in: frame), 77)
    }
}
