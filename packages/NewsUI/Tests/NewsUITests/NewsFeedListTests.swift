import AppKit
import XCTest
@testable import NewsUI

final class NewsFeedListTests: XCTestCase {
    override func setUp() {
        super.setUp()
        NewsTestTheme.install()
    }

    private func empty(_ id: String, width: CGFloat = 300) -> NewsEmptyRowItem {
        let row = NewsEmptyRowItem(NSSize(width: width, height: 480), stableId: id, text: "No posts")
        _ = row.makeSize(width)
        return row
    }

    func testARowReportsItsInitialWidthUntilItIsMeasured() {
        let row = NewsEmptyRowItem(NSSize(width: 320, height: 480), stableId: "empty", text: "No posts")
        XCTAssertEqual(row.width, 320)
        _ = row.makeSize(400)
        XCTAssertEqual(row.width, 400)
    }

    func testAFillingLoadingRowStartsAtTheInitialHeightAndFollowsTheHostedRemainder() {
        let fills = NewsShimmerRowItem(NSSize(width: 300, height: 480), stableId: NewsEntry.loadingStableId, fills: true)
        let single = NewsShimmerRowItem(NSSize(width: 300, height: 480), stableId: "more", fills: false)
        XCTAssertEqual(fills.height, max(480, single.height))
        fills.hostedRemainingHeight = 10
        XCTAssertEqual(fills.height, single.height)
        fills.hostedRemainingHeight = 900
        XCTAssertEqual(fills.height, 900)
        XCTAssertEqual(single.height, single.metrics.rowHeight)
    }

    func testEntriesAreEqualByContentAndOrderedByIndex() {
        XCTAssertEqual(NewsEntry.loading(index: 0, fills: true), NewsEntry.loading(index: 4, fills: true))
        XCTAssertNotEqual(NewsEntry.loading(index: 0, fills: true), NewsEntry.loading(index: 0, fills: false))
        XCTAssertTrue(NewsEntry.loading(index: 0, fills: false) < NewsEntry.empty(index: 1, text: "No posts", action: nil))
        XCTAssertEqual(NewsEntry.loading(index: 0, fills: false).stableId, NewsEntry.loadingStableId)
        XCTAssertEqual(NewsEntry.empty(index: 3, text: "No posts", action: .retryAdded).stableId, AnyHashable("empty"))
    }

    func testScrollFollowsTheRequestedAnchor() {
        let ids: [AnyHashable] = ["a", "b", "c"]
        XCTAssertEqual(describe(newsFeedScroll(.initial, leftIds: [], rightIds: ids, preservesPrepends: true)), "keep")
        XCTAssertEqual(describe(newsFeedScroll(.top, leftIds: ids, rightIds: ids, preservesPrepends: true)), "top")
        XCTAssertEqual(describe(newsFeedScroll(.bottom("b"), leftIds: ids, rightIds: ids, preservesPrepends: true)), "bottom b")
    }

    func testKeepingTheScrollSavesTheVisibleRowsOnlyWhenRowsArePrependedOrReordered() {
        let old: [AnyHashable] = ["a", "b", "c"]
        XCTAssertEqual(describe(newsFeedScroll(.keep, leftIds: old, rightIds: old + ["d"], preservesPrepends: true)), "keep")
        XCTAssertEqual(describe(newsFeedScroll(.keep, leftIds: old, rightIds: ["n"] + old, preservesPrepends: true)), "saveVisible")
        XCTAssertEqual(describe(newsFeedScroll(.keep, leftIds: old, rightIds: ["c", "b", "a"], preservesPrepends: true)), "saveVisible")
        XCTAssertEqual(describe(newsFeedScroll(.keep, leftIds: old, rightIds: ["n"] + old, preservesPrepends: false)), "keep")
    }

    func testMergeAppliesDeletesInsertsAndUpdatesInOrderAndNumbersTheRows() {
        let list = NewsFeedList(scope: 0, scrollId: "feed0", surface: NewsLoomSurface())
        let first = empty("one")
        let second = empty("two")
        let third = empty("three")
        list.merge(NewsFeedUpdate(deleted: [], inserted: [(0, first), (1, second), (2, third)], updated: [], scroll: .keep))
        XCTAssertEqual(list.count, 3)
        XCTAssertEqual(list.allItems.map { $0.index }, [0, 1, 2])
        XCTAssertTrue(list.item(stableId: "two") === second)
        XCTAssertEqual(list.rectOf(index: 1).minY, first.height)
        XCTAssertEqual(list.rectOf(index: 2).minY, first.height + second.height)

        let replacement = empty("two")
        let appended = empty("four")
        list.merge(NewsFeedUpdate(deleted: [0], inserted: [(2, appended)], updated: [(0, replacement)], scroll: .keep))
        XCTAssertEqual(list.allItems.map { $0.stableId }, [AnyHashable("two"), AnyHashable("three"), AnyHashable("four")])
        XCTAssertTrue(list.item(at: 0) === replacement)
        XCTAssertEqual(list.allItems.map { $0.index }, [0, 1, 2])
        XCTAssertNil(list.item(stableId: "one"))
        XCTAssertEqual(list.documentSize.height, replacement.height + third.height + appended.height)
    }

    func testRowKeysOfEachFeedLiveInTheirOwnRange() {
        let forYou = NewsFeedRows(scope: 0, scrollId: "feed0")
        let added = NewsFeedRows(scope: 1, scrollId: "feed1")
        let search = NewsFeedRows(scope: 2, scrollId: "posts")
        func keys(_ rows: NewsFeedRows) -> [Int] {
            let values = rows.update([empty("one"), empty("two")], width: 300)
            return values.compactMap { value -> Int? in
                guard case let .record(record) = value else { return nil }
                return record["key"]?.asInt
            }
        }
        let first = keys(forYou), second = keys(added), third = keys(search)
        XCTAssertEqual(first.count, 2)
        XCTAssertEqual(Set(first + second + third).count, 6)
        XCTAssertEqual(first.map(NewsFeedRows.scope(of:)), [0, 0])
        XCTAssertEqual(second.map(NewsFeedRows.scope(of:)), [1, 1])
        XCTAssertEqual(third.map(NewsFeedRows.scope(of:)), [2, 2])
        XCTAssertEqual(keys(forYou), first)
        XCTAssertEqual(NewsFeedRows.elementId(second[0]), "news_row_\(second[0])")
    }

    func testEachFeedReadsItsOwnScrollElement() {
        let surface = NewsLoomSurface()
        let forYou = NewsFeedList(scope: 0, scrollId: "feed0", surface: surface)
        let added = NewsFeedList(scope: 1, scrollId: "feed1", surface: surface)
        XCTAssertEqual(forYou.scrollId, "feed0")
        XCTAssertEqual(added.scrollId, "feed1")
        XCTAssertEqual(forYou.rows.scrollId, "feed0")
        XCTAssertEqual(added.rows.scrollId, "feed1")
        XCTAssertNil(forYou.feedScroll)
        XCTAssertEqual(forYou.documentOffset.y, 0)
        forYou.contentInsets = NSEdgeInsets(top: 136, left: 0, bottom: 20, right: 0)
        XCTAssertEqual(forYou.documentOffset.y, -136)
        XCTAssertEqual(added.documentOffset.y, 0)
    }

    private func describe(_ scroll: NewsFeedScroll) -> String {
        switch scroll {
        case .keep:
            return "keep"
        case .saveVisible:
            return "saveVisible"
        case .top:
            return "top"
        case let .bottom(id):
            return "bottom \(id)"
        }
    }
}
