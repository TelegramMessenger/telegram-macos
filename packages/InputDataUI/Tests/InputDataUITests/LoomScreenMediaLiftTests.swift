import Foundation
import XCTest
import InputDataUI
import LoomCompiler
import LoomCore
import LoomUI

final class LoomScreenMediaLiftTests: XCTestCase {
    private func loadedView(meta: String) throws -> any LoomPageView {
        UITestBootstrap.install()
        let source = meta + "\nstate title = \"x\"\nText(title)"
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let screen = try LoomScreenController(.screen(id: "test.lift", bundled: source), environment: environment)
        screen.loadViewIfNeeded(CGRect(x: 0, y: 0, width: 300, height: 400))
        return try XCTUnwrap(screen.platformView)
    }

    func testTheDocumentTurnsOnContentOverHostedMedia() throws {
        let view = try loadedView(meta: "meta liftsContentOverMedia = true")
        #if !os(macOS) || LOOM_PORTABLE
        XCTAssertTrue((view as! LoomView).mediaFollowsScroll)
        #endif
        XCTAssertTrue(view.liftsContentOverMedia)
    }

    func testScreensStayOffWithoutTheKey() throws {
        let view = try loadedView(meta: "")
        #if !os(macOS) || LOOM_PORTABLE
        XCTAssertFalse((view as! LoomView).mediaFollowsScroll)
        #endif
        XCTAssertFalse(view.liftsContentOverMedia)
    }
}
