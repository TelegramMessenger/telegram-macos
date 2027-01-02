import Foundation
import InputDataUI
import XCTest
@testable import LoomCore
import LoomUI
@testable import ChatListUI

final class PeerListOverlayTests: XCTestCase {
    private func overlay(_ name: String) throws -> any LoomPageView {
        let document = try LoomScreenSource.bundled(id: name, bundle: .module).bundledDocument()
        let view = LoomPlatformView.openPage(document: document, frame: CGRect(x: 0, y: 0, width: 320, height: 400), trust: .app, rendersInitially: false)
        view.passesThroughUnpainted = true
        view.backgroundToken = "clear"
        view.userInterfaceLayoutDirection = .leftToRight
        return view
    }

    func testHeaderPassesThroughWindowDragSearchSeparatorAndChatRows() throws {
        let view = try overlay("chatlist.header")
        view.runtime.handle("configure", [.record(["mode": "plain", "search": false, "servers": true, "apps": true, "skin": true])])
        view.runtime.set("metrics", .record([
            "width": 320, "height": 400, "buttons": 72, "sidebar": 0, "header": 72, "left": 72, "scale": 2
        ]))
        view.runtime.set("bottom", .record(["button": [246, 262, 64, 64]]))
        view.updateNow()
        for (x, y) in [(20, 25), (149, 24), (80, 65), (100, 89), (120, 220)] {
            XCTAssertFalse(view.takesClick(at: CGPoint(x: x, y: y)), "unexpected hit at \(x), \(y)")
        }
        for (x, y) in [(15, 60), (250, 20), (290, 20), (290, 60), (250, 268), (278, 294)] {
            XCTAssertTrue(view.takesClick(at: CGPoint(x: x, y: y)), "missing hit at \(x), \(y)")
        }
        let top = try XCTUnwrap(view.hitID(at: CGPoint(x: 278, y: 294)) { _ in true })
        XCTAssertTrue(top == "scroll-up" && view.runtime.request(["wheelBlocked", 278, 294, false, .null, 0], observing: true)?.firstFlag == false)
        view.userInterfaceLayoutDirection = .rightToLeft
        view.updateNow()
        XCTAssertTrue(view.takesClick(at: CGPoint(x: 20, y: 25)))
        XCTAssertTrue(view.takesClick(at: CGPoint(x: 35, y: 298)))
        XCTAssertFalse(view.takesClick(at: CGPoint(x: 70, y: 65)))
        XCTAssertFalse(view.takesClick(at: CGPoint(x: 278, y: 294)))
        view.runtime.handle("configure", [.record(["mode": "plain", "search": true])])
        view.updateNow()
        let searchingTop = try XCTUnwrap(view.hitID(at: CGPoint(x: 35, y: 298)) { _ in true })
        XCTAssertTrue(searchingTop == "scroll-up" && view.runtime.request(["wheelBlocked", 35, 298, false, .null, 0], observing: true)?.firstFlag == true)
    }

    func testForumSeparatorDoesNotInterceptRows() throws {
        let view = try overlay("chatlist.header")
        view.runtime.handle("configure", [.record(["mode": "forum", "full": false])])
        view.runtime.set("metrics", .record([
            "width": 320, "height": 400, "buttons": 0, "sidebar": 0, "header": 0, "left": 0, "scale": 2
        ]))
        view.updateNow()
        XCTAssertFalse(view.takesClick(at: CGPoint(x: 0.5, y: 200)))
    }

    func testSearchFadeSurvivesFoldingTheListIntoPagesAndBack() throws {
        TestTheme.scaledOnce
        let host = PeerListPane()
        let page = try XCTUnwrap(LoomScreens.controller("chatlist.pane", environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }, state: ["contacts": false, "navigation": .null], native: ["pane": host]) as? LoomScreenController)
        page.loadViewIfNeeded(CGRect(x: 0, y: 0, width: 320, height: 400))
        let root = try XCTUnwrap(page.platformView)
        let list = try overlay("chatlist.header")
        host.listOverlay = LoomHostedControl(list, opacity: true)
        page.handle("metrics", [90, 400, 90])
        let search = try overlay("chatlist.header")
        host.presentSearch(LoomHostedControl(search, opacity: true), animated: true)
        root.updateNow()
        XCTAssertTrue(list.isDescendant(of: root))
        let pages = try overlay("chatlist.header")
        pages.addSubview(list)
        host.listOverlay = LoomHostedControl(pages, opacity: true)
        root.updateNow()
        XCTAssertTrue(list.superview === pages && list.layer?.opacity == 1)
        XCTAssertTrue(pages.isDescendant(of: root))
        XCTAssertEqual(page.currentState["opacity"], .int(0))
        host.listOverlay = LoomHostedControl(list, opacity: true)
        host.closeSearch(animated: false)
        root.updateNow()
        XCTAssertNil(pages.superview)
        XCTAssertTrue(list.isDescendant(of: root))
        XCTAssertEqual(page.currentState["opacity"], .int(1))
    }

    func testDockReleasesHitsDuringDismissal() throws {
        let view = try overlay("chatlist.dock")
        view.updateNow()
        view.handle("place", [.record([
            "showDownloads": true, "showUndo": true, "downloads": [20, 208, 280, 30], "downloadsExit": [20, 300, 280, 30],
            "undo": [12, 152, 296, 44], "undoExit": [12, 300, 296, 44]
        ]), 0.2])
        RunLoop.main.run(until: Date().addingTimeInterval(0.5)); view.updateNow()
        XCTAssertTrue(view.takesClick(at: CGPoint(x: 125, y: 220)))
        XCTAssertTrue(view.takesClick(at: CGPoint(x: 270, y: 180)))
        XCTAssertFalse(view.takesClick(at: CGPoint(x: 30, y: 115)))
        XCTAssertFalse(view.takesClick(at: CGPoint(x: 40, y: 240)))
        XCTAssertFalse(view.takesClick(at: CGPoint(x: 120, y: 300)))
        view.handle("place", [.record(["showDownloads": false, "showUndo": false]), 0.2])
        XCTAssertFalse(view.takesClick(at: CGPoint(x: 270, y: 180)))
        XCTAssertFalse(view.takesClick(at: CGPoint(x: 125, y: 220)))
    }
}
