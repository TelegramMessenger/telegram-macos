import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class LoadMoreTests: WindowTestCase {
    static func source(threshold: Int = 300, sticky: Bool = false, vstack: Bool = false) -> String {
        let row = sticky
            ? "Rect().frame(height: 40).fillWidth().sticky(i % 10 == 0)"
            : "Rect().frame(height: 40).fillWidth()"
        let list = vstack
            ? "VStack(spacing: 0) { for i in range(0, rows) key i { \(row) } }"
            : "List(spacing: 0) { for i in range(0, rows) key i { \(row) } }"
        return """
        state rows = 50
        state hasMore = true
        state loading = false
        state calls = 0
        state lastId = ""
        on loadMore(id) {
            calls = calls + 1
            lastId = id
        }
        ScrollView {
            \(list).loadMore(id: "items", threshold: \(threshold), hasMore: hasMore, loading: loading, token: rows)
        }.id("scroll")
        """
    }

    private func makeView(_ source: String) throws -> LoomView {
        try mountTestView(testView(source, 400, 400, context: plainContext()), windows: &windows)
    }

    private func calls(_ view: LoomView) -> Int { Int(view.value(of: "calls")?.asDouble ?? -1) }

    private func scrollToEnd(_ view: LoomView, leaving remaining: CGFloat) throws {
        let scroll = try XCTUnwrap(view.element(id: "scroll"))
        let target = scroll.contentSize.height - scroll.contentInsetBottom - scroll.frame.height - remaining
        view.scroll(scroll, by: target - scroll.scrollOffset.y)
        view.updateNow()
    }

    private func checkPaging(_ source: String) throws {
        let view = try makeView(source)
        XCTAssertEqual(calls(view), 0)
        try scrollToEnd(view, leaving: 600)
        XCTAssertEqual(calls(view), 0, "no trigger outside the threshold")
        try scrollToEnd(view, leaving: 250)
        XCTAssertEqual(calls(view), 1, "fires inside the threshold")
        XCTAssertEqual(view.value(of: "lastId"), .string("items"))
        try scrollToEnd(view, leaving: 100)
        try scrollToEnd(view, leaving: 0)
        XCTAssertEqual(calls(view), 1, "single flight while the page is pending")
        view.setAndUpdate("rows", .int(100))
        XCTAssertEqual(calls(view), 1, "the landed page pushed the end away")
        try scrollToEnd(view, leaving: 100)
        XCTAssertEqual(calls(view), 2, "re-armed after the page landed")
        view.set("hasMore", .bool(false))
        view.setAndUpdate("rows", .int(150))
        try scrollToEnd(view, leaving: 0)
        XCTAssertEqual(calls(view), 2, "nothing past the last page")
    }

    func testLazyList() throws { try checkPaging(Self.source()) }

    func testRealizingOrdinaryRowsKeepsTheListTarget() throws {
        let view = try makeView(Self.source())
        if view.showsRustRows {
            XCTAssertNil(view.renderedRows().first { $0.index == 40 })
            try scrollToEnd(view, leaving: 360)
            XCTAssertEqual(view.renderedRows().first { $0.index == 40 }?.key, .int(40))
        } else {
            let list = try XCTUnwrap(view.pageLists.first)
            XCTAssertNil(list.lazyRows?[40])
            XCTAssertNotNil(view.runtime.realize(list, row: 40))
        }
        view.updateNow()
        XCTAssertEqual(calls(view), 0)
        try scrollToEnd(view, leaving: 0)
        XCTAssertEqual(calls(view), 1)
    }

    func testCachedTargetsFollowConditionalScrollsAndReusePropertyUpdates() throws {
        let view = try makeView("""
        state shown = false
        state loading = true
        state calls = 0
        on loadMore(id) { calls = calls + 1 }
        VStack {
            if shown {
                ScrollView { Text("short").loadMore(id: "page", hasMore: true, loading: loading, token: 0).id("target") }.id("first")
            }
            ScrollView { Text("other") }.id("second")
        }
        """)
        XCTAssertTrue(view.firstScroll() === view.element(id: "second"))
        view.setAndUpdate("shown", .bool(true))
        let scroll = try XCTUnwrap(view.firstScroll())
        XCTAssertTrue(scroll === view.element(id: "first"))
        XCTAssertEqual(calls(view), 0)
        view.setAndUpdate("loading", .bool(false))
        XCTAssertEqual(calls(view), 1)
        view.setAndUpdate("shown", .bool(false))
        XCTAssertTrue(view.firstScroll() === view.element(id: "second"))
        XCTAssertEqual(calls(view), 1)
    }
    func testVStack() throws { try checkPaging(Self.source(vstack: true)) }
    func testStickySections() throws { try checkPaging(Self.source(sticky: true)) }

    func testShortContentFiresOnFirstUpdate() throws {
        let view = try makeView(Self.source().replacingOccurrences(of: "state rows = 50", with: "state rows = 2"))
        XCTAssertEqual(calls(view), 1)
        view.updateNow()
        XCTAssertEqual(calls(view), 1)
    }

    func testLoadingEndReArmsWithoutTokenChange() throws {
        let view = try makeView(Self.source())
        try scrollToEnd(view, leaving: 0)
        XCTAssertEqual(calls(view), 1)
        view.setAndUpdate("loading", .bool(true))
        view.setAndUpdate("loading", .bool(false))
        XCTAssertEqual(calls(view), 2)
    }

    func testGate() throws {
        let view = try makeView(Self.source(threshold: 100))
        try scrollToEnd(view, leaving: 101)
        XCTAssertEqual(calls(view), 0)
        try scrollToEnd(view, leaving: 100)
        XCTAssertEqual(calls(view), 1)
        try scrollToEnd(view, leaving: 0)
        XCTAssertEqual(calls(view), 1)
        view.setAndUpdate("rows", .int(51))
        XCTAssertEqual(calls(view), 2)
        view.set("hasMore", .bool(false))
        view.setAndUpdate("rows", .int(52))
        XCTAssertEqual(calls(view), 2)
    }

    func testRejectsUnknownLabel() {
        XCTAssertThrowsError(try LoomCompiler.compile("ScrollView { VStack {}.loadMore(direction: \"start\") }", prelude: LoomPrelude.telegram))
    }
}
