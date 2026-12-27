import AppKit
import Strings
import XCTest
@testable import LoomAppKit

final class ControllerWindowTests: XCTestCase {
    func testFilledTitlebarRestoresLatestRequestedChrome() {
        let window = makeWindow()
        window.applyChrome(.standard)
        window.showsFilledTitlebar = true
        XCTAssertEqual(window.titleVisibility, .visible)
        XCTAssertTrue(window.titlebarAppearsTransparent)
        window.applyChrome(.compact)
        window.showsFilledTitlebar = false
        XCTAssertEqual(window.titleVisibility, .visible)
        XCTAssertFalse(window.titlebarAppearsTransparent)
        window.showsFilledTitlebar = true
        window.applyChrome(.standard)
        XCTAssertEqual(window.titleVisibility, .visible)
        window.showsFilledTitlebar = false
        XCTAssertEqual(window.titleVisibility, .hidden)
    }

    func testControllerLoadsOnceAndPublishesLifecycle() {
        let controller = FocusController()
        var stage: [Bool] = []
        let subscription = controller.viewOnStage.start(next: { stage.append($0) })
        defer { subscription.dispose() }

        XCTAssertFalse(controller.isLoaded())
        let frame = NSRect(x: 0, y: 0, width: 120, height: 100)
        controller.loadViewIfNeeded(frame)
        controller.loadViewIfNeeded(.zero)
        XCTAssertEqual(controller.view.frame, frame)
        XCTAssertEqual(controller.loadCount, 1)
        XCTAssertEqual(controller.view.accessibilityLabel(), "Composer")
        XCTAssertEqual(controller.view.accessibilityIdentifier(), "composer")

        controller.viewWillAppear(false)
        controller.viewDidAppear(false)
        controller.viewWillDisappear(false)
        controller.viewDidDisappear(false)
        controller.viewWillAppear(false)
        controller.viewDidAppear(false)
        XCTAssertEqual(stage, [false, true, false, true])
        XCTAssertEqual(controller.loadCount, 1)
        XCTAssertEqual(controller.view.accessibilityIdentifier(), "composer")
    }

    func testResizeIgnoresMovesAndStopsTrackingReplacedView() {
        let controller = FocusController()
        controller.loadViewIfNeeded(NSRect(x: 0, y: 0, width: 120, height: 100))
        let original = controller.view
        original.setFrameOrigin(NSPoint(x: 10, y: 20))
        original.setFrameSize(NSSize(width: 140, height: 100))
        controller.installView(controller.composer)
        original.setFrameSize(NSSize(width: 160, height: 100))
        controller.composer.setFrameSize(NSSize(width: 80, height: 25))
        XCTAssertEqual(controller.resizeWidths, [120, 140, 80])
        XCTAssertEqual(controller.atomicSize.with { $0 }, controller.composer.frame.size)
    }

    func testDeinitReleasesRespondersInBothWindowsWithoutDisappearance() {
        let first = makeWindow()
        let second = makeWindow()
        defer {
            first.close()
            second.close()
        }
        weak var retainedByResponders: NSObject?
        autoreleasepool {
            let controller = LoomController()
            controller._window = first
            controller.viewDidAppear(false)
            controller._window = second
            let capture = NSObject()
            retainedByResponders = capture
            for window in [first, second] {
                window.set(responder: { [capture] in withExtendedLifetime(capture) { nil } }, with: controller, priority: .low)
            }
        }
        XCTAssertNil(retainedByResponders)
    }

    func testLatestEqualPriorityResponderWinsUntilItDisappears() {
        let window = makeWindow()
        defer { window.close() }
        let first = mount(in: window, priority: .modal)
        let second = mount(in: window, priority: .modal)
        let last = mount(in: window, priority: .low)
        XCTAssertTrue(window.firstResponder === second.composer)
        second.viewWillDisappear(false)
        window.applyResponderIfNeeded()
        XCTAssertTrue(window.firstResponder === first.composer)
        first.viewWillDisappear(false)
        window.applyResponderIfNeeded()
        XCTAssertTrue(window.firstResponder === last.composer)
        last.viewWillDisappear(false)
    }

    func testFocusReturnsFromModalAndPreservesAnActiveEditor() throws {
        let window = makeWindow()
        defer { window.close() }
        let screen = mount(in: window, priority: .low)
        let modal = mount(in: window, priority: .modal)
        XCTAssertTrue(window.firstResponder === modal.composer)

        let field = NSTextField(frame: NSRect(x: 0, y: 40, width: 80, height: 22))
        screen.view.addSubview(field)
        XCTAssertTrue(window.makeFirstResponder(field))
        let editor = try XCTUnwrap(field.currentEditor())
        window.applyResponderIfNeeded(try key(.Space, in: window))
        XCTAssertTrue(window.firstResponder === editor)

        modal.viewWillDisappear(false)
        modal.removeFromSuperview()
        modal.viewDidDisappear(false)
        window.applyResponderIfNeeded()
        XCTAssertTrue(window.firstResponder === screen.composer)

        let other = makeWindow()
        defer { other.close() }
        XCTAssertFalse(other.makeFirstResponder(screen.composer))
        screen.viewWillDisappear(false)
        screen.removeFromSuperview()
        screen.viewDidDisappear(false)
    }

    func testEscapePriorityFallsThroughAfterMenuAndModalUnregister() throws {
        let window = makeWindow()
        defer { window.close() }
        let screen = NSObject()
        let popover = NSObject()
        let modal = NSObject()
        let menu = NSObject()
        var invoked: [String] = []

        window.set(escape: { _ in
            invoked.append("screen")
            return .invoked
        }, with: screen)
        window.set(escape: { _ in
            invoked.append("popover")
            return .invoked
        }, with: popover, priority: .high)
        window.set(escape: { _ in
            invoked.append("modal")
            return .invoked
        }, with: modal, priority: .modal)
        window.set(escape: { _ in
            invoked.append("menu")
            return .invoked
        }, with: menu, priority: .supreme)

        for owner in [menu, modal, popover, screen] {
            _ = window.routeKeyDown(try key(.Escape, in: window), isKeyWindow: { true })
            window.removeAllHandlers(for: owner)
        }
        XCTAssertEqual(invoked, ["menu", "modal", "popover", "screen"])
    }

    func testPasteStaysInTheFocusedEditorUntilFocusIsCleared() {
        let window = makeWindow()
        defer { window.close() }
        let composer = PasteProbeEditor(frame: NSRect(x: 0, y: 0, width: 100, height: 25))
        let search = PasteProbeEditor(frame: NSRect(x: 0, y: 40, width: 100, height: 25))
        window.contentView?.addSubview(composer)
        window.contentView?.addSubview(search)
        window.set(responder: { composer }, with: composer, priority: .medium)
        XCTAssertTrue(window.makeFirstResponder(search))

        let firstPaste = expectation(description: "First paste delivered")
        search.onPaste = { firstPaste.fulfill() }
        composer.onPaste = { firstPaste.fulfill() }
        window.pasteToFirstResponder(window)
        wait(for: [firstPaste], timeout: 1)
        XCTAssertTrue(window.firstResponder === search)
        XCTAssertEqual(search.pasteCount, 1)
        XCTAssertEqual(composer.pasteCount, 0)

        XCTAssertTrue(window.makeFirstResponder(nil))

        let secondPaste = expectation(description: "Second paste delivered")
        search.onPaste = { secondPaste.fulfill() }
        composer.onPaste = { secondPaste.fulfill() }
        window.pasteToFirstResponder(window)
        wait(for: [secondPaste], timeout: 1)
        XCTAssertTrue(window.firstResponder === composer)
        XCTAssertEqual(search.pasteCount, 1)
        XCTAssertEqual(composer.pasteCount, 1)
    }

    func testReturnModifiersAndKeyEquivalentInterception() throws {
        let window = makeWindow()
        defer { window.close() }
        let owner = NSObject()
        var invoked = 0

        window.set(handler: { _ in
            invoked += 1
            return .invoked
        }, with: owner, for: .Return, priority: .high, modifierFlags: .command)
        _ = window.routeKeyDown(try key(.Return, in: window, modifiers: .command), isKeyWindow: { true })
        _ = window.routeKeyDown(try key(.KeypadEnter, in: window, modifiers: .command), isKeyWindow: { true })
        _ = window.routeKeyDown(try key(.Return, in: window), isKeyWindow: { true })
        XCTAssertEqual(invoked, 2)

        window.remove(.Return, .command, of: owner)
        _ = window.routeKeyDown(try key(.KeypadEnter, in: window, modifiers: .command), isKeyWindow: { true })
        XCTAssertEqual(invoked, 2)

        window.shortcuts = Shortcuts()
        window.shortcuts.callKey = { KeyboardShortcut(.Space) }
        XCTAssertTrue(window.performKeyEquivalent(with: try key(.Space, in: window)))
        XCTAssertFalse(window.performKeyEquivalent(with: try key(.Escape, in: window)))
    }

    func testScopedCopyHandlersUseTheLatestOwnerAndPreserveWindowCopy() {
        let window = makeWindow()
        defer { window.close() }
        let older = NSObject()
        let newer = NSObject()
        var copied: [String] = []
        window.copyhandler = { copied.append("window") }
        window.set(copyHandler: { copied.append("older") }, with: older)
        window.set(copyHandler: { copied.append("newer") }, with: newer)

        window.copyFromFirstResponder(window)
        window.removeAllHandlers(for: older)
        window.copyFromFirstResponder(window)
        window.removeAllHandlers(for: newer)
        window.copyFromFirstResponder(window)
        XCTAssertEqual(copied, ["newer", "newer", "window"])
    }

    func testControllerAndHandlersReleaseAcrossFiftyPresentations() {
        let window = makeWindow()
        defer { window.close() }
        for _ in 0 ..< 50 {
            weak var weakController: FocusController?
            weak var weakView: NSView?
            weak var weakHandler: NSObject?
            autoreleasepool {
                let controller = mount(in: window, priority: .modal)
                let handler = NSObject()
                weakController = controller
                weakView = controller.view
                weakHandler = handler
                window.rootViewController = controller
                window.set(escape: { [handler] _ in
                    withExtendedLifetime(handler) {}
                    return .invoked
                }, with: controller)
                controller.viewWillDisappear(false)
                controller.removeFromSuperview()
                controller.viewDidDisappear(false)
                _ = window.makeFirstResponder(nil)
            }
            XCTAssertNil(weakController)
            XCTAssertNil(weakView)
            XCTAssertNil(weakHandler)
            XCTAssertNil(window.rootViewController)
        }
    }

    func testAClosedWindowIsReleased() {
        weak var weakWindow: Window?
        autoreleasepool {
            let window = makeWindow()
            weakWindow = window
            window.close()
        }
        XCTAssertNil(weakWindow)
    }

    func testRestoresLegacyArchiveAndWritesCompatibleClassName() throws {
        let rect = NSRect(x: 81, y: 42, width: 480, height: 320)
        let archive = NSKeyedArchiver(requiringSecureCoding: false)
        archive.setClassName("TGUIKit.WindowSaver", for: LegacyWindowSaverFixture.self)
        archive.encode(LegacyWindowSaverFixture(rect: rect), forKey: NSKeyedArchiveRootObjectKey)

        let restored = try XCTUnwrap(WindowSaver.decode(archive.encodedData))
        XCTAssertEqual(restored.rect, rect)
        XCTAssertEqual(restored.requiredName, "fixture")
        XCTAssertTrue(restored.isFullScreen)

        let encoded = restored.archivedData()
        let oldReader = try NSKeyedUnarchiver(forReadingFrom: encoded)
        oldReader.requiresSecureCoding = false
        oldReader.setClass(LegacyWindowSaverFixture.self, forClassName: "TGUIKit.WindowSaver")
        XCTAssertEqual((oldReader.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? LegacyWindowSaverFixture)?.rect, rect)
        oldReader.finishDecoding()
    }

    func testOnlyASavedFrameIsRestored() {
        let window = makeWindow(), saved = WindowSaver(name: UUID().uuidString, rect: NSRect(x: 8, y: 9, width: 300, height: 200), isFullScreen: false)
        window.name = saved.requiredName
        XCTAssertFalse(window.initSaver())
        UserDefaults.standard.set(saved.archivedData(), forKey: "window_saver_\(window.name)")
        defer { UserDefaults.standard.removeObject(forKey: "window_saver_\(window.name)") }
        XCTAssertTrue(window.initSaver())
        XCTAssertEqual(window.frame, saved.rect)
    }

    private func makeWindow() -> Window {
        _ = NSApplication.shared
        let window = KeyWindow(contentRect: NSRect(x: 0, y: 0, width: 120, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        return window
    }

    private func mount(in window: Window, priority: HandlerPriority) -> FocusController {
        let controller = FocusController()
        controller.priority = priority
        window.contentView?.addSubview(controller.view)
        controller.viewWillAppear(false)
        controller.viewDidAppear(false)
        return controller
    }

    private func key(_ key: KeyboardKey, in window: Window, modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 1, windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: key.rawValue))
    }
}

private final class KeyWindow: Window {
    override var isKeyWindow: Bool { true }
}

private final class PasteProbeEditor: NSTextView {
    private(set) var pasteCount = 0
    var onPaste: (() -> Void)?

    override func paste(_ sender: Any?) {
        pasteCount += 1
        onPaste?()
    }
}

private final class FocusController: LoomController {
    let composer = NSTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 25))
    var loadCount = 0
    var resizeWidths: [CGFloat] = []

    override func viewDidResized(_ size: NSSize) {
        super.viewDidResized(size)
        resizeWidths.append(size.width)
    }
    var priority = HandlerPriority.low

    override func viewDidLoad() {
        super.viewDidLoad()
        loadCount += 1
        view.setAccessibilityLabel("Composer")
        view.setAccessibilityIdentifier("composer")
        view.addSubview(composer)
    }

    override var responderPriority: HandlerPriority { priority }
    override var hasNextResponder: Bool { true }
    override func firstResponder() -> LoomFocusTarget? { composer }
    override func nextResponder() -> NSResponder? { composer }
    override func becomeFirstResponder() -> Bool? { true }
}

final class LegacyWindowSaverFixture: NSObject, NSCoding {
    let rect: NSRect

    init(rect: NSRect) {
        self.rect = rect
    }

    init?(coder: NSCoder) {
        rect = coder.decodeRect(forKey: "rect")
    }

    func encode(with coder: NSCoder) {
        coder.encode(rect, forKey: "rect")
        coder.encode("fixture", forKey: "name")
        coder.encode(true, forKey: "isFullScreen")
    }
}
