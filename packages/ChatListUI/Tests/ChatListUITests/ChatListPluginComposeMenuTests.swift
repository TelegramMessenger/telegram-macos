import AppKit
import XCTest
import LoomAppKit; import Colors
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

    private func field(_ value: Value, _ key: String) -> Value? { if case let .record(r) = value { return r[key] }; return nil }

    private func composeMenu(plugins: [ChatListPluginMenuGroup]) -> [ContextMenuItem] {
        var items = [
            ContextMenuItem("New Story", handler: {}, itemImage: MenuAnimation.menu_stories.rawValue),
            ContextMenuItem("New Group", handler: {}, itemImage: MenuAnimation.menu_create_group.rawValue),
            ContextMenuItem("New Secret Chat", handler: {}, itemImage: MenuAnimation.menu_lock.rawValue),
            ContextMenuItem("New Channel", handler: {}, itemImage: MenuAnimation.menu_channel.rawValue),
        ]
        let pluginItems = ChatListPluginHooks.headerMenuItems(plugins)
        if !pluginItems.isEmpty { items.append(ContextMenuItem.separator()); items.append(contentsOf: pluginItems) }
        return items
    }

    func testComposeMenuPluginPresentationOverflowAndEmptySeparator() throws {
        var opened: [String] = []
        let url = try XCTUnwrap(Bundle.module.url(forResource: "chatlist.header-control", withExtension: "loomb", subdirectory: "Loom"))
        var context = LoomUIContext(theme: .light, localize: { $0 }); context.libraries = LoomTelegramLibraries.registry()
        let view = LoomView(document: try Document(data: try LoomScreenBuild.binary(at: url, profile: .telegram)), initialState: ["presentsMenu": .bool(true)], frame: NSRect(x: 0, y: 0, width: 40, height: 40), native: context, trust: .app)
        let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 200, height: 120), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView?.addSubview(view); addTeardownBlock { window.close() }

        let group = ChatListPluginMenuGroup(items: [ChatListPluginMenuEntry(title: "Terminal", open: { opened.append("Terminal") })], more: [], moreTitle: "More")
        let items = composeMenu(plugins: [group]), menu = ChatListRowLoomMenu()
        var shown: Value?
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: 10, y: 10), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        menu.present(items, in: view, options: LoomMenuOptions(event: event, anchor: view)) { shown = $0 }
        let records = try XCTUnwrap(shown?.asList)
        XCTAssertNil(menu.bridge.rejection)
        XCTAssertEqual(records.compactMap { field($0, "title")?.asString }, ["New Story", "New Group", "New Secret Chat", "New Channel", "Terminal"])
        XCTAssertEqual(field(records[4], "separator"), .bool(true))
        XCTAssertEqual(field(records[5], "icon"), .string(MenuAnimation.menu_apps.rawValue))
        let live = try XCTUnwrap(menu.records(items)?.asList)
        menu.pick(try XCTUnwrap(field(live[5], "id")))
        XCTAssertEqual(opened, ["Terminal"])

        let entries = (0..<5).map { i in ChatListPluginMenuEntry(title: "Entry \(i)", open: { opened.append("Entry \(i)") }) }
        let overflow = ChatListPluginMenuGroup(items: Array(entries.prefix(3)), more: Array(entries.dropFirst(3)), moreTitle: "More from Menu Test")
        let plugin = Array(try XCTUnwrap(menu.records(composeMenu(plugins: [overflow]))?.asList).dropFirst(5))
        XCTAssertEqual(plugin.compactMap { field($0, "title")?.asString }, ["Entry 0", "Entry 1", "Entry 2", "More from Menu Test"])
        let more = try XCTUnwrap(field(plugin[3], "items")?.asList)
        XCTAssertEqual(more.compactMap { field($0, "title")?.asString }, ["Entry 3", "Entry 4"])
        menu.pick(try XCTUnwrap(field(more[1], "id")))
        XCTAssertEqual(opened, ["Terminal", "Entry 4"])

        let empty = try XCTUnwrap(menu.records(composeMenu(plugins: []))?.asList)
        XCTAssertEqual(empty.count, 4); XCTAssertFalse(empty.contains { field($0, "separator") == .bool(true) })
    }
}
