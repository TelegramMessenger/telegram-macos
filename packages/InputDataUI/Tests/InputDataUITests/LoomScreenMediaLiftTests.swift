import Foundation
import XCTest
import InputDataUI
import LoomCompiler
import LoomCore
import LoomUI

final class LoomScreenMediaLiftTests: XCTestCase {
    private func loadedView(meta: String) throws -> LoomView {
        UITestBootstrap.install()
        let document = try LoomCompiler.compile(meta + "\nstate title = \"x\"\nText(title)")
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let screen = try LoomScreenController(.binary(document.encoded()), environment: environment)
        screen.loadViewIfNeeded(CGRect(x: 0, y: 0, width: 300, height: 400))
        return try XCTUnwrap(screen.loomView)
    }

    func testTheDocumentTurnsOnContentOverHostedMedia() throws {
        let view = try loadedView(meta: "meta liftsContentOverMedia = true")
        XCTAssertTrue(view.mediaFollowsScroll)
        XCTAssertTrue(view.liftsContentOverMedia)
    }

    func testScreensStayOffWithoutTheKey() throws {
        let view = try loadedView(meta: "")
        XCTAssertFalse(view.mediaFollowsScroll)
        XCTAssertFalse(view.liftsContentOverMedia)
    }
}
