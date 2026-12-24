import AppKit
import XCTest
@testable import LoomCore
@testable import LoomUI
import LoomCompiler

extension OverlayTests {
    private func background(_ e: Element) -> CGColor? { (e.renderObject as? CALayer)?.backgroundColor }

    func testOnHoverRunsOnceOnEnterAndOnceOnLeave() throws {
        let view = try makeView("state on = true\nstate taps = 0\nstate inside = false\nstate changes = 0\nVStack { \(row) }")
        XCTAssertTrue(view.runtime.hoverHandlers)
        let o = try overlay(view)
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
        let view = try makeView("state on = true\nstate taps = 0\nstate inside = false\nstate changes = 0\nVStack { \(row) }")
        let o = try overlay(view)
        let theme = view.theme
        XCTAssertNil(background(o))
        view.mouseMoved(with: mouse(.mouseMoved, at: o, in: view))
        XCTAssertEqual(background(o), theme.colors["track"])
        view.mouseDown(with: mouse(.leftMouseDown, at: o, in: view))
        XCTAssertEqual(background(o), theme.colors["surface"])
        XCTAssertEqual((o.renderObject as? CALayer)?.opacity, 1)
        view.mouseUp(with: mouse(.leftMouseUp, at: o, in: view))
        view.updateNow()
        XCTAssertEqual(background(o), theme.colors["track"])
        XCTAssertEqual(view.runtime.value(of: "taps"), .int(1))
    }

    func testDisabledOverlayIgnoresHoverPressAndTap() throws {
        let view = try makeView("state on = false\nstate taps = 0\nstate inside = false\nstate changes = 0\nVStack { \(row) }")
        let o = try overlay(view)
        view.mouseMoved(with: mouse(.mouseMoved, at: o, in: view))
        view.mouseDown(with: mouse(.leftMouseDown, at: o, in: view))
        XCTAssertNil(background(o))
        view.mouseUp(with: mouse(.leftMouseUp, at: o, in: view))
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "taps"), .int(0))
        XCTAssertEqual(view.runtime.value(of: "changes"), .int(0))
    }

    func testHoveredOverlayViewIsReleased() throws {
        weak var weakView: LoomView?
        autoreleasepool {
            let view = try? makeView("state on = true\nstate taps = 0\nstate inside = false\nstate changes = 0\nVStack { \(row) }")
            if let view = view, let o = try? overlay(view) { view.mouseMoved(with: mouse(.mouseMoved, at: o, in: view)); view.mouseDown(with: mouse(.leftMouseDown, at: o, in: view)) }
            weakView = view
            windows.forEach { $0.contentView = nil; $0.close() }
            windows = []
        }
        let deadline = Date().addingTimeInterval(5)
        while weakView != nil && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        XCTAssertNil(weakView)
    }
}
