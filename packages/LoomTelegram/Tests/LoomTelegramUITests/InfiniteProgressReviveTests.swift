import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class InfiniteProgressReviveTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private func shape(in layer: CALayer) -> CAShapeLayer? {
        if let progress = layer as? InfiniteProgressLayer { return progress.shape }
        for sub in layer.sublayers ?? [] {
            if let found = shape(in: sub) { return found }
        }
        return nil
    }

    func testSpinnerAnimationsComeBackWhenTheViewEntersAWindow() throws {
        let doc = try LoomCompiler.compile("VStack { InfiniteProgress(nil, lineWidth: 2).frame(width: 20, height: 20).id(\"progress\") }", prelude: LoomPrelude.telegram)
        let view = LoomView(document: try Document(data: doc.encoded()), context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        view.updateNow()
        let progress = try XCTUnwrap(view.layer.flatMap(shape(in:)))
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
        let doc = try LoomCompiler.compile("VStack { InfiniteProgress(0.5, lineWidth: 2).frame(width: 20, height: 20) }", prelude: LoomPrelude.telegram)
        let view = LoomView(document: try Document(data: doc.encoded()), context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        view.updateNow()
        let progress = try XCTUnwrap(view.layer.flatMap(shape(in:)))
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
