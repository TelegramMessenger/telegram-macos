import XCTest
import AppKit
import LoomCore
import HostedRows
import TGUIKit
@testable import ChatUI
import LoomTelegram
import LoomCompiler

private final class FlowStickItem: ChatHistoryStickItem {}
private final class FlowTopicItem: ChatHistoryStickItem {}

final class ChatLoomHistoryTierBFlowTests: XCTestCase {
    func testEdgeInsertionAcrossTheCollectionLimitPublishesTheEntireSnapshot() throws {
        var source = URL(fileURLWithPath: #filePath)
        for _ in 0..<3 { source.deleteLastPathComponent() }
        source.appendPathComponent("Sources/ChatUI/Loom/chat.history.list.loomb")
        let runtime = LoomRuntime(document: try Document(data: LoomScreenBuild.binary(at: source, profile: .telegram)), trust: .app)
        func row(_ key: Int) -> Value {
            .record(LoomRecord(["k": .int(key), "h": .double(40)]))
        }
        let original = (0..<(VM.collectionLimit - 1)).map(row)
        let inserted = [row(-2), row(-1)]
        runtime.set("rows", .list(original))
        _ = runtime.flush()

        let atLimit = [inserted[1]] + original
        XCTAssertEqual(ChatLoomHistoryList.publishRows(atLimit, to: runtime, updates: [.insert(at: 0, record: inserted[1])]), atLimit)
        XCTAssertEqual(runtime.value(of: "rows"), .list(atLimit))

        runtime.set("rows", .list(original))
        _ = runtime.flush()
        let expected = inserted + original
        let updates: [LoomListOp] = [.insert(at: 0, record: inserted[0]), .insert(at: 1, record: inserted[1])]
        XCTAssertEqual(ChatLoomHistoryList.publishRows(expected, to: runtime, updates: updates), expected)
        XCTAssertEqual(runtime.value(of: "rows"), .list(expected))
        _ = runtime.flush()
        XCTAssertEqual(runtime.lazyForEaches.first?.rowCount, expected.count)
    }

    private func rows(heights: [CGFloat], offset: CGFloat, viewport: CGFloat = 400, listTop: CGFloat = 0) -> ChatLoomHistoryRows {
        var offsets: [CGFloat] = []
        var y: CGFloat = 0
        for height in heights {
            offsets.append(y)
            y += height
        }
        return ChatLoomHistoryRows(offsets: offsets, heights: heights, listTop: listTop, scrollOffset: offset, viewportHeight: viewport, maxScrollOffset: max(0, listTop + y - viewport))
    }

    func testVisibleRowsAreNewestFirstTableIndexes() {
        let geometry = rows(heights: Array(repeating: 100, count: 10), offset: 600)
        XCTAssertEqual(geometry.visibleNewestRows(insetHeight: 0, topInset: 0), NSMakeRange(0, 4))
        let scrolled = rows(heights: Array(repeating: 100, count: 10), offset: 250)
        XCTAssertEqual(scrolled.visibleNewestRows(insetHeight: 0, topInset: 0), NSMakeRange(3, 5))
    }

    func testTheTopInsetHidesRowsUnderTheHeaderOnlyWithoutAnExtraInset() {
        let geometry = rows(heights: Array(repeating: 100, count: 10), offset: 200)
        XCTAssertEqual(geometry.visibleNewestRows(insetHeight: 0, topInset: 120), NSMakeRange(4, 3))
        XCTAssertEqual(geometry.visibleNewestRows(insetHeight: 1, topInset: 120), NSMakeRange(3, 6))
    }

    func testTouchingEdgesAreNotVisible() {
        let geometry = rows(heights: Array(repeating: 100, count: 10), offset: 300)
        XCTAssertEqual(geometry.visibleNewestRows(insetHeight: 0, topInset: 0), NSMakeRange(3, 4))
    }

    func testRowLookupByViewportY() {
        let geometry = rows(heights: [50, 150, 100, 100], offset: 0)
        XCTAssertEqual(geometry.newestIndex(atViewportY: 10), 3)
        XCTAssertEqual(geometry.newestIndex(atViewportY: 199), 2)
        XCTAssertEqual(geometry.newestIndex(atViewportY: 200), 1)
        XCTAssertNil(geometry.newestIndex(atViewportY: 450))
    }

    func testScrollToVisibleMovesTheLeastDistance() {
        let geometry = rows(heights: Array(repeating: 100, count: 10), offset: 300)
        XCTAssertNil(geometry.offsetRevealing(newest: 4, top: 0, bottom: 0))
        XCTAssertEqual(geometry.offsetRevealing(newest: 7, top: 0, bottom: 0), 200)
        XCTAssertEqual(geometry.offsetRevealing(newest: 2, top: 0, bottom: 0), 400)
        XCTAssertEqual(geometry.offsetRevealing(newest: 6, top: 40, bottom: 0), 260)
        XCTAssertEqual(geometry.offsetRevealing(newest: 0, top: 0, bottom: 0), 600)
    }

    func testATallRowIsRevealedFromItsTop() {
        let geometry = rows(heights: [100, 900, 100], offset: 0)
        XCTAssertEqual(geometry.offsetRevealing(newest: 1, top: 0, bottom: 0), 100)
    }

    private func headers(_ tops: [(row: Int, top: CGFloat)], height: CGFloat = 30) -> [ChatLoomStickyHeaderLayout.Header] {
        tops.map { .init(row: $0.row, id: AnyHashable($0.row), top: $0.top, height: height) }
    }

    func testAHeaderAboveTheInsetPinsUnderIt() {
        let layouts = ChatLoomStickyHeaderLayout.make(headers([(9, -200), (5, 300)]), bottom: 900, viewport: 400, inset: 50)
        XCTAssertEqual(layouts.map(\.row), [9, 5])
        XCTAssertEqual(layouts[0].y, 50)
        XCTAssertTrue(layouts[0].floating)
        XCTAssertEqual(layouts[1].y, 300)
        XCTAssertFalse(layouts[1].floating)
    }

    func testTheNextHeaderPushesThePinnedOneOff() {
        let layouts = ChatLoomStickyHeaderLayout.make(headers([(9, -200), (5, 60)]), bottom: 900, viewport: 400, inset: 50)
        XCTAssertEqual(layouts[0].y, 30)
        XCTAssertTrue(layouts[0].shown)
        let gone = ChatLoomStickyHeaderLayout.make(headers([(9, -200), (5, 20)]), bottom: 900, viewport: 400, inset: 50)
        XCTAssertEqual(gone[0].y, -10)
        XCTAssertTrue(gone[0].shown)
        XCTAssertEqual(gone[1].y, 50)
    }

    func testAtTheTopOfHistoryTheFirstHeaderStaysInTheList() {
        let layouts = ChatLoomStickyHeaderLayout.make(headers([(9, 80), (5, 500)]), bottom: 900, viewport: 400, inset: 50)
        XCTAssertEqual(layouts.count, 1)
        XCTAssertEqual(layouts[0].y, 80)
        XCTAssertFalse(layouts[0].floating)
    }

    func testTheLastSectionEndsAtTheListBottom() {
        let layouts = ChatLoomStickyHeaderLayout.make(headers([(3, -500)]), bottom: 60, viewport: 400, inset: 50)
        XCTAssertEqual(layouts[0].y, 30)
    }

    func testASecondaryHeaderYieldsToThePrimary() {
        let stacked = ChatLoomStickyHeaderLayout.stacked(primary: headers([(9, -300)]), secondary: headers([(7, -100)], height: 24), bottom: 900, viewport: 400, inset: 0)
        XCTAssertEqual(stacked.primary[0].y, 0)
        XCTAssertEqual(stacked.secondary[0].y, 30)
        XCTAssertEqual(stacked.secondary[0].offsetBy, AnyHashable(9))
    }

    func testScrollingThroughTwoDaysHandsTheHeaderOver() {
        let heights: [CGFloat] = [30, 500, 30, 500]
        var states: [[Int]] = []
        for offset in stride(from: CGFloat(0), through: 660, by: 110) {
            let geometry = rows(heights: heights, offset: offset)
            let tops = [3, 1].map { (row: $0, top: geometry.top(newest: $0)) }
            let layouts = ChatLoomStickyHeaderLayout.make(headers(tops), bottom: geometry.bottom, viewport: geometry.viewportHeight, inset: 0)
            states.append(layouts.filter { $0.shown && $0.floating }.map(\.row))
        }
        XCTAssertEqual(states.first, [])
        XCTAssertTrue(states.contains([3]))
        XCTAssertEqual(states.last, [1])
    }

    func testStickRowsAreFoundByClass() {
        let items: [HostedRowItem] = [HostedRowItem(.zero, stableId: 0), FlowStickItem(.zero), FlowTopicItem(.zero), HostedRowItem(.zero, stableId: 3), FlowStickItem(.zero)]
        XCTAssertEqual(ChatLoomStickyHeaderLayout.stickRows(in: items, of: FlowStickItem.self), [1, 4])
        XCTAssertEqual(ChatLoomStickyHeaderLayout.stickRows(in: items, of: FlowTopicItem.self), [2])
    }

    func testHeadersAreOrderedTopDownFromNewestFirstRows() {
        let geometry = rows(heights: [30, 100, 30, 100, 30], offset: 0)
        let items: [HostedRowItem] = (0 ..< 5).map { HostedRowItem(.zero, stableId: $0) }
        let result = ChatLoomStickyHeaderLayout.headers(rows: [0, 2, 4], items: items, geometry: geometry)
        XCTAssertEqual(result.map(\.row), [4, 2, 0])
        XCTAssertEqual(result.map(\.top), [0, 130, 260])
    }

    func testWindowedHeadersMatchAllHeadersAtSectionBoundaries() {
        let heights = (0..<300).map { $0.isMultiple(of: 7) ? CGFloat.zero : 30 }
        let items = heights.indices.map { HostedRowItem(.zero, stableId: $0) }
        for step in [1, 50] {
            let indices = Array(stride(from: 0, to: items.count, by: step))
            for offset in stride(from: CGFloat(-100), through: heights.reduce(0, +) + 100, by: 100) {
                let geometry = rows(heights: heights, offset: offset, viewport: 100, listTop: 20)
                let all = indices.reversed().map { row in
                    ChatLoomStickyHeaderLayout.Header(row: row, id: items[row].stableId, top: geometry.top(newest: row), height: geometry.height(newest: row))
                }
                let windowed = ChatLoomStickyHeaderLayout.headers(rows: indices, items: items, geometry: geometry)
                let near = ChatLoomStickyHeaderLayout.nearbyWindow(geometry)
                let expected = all.filter { near.contains($0.top) }
                XCTAssertEqual(windowed.filter { near.contains($0.top) }, expected)
                XCTAssertLessThanOrEqual(windowed.count, expected.count + 2)
                XCTAssertEqual(ChatLoomStickyHeaderLayout.make(windowed, bottom: geometry.bottom, viewport: 100, inset: 16),
                               ChatLoomStickyHeaderLayout.make(all, bottom: geometry.bottom, viewport: 100, inset: 16))
            }
        }
    }

    func testTheStickyContainerLetsStripHitsThrough() {
        let host = FlippedHostView(frame: NSMakeRect(0, 0, 300, 300))
        let container = ChatLoomStickyHeaderContainer(frame: NSMakeRect(0, 0, 300, 300))
        host.addSubview(container)
        let header = ChatHistoryStickView(frame: NSMakeRect(0, 0, 300, 30))
        let pill = NSView(frame: NSMakeRect(100, 5, 60, 20))
        header.addSubview(pill)
        container.addSubview(header)
        XCTAssertNil(container.hitTest(NSMakePoint(10, 10)))
        XCTAssertNil(container.hitTest(NSMakePoint(10, 200)))
        XCTAssertTrue(container.hitTest(NSMakePoint(120, 15)) === pill)
    }

    func testTheLegacyBottomOverscrollIsKeptWhileLoomSitsAtItsBottom() {
        let minimum: CGFloat = -50
        let pinned = ChatLoomHistoryModel.reportedY(distance: 0, minimum: minimum, current: -55)
        XCTAssertEqual(pinned, -55)
        let scrolled = ChatLoomHistoryModel.reportedY(distance: 30, minimum: minimum, current: pinned)
        XCTAssertEqual(scrolled, -20)
        let back = ChatLoomHistoryModel.reportedY(distance: 0, minimum: minimum, current: scrolled)
        XCTAssertEqual(back, -50)
    }

    func testAConstrainedPositionKeepsNoOverscroll() {
        XCTAssertEqual(ChatLoomHistoryModel.reportedY(distance: 0, minimum: -50, current: -50), -50)
        XCTAssertEqual(ChatLoomHistoryModel.reportedY(distance: 250, minimum: -50, current: 200), 200)
    }

    func testDocumentPointsMapToNewestRowsThroughTheViewport() {
        let geometry = rows(heights: Array(repeating: 100, count: 10), offset: 600)
        let originY: CGFloat = 0
        let viewport: CGFloat = 400
        func row(atDocumentY y: CGFloat) -> Int? {
            geometry.newestIndex(atViewportY: originY + viewport - y)
        }
        XCTAssertEqual(row(atDocumentY: 50), 0)
        XCTAssertEqual(row(atDocumentY: 150), 1)
        XCTAssertEqual(row(atDocumentY: 399), 3)
    }
}

private final class FlippedHostView: NSView {
    override var isFlipped: Bool { true }
}
