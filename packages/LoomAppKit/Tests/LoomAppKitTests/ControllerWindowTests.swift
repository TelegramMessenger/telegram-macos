import AppKit
import KeyboardKey
import XCTest
@testable import LoomAppKit

final class ControllerWindowTests: XCTestCase {
    func testControllerLoadsOnceAndPublishesLifecycle() {
        let controller = FocusController()
        let host: any LoomControllerHost = controller
        var stage: [Bool] = []
        let subscription = host.viewOnStage.start(next: { stage.append($0) })
        defer { subscription.dispose() }

        XCTAssertFalse(controller.isLoaded())
        let frame = NSRect(x: 0, y: 0, width: 120, height: 100)
        host.loadViewIfNeeded(frame)
        host.loadViewIfNeeded(.zero)
        XCTAssertEqual(host.view.frame, frame)
        XCTAssertEqual(controller.loadCount, 1)
        XCTAssertEqual(controller.view.accessibilityLabel(), "Composer")
        XCTAssertEqual(controller.view.accessibilityIdentifier(), "composer")

        host.viewWillAppear(false)
        host.viewDidAppear(false)
        host.viewWillDisappear(false)
        host.viewDidDisappear(false)
        host.viewWillAppear(false)
        host.viewDidAppear(false)
        XCTAssertEqual(stage, [false, true, false, true])
        XCTAssertEqual(controller.loadCount, 1)
        XCTAssertEqual(controller.view.accessibilityIdentifier(), "composer")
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

        window.remove(object: owner, for: .Return, modifierFlags: .command, forceCheckFlags: true)
        _ = window.routeKeyDown(try key(.KeypadEnter, in: window, modifiers: .command), isKeyWindow: { true })
        XCTAssertEqual(invoked, 2)

        let event = try key(.Space, in: window)
        window.isPushToTalkEquaivalent = { $0 === event }
        XCTAssertTrue(window.performKeyEquivalent(with: event))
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

    func testAttachmentTracksIdentityWithoutRetainingWindow() {
        var attachment = WindowAttachment()
        weak var weakWindow: Window?
        autoreleasepool {
            let window = makeWindow()
            weakWindow = window
            XCTAssertTrue(attachment.update(window))
            XCTAssertFalse(attachment.update(window))
            XCTAssertTrue(attachment.window === window)
            window.close()
        }
        XCTAssertNil(weakWindow)
        XCTAssertNil(attachment.window)
        XCTAssertFalse(attachment.update(nil))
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
    override func firstResponder() -> NSResponder? { composer }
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
