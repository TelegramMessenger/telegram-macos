import LoomCompiler
import Foundation
import LoomCore
import LoomTelegram
@_spi(LoomTools) import LoomUI
import TelegramTheme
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
    func testClickingAnAnchoredMenuRowPicksOnce() throws {
        let (window, _) = menuWindow(), context = LoomUIContext(theme: .light, localize: { $0 })
        let document = try LoomCompiler.compile(#"Button { Text("More") }.frame(width: 40, height: 40).id("more")"#)
        let page = LoomView(document: document, context: context, frame: window.contentView!.bounds, trust: .app)
        window.contentView?.addSubview(page)
        page.updateNow()
        var options = LoomMenuOptions(event: UITestBootstrap.event(.mouseDown, in: window)), menu: LoomView?, picks: [Value] = []
        options.announceAccessibility = { menu = $0 }
        page.withMenu(options) {
            page.showMenu([LoomMenuItem(title: "Info", reply: .string("info"))], context: context, media: nil, hasIcon: { _ in false },
                          placement: .record(["glassAnchor": .string("more")])) { picks.append($0.reply) }
        }
        let view = try XCTUnwrap(menu), row = try XCTUnwrap(view.pageRect(id: "menu.0"))
        #if os(macOS)
        let point = view.convert(CGPoint(x: row.midX, y: row.midY), to: nil)
        view.mouseDown(with: try XCTUnwrap(UITestBootstrap.event(.mouseDown, in: view.hostWindow, at: point).loomEvent as? LoomPlatformEvent))
        view.mouseUp(with: try XCTUnwrap(UITestBootstrap.event(.mouseUp, in: view.hostWindow, at: point).loomEvent as? LoomPlatformEvent))
        #else
        XCTAssertTrue(view.automationTap(try XCTUnwrap(view.interactiveElement(at: CGPoint(x: row.midX, y: row.midY)))))
        #endif
        XCTAssertEqual(picks, [.string("info")])
    }
    func testMenusUseLegacyKeyboardPrioritiesUntilTheyClose() throws {
        let (window, anchor) = menuWindow()
        let owner = NSObject()
        var received: [String] = []
        window.set(.Delete, nil, with: owner) { _ in received.append("delete"); return .invoked }
        window.set(.Tab, nil, with: owner, priority: .high) { _ in received.append("tab"); return .invoked }
        window.set(.Tab, .control, with: owner, priority: .supreme) { _ in received.append("control-tab"); return .invoked }
        window.set(.DownArrow, .command, with: owner) { _ in received.append("command-down"); return .invoked }
        for (key, result) in [(KeyboardKey.J, KeyHandlerResult.rejected), (.Slash, .invoked), (.R, .invoked)] { window.set(key, .command, with: owner) { _ in if key == .R { received.append("window-r") }; return result } }
        window.set(shortcut: "quick_search", with: owner) { _ in .invoked }
        let openingEvent = UITestBootstrap.event(.rightMouseDown, in: window, at: CGPoint(x: 100, y: 180))
        for mode in [LoomMenuPresenter.AppearMode.click, .hover] {
            var pickCount = 0
            let menu = LoomMenuHost.menu([ContextMenuItem("Reply", handler: { pickCount += 1 }, keyEquivalent: .cmdr)])
            LoomAppMenu(menu: menu, appearMode: mode).show(event: openingEvent, view: anchor)
            XCTAssertTrue(menu.isShown)
            UITestBootstrap.press(.Delete, "\u{7f}", in: window)
            UITestBootstrap.press(.Delete, "\u{7f}", .option, in: window)
            [[], .shift, .control].forEach { UITestBootstrap.press(.Tab, "\t", $0, in: window) }
            UITestBootstrap.press(.DownArrow, "\u{f701}", .command, in: window)
            UITestBootstrap.press(.J, "j", .command, in: window)
            XCTAssertEqual(received, ["control-tab", "command-down"])
            XCTAssertTrue(menu.isShown)
            UITestBootstrap.press(.DownArrow, "\u{f701}", in: window)
            UITestBootstrap.press(.Return, "\r", in: window)
            XCTAssertEqual(pickCount, 1)
            XCTAssertFalse(menu.isShown)
            for leave in [{ UITestBootstrap.press(.Escape, "\u{1b}", in: window) }, { UITestBootstrap.press(.Slash, "/", .command, in: window) }, { window.perform(shortcut: "quick_search") }] {
                LoomAppMenu(menu: menu, appearMode: mode).show(event: openingEvent, view: anchor)
                XCTAssertTrue(menu.isShown)
                leave()
                XCTAssertFalse(menu.isShown)
            }
            LoomAppMenu(menu: menu, appearMode: mode).show(event: openingEvent, view: anchor)
            UITestBootstrap.press(.R, "r", .command, in: window)
            RunLoop.main.run(until: Date() + 0.2)
            XCTAssertEqual(pickCount, 2)
            LoomAppMenu(menu: LoomMenuHost.menu([ContextMenuItem("Pin", handler: {})]), appearMode: mode).show(event: openingEvent, view: anchor)
            UITestBootstrap.press(.R, "r", .command, in: window)
            XCTAssertEqual(received.popLast(), "window-r")
            UITestBootstrap.press(.Delete, "\u{7f}", .option, in: window)
            UITestBootstrap.press(.Tab, "\t", in: window)
            XCTAssertEqual(received, ["control-tab", "command-down", "delete", "tab"])
            received.removeAll()
        }
        window.copyhandler = { received.append("parent-copy") }
        let oldest = LoomMenuHost.menu([ContextMenuItem("Copy Older", handler: { received.append("older-copy") }, keyEquivalent: .cmdc)])
        let copied = expectation(description: "The newest menu receives Edit → Copy")
        let newest = LoomMenuHost.menu([ContextMenuItem("Copy Newest", handler: { received.append("newest-copy"); copied.fulfill() }, keyEquivalent: .cmdc)])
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
    func testArrowKeysOpenAndLeaveASubmenu() {
        let (window, anchor) = menuWindow(), menu = LoomMenuHost(), forward = ContextMenuItem("Forward"), chats = LoomMenuHost()
        var picked = 0
        chats.items.append(ContextMenuItem("Saved Messages", handler: { picked += 1 }))
        (forward.documentSubmenu, menu.items) = (chats, [forward])
        LoomAppMenu(menu: menu).show(event: UITestBootstrap.event(.rightMouseDown, in: window, at: CGPoint(x: 100, y: 180)), view: anchor)
        for (key, text) in [(KeyboardKey.DownArrow, "\u{f701}"), (.RightArrow, "\u{f703}"), (.Escape, "\u{1b}"), (.RightArrow, "\u{f703}"), (.LeftArrow, "\u{f702}"), (.RightArrow, "\u{f703}"), (.Return, "\r")] { UITestBootstrap.press(key, text, in: window) }
        XCTAssertEqual(picked, 1)
    }
    #endif
    func testLoomMenuRequiresOptInToOpenOverAnotherMenu() throws {
        let (window, _) = menuWindow()
        let document = try XCTUnwrap(LoomMenuDocument.document)
        let context = LoomUIContext(theme: .light, localize: { $0 })
        let parentView = LoomView(document: document, context: context, trust: .app), top = LoomView(document: document, context: context, trust: .app)
        let anchor = top.popoverAnchor(frame: CGRect(x: 45, y: 10, width: 35, height: 35), slot: "nested")
        parentView.frame = CGRect(x: 0, y: 0, width: 420, height: 300)
        window.contentView?.addSubview(parentView)
        let opening = UITestBootstrap.event(.rightMouseDown, in: window, at: CGPoint(x: 100, y: 180))
        let parentOptions = LoomMenuOptions(topPanel: .init(view: top, size: CGSize(width: 180, height: 55)))
        weak var parent: LoomMenuPresenter?
        parentView.withMenu(parentOptions) { parent = parentView.showMenu([LoomMenuItem(title: "Parent", reply: .string("parent"))], context: context, media: nil, hasIcon: { _ in false }, event: opening) { _ in XCTFail("Picking the nested menu must not select the parent item") } }
        XCTAssertEqual(parent?.isClosed, false)
        let menuWindow = try XCTUnwrap(top.hostWindow)
        let point = anchor.convert(CGPoint(x: anchor.bounds.midX, y: anchor.bounds.midY), to: nil)
        let nestedOpening = UITestBootstrap.event(.rightMouseDown, in: menuWindow, at: point)
        let children = [LoomMenuItem(title: "Set As Quick", reply: .string("quick"))]
        XCTAssertNil(top.showMenu(children, context: context, media: nil, hasIcon: { _ in false }, event: nestedOpening) { _ in })
        var options = LoomMenuOptions(anchor: anchor)
        options.allowsNestedPresentation = true
        var selections = [String](), child: LoomMenuPresenter?
        func presentChild() { top.withMenu(options) { child = top.showMenu(children, context: context, media: nil, hasIcon: { _ in false }, event: nestedOpening) { selections.append($0.reply.text) } } }
        presentChild()
        XCTAssertEqual(child?.isClosed, false)
        #if os(macOS)
        XCTAssertTrue(anchor.isAccessibilitySelected())
        #endif
        child?.close()
        #if os(macOS)
        XCTAssertFalse(anchor.isAccessibilitySelected())
        #endif
        XCTAssertEqual([parent?.isClosed, selections.isEmpty], [false, true])
        presentChild()
        let presenter = try XCTUnwrap(child)
        func key(_ key: KeyboardKey, _ text: String) -> PlatformInputEvent { UITestBootstrap.event(.keyDown, in: menuWindow, key: key, text) }
        XCTAssertTrue(presenter.handleKeyDown(key(.DownArrow, "\u{f701}")))
        XCTAssertTrue(presenter.handleKeyDown(key(.Return, "\r")))
        XCTAssertEqual(selections, ["quick"])
        XCTAssertEqual([child?.isClosed, parent?.isClosed], [true, true])
    }
    func testTheMenuOfADarkPageIsDarkInALightAppAndShowsItsPictures() throws {
        let previous = (InputDataUIHooks.mainWindow, InputDataUIHooks.loomEnvironment)
        addTeardownBlock { InputDataUIHooks.install(mainWindow: previous.0, loomEnvironment: previous.1) }
        InputDataUIHooks.install(mainWindow: previous.0) { theme in LoomUIEnvironment { LoomUIContext(theme: theme.colors.isDark ? .dark : .light, localize: { $0 }) } }
        for (theme, look) in [(LoomTheme.light, nil), (.light, darkAppearance), (.dark, nil)] {
            let window = menuWindow().0, context = LoomUIContext(theme: theme, localize: { $0 })
            let page = try LoomScreenController(.binary(LoomCompiler.compile("Text(\"Page\")").encoded()), environment: LoomUIEnvironment { context })
            (page.images, page.presentationOverride) = (LoomImagePipeline(), look)
            page.loadViewIfNeeded(CGRect(x: 0, y: 0, width: 420, height: 300))
            let view = try XCTUnwrap(page.loomView), event = UITestBootstrap.event(.rightMouseDown, in: window, at: CGPoint(x: 100, y: 180))
            window.contentView?.addSubview(view)
            var menu: LoomMenuPresenter?, images: LoomImageSource?
            menu = view.showMenu([LoomMenuItem(title: "Remove", reply: .int(1))], context: LoomUIContext(theme: .light, localize: { $0 }), media: nil, hasIcon: { _ in false }, event: event) { _ in images = menu?.pickedRow?.content.images }
            XCTAssertEqual(menu?.style.dark, look != nil || theme.isDark)
            for (key, text) in [(KeyboardKey.DownArrow, "\u{f701}"), (.Return, "\r")] { XCTAssertEqual(menu?.handleKeyDown(UITestBootstrap.event(.keyDown, in: window, key: key, text)), true) }
            XCTAssertTrue(images != nil && images === page.images)
        }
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
        let item = Item("Reaction", handler: {}), menu = LoomMenuHost.menu([item])
        LoomAppMenu(menu: menu).show(event: UITestBootstrap.event(.rightMouseDown, in: window, at: CGPoint(x: 100, y: 180)), view: anchor)
        XCTAssertTrue(menu.isShown)
        XCTAssertTrue(item.artwork.host is LoomView)
        #if os(macOS)
        XCTAssertNotNil(item.artwork.layer.superlayer)
        #endif
        XCTAssertEqual(item.artwork.layer.frame.size, CGSize(width: 16, height: 16))
    }
    func testMenuImagesDeduplicatesSameImage() {
        let image = UITestBootstrap.pixels(8, 8), store = LoomAppMenuImages(fallback: nil)
        XCTAssertEqual(store.register(image), store.register(image))
    }
    func testWaitingMenuEarlyReturnDoesNotLeakInShown() throws {
        let detachedAnchor = LoomPlatformView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        let event = UITestBootstrap.event(.rightMouseDown, in: nil), menu = LoomMenuHost()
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
        let menu = LoomMenuHost(), item = ContextMenuItem("Item", handler: {}, image: firstIcon, state: .on)
        item.stateOnImage = firstCheck
        menu.items.append(item)
        let appMenu = LoomAppMenu(menu: menu)
        func images() -> [Value] {
            guard case let .record(row) = appMenu.entries(menu).first?.data else { return [] }
            return ["image", "checkImage"].compactMap { row[$0] }
        }
        let first = images()
        XCTAssertEqual(first.count, 2)
        XCTAssertEqual(images(), first)
        item.image = secondIcon
        item.stateOnImage = secondCheck
        XCTAssertEqual(zip(first, images()).filter { $0 != $1 }.count, 2)
    }
    func testOnlyAttachedItemsRefreshTheirMenu() {
        let first = ContextMenuItem("First"), second = ContextMenuItem("Second"), menu = LoomMenuHost.menu([first])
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
