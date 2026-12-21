import AppKit
import ColorPalette
import LoomCore
import LoomAppKit; import FoundationUtils; import Colors
import LoomUI
import TelegramTheme
import XCTest
@testable import InputDataUI

final class LoomTooltipLifetimeTests: XCTestCase {
    private var window: Window!
    private var anchors: [NSView] = []
    private var previousHooks: InputDataUIHooks?

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
        previousHooks = InputDataUIHooks.current
        let window = Window(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        self.window = window
        InputDataUIHooks.install(.init(mainWindow: { window },
                                       loomEnvironment: { _ in LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) } }))
        LoomTooltip.install()
        anchors = [100, 200].map { NSView(frame: NSRect(x: $0, y: 100, width: 40, height: 20)) }
        anchors.forEach { window.contentView?.addSubview($0) }
    }

    override func tearDown() {
        if let previousHooks { InputDataUIHooks.install(previousHooks) }
        window.close()
        (window, anchors) = (nil, [])
        super.tearDown()
    }

    private func waitForDismissal() {
        let deadline = Date().addingTimeInterval(5)
        while !tooltips.isEmpty && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    private var tooltips: [NSView] { window.contentView?.subviews.filter { view in !anchors.contains { $0 === view } } ?? [] }

    func testTooltipGoesAwayAfterItsTimeoutWhileTheAnchorStays() {
        let original = theme, savedStyle = LoomSkinHost.style
        defer { LoomSkinHost.style = savedStyle; telegramUpdateTheme(original, animated: false) }
        LoomSkinHost.style = { id, context, _ in
            var copy = context
            if id == LoomTooltip.screenId { copy.theme.colors["tooltip"] = theme.colors.background.cgColor }
            return copy
        }
        LoomTooltip.show(at: .init(view: anchors[0], rect: anchors[0].bounds), text: "Copied", timeout: 0.1)
        XCTAssertEqual(tooltips.count, 1)
        let next = theme.colors.isDark ? dayClassicPalette : nightAccentPalette
        telegramUpdateTheme(original.withUpdatedColors(next), animated: false)
        XCTAssertEqual((tooltips.first as? LoomView)?.theme.colors["tooltip"], next.background.cgColor)
        waitForDismissal()
        XCTAssertEqual(tooltips.count, 0)
        XCTAssertNotNil(anchors[0].window)
    }

    func testTooltipGoesAwayAfterItMovesToAnotherAnchor() {
        LoomTooltip.show(at: .init(view: anchors[0], rect: anchors[0].bounds), text: "First", timeout: 0.1)
        LoomTooltip.show(at: .init(view: anchors[1], rect: anchors[1].bounds), text: "Second", timeout: 0.1)
        XCTAssertEqual(tooltips.count, 1)
        waitForDismissal()
        XCTAssertEqual(tooltips.count, 0)
    }

    func testTooltipGoesAwayWhenItsAnchorLeavesTheWindow() {
        LoomTooltip.show(at: .init(view: anchors[0], rect: anchors[0].bounds), text: "Copied", timeout: 30)
        XCTAssertEqual(tooltips.count, 1)
        anchors[0].removeFromSuperview()
        waitForDismissal()
        XCTAssertEqual(tooltips.count, 0)
    }

    func testTooltipIsReleasedAndOthersShowAfterItsAnchorLeaves() {
        weak var first: NSView?
        autoreleasepool {
            LoomTooltip.show(at: .init(view: anchors[0], rect: anchors[0].bounds), text: "First", timeout: 30)
            first = tooltips.first; XCTAssertNotNil(first); anchors.removeFirst().removeFromSuperview()
        }
        waitForDismissal()
        for text in ["Second", "Third"] {
            autoreleasepool { LoomTooltip.show(at: .init(view: anchors[0], rect: anchors[0].bounds), text: text, timeout: 0.1); XCTAssertEqual(tooltips.count, 1) }
            waitForDismissal(); XCTAssertEqual(tooltips.count, 0)
        }
        XCTAssertNil(first)
    }
}
