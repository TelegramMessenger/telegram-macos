import XCTest
import WidgetRenderContract
#if canImport(CoreGraphics)
import CoreGraphics
#endif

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

    func testReversedSurfaceKeepsAtLeastOneVisiblePixel() {
        let visible = WidgetRemoteSurface(token: "1", rect: NSMakeRect(1, 3, -5, -3), active: true)
        let partial = WidgetRemoteSurface(token: "2", rect: NSMakeRect(0.5, 3, -5, -3), active: true)
        XCTAssertTrue(NSEqualRects(visible.rect, NSMakeRect(-4, 0, 5, 3)))
        XCTAssertEqual(WidgetRemoteSurface.bounded([partial, visible], within: CGSize(width: 10, height: 10)), [visible])
    }

    func testScrollRegionsKeepNativeRectangleEncoding() throws {
        struct NativeState: Codable {
            let hasSelection: Bool
            let horizontalScrollRegions: [CGRect]
            let verticalScrollRegions: [CGRect]
        }
        let frames = [NSMakeRect(1.25, -3.5, -15, 48), CGRect()]
        let native = NativeState(hasSelection: true, horizontalScrollRegions: frames, verticalScrollRegions: [])
        let state = WidgetRenderState(hasSelection: true, horizontalScrollRegions: frames)
        let json = try JSONDecoder().decode(NativeState.self, from: JSONEncoder().encode(state))
        let plist = try PropertyListDecoder().decode(NativeState.self, from: PropertyListEncoder().encode(state))
        for decoded in [json, plist] {
            XCTAssertTrue(decoded.horizontalScrollRegions.elementsEqual(frames, by: NSEqualRects))
            XCTAssertTrue(decoded.verticalScrollRegions.isEmpty)
        }
        XCTAssertEqual(try JSONDecoder().decode(WidgetRenderState.self, from: JSONEncoder().encode(native)), state)
        XCTAssertEqual(try PropertyListDecoder().decode(WidgetRenderState.self, from: PropertyListEncoder().encode(native)), state)
    }

    func testScrollRegionsRequireBothPairsAndIgnoreTrailingValues() throws {
        func decode(_ region: String) throws -> WidgetRenderState {
            let json = #"{"hasSelection":false,"horizontalScrollRegions":[],"verticalScrollRegions":[\#(region)]}"#
            return try JSONDecoder().decode(WidgetRenderState.self, from: Data(json.utf8))
        }
        for region in ["[[0],[1,2]]", "[[0,0],[1]]", "[0,0,1,2]", "[[1,2],[null,4]]"] {
            XCTAssertThrowsError(try decode(region))
        }
        XCTAssertEqual(try decode("[[0,0,3],[1,2,4],[5,6]]"), try decode("[[0,0],[1,2]]"))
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
