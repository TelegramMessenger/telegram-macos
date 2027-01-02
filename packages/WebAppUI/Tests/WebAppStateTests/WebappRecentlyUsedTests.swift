import XCTest
import TelegramCore
@testable import WebAppState

final class WebappRecentlyUsedTests: XCTestCase {
    private func recent(_ url: String) -> WebappRecentlyUsed {
        return WebappRecentlyUsed(tabdata: BrowserTabData(index: 0, unique: .url(url), data: .tonsite(url: url), selected: false))
    }

    func testReorderingRecentAppsIsAStateChange() {
        let a = recent("a"), b = recent("b")
        XCTAssertNotEqual([a, b], [b, a])
    }

    func testClosingABackgroundTabKeepsTheSelectedTab() {
        var state = BrowserTabList(tabs: ["a", "b", "c"].enumerated().map {
            BrowserTabData(index: $0.offset, unique: .url($0.element), data: .tonsite(url: $0.element), selected: $0.element == "c")
        })
        state.close(.url("a"), id: "t1")
        XCTAssertEqual(state.selected?.unique, .url("c"))
        state.close(.url("c"), id: "t3")
        XCTAssertEqual(state.selected?.unique, .url("b"))
    }

    func testReplacingAnAppWithFreshDataIsAStateChange() {
        let a = recent("a")
        XCTAssertNotEqual([a], [WebappRecentlyUsed(tabdata: a.tabdata)])
    }

    func testUnchangedStateIsDeduplicated() {
        let a = recent("a"), b = recent("b")
        XCTAssertEqual([a, b], [a, b])
    }
}
