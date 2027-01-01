import InputDataUI
import LoomCore
import LoomUI
import XCTest
@testable import ChatListUI

final class MainConnectionPillTests: ChatListTestCase {
    private final class Account: TestAccountContext, LoomUIContextProviding {
        let loomUI = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }).onLoomView }
    }

    func testTheConnectionPillAsksForItsPlaceBeforeItIsDrawnAndPausesWhileAnotherWindowHasFocus() throws {
        let overlay = try XCTUnwrap(MainShellOverlay(context: Account(), id: "main.connecting", hitTarget: "connecting"))
        let view = try XCTUnwrap(overlay.view.subviews.compactMap { $0 as? any LoomPageView }.first)
        XCTAssertTrue(view.pausesWhenInactive)
        view.publish("status", .record(["state": "connecting"]))
        view.handleTaking("change", ["status"])
        XCTAssertTrue(overlay.metrics.isTruthy)
    }

    func testTheProgressStaysMountedWhileTheConnectionChanges() throws {
        let frame = CGRect(x: 0, y: 0, width: 340, height: 80)
        let chrome = try XCTUnwrap(LoomEmbeddedScreen(.bundled(id: "main.connecting", bundle: Bundle.module), environment: Account().loomUI, account: nil, frame: frame))
        let view = chrome.platformView, window = TestWindow.hosting(view)
        defer { window.close() }
        func progress(_ state: String?) -> (frame: CGRect, layer: LoomPlatformLayer?)? {
            view.publish("status", state.map { .record(["state": .string($0)]) } ?? .null)
            view.updateNow()
            return view.pageRect(id: "progress").map { ($0, view.attachmentLayer(id: "progress")) }
        }
        XCTAssertNil(view.pageRect(id: "progress"))
        XCTAssertNil(view.pageRect(id: "connecting"))
        let first = try XCTUnwrap(progress("connecting"))
        XCTAssertTrue(try XCTUnwrap(view.pageRect(id: "connecting")).contains(first.frame))
        XCTAssertEqual(first.layer?.opacity ?? 1, 1)
        XCTAssertTrue(try XCTUnwrap(progress("updating")).layer === first.layer)
        XCTAssertNil(progress(nil))
        XCTAssertNotNil(progress("connecting"))
    }
}
