import AppKit
import XCTest
import TGUIKit
import LocalAnimations
import LoomCore
import LoomTelegram
import LoomUI
import InputDataUI
import LoomCompiler
@testable import ChatListUI

final class ChatListPluginComposeMenuTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func field(_ value: Value, _ key: String) -> Value? {
        guard case let .record(record) = value else { return nil }
        return record[key]
    }

    private func composeMenu(plugins: [ChatListPluginMenuGroup]) -> [ContextMenuItem] {
        var items = [
            ContextMenuItem("New Story", handler: {}, itemImage: MenuAnimation.menu_stories.value),
            ContextMenuItem("New Group", handler: {}, itemImage: MenuAnimation.menu_create_group.value),
            ContextMenuItem("New Secret Chat", handler: {}, itemImage: MenuAnimation.menu_lock.value),
            ContextMenuItem("New Channel", handler: {}, itemImage: MenuAnimation.menu_channel.value),
        ]
        let pluginItems = ChatListPluginHooks.headerMenuItems(plugins)
        if !pluginItems.isEmpty {
            items.append(ContextSeparatorItem())
            items.append(contentsOf: pluginItems)
        }
        return items
    }

    private func hostView() throws -> (LoomView, NSWindow) {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "chatlist.header-control", withExtension: "loomb", subdirectory: "Loom"))
        let document = try Document(data: try LoomScreenBuild.binary(at: url, profile: .telegram))
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = LoomTelegramLibraries.registry()
        let view = LoomView(document: document, initialState: ["presentsMenu": .bool(true)], frame: NSRect(x: 0, y: 0, width: 40, height: 40), native: context, trust: .app)
        let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 200, height: 120), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(view)
        addTeardownBlock { window.close() }
        return (view, window)
    }

    func testComposeMenuOpensWithPluginItemsAndAPickOpensTheEntry() throws {
        var opened: [String] = []
        let group = ChatListPluginMenuGroup(items: [ChatListPluginMenuEntry(title: "Terminal", open: { opened.append("Terminal") })], more: [], moreTitle: "More from Terminal")
        let items = composeMenu(plugins: [group])
        let (view, window) = try hostView()
        let menu = ChatListRowLoomMenu()
        var shown: Value?
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: 10, y: 10), modifierFlags: [], timestamp: 0,
                                                     windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        menu.present(items, in: view, options: LoomMenuOptions(event: event, anchor: view)) { shown = $0 }

        let records = try XCTUnwrap(shown?.asList, "the compose menu is shown with a plugin item: \(menu.rejection ?? "")")
        XCTAssertNil(menu.rejection)
        XCTAssertEqual(records.compactMap { field($0, "title")?.asString }, ["New Story", "New Group", "New Secret Chat", "New Channel", "Terminal"])
        XCTAssertEqual(field(records[4], "separator"), .bool(true))
        let terminal = records[5]
        XCTAssertEqual(field(terminal, "icon"), .string(MenuAnimation.menu_apps.rawValue))

        let live = try XCTUnwrap(menu.records(items)?.asList)
        XCTAssertEqual(field(live[5], "id"), field(terminal, "id"))
        menu.pick(try XCTUnwrap(field(live[5], "id")))
        XCTAssertEqual(opened, ["Terminal"])
    }

    func testMoreThanThreeEntriesGoUnderMoreFromThePlugin() throws {
        var opened: [String] = []
        let entries = (0..<5).map { index in ChatListPluginMenuEntry(title: "Entry \(index)", open: { opened.append("Entry \(index)") }) }
        let group = ChatListPluginMenuGroup(items: Array(entries.prefix(3)), more: Array(entries.dropFirst(3)), moreTitle: "More from Menu Test")
        let menu = ChatListRowLoomMenu()
        let records = try XCTUnwrap(menu.records(composeMenu(plugins: [group]))?.asList, menu.rejection ?? "")
        let plugin = Array(records.dropFirst(5))
        XCTAssertEqual(plugin.compactMap { field($0, "title")?.asString }, ["Entry 0", "Entry 1", "Entry 2", "More from Menu Test"])
        XCTAssertNil(field(plugin[3], "id"))
        let more = try XCTUnwrap(field(plugin[3], "items")?.asList)
        XCTAssertEqual(more.compactMap { field($0, "title")?.asString }, ["Entry 3", "Entry 4"])
        menu.pick(try XCTUnwrap(field(more[1], "id")))
        XCTAssertEqual(opened, ["Entry 4"])
    }

    func testWithoutPluginsTheComposeMenuHasNoSeparator() throws {
        let menu = ChatListRowLoomMenu()
        let records = try XCTUnwrap(menu.records(composeMenu(plugins: []))?.asList)
        XCTAssertEqual(records.count, 4)
        XCTAssertFalse(records.contains { field($0, "separator") == .bool(true) })
    }

    func testAnItemWithAnAppKitImageCannotBeShownInTheLoomMenu() {
        let letterIcon = NSImage(size: NSSize(width: 18, height: 18))
        let menu = ChatListRowLoomMenu()
        XCTAssertNil(menu.records(composeMenu(plugins: []) + [ContextSeparatorItem(), ContextMenuItem("Terminal", handler: {}, image: letterIcon)]),
                     "plugin items must use a lottie itemImage: one NSImage item rejects the whole compose menu, which then never opens")
        XCTAssertEqual(menu.rejection, "Terminal: image")
    }
}
