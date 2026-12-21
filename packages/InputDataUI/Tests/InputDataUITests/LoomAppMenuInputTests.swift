import AppKit
import LoomCore
import LoomTelegram
import LoomUI
import LoomAppKit; import FoundationUtils; import Colors
import XCTest
@testable import InputDataUI

final class LoomAppMenuInputTests: XCTestCase {
    private final class KeyWindow: Window {
        override var isKeyWindow: Bool { true }
    }
    override func setUpWithError() throws {
        try super.setUpWithError()
        try XCTSkipIf(NSScreen.screens.isEmpty, "menu presentation requires an active display")
    }
    private func menuWindow() -> (KeyWindow, NSView) {
        UITestBootstrap.install()
        let previous = LoomAppMenuHooks.context
        LoomAppMenuHooks.context = { _ in LoomUIContext(theme: .light, localize: { $0 }) }
        let window = KeyWindow(contentRect: NSRect(x: 200, y: 200, width: 420, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let anchor = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 300))
        window.contentView = anchor
        window.makeKeyAndOrderFront(nil)
        addTeardownBlock { LoomMenuPresenter.closeAll(); window.close(); LoomAppMenuHooks.context = previous }
        return (window, anchor)
    }
    func testMenusUseLegacyKeyboardPrioritiesUntilTheyClose() throws {
        let (window, anchor) = menuWindow()
        let owner = NSObject()
        var received: [String] = []
        window.set(handler: { _ in received.append("delete"); return .invoked }, with: owner, for: .Delete, priority: .low)
        window.set(handler: { _ in received.append("tab"); return .invoked }, with: owner, for: .Tab, priority: .high)
        window.set(handler: { _ in received.append("command-down"); return .invoked }, with: owner, for: .DownArrow, priority: .low, modifierFlags: [.command])
        func send(_ code: UInt16, _ characters: String, flags: NSEvent.ModifierFlags = []) throws {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
            NSApp.sendEvent(event)
        }
        let openingEvent = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: NSPoint(x: 100, y: 180), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        for mode in [LoomMenuPresenter.AppearMode.click, .hover] {
            var pickCount = 0
            let menu = LoomMenuHost()
            menu.items.append(ContextMenuItem("Reply", handler: { pickCount += 1 }))
            LoomAppMenu(menu: menu, appearMode: mode).show(event: openingEvent, view: anchor)
            XCTAssertTrue(menu.isShown)
            try send(51, "\u{7f}")
            try send(51, "\u{7f}", flags: .option)
            try send(48, "\t")
            try send(125, "\u{f701}", flags: .command)
            XCTAssertEqual(received, ["command-down"])
            XCTAssertTrue(menu.isShown)
            try send(125, "\u{f701}")
            try send(36, "\r")
            XCTAssertEqual(pickCount, 1)
            XCTAssertFalse(menu.isShown)
            LoomAppMenu(menu: menu, appearMode: mode).show(event: openingEvent, view: anchor)
            XCTAssertTrue(menu.isShown)
            try send(53, "\u{1b}")
            XCTAssertFalse(menu.isShown)
            XCTAssertEqual(pickCount, 1)
            try send(51, "\u{7f}", flags: .option)
            try send(48, "\t")
            XCTAssertEqual(received, ["command-down", "delete", "tab"])
            received.removeAll()
        }
        window.copyhandler = { received.append("parent-copy") }
        let oldest = LoomMenuHost()
        oldest.items.append(ContextMenuItem("Copy Older", handler: { received.append("older-copy") }, keyEquivalent: .cmdc))
        let newest = LoomMenuHost()
        let copied = expectation(description: "The newest menu receives Edit → Copy")
        newest.items.append(ContextMenuItem("Copy Newest", handler: {
            received.append("newest-copy")
            copied.fulfill()
        }, keyEquivalent: .cmdc))
        LoomAppMenu(menu: oldest).show(event: openingEvent, view: anchor)
        LoomAppMenu(menu: newest).show(event: openingEvent, view: anchor)
        XCTAssertTrue(oldest.isShown)
        XCTAssertTrue(newest.isShown)
        window.copyFromFirstResponder(window)
        wait(for: [copied], timeout: 1)
        XCTAssertFalse(oldest.isShown)
        XCTAssertFalse(newest.isShown)
        window.copyFromFirstResponder(window)
        XCTAssertEqual(received, ["newest-copy", "parent-copy"])
    }
    func testLoomMenuRequiresOptInToOpenOverAnotherMenu() throws {
        UITestBootstrap.install()
        let frame = NSRect(x: 200, y: 200, width: 420, height: 300)
        let window = KeyWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let document = try XCTUnwrap(LoomMenuDocument.document)
        let context = LoomUIContext(theme: .light, localize: { $0 })
        let parentView = LoomView(document: document, context: context, trust: .app)
        let top = LoomView(document: document, context: context, trust: .app)
        let anchor = top.popoverAnchor(frame: NSRect(x: 45, y: 10, width: 35, height: 35), slot: "nested")
        window.contentView = parentView
        window.makeKeyAndOrderFront(nil)
        defer {
            LoomMenuPresenter.closeAll()
            window.close()
        }
        let opening = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: NSPoint(x: 100, y: 180), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        let parentOptions = LoomMenuOptions(topPanel: .init(view: top, size: NSSize(width: 180, height: 55)))
        weak var parent: LoomMenuPresenter?
        parentView.withMenu(parentOptions) {
            parent = parentView.showMenu([LoomMenuItem(title: "Parent", reply: .string("parent"))], context: context, media: nil, hasIcon: { _ in false }, event: opening) { _ in
                XCTFail("Picking the nested menu must not select the parent item")
            }
        }
        XCTAssertEqual(parent?.isClosed, false)
        let menuWindow = try XCTUnwrap(top.window)
        let point = anchor.convert(NSPoint(x: anchor.bounds.midX, y: anchor.bounds.midY), to: nil)
        let nestedOpening = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [], timestamp: 0, windowNumber: menuWindow.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        let children = [LoomMenuItem(title: "Set As Quick", reply: .string("quick"))]
        XCTAssertNil(top.showMenu(children, context: context, media: nil, hasIcon: { _ in false }, event: nestedOpening) { _ in })
        var options = LoomMenuOptions(anchor: anchor)
        options.allowsNestedPresentation = true
        var selections: [String] = []
        var child: LoomMenuPresenter?
        func presentChild() {
            top.withMenu(options) {
                child = top.showMenu(children, context: context, media: nil, hasIcon: { _ in false }, event: nestedOpening) { item in
                    selections.append(item.reply.text)
                }
            }
        }
        presentChild()
        XCTAssertEqual(child?.isClosed, false)
        XCTAssertTrue(anchor.isAccessibilitySelected())
        child?.close()
        XCTAssertFalse(anchor.isAccessibilitySelected())
        XCTAssertEqual(parent?.isClosed, false)
        XCTAssertTrue(selections.isEmpty)
        presentChild()
        let presenter = try XCTUnwrap(child)
        func key(_ code: UInt16, _ text: String) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: menuWindow.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code))
        }
        XCTAssertTrue(presenter.handleKeyDown(try key(125, "\u{f701}")))
        XCTAssertTrue(presenter.handleKeyDown(try key(36, "\r")))
        XCTAssertEqual(selections, ["quick"])
        XCTAssertEqual(child?.isClosed, true)
        XCTAssertEqual(parent?.isClosed, true)
    }
    func testAnimatedAccessoryMountsDirectlyInTheLoomMenu() throws {
        let (window, anchor) = menuWindow()
        final class Artwork: LoomHostedLayer {
            let layer = CALayer()
            weak var host: NSView?
            func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {}
            func hosted(in view: NSView?) { host = view }
        }
        final class Item: ContextMenuItem {
            let artwork = Artwork()
            lazy var accessory = LoomMenuLayerAccessory(size: NSSize(width: 16, height: 16)) { [artwork] in artwork }
            override var rowFields: [String: Any] { ["accessory": ["layer": accessory, "gap": 6]] }
        }
        let item = Item("Reaction", handler: {})
        let menu = LoomMenuHost()
        menu.items.append(item)
        let host = LoomAppMenu(menu: menu)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: NSPoint(x: 100, y: 180), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        host.show(event: event, view: anchor)
        XCTAssertTrue(menu.isShown)
        XCTAssertTrue(item.artwork.host is LoomView)
        XCTAssertNotNil(item.artwork.layer.superlayer)
        XCTAssertEqual(item.artwork.layer.frame.size, NSSize(width: 16, height: 16))
    }
    func testMenuImagesDeduplicatesSameCGImage() throws {
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: 8,
            height: 8,
            bitsPerComponent: 8,
            bytesPerRow: 32,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ))
        let image = try XCTUnwrap(context.makeImage())
        let store = LoomAppMenuImages(fallback: nil)
        let first = store.register(image)
        let second = store.register(image)
        XCTAssertEqual(first, second)
    }
    func testWaitingMenuEarlyReturnDoesNotLeakInShown() throws {
        UITestBootstrap.install()
        let detachedAnchor = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        let menu = LoomMenuHost()
        weak var weakHost: LoomAppMenu?
        autoreleasepool {
            let host = LoomAppMenu(menu: menu)
            weakHost = host
            host.show(event: event, view: detachedAnchor)
            menu.items = [ContextMenuItem("Later", handler: {})]
        }
        XCTAssertNil(weakHost)
    }
    func testMenuImageCacheRejectsNewImageWithReusedIdentity() throws {
        func makeImage(_ color: NSColor, size: NSSize = NSSize(width: 18, height: 18)) -> NSImage {
            let image = NSImage(size: size, flipped: false) { rect in
                color.setFill()
                rect.fill()
                return true
            }
            image.cacheMode = .never
            return image
        }
        let sharedId = ObjectIdentifier(NSObject())
        let firstIcon = makeImage(.red)
        let secondIcon = makeImage(.green)
        let firstCheck = makeImage(.blue, size: NSSize(width: 16, height: 16))
        let secondCheck = makeImage(.yellow, size: NSSize(width: 16, height: 16))
        let menu = LoomMenuHost()
        let item = ContextMenuItem("Item", handler: {}, image: firstIcon, state: .on)
        item.stateOnImage = firstCheck
        menu.items.append(item)
        let appMenu = LoomAppMenu(menu: menu)
        appMenu.testImageIdentity = { _ in sharedId }
        let first = appMenu.entries(menu)
        let repeated = appMenu.entries(menu)
        item.image = secondIcon
        item.stateOnImage = secondCheck
        let replaced = appMenu.entries(menu)
        guard case let .record(firstRecord) = first.first?.data,
              case let .record(repeatedRecord) = repeated.first?.data,
              case let .record(replacedRecord) = replaced.first?.data else {
            XCTFail("Expected menu entry records")
            return
        }
        XCTAssertNotNil(firstRecord["image"])
        XCTAssertNotNil(firstRecord["checkImage"])
        XCTAssertEqual(firstRecord["image"], repeatedRecord["image"])
        XCTAssertEqual(firstRecord["checkImage"], repeatedRecord["checkImage"])
        XCTAssertNotEqual(firstRecord["image"], replacedRecord["image"])
        XCTAssertNotEqual(firstRecord["checkImage"], replacedRecord["checkImage"])
    }
    func testOnlyAttachedItemsRefreshTheirMenu() {
        let first = ContextMenuItem("First")
        let second = ContextMenuItem("Second")
        let menu = LoomMenuHost.menu([first])
        menu.items = [second]
        var refreshes = 0
        menu.changed = { _ in refreshes += 1 }
        first.title = "Detached"
        XCTAssertEqual(refreshes, 0)
        second.title = "Updated"
        second.isEnabled = false
        second.state = .on
        XCTAssertEqual(refreshes, 3)
        let row = LoomAppMenu(menu: menu).entries(menu).first
        XCTAssertEqual(row?.title, "Updated")
        XCTAssertEqual(row?.enabled, false)
    }
}
