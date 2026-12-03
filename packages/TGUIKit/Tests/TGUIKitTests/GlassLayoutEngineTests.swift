import XCTest
import AppKit
@testable import TGUIKit
@testable import LoomNative

final class GlassLayoutEngineTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        TGUIKitTestBootstrap.install()
        guard System.liquidGlassAvailable else {
            throw XCTSkip("liquid glass is not available")
        }
        guard NSView().responds(to: Selector(("_layoutEngine"))) else {
            throw XCTSkip("AppKit has no _layoutEngine")
        }
        System.liquidGlass = true
    }

    override func tearDown() {
        for window in windows {
            window.orderOut(nil)
        }
        windows.removeAll()
        System.liquidGlass = false
        super.tearDown()
    }

    private func makeWindow() -> (NSWindow, NSView, NSView) {
        let window = NSWindow(contentRect: NSMakeRect(0, 0, 400, 300), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let root = View(frame: NSMakeRect(0, 0, 400, 300))
        window.contentView = root
        let row = View(frame: NSMakeRect(0, 0, 400, 100))
        let sibling = View(frame: NSMakeRect(0, 120, 400, 100))
        sibling.addSubview(View(frame: NSMakeRect(10, 10, 40, 40)))
        root.addSubview(row)
        root.addSubview(sibling)
        windows.append(window)
        return (window, root, row)
    }

    private func spin(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    private func engine(_ view: NSView) -> AnyObject? {
        return view.perform(Selector(("_layoutEngine")))?.takeUnretainedValue()
    }

    private func display(_ window: NSWindow) {
        window.orderFront(nil)
        window.contentView?.needsLayout = true
        window.layoutIfNeeded()
        window.displayIfNeeded()
        spin(0.2)
    }

    func testPlainGlassPullsTheWholeWindowIntoAutoLayout() throws {
        guard #available(macOS 26.0, *) else {
            throw XCTSkip()
        }
        let (window, root, row) = makeWindow()
        row.addSubview(NSGlassEffectView(frame: NSMakeRect(10, 10, 100, 30)))
        display(window)
        XCTAssertNotNil(engine(root))
        XCTAssertNotNil(engine(root.subviews[1].subviews[0]))
    }

    func testLiquidGlassKeepsItsConstraintsToItself() {
        let (window, root, row) = makeWindow()
        let glass = LiquidGlassView(frame: NSMakeRect(10, 10, 100, 30), cornerRadius: 15)
        row.addSubview(glass)
        display(window)
        XCTAssertNil(engine(root))
        XCTAssertNil(engine(row))
        XCTAssertNil(engine(root.subviews[1].subviews[0]))
        XCTAssertNotNil(engine(glass.effectView))

        glass.frame = NSMakeRect(20, 12, 180, 44)
        display(window)
        XCTAssertNil(engine(root))
        XCTAssertEqual(glass.effectView.frame, NSMakeRect(0, 0, 180, 44))
        for inner in glass.effectView.subviews {
            XCTAssertEqual(inner.frame, NSMakeRect(0, 0, 180, 44))
        }
    }

    func testAncestorLayoutSubtreeLaysOutTheGlassAtOnce() {
        let (window, root, row) = makeWindow()
        let glass = LiquidGlassView(frame: NSMakeRect(10, 10, 100, 30), cornerRadius: 15)
        row.addSubview(glass)
        display(window)
        glass.frame = NSMakeRect(10, 10, 220, 50)
        root.layoutSubtreeIfNeeded()
        XCTAssertFalse(glass.effectView.subviews.isEmpty)
        for inner in glass.effectView.subviews {
            XCTAssertEqual(inner.frame, NSMakeRect(0, 0, 220, 50))
        }
        XCTAssertNil(engine(root))
    }

    func testAFreshGlassIsLaidOutByItsAncestorBeforeTheWindowPass() {
        let (window, root, row) = makeWindow()
        display(window)
        let glass = LiquidGlassView(frame: NSMakeRect(10, 10, 100, 30), cornerRadius: 15)
        row.addSubview(glass)
        root.layoutSubtreeIfNeeded()
        XCTAssertFalse(glass.effectView.subviews.isEmpty)
        for inner in glass.effectView.subviews {
            XCTAssertEqual(inner.frame, NSMakeRect(0, 0, 100, 30))
        }
        XCTAssertNil(engine(root))
    }

    func testGlassContainerKeepsItsConstraintsToItself() {
        let (window, root, row) = makeWindow()
        let container = GlassContainerView(frame: NSMakeRect(0, 0, 300, 60), flipped: true, spacing: 5)
        let first = LiquidGlassView(frame: .zero, cornerRadius: 20)
        let second = LiquidGlassView(frame: .zero, cornerRadius: 20)
        container.addGhost(first)
        container.addGhost(second)
        container.setGhostFrame(first, frame: NSMakeRect(0, 0, 40, 40), transition: .immediate)
        container.setGhostFrame(second, frame: NSMakeRect(44, 0, 120, 40), transition: .immediate)
        row.addSubview(container)
        display(window)
        XCTAssertNil(engine(root))
        XCTAssertNil(engine(row))

        container.updateLayout(size: NSMakeSize(340, 70), transition: .immediate)
        container.setGhostFrame(second, frame: NSMakeRect(44, 0, 200, 40), transition: .immediate)
        display(window)
        XCTAssertNil(engine(root))
        XCTAssertEqual(container.glassContent.frame, NSMakeRect(0, 0, 340, 70))
        for inner in second.effectView.subviews {
            XCTAssertEqual(inner.frame, NSMakeRect(0, 0, 200, 40))
        }
    }
}
