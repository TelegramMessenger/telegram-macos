import AppKit
import XCTest
@testable import LoomAppKit

final class PopoverSurfaceTests: XCTestCase {
    private let frame = CGRect(x: 40, y: 60, width: 120, height: 90)
    private let original = CGRect(x: 3, y: 5, width: 50, height: 40)
    private let red = CGColor(red: 1, green: 0, blue: 0, alpha: 1)

    func testThePopoverIsPlacedOverItsShadowAndRestoredWhenItLeaves() throws {
        let (window, parent, popover) = makeHosts()
        defer { window.close() }
        let layer = try XCTUnwrap(popover.view.layer), background = layer.backgroundColor
        let surface = PopoverSurface(popover.view, in: parent.view, frame: frame, corner: 18, background: red)
        let siblings = try XCTUnwrap(layer.superlayer?.sublayers)
        let shadow = try XCTUnwrap(siblings.firstIndex { $0 is LoomMenuShadowLayer })
        XCTAssertLessThan(shadow, try XCTUnwrap(siblings.firstIndex(of: layer)))
        XCTAssertEqual(popover.view.frame, frame)
        XCTAssertEqual(layer.cornerRadius, 18)
        XCTAssertEqual(layer.backgroundColor, red)

        let moved = frame.offsetBy(dx: 10, dy: 20)
        surface.move(to: moved, corner: 8)
        XCTAssertEqual(popover.view.frame, moved)
        XCTAssertEqual(layer.cornerRadius, 8)

        surface.remove()
        XCTAssertNil(popover.view.superview)
        XCTAssertEqual(popover.view.frame, original)
        XCTAssertEqual(layer.cornerRadius, 0)
        XCTAssertEqual(layer.backgroundColor, background)
        XCTAssertFalse(parent.view.layer?.sublayers?.contains { $0 is LoomMenuShadowLayer } ?? false)
    }

    func testEachMotionAnimatesThePopoverAndRemovingItStopsTheMotion() throws {
        let motions: [(PopoverSurface.Motion, Set<String>)] = [
            (.classic, ["popoverPosition", "popoverScale", "popoverOpacity"]),
            (.reveal, ["popoverPosition", "popoverBounds"]),
            (.bottomRight, ["popoverWidth", "popoverBounds", "popoverX", "popoverPosition", "popoverOpacity"]),
        ]
        for (motion, keys) in motions {
            let (window, parent, popover) = makeHosts()
            let surface = PopoverSurface(popover.view, in: parent.view, frame: frame, corner: 18, background: red)
            surface.appear(motion, from: CGRect(x: 10, y: 10, width: 20, height: 20), of: parent.view) { _ in }
            let layer = try XCTUnwrap(popover.view.layer)
            XCTAssertEqual(Set(layer.animationKeys() ?? []), keys)
            surface.remove()
            XCTAssertNil(layer.animationKeys())
            window.close()
        }
    }

    private func makeHosts() -> (NSWindow, LoomScreenHost, LoomScreenHost) {
        let (parent, popover) = (LoomScreenHost(), LoomScreenHost())
        parent.loadViewIfNeeded(CGRect(x: 0, y: 0, width: 400, height: 300))
        popover.loadViewIfNeeded(original)
        let window = NSWindow(contentRect: parent.view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = parent.view
        parent.view.addSubview(popover.view)
        window.orderFront(nil)
        window.display()
        return (window, parent, popover)
    }
}
