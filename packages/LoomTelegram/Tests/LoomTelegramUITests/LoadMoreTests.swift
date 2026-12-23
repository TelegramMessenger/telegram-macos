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
        let doc = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        let context = LoomUIContext(theme: .light, localize: { $0 })
        let view = LoomView(document: try Document(data: doc.encoded()), context: context, frame: CGRect(x: 0, y: 0, width: 400, height: 400))
        return mountTestView(view, windows: &windows)
    }

    private func calls(_ view: LoomView) -> Int { Int(view.runtime.value(of: "calls")?.asDouble ?? -1) }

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
        XCTAssertEqual(view.runtime.value(of: "lastId"), .string("items"))
        try scrollToEnd(view, leaving: 100)
        try scrollToEnd(view, leaving: 0)
        XCTAssertEqual(calls(view), 1, "single flight while the page is pending")
        view.runtime.set("rows", .int(100))
        view.updateNow()
        XCTAssertEqual(calls(view), 1, "the landed page pushed the end away")
        try scrollToEnd(view, leaving: 100)
        XCTAssertEqual(calls(view), 2, "re-armed after the page landed")
        view.runtime.set("hasMore", .bool(false))
        view.runtime.set("rows", .int(150))
        view.updateNow()
        try scrollToEnd(view, leaving: 0)
        XCTAssertEqual(calls(view), 2, "nothing past the last page")
    }

    func testLazyList() throws { try checkPaging(Self.source()) }

    func testRealizingOrdinaryRowsKeepsTheListTarget() throws {
        let view = try makeView(Self.source())
        let generation = view.runtime.scrollTargetGeneration
        let list = try XCTUnwrap(view.runtime.lazyForEaches.first)
        XCTAssertNil(list.lazyRows?[40])
        XCTAssertNotNil(view.runtime.realize(list, row: 40))
        view.updateNow()
        XCTAssertEqual(view.runtime.scrollTargetGeneration, generation)
        XCTAssertTrue(view.runtime.lazyForEaches.first === list)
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
        XCTAssertNil(view.element(id: "target"))
        let hidden = view.runtime.scrollTargetGeneration
        view.runtime.set("shown", .bool(true))
        view.updateNow()
        let scroll = try XCTUnwrap(view.firstScroll())
        let target = try XCTUnwrap(view.element(id: "target", within: scroll))
        let shown = view.runtime.scrollTargetGeneration
        XCTAssertNotEqual(shown, hidden)
        XCTAssertTrue(scroll === view.element(id: "first"))
        XCTAssertEqual(calls(view), 0)
        view.runtime.set("loading", .bool(false))
        view.updateNow()
        XCTAssertEqual(view.runtime.scrollTargetGeneration, shown)
        XCTAssertTrue(view.element(id: "target") === target)
        XCTAssertEqual(calls(view), 1)
        view.runtime.set("shown", .bool(false))
        view.updateNow()
        XCTAssertTrue(view.firstScroll() === view.element(id: "second"))
        XCTAssertNotEqual(view.runtime.scrollTargetGeneration, shown)
        XCTAssertNil(view.element(id: "target"))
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
        view.runtime.set("loading", .bool(true))
        view.updateNow()
        view.runtime.set("loading", .bool(false))
        view.updateNow()
        XCTAssertEqual(calls(view), 2)
    }

    func testGate() {
        var gate = LoomLoadMoreGate()
        let page = LoomLoadMore(id: "a", threshold: 100, token: .int(1))
        XCTAssertFalse(gate.fire(page, remaining: 101))
        XCTAssertTrue(gate.fire(page, remaining: 100))
        XCTAssertFalse(gate.fire(page, remaining: 0))
        XCTAssertTrue(gate.fire(LoomLoadMore(id: "a", threshold: 100, token: .int(2)), remaining: 0))
        XCTAssertFalse(gate.fire(LoomLoadMore(id: "a", threshold: 100, hasMore: false, token: .int(3)), remaining: 0))
    }

    func testRejectsUnknownLabel() {
        XCTAssertThrowsError(try LoomCompiler.compile("ScrollView { VStack {}.loadMore(direction: \"start\") }", prelude: LoomPrelude.telegram))
    }
}
