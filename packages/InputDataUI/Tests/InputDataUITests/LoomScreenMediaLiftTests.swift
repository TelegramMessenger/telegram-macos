import Foundation
import XCTest
import InputDataUI
import LoomCore
import LoomUI

final class LoomScreenMediaLiftTests: XCTestCase {
    private func loadedView(meta: LoomRecord) throws -> LoomView {
        UITestBootstrap.install()
        let document = Document(
            state: [StateSlot(name: "title", initial: .string("x"))],
            exprs: [Expr(code: [.slot(0)])],
            nodes: [Node(kind: .text, props: [Prop(.text, .expr(0))])],
            meta: meta
        )
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let screen = try LoomScreenController(.binary(document.encoded()), environment: environment)
        screen.loadViewIfNeeded(CGRect(x: 0, y: 0, width: 300, height: 400))
        return try XCTUnwrap(screen.loomView)
    }

    func testTheDocumentTurnsOnContentOverHostedMedia() throws {
        let view = try loadedView(meta: ["liftsContentOverMedia": .bool(true)])
        XCTAssertTrue(view.mediaFollowsScroll)
        XCTAssertTrue(view.liftsContentOverMedia)
    }

    func testScreensStayOffWithoutTheKey() throws {
        let view = try loadedView(meta: [:])
        XCTAssertFalse(view.mediaFollowsScroll)
        XCTAssertFalse(view.liftsContentOverMedia)
    }
}
