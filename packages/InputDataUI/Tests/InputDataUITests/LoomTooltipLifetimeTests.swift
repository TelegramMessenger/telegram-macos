import ColorPalette
import Localization
import LoomCore
import LoomUI
import TelegramTheme
import TelegramUtils
import XCTest
@testable import InputDataUI

final class LoomTooltipLifetimeTests: XCTestCase {
    private var window: Window!
    private var anchors: [LoomPlatformView] = []

    override func setUp() {
        UITestBootstrap.install()
        let previous = (InputDataUIHooks.mainWindow, InputDataUIHooks.loomEnvironment)
        addTeardownBlock { InputDataUIHooks.install(mainWindow: previous.0, loomEnvironment: previous.1) }
        let window = UITestBootstrap.window(400, 300, titled: true)
        self.window = window
        InputDataUIHooks.install(mainWindow: { window }, loomEnvironment: { _ in LoomUIEnvironment { LoomUIContext(theme: .light, localize: _NSLocalizedString) } })
        LoomTooltip.install()
        anchors = [100, 200].map { LoomPlatformView(frame: NSRect(x: $0, y: 100, width: 40, height: 20)) }
        anchors.forEach { window.contentView?.addSubview($0) }
    }

    override func tearDown() {
        window.close()
        (window, anchors) = (nil, [])
    }

    private func waitForDismissal() {
        wait { tooltips.isEmpty }
        XCTAssertEqual(tooltips.count, 0)
    }

    private var tooltips: [LoomPlatformView] { window.contentView?.subviews.filter { view in !anchors.contains { $0 === view } } ?? [] }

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
        XCTAssertEqual((tooltips.first as? any LoomPageView)?.theme.colors["tooltip"], next.background.cgColor)
        waitForDismissal()
        XCTAssertNotNil(anchors[0].window)
    }

    func testTooltipGoesAwayAfterItMovesToAnotherAnchor() {
        LoomTooltip.show(at: .init(view: anchors[0], rect: anchors[0].bounds), text: "First", timeout: 0.1)
        LoomTooltip.show(at: .init(view: anchors[1], rect: anchors[1].bounds), text: "Second", timeout: 0.1)
        XCTAssertEqual(tooltips.count, 1)
        waitForDismissal()
    }

    func testTooltipGoesAwayWhenItsAnchorLeavesTheWindow() throws {
        LoomTooltip.show(at: .init(view: anchors[0], rect: anchors[0].bounds), text: "Copied", timeout: 30)
        XCTAssertEqual(tooltips.count, 1)
        let page = try XCTUnwrap(tooltips[0] as? any LoomPageView), anchor = anchors[0].frame
        let tip = page.convert(try XCTUnwrap(page.pageRect(id: "content")), to: window.contentView)
        XCTAssertTrue(window.contentView?.isFlipped == true ? tip.maxY <= anchor.minY : tip.minY >= anchor.maxY, "\(tip) is not above \(anchor)")
        anchors[0].removeFromSuperview()
        waitForDismissal()
    }

    private var shownText: String? { (tooltips.first as? any LoomPageView)?.value(of: "text")?.asString }

    func testSlowModeSaysHowLongToWaitAndCountsDown() {
        let anchor = InteractionContentAnchor.Region(view: anchors[0], rect: anchors[0].bounds)
        showSlowModeTimeoutTooltip(SlowMode(timeout: 0), at: anchor)
        XCTAssertEqual(tooltips.count, 0)
        showSlowModeTimeoutTooltip(SlowMode(validUntil: Int32(Date().timeIntervalSince1970) + 65, timeout: 65), at: anchor)
        XCTAssertEqual(tooltips.count, 1)
        XCTAssertEqual(shownText, slowModeTooltipText(65))
        let later = (60 ... 64).map { slowModeTooltipText($0) }, deadline = Date().addingTimeInterval(5)
        while !later.contains(shownText ?? "") && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(later.contains(shownText ?? ""), shownText ?? "no tooltip")
    }

    func testSlowModeSaysThatAMessageIsStillBeingSent() {
        let detached = anchors[1]
        detached.removeFromSuperview()
        let waiting = SlowMode(validUntil: Int32(Date().timeIntervalSince1970) + 65, timeout: 65)
        showSlowModeTimeoutTooltip(waiting, at: .init(view: detached, rect: detached.bounds))
        XCTAssertTrue(tooltips.isEmpty)
        showSlowModeTimeoutTooltip(waiting, at: .init(view: anchors[0], rect: anchors[0].bounds))
        showSlowModeTimeoutTooltip(SlowMode(sendingIds: [.init(peerId: .init(0), namespace: 0, id: 1)]), at: .init(view: anchors[0], rect: anchors[0].bounds))
        XCTAssertEqual(shownText, SlowMode(sendingIds: [.init(peerId: .init(0), namespace: 0, id: 1)]).errorText)
        XCTAssertNotNil(shownText)
        XCTAssertEqual(tooltips.count, 1)
        anchors[0].removeFromSuperview()
        waitForDismissal()
    }

    private func buttonUnderPointer() -> CGRect {
        let pointer = anchors[0].convert(window.pointerLocation, from: nil)
        return CGRect(x: pointer.x - 20, y: pointer.y - 10, width: 40, height: 20)
    }

    private func hover(_ hovering: Bool, _ rect: CGRect) {
        LoomTooltipCall.show(at: .init(view: anchors[0], rect: rect), text: "Hold to record", options: ["hovering": .bool(hovering), "seconds": 30])
    }

    func testTooltipOfAHoveredButtonGoesWithItAndDoesNotReturnToAPointerThatStayed() {
        let button = buttonUnderPointer()
        hover(true, button)
        XCTAssertEqual(tooltips.count, 1)
        hover(false, button.offsetBy(dx: 100, dy: 0))
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(tooltips.count, 1)
        hover(false, button)
        waitForDismissal()
        hover(true, button)
        XCTAssertEqual(tooltips.count, 0)
    }

    func testTooltipDoesNotReturnToAPointerThatMovedInsideTheButtonDuringARecording() {
        let start = window.pointerLocation, button = buttonUnderPointer(), panel = NSObject()
        for kind: PlatformEventKind in [.mouseDown, .mouseDragged, .mouseUp, .mouseMoved] { window.set(kind, with: panel, priority: .modal) { _ in .invoked } }
        hover(true, button)
        XCTAssertEqual(tooltips.count, 1)
        #if !os(macOS)
        UITestBootstrap.mouse(.mouseDown, at: start, in: window)
        #endif
        hover(false, button)
        waitForDismissal()
        for (step, kind) in [PlatformEventKind.mouseDragged, .mouseUp, .mouseMoved].enumerated() {
            UITestBootstrap.mouse(kind, at: CGPoint(x: start.x + 2 + CGFloat(step), y: start.y), in: window)
            hover(true, button)
            XCTAssertEqual(tooltips.count, 0, "\(kind)")
        }
    }

    func testTooltipReturnsToAPointerThatLeftTheButtonAndCameBack() {
        let start = window.pointerLocation, button = buttonUnderPointer()
        for kind: PlatformEventKind in [.mouseMoved, .mouseDragged] {
            hover(true, button)
            XCTAssertEqual(tooltips.count, 1)
            hover(false, button)
            waitForDismissal()
            UITestBootstrap.mouse(kind, at: CGPoint(x: start.x + 50, y: start.y), in: window)
            UITestBootstrap.mouse(kind, at: start, in: window)
        }
        hover(true, button)
        XCTAssertEqual(tooltips.count, 1)
    }

    func testTooltipIsReleasedAndOthersShowAfterItsAnchorLeaves() {
        weak var first: LoomPlatformView?
        autoreleasepool {
            LoomTooltip.show(at: .init(view: anchors[0], rect: anchors[0].bounds), text: "First", timeout: 30)
            first = tooltips.first; XCTAssertNotNil(first); anchors.removeFirst().removeFromSuperview()
        }
        waitForDismissal()
        for text in ["Second", "Third"] {
            autoreleasepool { LoomTooltip.show(at: .init(view: anchors[0], rect: anchors[0].bounds), text: text, timeout: 0.1); XCTAssertEqual(tooltips.count, 1) }
            waitForDismissal()
        }
        XCTAssertNil(first)
    }
}
