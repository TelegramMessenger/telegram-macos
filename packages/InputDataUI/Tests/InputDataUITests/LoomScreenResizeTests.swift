import Foundation
import XCTest
import InputDataUI
import LoomCore
import LoomUI

final class LoomScreenResizeTests: XCTestCase {
    func testViewDidResizedUpdatesBothSlotsInOnePass() throws {
        UITestBootstrap.install()
        let document = Document(
            state: [StateSlot(name: "viewportWidth", initial: .int(-1)), StateSlot(name: "viewportHeight", initial: .int(-1))],
            exprs: [Expr(code: [.slot(0)])],
            nodes: [Node(kind: .text, props: [Prop(.text, .expr(0))])],
            meta: ["widthState": .string("viewportWidth"), "heightState": .string("viewportHeight")]
        )
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let screen = try LoomScreenController(.binary(document.encoded()), environment: environment)
        screen.loadViewIfNeeded(CGRect(x: 0, y: 0, width: 300, height: 400))
        let view = try XCTUnwrap(screen.loomView)
        XCTAssertEqual(view.runtime.value(of: "viewportWidth"), .int(300))
        XCTAssertEqual(view.runtime.value(of: "viewportHeight"), .int(400))
        let passes = view.runtime.stats.flushes
        let size = CGSize(width: 420.75, height: 520.75)

        screen.viewDidResized(size)

        XCTAssertEqual(view.frame.size, size)
        XCTAssertEqual(view.runtime.value(of: "viewportWidth"), .int(420))
        XCTAssertEqual(view.runtime.value(of: "viewportHeight"), .int(520))
        XCTAssertEqual(view.runtime.stats.flushes, passes + 1)

        let drained = expectation(description: "Main queue drained")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 1)
        XCTAssertEqual(view.runtime.stats.flushes, passes + 1)
    }
}
