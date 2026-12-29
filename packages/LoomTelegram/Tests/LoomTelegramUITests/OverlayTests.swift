import AppKit
import XCTest
@testable import LoomCore
@testable import LoomUI
import LoomCompiler

extension OverlayTests {
    private func background(_ view: LoomView, _ e: Element) -> CGColor? { displayLayers(view, e).compactMap(\.backgroundColor).first }

    func testOnHoverRunsOnceOnEnterAndOnceOnLeave() throws {
        let view = try makeButtonTestView("state on = true\nstate taps = 0\nstate inside = false\nstate changes = 0\nVStack { \(row) }")
        XCTAssertTrue(view.runtime.hoverHandlers)
        let o = try firstElement(view, .button)
        view.mouseMoved(with: mouse(.mouseMoved, at: o, in: view))
        view.mouseMoved(with: mouse(.mouseMoved, at: o, in: view, dx: 10))
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "inside"), .bool(true))
        XCTAssertEqual(view.runtime.value(of: "changes"), .int(1))
        view.mouseExited(with: mouse(.mouseMoved, at: o, in: view, dx: 500))
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "inside"), .bool(false))
        XCTAssertEqual(view.runtime.value(of: "changes"), .int(2))
    }

    func testOverlayHoversPressesWithoutDimmingAndTaps() throws {
        let view = try makeButtonTestView("state on = true\nstate taps = 0\nstate inside = false\nstate changes = 0\nVStack { \(row) }")
        let o = try firstElement(view, .button)
        let theme = view.theme
        XCTAssertNil(background(view, o))
        view.mouseMoved(with: mouse(.mouseMoved, at: o, in: view))
        XCTAssertEqual(background(view, o), theme.colors["track"])
        view.mouseDown(with: mouse(.leftMouseDown, at: o, in: view))
        XCTAssertEqual(background(view, o), theme.colors["surface"])
        XCTAssertEqual(displayLayers(view, o).first { $0.backgroundColor != nil }?.opacity, 1)
        view.mouseUp(with: mouse(.leftMouseUp, at: o, in: view))
        view.updateNow()
        XCTAssertEqual(background(view, o), theme.colors["track"])
        XCTAssertEqual(view.runtime.value(of: "taps"), .int(1))
    }

    func testDisabledOverlayIgnoresHoverPressAndTap() throws {
        let view = try makeButtonTestView("state on = false\nstate taps = 0\nstate inside = false\nstate changes = 0\nVStack { \(row) }")
        let o = try firstElement(view, .button)
        view.mouseMoved(with: mouse(.mouseMoved, at: o, in: view))
        view.mouseDown(with: mouse(.leftMouseDown, at: o, in: view))
        XCTAssertNil(background(view, o))
        view.mouseUp(with: mouse(.leftMouseUp, at: o, in: view))
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "taps"), .int(0))
        XCTAssertEqual(view.runtime.value(of: "changes"), .int(0))
    }

    func testHoveredOverlayViewIsReleased() throws {
        try assertPressedViewReleased {
            try makeButtonTestView("state on = true\nstate taps = 0\nstate inside = false\nstate changes = 0\nVStack { \(row) }")
        }
    }
}
