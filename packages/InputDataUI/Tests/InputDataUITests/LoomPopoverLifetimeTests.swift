import LoomTools
import UITestSupport
import XCTest
@testable import InputDataUI

final class LoomPopoverLifetimeTests: XCTestCase {
    private var windows: [Window] = []
    private var anchor: (any LoomPageView)!

    override func setUp() {
        UITestBootstrap.install()
        windows = [0, 500].map { UITestBootstrap.window(400, 300, x: $0, titled: true) }
        anchor = LoomPlatformView.openPage(document: Document(), context: LoomUIContext(theme: .light, localize: { $0 }), initialState: [:],
                          frame: NSRect(x: 100, y: 140, width: 40, height: 20), trust: .app)
        windows[0].contentView?.addSubview(anchor)
    }

    override func tearDown() {
        windows.forEach { LoomPopovers.closeAll(in: $0); $0.close() }
        (windows, anchor) = ([], nil)
    }

    private func open(_ panel: LoomScreenHost = LoomScreenHost(frame: NSRect(x: 0, y: 0, width: 120, height: 80)), edge: NSRectEdge? = nil, y: CGFloat = 0) throws -> LoomPopoverHandle {
        let handle = try XCTUnwrap(LoomPopovers.show(panel, in: anchor, rect: { NSRect(x: 0, y: 0, width: 40, height: 20) }, edge: edge, inset: NSPoint(x: 0, y: y), isStatic: true))
        XCTAssertTrue(handle.isActive)
        return handle
    }

    private func readyPanel() -> LoomScreenHost {
        let panel = LoomScreenHost(frame: NSRect(x: 0, y: 0, width: 120, height: 80))
        panel.readyOnce()
        return panel
    }

    private func place(_ panel: LoomScreenHost) -> NSRect { panel.view.convert(panel.view.bounds, to: windows[0].contentView) }

    func testAPageOpensTheNextOneInItsOwnWindowUnlessThatIsClosed() {
        let call = LoomCall(origin: anchor, trust: .app) { _, _ in }, context = TestAccountContext(window: windows[1])
        let usual = Platform.current, state = HeadlessWindows()
        Platform.install(Platform.headless(windows: state))
        defer { Platform.install(usual) }
        XCTAssertTrue(call.window(in: context) === windows[1])
        state.update(windows[0]) { $0.isOrderedIn = true }
        XCTAssertTrue(call.window(in: context) === windows[0])
    }

    func testPopoverClosesWhenItsAnchorLeavesOrChangesWindow() throws {
        let removed = try open()
        anchor.removeFromSuperview()
        XCTAssertFalse(removed.isActive)
        windows[0].contentView?.addSubview(anchor)
        let moved = try open()
        windows[1].contentView?.addSubview(anchor)
        XCTAssertFalse(moved.isActive)
    }

    func testPopoverClosesWhenItsOwnWindowResizesOrCloses() throws {
        let resized = try open()
        windows[1].setContentSize(NSSize(width: 420, height: 320))
        XCTAssertTrue(resized.isActive)
        windows[0].setContentSize(NSSize(width: 420, height: 320))
        XCTAssertFalse(resized.isActive)
        let closed = try open()
        windows[0].close()
        XCTAssertFalse(closed.isActive)
    }

    func testPopoverStandsAboveOrBelowItsAnchorInEitherDirectionOfTheContent() throws {
        for replaced in [false, true] {
            #if os(macOS)
            if replaced {
                windows[0].contentView = LoomHostView(frame: windows[0].contentView?.bounds ?? .zero)
                windows[0].contentView?.addSubview(anchor)
                XCTAssertEqual(windows[0].contentView?.isFlipped, true)
            }
            #endif
            let content = try XCTUnwrap(windows[0].contentView)
            for (edge, up) in [(NSRectEdge.maxX, CGFloat(10)), (.maxY, -15)] {
                let panel = readyPanel(), handle = try open(panel, edge: edge, y: up), frame = place(panel)
                XCTAssertTrue(handle.isShown)
                let top = content.isFlipped ? anchor.frame.minY - frame.minY : frame.maxY - anchor.frame.maxY
                XCTAssertEqual(top, up + 7 + (edge == .maxX ? 80 : 0), "\(edge) \(replaced)")
                handle.close(animated: false)
            }
        }
    }

    func testAnOpenPanelThatIsShownAgainStaysAtItsAnchor() throws {
        let content = try XCTUnwrap(windows[0].contentView), panel = readyPanel(), handle = try open(panel, edge: .maxX, y: 10), first = place(panel)
        for height in [CGFloat(80), 60] {
            panel.view.frame = NSRect(x: 0, y: 0, width: 120, height: height)
            XCTAssertTrue(try open(panel, edge: .maxX, y: 10) === handle && handle.isShown)
            let again = place(panel)
            XCTAssertEqual(again.size, CGSize(width: 120, height: height))
            XCTAssertEqual(again.minX, first.minX)
            XCTAssertEqual(content.isFlipped ? again.maxY : again.minY, content.isFlipped ? first.maxY : first.minY)
        }
    }

    func testAPopoverFollowsTheScrollOfAPageThatIsNoLoomView() throws {
        LoomCompilation.useInProcessCompiler()
        let source = "import scroll\non go() { scroll.by(\"list\", 40.0, false) }\nScrollView { VStack(spacing: 0) { Spacer().frame(width: 300, height: 100)\nSpacer().frame(width: 40, height: 20).id(\"row\")\nSpacer().frame(width: 300, height: 900) } }.id(\"list\").frame(width: 300, height: 280)"
        let screen = try LoomScreenController(.screen(id: "test.popover", bundled: source), environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) })
        screen.loadViewIfNeeded(CGRect(x: 0, y: 0, width: 300, height: 280)); windows[0].contentView?.addSubview(screen.view)
        let panel = readyPanel(), page = try XCTUnwrap(screen.platformView)
        XCTAssertNotNil(LoomPopovers.show(panel, in: page, element: "row", edge: .maxX, isStatic: true))
        let before = place(panel).minY
        XCTAssertTrue(screen.handle("go")); RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(abs(place(panel).minY - before), 40)
        XCTAssertTrue(screen.application?.page != nil && screen.platformView != nil)
    }

    func testClosedPopoverIsReleased() throws {
        weak var released: LoomPopoverHandle?
        try autoreleasepool {
            let handle = try open()
            released = handle
            handle.close(animated: false)
        }
        XCTAssertNil(released)
    }
}
