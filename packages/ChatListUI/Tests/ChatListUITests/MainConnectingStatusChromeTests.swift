import InputDataUI
import LoomCore
import LoomUI
import XCTest
@testable import ChatListUI

final class MainConnectionPillTests: XCTestCase {
    private final class Account: TestAccountContext, LoomUIContextProviding {
        let loomUI = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
    }

    func testTheConnectionPillAsksForItsPlaceBeforeItIsDrawnAndPausesWhileAnotherWindowHasFocus() throws {
        TestTheme.scaledOnce
        let overlay = try XCTUnwrap(MainShellOverlay(context: Account(), id: "main.connecting", hitTarget: "connecting"))
        let view = try XCTUnwrap(overlay.view.subviews.compactMap { $0 as? LoomView }.first)
        XCTAssertTrue(view.pausesWhenInactive)
        view.performPresentationUpdate {
            view.publish("status", .record(["state": "connecting"]))
            view.handle("change", ["status"])
            XCTAssertTrue(overlay.metrics.isTruthy)
        }
    }

    func testTheProgressStaysMountedWhileTheConnectionChanges() throws {
        TestTheme.scaledOnce
        let frame = CGRect(x: 0, y: 0, width: 340, height: 80)
        let chrome = try XCTUnwrap(LoomEmbeddedScreen(.bundled(id: "main.connecting", bundle: Bundle.module), environment: Account().loomUI, account: nil, frame: frame))
        let view = chrome.view, window = TestWindow.hosting(view)
        defer { window.close() }
        func progress(_ state: String?) -> Element? {
            view.publish("status", state.map { .record(["state": .string($0)]) } ?? .null)
            view.updateNow()
            return view.element(id: "progress")
        }
        XCTAssertNil(view.element(id: "progress"))
        XCTAssertNil(view.element(id: "connecting"))
        let first = try XCTUnwrap(progress("connecting"))
        let pill = try XCTUnwrap(view.element(id: "connecting"))
        XCTAssertTrue(view.element(id: "progress", within: pill) === first)
        XCTAssertEqual(first.style.opacity, 1)
        XCTAssertTrue(progress("updating") === first)
        XCTAssertNil(progress(nil))
        XCTAssertNotNil(progress("connecting"))
    }
}
