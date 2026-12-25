import XCTest
import NewsRules

final class NewsListAnchorsTests: XCTestCase {
    private let frame = NewsListFrame(height: 400, topInset: 100, bottomInset: 20)
    private func key(_ row: NewsRow) -> Int? { Int("\(row.stableId)") }

    func testTheVisibleRowsAreHeldOnceTheListLeavesItsTop() {
        XCTAssertEqual([0.5, 0.6].map { NewsListHold.holds(.keep, scrollOffset: $0) }, [false, true])
        XCTAssertTrue(NewsListHold.holds(.saveVisible, scrollOffset: 0))
        XCTAssertFalse(NewsListHold.holds(.top, scrollOffset: 900))
        XCTAssertFalse(NewsListHold.holds(.bottom("a"), scrollOffset: 900))
    }

    func testTheRowUnderTheReadingLineIsHeldInsteadOfTheFirstOne() {
        func row(from first: Int, _ offset: CGFloat, _ heights: [CGFloat], offsets: [CGFloat] = [0, 110, 170, 300], topInset: CGFloat = 100) -> [CGFloat]? {
            NewsListHold.readingRow(from: first, shownAt: offset, offsets: offsets, heights: heights, in: NewsListFrame(height: 400, topInset: topInset, bottomInset: 0)).map { [CGFloat($0.index), $0.offset] }
        }
        let heights: [CGFloat] = [100, 50, 120, 80]
        XCTAssertEqual(row(from: 0, 41, heights), [1, 151])
        XCTAssertEqual(row(from: 0, 40, heights), [2, 210])
        XCTAssertEqual(row(from: 1, 90, heights), [2, 150])
        XCTAssertNil(row(from: 0, 101, heights))
        XCTAssertEqual(row(from: 0, 100, heights), [1, 210])
        XCTAssertEqual(row(from: 0, -500, heights), [3, -200])
        XCTAssertNil(row(from: 3, -500, heights))
        XCTAssertNil(row(from: 4, 0, heights))
        XCTAssertNil(row(from: 0, -500, [100, 50, 120]))
        XCTAssertEqual(row(from: 0, 399, heights, topInset: 500), [1, 509])
        XCTAssertNil(row(from: 0, 400.25, heights, topInset: 500))
    }

    func testAHoldEndsWhenTheRowIsPlacedOrCannotBe() {
        func ends(placed: CGFloat? = nil, rowTop: CGFloat? = nil, isGone: Bool = false, scroll: CGFloat = 0, limit: CGFloat = 900) -> Bool {
            NewsListHold.ends(wanted: 100, placed: placed, rowTop: rowTop, isGone: isGone, scrollOffset: scroll, maxOffset: limit)
        }
        XCTAssertFalse(ends())
        XCTAssertEqual([90, 99.5, 99.6, 100.4, 100.5].map { ends(placed: $0) }, [false, false, true, true, false])
        XCTAssertEqual([90, 99, 99.1, 100.9, 101].map { ends(rowTop: $0) }, [false, false, true, true, false])
        XCTAssertTrue(ends(isGone: true))
        XCTAssertEqual([899, 899.5, 950].map { ends(scroll: $0) }, [false, true, true])
        XCTAssertTrue(ends(scroll: 1, limit: 1))
        XCTAssertFalse(ends(scroll: 10, limit: 0))
        XCTAssertFalse(ends(scroll: 10, limit: -50))
    }

    func testAModeAnchorRemembersThePlaceInsideTheRow() throws {
        let rows = NewsListRows.placed([100, 200, 0.5])
        func anchor(_ id: AnyHashable, _ line: CGFloat, shown: CGFloat = 0, keepsTop: Bool = false) -> NewsFeedModeAnchor? {
            rows.modeAnchor(stableId: id, line: line, shown: shown, keepsTop: keepsTop, documentOffset: 60)
        }
        let middle = try XCTUnwrap(anchor("1", 80, shown: 10))
        XCTAssertEqual(middle.stableId, "1")
        XCTAssertNil(middle.screenTop)
        XCTAssertEqual([middle.line, middle.fraction, middle.top(height: 400)], [90, 0.25, -10])
        let moved = middle.moved(by: 30)
        XCTAssertEqual([moved.line, moved.fraction, moved.top(height: 400)], [120, 0.25, 20])
        XCTAssertNil(moved.screenTop)
        let top = try XCTUnwrap(anchor("1", 80, keepsTop: true))
        XCTAssertEqual([top.top(height: 1), top.moved(by: 5).top(height: 1)], [40, 45])
        XCTAssertEqual(["0", "1", "2"].map { anchor($0, 500)?.fraction }, [1, 1, 1])
        XCTAssertEqual(anchor("1", 0)?.fraction, 0)
        XCTAssertEqual(anchor("2", 240.25)?.fraction, 0.25)
        XCTAssertNil(anchor("gone", 0))
        XCTAssertEqual(rows.screenTop(stableId: "1", documentOffset: 60), 40)
        XCTAssertNil(rows.screenTop(stableId: "gone", documentOffset: 60))
    }

    func testAChangeKeepsTheReadLineOrTheTopRow() {
        let rows = NewsListRows.placed([100, 200, 300, 400])
        func held(_ changes: [NewsFeedUpdate] = [], line: CGFloat? = 150, offset: CGFloat = 50, unknown: Int? = nil) -> [CGFloat]? {
            rows.anchor(through: changes, line: line, documentOffset: offset, topInset: 40, key: { self.key($0) == unknown ? nil : self.key($0) }).map { [CGFloat($0.key), $0.offset] }
        }
        XCTAssertEqual([-10, 0.5].map { held(offset: $0) }, [nil, nil])
        XCTAssertEqual(held(offset: 0.75, unknown: 1), [0, -0.75])
        XCTAssertEqual(held(), [1, 50])
        XCTAssertEqual(held(line: 250), [2, 250])
        XCTAssertEqual(held([.change(updated: [(1, NewsTestRow("1", 300))]), .change(updated: [(1, NewsTestRow("1", 400)), (0, NewsTestRow("9", 7))])]), [1, -50])
        XCTAssertEqual(held([.change(), .change(deleted: [1])]), [0, -50])
        XCTAssertEqual(held([.change(deleted: [0, 2])]), [1, 50])
        XCTAssertEqual(held(line: nil), [0, -50])
        XCTAssertEqual(held(line: nil, offset: 59.5), [1, 40.5])
        XCTAssertEqual(held(line: nil, offset: 59.25), [0, -59.25])
        XCTAssertEqual(held(line: 5000), [0, -50])
        XCTAssertNil(held(line: 5000, offset: 5000))
        XCTAssertNil(held(line: nil, unknown: 0))
        var shorter = rows
        shorter.apply(.change(deleted: [2, 3]))
        XCTAssertNil(shorter.anchor(through: [], line: 10, documentOffset: 700, topInset: 40, key: key))
    }

    func testParkedUpdatesReturnToTheFirstPlaceUnlessOneOfThemMovesTheList() {
        let rows = NewsListRows.placed([100, 200, 300])
        var parked = NewsParkedUpdates()
        func take() -> String {
            let taken = parked.take()
            return "\(taken.count) \(newsName(taken.scroll)) \(taken.anchor.map { "\($0.stableId) \($0.offset)" } ?? "-")"
        }
        XCTAssertEqual(take(), "0 keep -")
        parked.add(.keep, rows: rows, documentOffset: 110, topInset: 40)
        parked.add(.saveVisible, rows: rows, documentOffset: 290, topInset: 40)
        XCTAssertEqual(parked.count, 2)
        XCTAssertEqual(take(), "2 keep 1 -10.0")
        XCTAssertEqual(parked.count, 0)
        parked.add(.keep, rows: rows, documentOffset: -40, topInset: 40)
        parked.add(.keep, rows: rows, documentOffset: 110, topInset: 40)
        XCTAssertEqual(take(), "2 keep -")
        parked.add(.saveVisible, rows: rows, documentOffset: -40, topInset: 40)
        XCTAssertEqual(take(), "1 keep -")
        parked.add(.keep, rows: rows, documentOffset: 110, topInset: 40)
        parked.add(.bottom("2"), rows: rows, documentOffset: 110, topInset: 40)
        parked.add(.keep, rows: rows, documentOffset: 110, topInset: 40)
        XCTAssertEqual(take(), "3 bottom 2 -")
        parked.add(.keep, rows: rows, documentOffset: 20, topInset: 40)
        XCTAssertEqual(take(), "1 keep 0 -20.0")
        parked.add(.top, rows: rows, documentOffset: 110, topInset: 40)
        XCTAssertEqual(take(), "1 top -")
        var moving = rows
        moving.apply(.change(deleted: [2]))
        parked.add(.keep, rows: moving, documentOffset: 110, topInset: 40)
        XCTAssertEqual(take(), "1 keep -")
    }

    func testUpdatesWaitWhileShownRowsMoveAndKeepTheirOrder() {
        var waiting = NewsWaitingUpdates()
        func holds(_ scroll: NewsFeedScroll = .keep, moves: Bool, touches: Bool) -> Bool { waiting.holds(.change(scroll: scroll), moves: moves, touches: touches) }
        XCTAssertTrue(holds(moves: true, touches: true))
        XCTAssertFalse(holds(moves: true, touches: false))
        XCTAssertFalse(holds(moves: false, touches: true))
        XCTAssertFalse(holds(.top, moves: true, touches: true))
        XCTAssertFalse(waiting.isTouched(scrolledAt: nil, at: 3))
        waiting.add(.change(deleted: [1]), at: 10)
        XCTAssertTrue(holds(moves: false, touches: false))
        XCTAssertFalse(holds(.bottom("a"), moves: true, touches: true))
        waiting.add(.change(deleted: [2]), at: 20)
        XCTAssertEqual(waiting.count, 2)
        XCTAssertTrue(waiting.isTouched(scrolledAt: nil, at: 12.9))
        XCTAssertEqual([13, 40].map { waiting.isTouched(scrolledAt: nil, at: $0) }, [false, false])
        XCTAssertTrue(waiting.isTouched(scrolledAt: 15, at: 17.9))
        XCTAssertFalse(waiting.isTouched(scrolledAt: 15, at: 18))
        XCTAssertEqual(waiting.take().map(\.deleted), [[1], [2]])
        XCTAssertEqual(waiting.count, 0)
        waiting.add(.change(), at: 30)
        XCTAssertTrue(waiting.isTouched(scrolledAt: 15, at: 32))
    }

    private func switched(_ old: [CGFloat], _ new: [CGFloat], from offset: CGFloat, anchor: NewsFeedModeAnchor?, unknown: Bool = false) -> [CGFloat] {
        var rows = NewsListRows.placed(old)
        let change = NewsModeSwitch(rows, documentOffset: offset)
        rows.apply(.change(updated: new.enumerated().map { ($0.offset, NewsTestRow("\($0.offset)", $0.element)) }))
        _ = rows.place()
        let (position, top, build) = change.landing(rows, anchor: anchor, in: frame, key: unknown ? { _ in nil } : key)
        return (position.map { [CGFloat($0.key), $0.offset] } ?? []) + [top, build.lowerBound, build.upperBound]
    }

    func testAModeSwitchKeepsTheAnchoredRowInPlace() {
        let old = [CGFloat](repeating: 300, count: 10), new = [CGFloat](repeating: 100, count: 10)
        let anchor = NewsFeedModeAnchor(stableId: "4", screenTop: 150, line: 150, fraction: 0)
        XCTAssertEqual(switched(old, new, from: 1050, anchor: anchor), [4, 150, 350, 200, 700])
        XCTAssertEqual(switched(new, old, from: 250, anchor: anchor), [4, 150, 1150, 900, 1800])
        XCTAssertEqual(switched(new, old, from: 600, anchor: anchor), [4, 150, 1150, 900, 2100])
        XCTAssertEqual(switched(old, new, from: 1050, anchor: anchor, unknown: true), [1150, 300, 1000])
        XCTAssertEqual(switched(old, new, from: 1050, anchor: nil), [1150, 300, 1000])
        XCTAssertEqual(switched(old, new, from: 0, anchor: nil), [100, 0, 400])
        XCTAssertEqual(switched(old, new, from: 300, anchor: nil), [400, 100, 700])
        XCTAssertEqual(switched([100.5, 300], [100.5, 300], from: 100, anchor: nil), [200, 0, 400.5])
        XCTAssertEqual(switched([100, 90] + new, [300, 300] + old, from: 100, anchor: nil), [200, 0, 1200])
        XCTAssertEqual(switched([100, 100, 100, 100, 100], [300, 300, 300, 300, 300], from: 550, anchor: nil), [650, 300, 1200])
        XCTAssertEqual(switched([], [], from: 0, anchor: anchor), [100, 100, 500])
        XCTAssertEqual(switched([100], [90], from: 5000, anchor: nil), [5100, 5100, 5500])
        XCTAssertEqual(switched([0], [0], from: -50, anchor: nil), [50, 0, 0])
        var rows = NewsListRows.placed([100])
        let change = NewsModeSwitch(rows, documentOffset: 0)
        rows.apply(.change(inserted: [(1, NewsTestRow("1", 50))]))
        _ = rows.place()
        XCTAssertEqual(change.landing(rows, anchor: nil, in: frame, key: key).build, 0 ..< 100)
        var shorter = NewsListRows.placed([100, 100, 100])
        let cut = NewsModeSwitch(shorter, documentOffset: 250)
        shorter.apply(.change(deleted: [1, 2]))
        _ = shorter.place()
        XCTAssertEqual(cut.landing(shorter, anchor: nil, in: frame, key: key).build, 350 ..< 750)
    }
}
