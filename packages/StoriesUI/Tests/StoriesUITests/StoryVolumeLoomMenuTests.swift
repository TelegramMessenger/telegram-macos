import AppKit
import LoomCore
import LoomUI
import LoomAppKit; import FoundationUtils; import Colors
import XCTest
@testable import StoriesUI
import LoomTelegram
import LoomCompiler

final class StoryVolumeLoomMenuTests: XCTestCase {
    private func bundledDocument() throws -> Document {
        let package = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = package.appendingPathComponent("Sources/StoriesUI/Loom/stories.viewer-volume.loomb")
        return try Document(data: try LoomScreenBuild.binary(at: url, profile: .telegram))
    }

    private func pointer(_ type: NSEvent.EventType, fraction: CGFloat, in slider: LoomView) throws -> NSEvent {
        let window = try XCTUnwrap(slider.window)
        let point = slider.convert(NSPoint(x: 34 + 7 + 139 * fraction, y: 6 + 13), to: nil)
        return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }

    func testBundledSliderKeepsBetaLayoutAndSnapsOnlyPointerChanges() throws {
        let document = try bundledDocument()
        let context = LoomUIContext(theme: .light, localize: { $0 })
        var amounts: [Float] = []
        let view = StoryVolumeLoomMenu.makeContent(document, context: context, value: 0.25) { amounts.append($0) }
        let size = LoomMenuLayout.measure(view, maxHeight: 600, screenHeight: 880)
        XCTAssertEqual(size, CGSize(width: 200, height: 38))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.close() }
        view.updateNow()

        let track = try XCTUnwrap(view.element(id: "track"))
        let thumb = try XCTUnwrap(view.element(id: "thumb"))
        let control = try XCTUnwrap(view.element(id: "volume"))
        XCTAssertNil(view.nativeView(for: control))
        XCTAssertEqual(view.rect(of: track), NSRect(x: 43, y: 16, width: 141, height: 6))
        XCTAssertEqual(view.rect(of: thumb), NSRect(x: 73.75, y: 14, width: 6, height: 10))
        XCTAssertEqual(view.rect(of: control), NSRect(x: 34, y: 6, width: 159, height: 26))
        XCTAssertTrue(view.hitTest(NSPoint(x: 90, y: 19)) === view)

        let firstPress = try pointer(.leftMouseDown, fraction: 0.07, in: view)
        XCTAssertTrue(view.acceptsFirstMouse(for: firstPress))
        view.mouseDown(with: firstPress)
        for fraction: CGFloat in [0.4, 0.55, 0.91, 0.95] {
            view.mouseDragged(with: try pointer(.leftMouseDragged, fraction: fraction, in: view))
        }
        view.mouseUp(with: try pointer(.leftMouseUp, fraction: 0.8, in: view))
        XCTAssertEqual(amounts, [0, 0.4, 0.5, 0.91, 1, 1])
        view.updateNow()
        XCTAssertEqual(view.rect(of: thumb), NSRect(x: 178, y: 14, width: 6, height: 10))

        let slider = try XCTUnwrap(view.accessibilityChildren()?.first as? NSAccessibilityElement)
        XCTAssertFalse(try XCTUnwrap(slider.accessibilityLabel()).isEmpty)
        XCTAssertEqual(slider.accessibilityRole(), .slider)
        XCTAssertEqual(slider.accessibilityValue() as? String, "100%")
        XCTAssertTrue(slider.accessibilityPerformDecrement())
        XCTAssertEqual(slider.accessibilityValue() as? String, "95%")
        XCTAssertEqual(amounts.last, 0.95)
        XCTAssertTrue(slider.accessibilityPerformIncrement())
        XCTAssertEqual(amounts.last, 1)
    }

    func testNamedVolumePanelDoesNotPauseTheStory() throws {
        let document = try bundledDocument()
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 480, height: 500))
        let window = NSWindow(contentRect: host.bounds, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }
        let presenter = LoomMenuPresenter(entries: [.init(title: "", enabled: false)],
            style: .init(backdrop: .veil, dark: false, fill: CGColor(gray: 1, alpha: 1))) { _ in
            StoryVolumeLoomMenu.makeContent(document, context: .init(theme: .light, localize: { $0 }), value: 0.5) { _ in }
        }
        var volumeView: LoomView?
        presenter.onLevel = { view, _ in volumeView = view }
        presenter.name = StoryVolumeLoomMenu.make(volume: 0.5) { _ in }.name
        presenter.blocksParentInput = true
        defer {
            presenter.close()
        }
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: NSPoint(x: 80, y: 300),
            modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        presenter.show(event: event, from: host)

        let menuFrame = try XCTUnwrap(presenter.menuFrame)
        XCTAssertEqual(menuFrame.size, NSSize(width: 240, height: 78))
        let content = try XCTUnwrap(volumeView)
        let hostWindow = try XCTUnwrap(content.window)
        XCTAssertEqual(hostWindow.convertToScreen(content.convert(content.bounds, to: nil)), menuFrame.insetBy(dx: 20, dy: 20))
        XCTAssertTrue(LoomMenuPresenter.isShown)
        var state = StoryInteraction.State()
        state.windowIsKey = true
        state.hasMenu = StoryInteraction.menuIsShown
        XCTAssertFalse(state.isPaused)
        presenter.name = nil
        state.hasMenu = StoryInteraction.menuIsShown
        XCTAssertTrue(state.isPaused)
    }

    func testStoryResumesOnlyAfterTheReactionsWindowAndEveryOtherBlockerAreGone() {
        let previous = Platform.current
        let windows = HeadlessWindows()
        Platform.install(Platform.headless(windows: windows))
        defer { Platform.install(previous) }
        var state = StoryInteraction.State()
        state.windowIsKey = true
        let reactions = NSObject(), other = NSObject()
        func refresh() { state.hasMenu = StoryInteraction.menuIsShown }

        refresh()
        XCTAssertFalse(state.isPaused)

        windows.setName("sticker-picker", of: other)
        refresh()
        XCTAssertFalse(state.isPaused)

        windows.setName("reactions", of: reactions)
        refresh()
        XCTAssertTrue(state.isPaused)

        state.hasPopover = true
        windows.close(reactions)
        refresh()
        XCTAssertFalse(state.hasMenu)
        XCTAssertTrue(state.isPaused)

        state.hasPopover = false
        XCTAssertFalse(state.isPaused)
    }

    func testAReleasedReactionsWindowNoLongerPausesTheStory() {
        let previous = Platform.current
        let windows = HeadlessWindows()
        Platform.install(Platform.headless(windows: windows))
        defer { Platform.install(previous) }
        var state = StoryInteraction.State()
        state.windowIsKey = true
        weak var released: NSObject?
        autoreleasepool {
            let reactions = NSObject()
            released = reactions
            windows.setName("reactions", of: reactions)
            state.hasMenu = StoryInteraction.menuIsShown
            XCTAssertTrue(state.isPaused)
        }
        XCTAssertNil(released)
        state.hasMenu = StoryInteraction.menuIsShown
        XCTAssertFalse(state.isPaused)
    }
}
