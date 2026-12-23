import XCTest
import WidgetRenderContract

final class WidgetRemoteMessagesTests: XCTestCase {
    func testSurfacePlacementsFromTheServiceAreBounded() {
        let size = CGSize(width: 320, height: 300)
        var list = (0 ..< 20).map { WidgetRemoteSurface(token: String($0 + 1), rect: CGRect(x: 0, y: 0, width: 10, height: 10), active: true) }
        list.insert(WidgetRemoteSurface(token: "../x", rect: CGRect(x: 0, y: 0, width: 10, height: 10), active: true), at: 0)
        list.insert(WidgetRemoteSurface(token: "99", rect: CGRect(x: 0, y: 0, width: 100_000, height: 10), active: true), at: 0)
        list.insert(WidgetRemoteSurface(token: "98", rect: CGRect(x: 5000, y: 0, width: 10, height: 10), active: true), at: 0)
        list.insert(WidgetRemoteSurface(token: "97", rect: CGRect(x: CGFloat.nan, y: 0, width: 10, height: 10), active: true), at: 0)
        let bounded = WidgetRemoteSurface.bounded(list, within: size)
        XCTAssertEqual(bounded.map { $0.token }, (1 ... WidgetRenderLimits.maxSurfaces).map(String.init))
    }

    func testSelectionAndScrollRegionsAreBounded() {
        var state = WidgetRenderState(selectedText: String(repeating: "a", count: WidgetRenderLimits.maxSelectedText + 10), horizontalScrollRegions: Array(repeating: CGRect(x: 0, y: 0, width: 1, height: 1), count: 1000))
        state = state.bounded
        XCTAssertEqual(state.selectedText?.utf8.count, WidgetRenderLimits.maxSelectedText)
        XCTAssertEqual(state.horizontalScrollRegions.count, WidgetRenderLimits.maxRegions)
    }

    func testSelectionStopsAtTheLastCompleteScalarWithinItsByteLimit() {
        let prefix = String(repeating: "a", count: WidgetRenderLimits.maxSelectedText - 1)
        let state = WidgetRenderState(selectedText: prefix + "🎁").bounded
        XCTAssertEqual(state.selectedText, prefix)
        XCTAssertEqual(state.bounded, state)
        XCTAssertEqual(WidgetRenderLimits.boundedText("é🎁!", bytes: 6), "é🎁")
    }

    func testOnlyAnEnabledOptionCanBeChosenFromABoundedMenu() throws {
        let menu = WidgetRemoteMenu(items: [
            .init(kind: .header, title: "Header", enabled: true, selected: false),
            .init(kind: .option, title: "A\u{202E}B", enabled: true, selected: false),
            .init(kind: .option, title: "C", enabled: false, selected: false)
        ], x: 8, top: -1, width: 4, height: 5)
        let bounded = try XCTUnwrap(menu.bounded(within: CGSize(width: 10, height: 10)))
        XCTAssertEqual(bounded.width, 2)
        XCTAssertEqual(bounded.top, 0)
        XCTAssertEqual(bounded.items[1].title, "AB")
        XCTAssertEqual((-1 ... 3).filter(bounded.accepts), [1])
    }
}
