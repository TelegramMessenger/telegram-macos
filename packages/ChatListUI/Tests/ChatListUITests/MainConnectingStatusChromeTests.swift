import InputDataUI
import LoomCore
import LoomUI
import XCTest
@testable import ChatListUI

final class MainConnectionPillTests: XCTestCase {
    func testTheProgressStaysMountedWhileTheConnectionChanges() throws {
        UITestBootstrap.install()
        let environment = LoomUIEnvironment {
            LoomUIContext(theme: .light, localize: { $0 })
        }
        let frame = CGRect(x: 0, y: 0, width: 340, height: 80)
        let chrome = try XCTUnwrap(LoomEmbeddedScreen(.bundled(id: "main.connecting", bundle: Bundle.module), environment: environment, account: nil, frame: frame))
        let view = chrome.view, window = TestWindow.hosting(view)
        defer { window.close() }
        XCTAssertNil(view.element(id: "progress"))
        XCTAssertNil(view.element(id: "connecting"))

        view.publish("status", .record(["state": .string("connecting")]))
        view.updateNow()
        let pill = try XCTUnwrap(view.element(id: "connecting"))
        let progress = try XCTUnwrap(view.element(id: "progress", within: pill))
        XCTAssertEqual(progress.style.opacity, 1)

        view.publish("status", .record(["state": .string("updating")]))
        view.updateNow()
        XCTAssertTrue(view.element(id: "progress") === progress)

        view.publish("status", .null)
        view.updateNow()
        XCTAssertNil(view.element(id: "progress"))

        view.publish("status", .record(["state": .string("connecting")]))
        view.updateNow()
        XCTAssertNotNil(view.element(id: "progress"))
    }
}
