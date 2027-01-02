import XCTest
@testable import LoomCore
@testable import LoomUI
@testable import LoomTools
import LoomTelegram

final class SelectorRowTests: WindowTestCase {
    func testPressClearsOnMouseMoveWhenTheMenuSwallowedMouseUp() throws {
        let view = try mountTestView(testView("""
        Screen { Card { SelectorRow(title: "From", value: "Everyone", id: "from") } }
        """), windows: &windows)
        let row = try XCTUnwrap(element(view) { $0.style.tapOnPress })
        func fill() -> CGColor? { displayLayers(view, row).compactMap(\.backgroundColor).first }
        let idle = fill()
        view.mouseDown(with: mouse(.leftMouseDown, at: row, in: view))
        XCTAssertNotEqual(fill(), idle)
        let button = LoomMacPageView.primaryButtonDown
        defer { LoomMacPageView.primaryButtonDown = button }
        LoomMacPageView.primaryButtonDown = { true }
        view.mouseMoved(with: mouse(.mouseMoved, at: row, in: view))
        XCTAssertNotEqual(fill(), idle)
        LoomMacPageView.primaryButtonDown = { false }
        view.mouseMoved(with: mouse(.mouseMoved, at: row, in: view))
        XCTAssertEqual(fill(), idle)
    }
}
