#if os(Linux) || os(Windows)
@testable import ClientApp
import Foundation
import LoomCore
import LoomSignalBridge
import LoomUI
import XCTest

final class ClientWindowTests: XCTestCase {
    private final class Presenter: LoomWindowPresenter {
        var steps: [String] = []
        func present(_ window: LoomPresentedWindow) { steps.append("show \(window.name)") }
        func withdraw(_ window: LoomPresentedWindow) { steps.append("hide \(window.name)") }
        func place(_ window: LoomPresentedWindow, _ frame: CGRect) { steps.append("place \(window.name) \(Int(frame.minX)) \(Int(frame.minY)) \(Int(frame.width)) \(Int(frame.height))") }
        func setFullScreen(_ window: LoomPresentedWindow, _ full: Bool) { steps.append("full \(window.name) \(full)") }
        func setTitle(_ window: LoomPresentedWindow, _ title: String) { steps.append("title \(title)") }
    }

    private let presenter = Presenter(), main = PortableWindow(size: CGSize(width: 400, height: 300))

    override func setUp() {
        LoomPresentedWindow.presenter = presenter
        main.name = "main"
    }

    func testAPopupTakesNoKeysUntilItBecomesMainAndGivesThemBack() throws {
        let popup = Hosts.current.popupWindow(CGRect(x: 10, y: 20, width: 100, height: 50))
        XCTAssertFalse(popup.isVisible || popup.isKeyWindow)
        popup.show(below: main)
        XCTAssertTrue(popup.isVisible && !popup.isKeyWindow && !popup.canBecomeKey)
        popup.takeMain()
        XCTAssertTrue(popup.isKeyWindow)
        main.isKeyWindow = false
        popup.leave(restoring: nil)
        XCTAssertTrue(main.isKeyWindow && !popup.isVisible && !popup.isKeyWindow)
        XCTAssertEqual(presenter.steps, ["show Window", "show Window", "hide Window", "show main"])
    }

    func testAnOverlayFollowsItsWindow() throws {
        let overlay = try XCTUnwrap(Hosts.current.overlayWindow(over: main, margin: 5))
        XCTAssertFalse(overlay.isAttached)
        overlay.attach()
        XCTAssertTrue(overlay.isAttached && !overlay.isKeyWindow)
        main.setFrame(CGRect(x: 30, y: 40, width: 500, height: 300), display: true)
        overlay.followHost()
        XCTAssertEqual(overlay.frame, CGRect(x: 25, y: 35, width: 510, height: 310))
        overlay.detach()
        XCTAssertFalse(overlay.isAttached)
    }

    func testAWindowAsksBeforeItCloses() {
        let window = Hosts.current.documentWindow(name: "log", title: "Log", size: CGSize(width: 200, height: 100), minimum: CGSize(width: 50, height: 50))
        var closed = 0
        window.onCloseModals { _ in closed += 1 }
        window.closeInterceptor = { true }
        window.close()
        XCTAssertEqual(closed, 0)
        window.closeInterceptor = nil
        window.close()
        XCTAssertEqual(closed, 1)
        XCTAssertEqual(presenter.steps, ["title Log", "hide log"])
    }
}
#endif
