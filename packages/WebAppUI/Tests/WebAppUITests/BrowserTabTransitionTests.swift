import LoomAppKit
import XCTest
@testable import WebAppUI

final class BrowserTabTransitionTests: XCTestCase {
    private typealias Snapshot = WebappBrowserSession.Snapshot

    private func open(_ names: String...) -> Snapshot { names.reduce(Snapshot()) { add($1, to: $0).0 } }

    private func add(_ name: String, to state: Snapshot, external: WebpageModalState? = nil) -> (Snapshot, BrowserTabData?) {
        state.withNewTab(.tonsite(url: name), unique: .url(name), external: external)
    }

    private func describe(_ state: Snapshot) -> String {
        state.tabs.map { tab in
            guard case let .url(name) = tab.unique else { return "?" }
            return "\(tab.index)\(name)\(tab.selected ? "*" : "")"
        }.joined(separator: " ")
    }

    func testANewTabIsAddedAtTheEndAndSelected() {
        XCTAssertNil(Snapshot().selected)
        let (state, added) = add("b", to: open("a"), external: WebpageModalState(title: "B"))
        XCTAssertEqual(describe(state), "0a 1b*")
        XCTAssertEqual(added, state.selected)
        XCTAssertEqual(state.selected?.external?.title, "B")
    }

    func testOpeningATabAgainOnlySelectsIt() {
        let (state, added) = add("a", to: open("a", "b", "c"))
        XCTAssertNil(added)
        XCTAssertEqual(describe(state), "0a* 1b 2c")
    }

    func testATabIsSelectedByItselfOrByItsNumber() {
        var state = open("a", "b", "c")
        state.select(.url("b"))
        XCTAssertEqual(describe(state), "0a 1b* 2c")
        state.select(index: 0)
        XCTAssertEqual(describe(state), "0a* 1b 2c")
        for index in [-1, 3] { state.select(index: index) }
        XCTAssertEqual(describe(state), "0a* 1b 2c")
        state.select(.url("gone"))
        XCTAssertNil(state.selected)
    }

    func testClosingSelectsTheNextTabOrTheLastOne() {
        for (selected, closed, expected) in [("a", "a", "0b* 1c"), ("b", "b", "0a 1c*"), ("c", "c", "0a 1b*"), ("a", "c", "0a* 1b"), ("c", "a", "0b 1c*"), ("b", "gone", "0a 1b* 2c")] {
            var state = open("a", "b", "c")
            state.select(.url(selected))
            state.pageReadyIds = ["t1", "t2"]
            state.close(.url(closed), id: "t1")
            XCTAssertEqual(describe(state), expected, "\(closed) closed while \(selected) was selected")
            XCTAssertEqual(state.pageReadyIds, ["t2"])
        }
        var last = open("a")
        last.close(.url("a"), id: "t1")
        XCTAssertEqual(last.tabs, [])
        XCTAssertNil(last.selected)
    }

    func testLoadingAndPageStateBelongToOneTab() {
        var state = open("a", "b")
        state.setLoading(.url("b"), .loading)
        XCTAssertEqual(state.tabs.map(\.loadingState), [.none, .loading])
        state.setLoading(.url("b"), .error(.generic))
        XCTAssertEqual(state.tabs.map(\.loadingState), [.none, .error(.generic)])
        state.setExternal(.url("b"), WebpageModalState(title: "B"))
        XCTAssertEqual(state.tabs.map { $0.external?.title }, [nil, "B"])
        let before = state
        state.setLoading(.url("gone"), .loading)
        state.setExternal(.url("gone"), WebpageModalState(title: "C"))
        XCTAssertEqual(state, before)
    }

    func testANewFaviconIsCountedOnce() throws {
        let icon = try XCTUnwrap(PlatformImage.empty.cgImage)
        var state = open("a")
        for _ in 0 ..< 2 { state.setExternal(.url("a"), WebpageModalState(favicon: icon)) }
        XCTAssertEqual(state.faviconVersion, 1)
        state.setExternal(.url("a"), WebpageModalState())
        XCTAssertEqual(state.faviconVersion, 2)
    }
}
