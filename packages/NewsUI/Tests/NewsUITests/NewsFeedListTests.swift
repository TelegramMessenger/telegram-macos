import AppKit
import XCTest
@testable import NewsUI

final class NewsFeedListTests: XCTestCase {
    override func setUp() {
        super.setUp()
        NewsTestTheme.install()
    }

    private func empty(_ id: String, width: CGFloat = 300) -> NewsEmptyRowItem {
        let row = NewsEmptyRowItem(NSSize(width: width, height: 480), stableId: id, message: ["text": .string("No posts")])
        _ = row.makeSize(width)
        return row
    }

    func testARowReportsItsInitialWidthUntilItIsMeasured() {
        let row = NewsEmptyRowItem(NSSize(width: 320, height: 480), stableId: "empty", message: ["text": .string("No posts")])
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

    func testExpandedMeasurementUsesTheBundledReaderGeometry() {
        let row = NewsRowMeasurement.expandedGeometry(header: 18, body: 60, fullBody: 180, preview: 32, media: [CGSize(width: 1200, height: 320)],
                                                       column: 526, files: 2, reactions: 32, reader: true,
                                                       more: true, inline: false)
        XCTAssertEqual(row.height, 470)
        XCTAssertEqual(row.fullHeight, 500)
        XCTAssertEqual(row.fullTail, 212)
        XCTAssertEqual(row.bodyY, 26)
        XCTAssertEqual(row.previewY, 114)
        XCTAssertEqual(row.galleryY, 152)
        XCTAssertEqual(row.filesY, 298)
        XCTAssertEqual(row.reactionsY, 398)
        XCTAssertEqual(row.actionsY, 434)
    }

    func testFeedPlanUsesTheBundledSnapshotVisibilityRule() {
        var state = NewsState()
        state.reloading = .recommended
        XCTAssertTrue(newsEntries(state, tab: .recommended).isEmpty)
        state.addedJumping = true
        XCTAssertTrue(newsEntries(state, tab: .added, reader: true).isEmpty)
    }

    func testEntriesAreEqualByContentAndOrderedByIndex() {
        XCTAssertEqual(NewsEntry(index: 0, content: .loading(fills: true)), NewsEntry(index: 4, content: .loading(fills: true)))
        XCTAssertNotEqual(NewsEntry(index: 0, content: .loading(fills: true)), NewsEntry(index: 0, content: .loading(fills: false)))
        XCTAssertTrue(NewsEntry(index: 0, content: .loading(fills: false)) < NewsEntry(index: 1, content: .empty(["text": .string("No posts")])))
        XCTAssertEqual(NewsEntry(index: 0, content: .loading(fills: false)).stableId, NewsEntry.loadingStableId)
        XCTAssertEqual(NewsEntry(index: 3, content: .empty(["text": .string("No posts"), "action": .string("retryAdded"), "actionTitle": .string("Retry")])).stableId, AnyHashable("empty"))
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

    func testRowKeysOfEachFeedLiveInTheirOwnRange() throws {
        let forYou = NewsFeedRows(scope: 0, scrollId: "feed0")
        let added = NewsFeedRows(scope: 1, scrollId: "feed1")
        let search = NewsFeedRows(scope: 2, scrollId: "posts")
        func keys(_ rows: NewsFeedRows, _ identities: [String] = ["one", "two"]) -> [Int] {
            let values = rows.update(identities.map { empty($0) }, width: 300)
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
        XCTAssertEqual(keys(forYou, ["two", "one"]), [first[1], first[0]])
        let refreshed = try XCTUnwrap(forYou.refresh(keys: [first[0]]))
        guard case let .record(record) = refreshed[1] else { return XCTFail("Expected the refreshed row") }
        XCTAssertEqual(record["key"]?.asInt, first[0])
        XCTAssertEqual(record["rev"]?.asInt, 1)
        XCTAssertEqual(keys(forYou, ["two"]), [first[1]])
        XCTAssertNil(forYou.row(forKey: first[0]))
        XCTAssertNil(forYou.refresh(keys: [first[0]]))
        XCTAssertGreaterThan(try XCTUnwrap(keys(forYou, ["one", "two"]).first), first[1])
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

    func testPageChromeSubscriptionsReplayAndCancelIndependently() {
        let page = NewsFeedPage(tab: 1, surface: NewsLoomSurface())
        var deliveries = [String: Int]()
        var stops = Dictionary(uniqueKeysWithValues: NewsFeedPage.sources.map { name, source in
            (name, page.subscribe(source) { _ in deliveries[name, default: 0] += 1 })
        })
        defer { stops.values.forEach { $0() } }
        stops.removeValue(forKey: "pill")?()
        page.setRefresh(.pull(gap: 8))
        XCTAssertEqual(deliveries, ["pill": 1, "chrome": 1, "edge": 1, "refresh": 2])
        stops.removeValue(forKey: "refresh")?()
        page.setRefresh(.idle)
        XCTAssertEqual(deliveries["refresh"], 2)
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
