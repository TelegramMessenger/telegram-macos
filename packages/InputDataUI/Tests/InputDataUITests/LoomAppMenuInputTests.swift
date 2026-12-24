import Foundation
import LoomCore
import LoomTelegram
import LoomUI
import XCTest
@testable import InputDataUI

final class LoomAppMenuInputTests: XCTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        #if os(macOS)
        try XCTSkipIf(NSScreen.screens.isEmpty, "menu presentation requires an active display")
        #endif
        UITestBootstrap.install()
    }
    private func menuWindow() -> (Window, LoomPlatformView) {
        let previous = LoomAppMenuHooks.context
        LoomAppMenuHooks.context = { _ in LoomUIContext(theme: .light, localize: { $0 }) }
        let window = UITestBootstrap.window(420, 300, x: 200, titled: true, key: true)
        let anchor = LoomPlatformView(frame: CGRect(x: 0, y: 0, width: 420, height: 300))
        window.contentView?.addSubview(anchor)
        window.makeKeyAndOrderFront(nil)
        addTeardownBlock { LoomMenuPresenter.closeAll(); window.close(); LoomAppMenuHooks.context = previous }
        return (window, anchor)
    }
    func testMenusUseLegacyKeyboardPrioritiesUntilTheyClose() throws {
        let (window, anchor) = menuWindow()
        let owner = NSObject()
        var received: [String] = []
        window.set(.Delete, nil, with: owner) { _ in received.append("delete"); return .invoked }
        window.set(.Tab, nil, with: owner, priority: .high) { _ in received.append("tab"); return .invoked }
        window.set(.DownArrow, .command, with: owner) { _ in received.append("command-down"); return .invoked }
        let openingEvent = UITestBootstrap.event(.rightMouseDown, in: window, at: CGPoint(x: 100, y: 180))
        for mode in [LoomMenuPresenter.AppearMode.click, .hover] {
            var pickCount = 0
            let menu = LoomMenuHost()
            menu.items.append(ContextMenuItem("Reply", handler: { pickCount += 1 }))
            LoomAppMenu(menu: menu, appearMode: mode).show(event: openingEvent, view: anchor)
            XCTAssertTrue(menu.isShown)
            UITestBootstrap.press(.Delete, "\u{7f}", in: window)
            UITestBootstrap.press(.Delete, "\u{7f}", .option, in: window)
            UITestBootstrap.press(.Tab, "\t", in: window)
            UITestBootstrap.press(.DownArrow, "\u{f701}", .command, in: window)
            XCTAssertEqual(received, ["command-down"])
            XCTAssertTrue(menu.isShown)
            UITestBootstrap.press(.DownArrow, "\u{f701}", in: window)
            UITestBootstrap.press(.Return, "\r", in: window)
            XCTAssertEqual(pickCount, 1)
            XCTAssertFalse(menu.isShown)
            LoomAppMenu(menu: menu, appearMode: mode).show(event: openingEvent, view: anchor)
            XCTAssertTrue(menu.isShown)
            UITestBootstrap.press(.Escape, "\u{1b}", in: window)
            XCTAssertFalse(menu.isShown)
            XCTAssertEqual(pickCount, 1)
            UITestBootstrap.press(.Delete, "\u{7f}", .option, in: window)
            UITestBootstrap.press(.Tab, "\t", in: window)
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
        UITestBootstrap.copy(in: window)
        wait(for: [copied], timeout: 1)
        XCTAssertFalse(oldest.isShown)
        XCTAssertFalse(newest.isShown)
        UITestBootstrap.copy(in: window)
        XCTAssertEqual(received, ["newest-copy", "parent-copy"])
    }
    #if !os(macOS)
    func testTheWindowTakesPasteAndNamedShortcutsAndLeavesTheirVariants() {
        let window = UITestBootstrap.window(420, 300)
        var received: [String] = []
        window.pastehandler = { received.append("paste"); return true }
        PortableWindow.commands = { $0.keyPress == KeyboardKey.K.rawValue ? ["quick_search"] : [] }
        defer { PortableWindow.commands = { _ in [] } }
        window.set(shortcut: "quick_search", with: self) { _ in received.append("search"); return .invoked }
        UITestBootstrap.press(.V, "v", .command, in: window)
        UITestBootstrap.press(.V, "V", [.command, .shift], in: window)
        UITestBootstrap.press(.V, "v", in: window)
        UITestBootstrap.press(.K, "k", .command, in: window)
        XCTAssertEqual(received, ["paste", "search"])
    }
    #endif
    func testLoomMenuRequiresOptInToOpenOverAnotherMenu() throws {
        let window = UITestBootstrap.window(420, 300, x: 200, titled: true, key: true)
        let document = try XCTUnwrap(LoomMenuDocument.document)
        let context = LoomUIContext(theme: .light, localize: { $0 })
        let parentView = LoomView(document: document, context: context, trust: .app)
        let top = LoomView(document: document, context: context, trust: .app)
        let anchor = top.popoverAnchor(frame: CGRect(x: 45, y: 10, width: 35, height: 35), slot: "nested")
        parentView.frame = CGRect(x: 0, y: 0, width: 420, height: 300)
        window.contentView?.addSubview(parentView)
        window.makeKeyAndOrderFront(nil)
        defer {
            LoomMenuPresenter.closeAll()
            window.close()
        }
        let opening = UITestBootstrap.event(.rightMouseDown, in: window, at: CGPoint(x: 100, y: 180))
        let parentOptions = LoomMenuOptions(topPanel: .init(view: top, size: CGSize(width: 180, height: 55)))
        weak var parent: LoomMenuPresenter?
        parentView.withMenu(parentOptions) {
            parent = parentView.showMenu([LoomMenuItem(title: "Parent", reply: .string("parent"))], context: context, media: nil, hasIcon: { _ in false }, event: opening) { _ in
                XCTFail("Picking the nested menu must not select the parent item")
            }
        }
        XCTAssertEqual(parent?.isClosed, false)
        let menuWindow = try XCTUnwrap(top.hostWindow)
        let point = anchor.convert(CGPoint(x: anchor.bounds.midX, y: anchor.bounds.midY), to: nil)
        let nestedOpening = UITestBootstrap.event(.rightMouseDown, in: menuWindow, at: point)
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
        #if os(macOS)
        XCTAssertTrue(anchor.isAccessibilitySelected())
        #endif
        child?.close()
        #if os(macOS)
        XCTAssertFalse(anchor.isAccessibilitySelected())
        #endif
        XCTAssertEqual(parent?.isClosed, false)
        XCTAssertTrue(selections.isEmpty)
        presentChild()
        let presenter = try XCTUnwrap(child)
        func key(_ key: KeyboardKey, _ text: String) -> PlatformInputEvent { UITestBootstrap.event(.keyDown, in: menuWindow, key: key, text) }
        XCTAssertTrue(presenter.handleKeyDown(key(.DownArrow, "\u{f701}")))
        XCTAssertTrue(presenter.handleKeyDown(key(.Return, "\r")))
        XCTAssertEqual(selections, ["quick"])
        XCTAssertEqual(child?.isClosed, true)
        XCTAssertEqual(parent?.isClosed, true)
    }
    func testAnimatedAccessoryMountsDirectlyInTheLoomMenu() throws {
        let (window, anchor) = menuWindow()
        final class Artwork: LoomHostedLayer {
            #if os(macOS)
            let layer = CALayer()
            func hosted(in view: NSView?) { host = view }
            #else
            let layer = SimpleLayer()
            var mountLayer: LoomHostLayer { layer }
            func mount(in host: LoomHost?) { self.host = host?.hostView }
            #endif
            weak var host: LoomPlatformView?
            func update(_ element: Element, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {}
        }
        final class Item: ContextMenuItem {
            let artwork = Artwork()
            lazy var accessory = LoomMenuLayerAccessory(size: CGSize(width: 16, height: 16)) { [artwork] in artwork }
            override var rowFields: [String: Any] { ["accessory": ["layer": accessory, "gap": 6]] }
        }
        let item = Item("Reaction", handler: {})
        let menu = LoomMenuHost()
        menu.items.append(item)
        let host = LoomAppMenu(menu: menu)
        let event = UITestBootstrap.event(.rightMouseDown, in: window, at: CGPoint(x: 100, y: 180))
        host.show(event: event, view: anchor)
        XCTAssertTrue(menu.isShown)
        XCTAssertTrue(item.artwork.host is LoomView)
        #if os(macOS)
        XCTAssertNotNil(item.artwork.layer.superlayer)
        #endif
        XCTAssertEqual(item.artwork.layer.frame.size, CGSize(width: 16, height: 16))
    }
    func testMenuImagesDeduplicatesSameImage() {
        let image = UITestBootstrap.pixels(8, 8)
        let store = LoomAppMenuImages(fallback: nil)
        let first = store.register(image)
        let second = store.register(image)
        XCTAssertEqual(first, second)
    }
    func testWaitingMenuEarlyReturnDoesNotLeakInShown() throws {
        let detachedAnchor = LoomPlatformView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        let event = UITestBootstrap.event(.rightMouseDown, in: nil)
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
    func testMenuImageCacheFollowsTheItemImages() throws {
        let firstIcon = LoomImage(UITestBootstrap.pixels(18, 18)), secondIcon = LoomImage(UITestBootstrap.pixels(18, 18))
        let firstCheck = LoomImage(UITestBootstrap.pixels(16, 16)), secondCheck = LoomImage(UITestBootstrap.pixels(16, 16))
        let menu = LoomMenuHost()
        let item = ContextMenuItem("Item", handler: {}, image: firstIcon, state: .on)
        item.stateOnImage = firstCheck
        menu.items.append(item)
        let appMenu = LoomAppMenu(menu: menu)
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
