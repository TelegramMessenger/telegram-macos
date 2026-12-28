import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class InfiniteProgressReviveTests: WindowTestCase {
    private func shape(in view: LoomView) throws -> CAShapeLayer {
        let arcs = paintLayers(view, "progress").compactMap { $0 as? CAShapeLayer }
        XCTAssertEqual(arcs.count, 1)
        return try XCTUnwrap(arcs.first)
    }

    func testSpinnerAnimationsComeBackWhenTheViewEntersAWindow() throws {
        let view = try drawnTestView("VStack { InfiniteProgress(nil, lineWidth: 2).frame(width: 20, height: 20).id(\"progress\") }", 100, 100, context: plainContext())
        let progress = try shape(in: view)
        XCTAssertNotNil(progress.animation(forKey: "progressRotation"))
        progress.removeAllAnimations()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        windows.append(window)
        window.contentView = view
        XCTAssertNotNil(progress.animation(forKey: "progressRotation"), "an AppKit window move drops layer animations; the spinner must restart like the legacy InfiniteProgressView.viewDidMoveToWindow")
        XCTAssertNotNil(progress.animation(forKey: "progressIndefinite"))
    }

    func testDeterminateProgressOnlyRestartsTheRotation() throws {
        let view = try drawnTestView("VStack { InfiniteProgress(0.5, lineWidth: 2).frame(width: 20, height: 20).id(\"progress\") }", 100, 100, context: plainContext())
        let progress = try shape(in: view)
        progress.removeAllAnimations()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        windows.append(window)
        window.contentView = view
        XCTAssertNotNil(progress.animation(forKey: "progressRotation"))
        XCTAssertNil(progress.animation(forKey: "progressIndefinite"))
        XCTAssertEqual(progress.strokeEnd, 0.5, accuracy: 0.001)
    }
}
