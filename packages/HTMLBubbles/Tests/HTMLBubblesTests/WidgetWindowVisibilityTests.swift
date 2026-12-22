import Cocoa
import ColorPalette
import LoomAppKit
import TelegramTheme
import WidgetSandbox
import XCTest
@testable import HTMLBubbles

final class WidgetWindowVisibilityTests: NovaTestCase {
    private var previous: PlatformServicing!
    private var windows: HeadlessWindows!
    private var first: NSWindow!
    private var second: NSWindow!
    private var pending: [() -> Void] = []

    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false, drawingHandler: { _ in true })
        TelegramThemeHooks.install(TelegramThemeHooks(image: { _ in LoomImage(image) }, icons: { generateIcons(from: $0, bubbled: $1) }, setDefaultTheme: { _ in }, liteMode: { .standart }, darkAppearance: { theme }))
        telegramUpdateTheme(generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: .init(), liquidGlass: false), window: nil, animated: false)
        previous = Platform.current
        windows = HeadlessWindows()
        Platform.install(Platform.headless(windows: windows))
        WidgetFeed.shared.update()
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        WidgetFeed.shared.schedule = { [weak self] in self?.pending.append($0) }
        first = makeWindow()
        second = makeWindow()
    }

    override func tearDown() {
        _ = updates()
        WidgetFeed.shared.schedule = nil
        Platform.install(previous)
        super.tearDown()
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 200), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        windows.update(window) { $0 = PlatformWindowState(isKey: true, isVisible: true, isOrderedIn: true) }
        return window
    }

    private func makeState() -> HTMLBubbleState {
        HTMLBubbleState(html: "<p>preview</p>", outgoing: false, engine: .twidget, selfContained: true)
    }

    private var appearance: HTMLBubbleAppearance {
        HTMLBubbleAppearance(key: "window-visibility", css: "", dark: false, incoming: true)
    }

    private func updates() -> Int {
        let requested = pending
        pending = []
        requested.forEach { $0() }
        return requested.count
    }

    private func settle() {
        while updates() > 0 {}
    }

    private func replay(_ view: NSView, isVisible: () -> Bool, file: StaticString = #filePath, line: UInt = #line) {
        first.contentView?.addSubview(view)
        XCTAssertEqual(windows.observationCount(of: first), 1, file: file, line: line)
        settle()

        var trace: [String] = []
        func step(_ window: NSWindow, _ change: (inout PlatformWindowState) -> Void) {
            windows.update(window, change)
            trace.append("\(isVisible() ? "visible" : "hidden") \(updates())")
        }
        step(first) { $0.isKey = false }
        step(first) { $0.isMinimized = true; $0.isVisible = false }
        step(first) { $0.isMinimized = false }
        step(first) { $0.isVisible = true }
        XCTAssertEqual(trace, ["visible 0", "hidden 1", "hidden 0", "visible 1"], file: file, line: line)

        second.contentView?.addSubview(view)
        XCTAssertEqual(windows.observationCount(of: first), 0, file: file, line: line)
        XCTAssertEqual(windows.observationCount(of: second), 1, file: file, line: line)
        settle()
        trace = []
        step(first) { $0.isVisible = false }
        step(second) { $0.isVisible = false }
        step(first) { $0.isVisible = true }
        step(second) { $0.isVisible = true }
        XCTAssertEqual(trace, ["visible 0", "hidden 1", "hidden 0", "visible 1"], file: file, line: line)

        view.removeFromSuperview()
        view.removeFromSuperview()
        XCTAssertEqual(windows.observationCount, 0, file: file, line: line)
        settle()
        trace = []
        for window in [first!, second!] {
            step(window) { $0.isVisible = false }
            step(window) { $0.isVisible = true }
        }
        XCTAssertEqual(trace, Array(repeating: "hidden 0", count: 4), file: file, line: line)
    }

    func testAPassivePreviewUpdatesOncePerTransitionOfItsOwnWindow() throws {
        let state = makeState()
        state.widgetPreview = true
        let preview = try XCTUnwrap(HTMLPassivePreview(state: state, appearance: appearance))
        preview.update(displaySize: CGSize(width: 100, height: 100), viewport: CGSize(width: 100, height: 100))
        WidgetFeed.shared.register(state.twidgetBubble(appearance: appearance, width: 100).slot)
        replay(preview.view) { preview.isHTMLBubbleVisible }
    }

    func testAnInteractiveBubbleUpdatesOncePerTransitionOfItsOwnWindow() throws {
        let state = makeState()
        let bubble = try XCTUnwrap(HTMLInteractiveBubble())
        bubble.view.frame = NSRect(x: 0, y: 0, width: 100, height: 100)
        bubble.update(state: state, appearance: appearance, maxWidth: 100)
        WidgetFeed.shared.register(state.twidgetBubble(appearance: appearance, width: 100).slot)
        replay(bubble.view) { bubble.isHTMLBubbleVisible }
    }

    func testReleasedPreviewsLeaveNoObservation() throws {
        try autoreleasepool {
            let state = makeState()
            state.widgetPreview = true
            let preview = try XCTUnwrap(HTMLPassivePreview(state: state, appearance: appearance))
            let bubble = try XCTUnwrap(HTMLInteractiveBubble())
            first.contentView?.addSubview(preview.view)
            second.contentView?.addSubview(bubble.view)
            XCTAssertEqual(windows.observationCount, 2)
            windows.close(first)
            windows.close(second)
            XCTAssertFalse(preview.isHTMLBubbleVisible)
            XCTAssertFalse(bubble.isHTMLBubbleVisible)
            preview.view.removeFromSuperview()
            bubble.view.removeFromSuperview()
        }
        XCTAssertEqual(windows.observationCount, 0)
    }
}
