import XCTest
import LocalAnimations
import LoomCore
import LoomTelegram
import LoomUI
import InputDataUI
import LoomCompiler
@testable import ChatListUI

final class ChatListPluginComposeMenuTests: ChatListTestCase {
    func testComposeMenuPluginOverflowAndEmptyList() throws {
        var opened: [String] = []
        let entries = (0..<5).map { i in ChatListPluginMenuEntry(title: "Entry \(i)", open: { opened.append("Entry \(i)") }) }
        let terminal = ChatListPluginMenuGroup(items: [ChatListPluginMenuEntry(title: "Terminal", open: { opened.append("Terminal") })], more: [], moreTitle: "More")
        let overflow = ChatListPluginMenuGroup(items: Array(entries.prefix(3)), more: Array(entries.dropFirst(3)), moreTitle: "More from Menu Test")
        let menu = ChatListRowMenuPlugins([terminal, overflow]), rows = try XCTUnwrap(menu.records.asList)
        XCTAssertEqual(rows.compactMap { field($0, "title")?.asString }, ["Terminal", "Entry 0", "Entry 1", "Entry 2", "More from Menu Test"])
        XCTAssertEqual(field(rows[0], "icon"), .string(MenuAnimation.menu_apps.rawValue))
        menu.pick(try XCTUnwrap(field(rows[0], "id")))
        XCTAssertEqual(opened, ["Terminal"])
        let more = try XCTUnwrap(field(rows[4], "items")?.asList)
        XCTAssertEqual(more.compactMap { field($0, "title")?.asString }, ["Entry 3", "Entry 4"])
        menu.pick(try XCTUnwrap(field(more[1], "id")))
        XCTAssertEqual(opened, ["Terminal", "Entry 4"])
        XCTAssertEqual(ChatListRowMenuPlugins().records, .list([]))
    }
}
