import XCTest
import AppKit
@testable import TGUIKit
@testable import LoomNative

final class LiquidGlassParkingTests: XCTestCase {
    private var savedDelay: TimeInterval = 0
    private var windows: [NSWindow] = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        TGUIKitTestBootstrap.install()
        guard System.liquidGlassAvailable else {
            throw XCTSkip("liquid glass is not available")
        }
        System.liquidGlass = true
        savedDelay = LiquidGlassView.hiddenGlassReleaseDelay
    }

    override func tearDown() {
        LiquidGlassView.hiddenGlassReleaseDelay = savedDelay
        for window in windows {
            window.orderOut(nil)
        }
        windows.removeAll()
        System.liquidGlass = false
        super.tearDown()
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: NSMakeRect(0, 0, 300, 200), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView?.wantsLayer = true
        windows.append(window)
        return window
    }

    private func spin(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    private func isGlass(_ view: NSView?) -> Bool {
        if #available(macOS 26.0, *) {
            return view is NSGlassEffectView
        }
        return false
    }

    func testHiddenBeforeAnyWindowDropsTheGlassAndShowingRebuildsItInPlace() {
        var created: (LiquidGlassView, View)?
        weak var original: NSView?
        autoreleasepool {
            let glass = LiquidGlassView(frame: NSMakeRect(0, 0, 60, 40), cornerRadius: 20)
            glass.parksWhenHidden = true
            let content = View(frame: NSMakeRect(4, 4, 20, 20))
            glass.addSubview(content)
            created = (glass, content)
            original = glass.effectView
            XCTAssertTrue(isGlass(original))
            glass.isHidden = true
        }
        guard let (glass, content) = created else {
            return XCTFail()
        }
        XCTAssertTrue(glass.glassParked)
        XCTAssertNil(original)
        XCTAssertFalse(isGlass(glass.effectView))
        XCTAssertTrue(glass.effectView.isHidden)
        XCTAssertTrue(glass.subviews.first === glass.effectView)

        glass.isHidden = false
        XCTAssertFalse(glass.glassParked)
        XCTAssertTrue(glass.effectView is AdaptiveGlassEffectView)
        XCTAssertFalse(glass.effectView.isHidden)
        XCTAssertTrue(glass.subviews.first === glass.effectView)
        XCTAssertTrue(glass.subviews.last === content)
        XCTAssertEqual(glass.effectView.frame, NSMakeRect(0, 0, 60, 40))
        if #available(macOS 26.0, *), let effect = glass.effectView as? NSGlassEffectView {
            XCTAssertEqual(effect.cornerRadius, 20)
            XCTAssertNotNil(effect.tintColor)
        }
    }

    func testHiddenInAWindowKeepsTheGlassForTheDelayThenDropsIt() {
        LiquidGlassView.hiddenGlassReleaseDelay = 0.1
        let window = makeWindow()
        let glass = LiquidGlassView(frame: NSMakeRect(10, 10, 60, 40), cornerRadius: 20)
        glass.parksWhenHidden = true
        window.contentView?.addSubview(glass)
        let shown = glass.effectView
        glass.isHidden = true
        XCTAssertFalse(glass.glassParked)
        XCTAssertTrue(glass.effectView === shown)
        glass.isHidden = false
        spin(0.3)
        XCTAssertFalse(glass.glassParked)
        XCTAssertTrue(glass.effectView === shown)

        glass.isHidden = true
        spin(0.3)
        XCTAssertTrue(glass.glassParked)
        XCTAssertFalse(isGlass(glass.effectView))
        XCTAssertTrue(glass.effectView.superview === glass)

        glass.isHidden = false
        XCTAssertTrue(isGlass(glass.effectView))
        XCTAssertFalse(glass.effectView.isHidden)
    }

    func testHiddenGlassMovingIntoAWindowParksFirst() {
        LiquidGlassView.hiddenGlassReleaseDelay = 60
        let window = makeWindow()
        let other = makeWindow()
        let glass = LiquidGlassView(frame: NSMakeRect(10, 10, 60, 40), cornerRadius: 20)
        glass.parksWhenHidden = true
        window.contentView?.addSubview(glass)
        glass.isHidden = true
        XCTAssertFalse(glass.glassParked)
        other.contentView?.addSubview(glass)
        XCTAssertTrue(glass.glassParked)
        XCTAssertFalse(isGlass(glass.effectView))
    }

    func testGhostKeepsItsSlotAndFrameWhileParked() {
        let container = GlassContainerView(frame: NSMakeRect(0, 0, 200, 40), flipped: true, spacing: 5)
        let first = LiquidGlassView(frame: .zero, cornerRadius: 20)
        let middle = LiquidGlassView(frame: .zero, cornerRadius: 20)
        let last = LiquidGlassView(frame: .zero, cornerRadius: 20)
        for ghost in [first, middle, last] {
            ghost.parksWhenHidden = true
            container.addGhost(ghost)
        }
        container.setGhostFrame(first, frame: NSMakeRect(0, 0, 40, 40), transition: .immediate)
        container.setGhostFrame(middle, frame: NSMakeRect(50, 0, 40, 40), transition: .immediate)
        container.setGhostFrame(last, frame: NSMakeRect(100, 0, 40, 40), transition: .immediate)
        let order = container.glassContent.subviews
        let index = order.firstIndex(where: { $0 === middle.effectView })

        middle.isHidden = true
        XCTAssertTrue(middle.glassParked)
        XCTAssertEqual(container.glassContent.subviews.firstIndex(where: { $0 === middle.effectView }), index)
        XCTAssertEqual(middle.effectView.frame, NSMakeRect(50, 0, 40, 40))
        XCTAssertTrue(middle.effectView.isHidden)
        container.setGhostFrame(middle, frame: NSMakeRect(60, 0, 30, 40), transition: .immediate)
        XCTAssertEqual(middle.effectView.frame, NSMakeRect(60, 0, 30, 40))

        middle.isHidden = false
        XCTAssertTrue(isGlass(middle.effectView))
        XCTAssertEqual(container.glassContent.subviews.firstIndex(where: { $0 === middle.effectView }), index)
        XCTAssertEqual(middle.effectView.frame, NSMakeRect(60, 0, 30, 40))
        if #available(macOS 26.0, *), let effect = middle.effectView as? NSGlassEffectView {
            XCTAssertEqual(effect.cornerRadius, 15)
        }
        XCTAssertTrue(isGlass(first.effectView))
        XCTAssertTrue(isGlass(last.effectView))
    }

    func testAppearanceChangesWhileParkedApplyWhenShown() {
        let glass = LiquidGlassView(frame: NSMakeRect(0, 0, 60, 40), cornerRadius: 20, forceAppearance: .forceLight)
        glass.parksWhenHidden = true
        glass.isHidden = true
        glass.forceAppearance = .forceDark
        XCTAssertTrue(glass.glassParked)
        XCTAssertFalse(isGlass(glass.effectView))
        XCTAssertTrue(glass.effectView.isHidden)
        glass.isHidden = false
        XCTAssertTrue(isGlass(glass.effectView))
        XCTAssertEqual(glass.forceAppearance, .forceDark)
    }

    func testBlurFallbackIsNeverParked() {
        System.liquidGlass = false
        let glass = LiquidGlassView(frame: NSMakeRect(0, 0, 60, 40), cornerRadius: 20)
        glass.parksWhenHidden = true
        let effect = glass.effectView
        glass.isHidden = true
        XCTAssertFalse(glass.glassParked)
        XCTAssertTrue(glass.effectView === effect)
        glass.isHidden = false
        XCTAssertTrue(glass.effectView === effect)
    }

    func testGlassIsKeptUnlessTheOwnerOptsIn() {
        let glass = LiquidGlassView(frame: NSMakeRect(0, 0, 60, 40), cornerRadius: 20)
        let effect = glass.effectView
        glass.isHidden = true
        XCTAssertFalse(glass.glassParked)
        XCTAssertTrue(glass.effectView === effect)
        let window = makeWindow()
        window.contentView?.addSubview(glass)
        XCTAssertFalse(glass.glassParked)
        XCTAssertTrue(glass.effectView === effect)
    }

    func testTurningParkingOffRebuildsTheGlassAtOnce() {
        let glass = LiquidGlassView(frame: NSMakeRect(0, 0, 60, 40), cornerRadius: 20)
        glass.parksWhenHidden = true
        glass.isHidden = true
        XCTAssertTrue(glass.glassParked)
        glass.parksWhenHidden = false
        XCTAssertFalse(glass.glassParked)
        XCTAssertTrue(isGlass(glass.effectView))
        XCTAssertTrue(glass.effectView.isHidden)
        glass.parksWhenHidden = true
        XCTAssertTrue(glass.glassParked)
    }

    func testGhostAlphaSurvivesParkingBothWays() {
        let container = GlassContainerView(frame: NSMakeRect(0, 0, 200, 40), flipped: true, spacing: 5)
        let ghost = LiquidGlassView(frame: .zero, cornerRadius: 20)
        ghost.parksWhenHidden = true
        container.addGhost(ghost)
        container.setGhostFrame(ghost, frame: NSMakeRect(10, 0, 40, 40), transition: .immediate)
        ghost.isHidden = true
        ContainedViewLayoutTransition.immediate.updateAlpha(view: ghost, alpha: 0)
        XCTAssertTrue(ghost.glassParked)
        XCTAssertEqual(ghost.effectView.alphaValue, 0)

        ghost.isHidden = false
        XCTAssertTrue(isGlass(ghost.effectView))
        XCTAssertTrue(ghost.effectView.superview === container.glassContent)
        XCTAssertEqual(ghost.effectView.alphaValue, 0)

        ContainedViewLayoutTransition.immediate.updateAlpha(view: ghost, alpha: 0.5)
        ghost.isHidden = true
        XCTAssertTrue(ghost.glassParked)
        XCTAssertEqual(ghost.effectView.alphaValue, 0.5, accuracy: 0.001)
        ghost.isHidden = false
        XCTAssertEqual(ghost.effectView.alphaValue, 0.5, accuracy: 0.001)
    }
}
