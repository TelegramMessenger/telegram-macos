import AppKit
import InputDataUI
import LoomCore
import LoomTelegram
import LoomAppKit; import Colors
import XCTest
@testable import StoriesUI

final class StoryViewerLoomMenusTests: XCTestCase {
    func testOnlyTaggedMenusAreHandledWhenTheirAnchorIsGone() throws {
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseUp, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
        let anchor = NSView(frame: .zero)
        let unrelated = LoomMenuHost()
        unrelated.name = "volume"
        XCTAssertFalse(StoryViewerLoomMenus.present(unrelated, event: event, for: anchor, media: { _, _ in nil }))

        let story = LoomMenuHost.menu([])
        story.name = StoryViewerLoomMenus.name
        var closed = 0
        story.options.onClose = { closed += 1 }
        XCTAssertTrue(StoryViewerLoomMenus.present(story, event: event, for: anchor, media: { _, _ in nil }))
        XCTAssertEqual(closed, 1)
    }

    func testContextRowsPreserveAnimationOrderAndTheSelectedHandler() throws {
        var picks: [String] = []
        let items = LoomMenuHost.items(.list([
            .record(["title": .string("Copy Link"), "id": .string("copy"), "icon": .string("menu_copy_link"), "key": .string("⌘C")]),
            .record(["title": .string("Save"), "id": .string("save"), "icon": .string("menu_save_as"), "checked": .bool(true)]),
            .record(["separator": .bool(true)]),
            .record(["title": .string("https://example.com/story"), "enabled": .bool(false)]),
            .record(["title": .string("Delete"), "id": .string("delete"), "icon": .string("menu_delete"), "destructive": .bool(true)])
        ])) { picks.append($0.text) }
        var hovered = false
        items[0].hover = { hovered = true }
        let menu = LoomMenuHost.menu(items)

        let bridge = LoomContextMenuRecords()
        let records = try XCTUnwrap(bridge.records(menu.items))
        let rows = LoomMenuItem.parse(records)
        XCTAssertEqual(rows.map(\.title), ["Copy Link", "Save", "", "https://example.com/story", "Delete"])
        XCTAssertEqual(rows.map(\.icon), ["menu_copy_link", "menu_save_as", nil, nil, "menu_delete"])
        XCTAssertEqual(rows[0].key, "⌘C")
        XCTAssertTrue(rows[1].checked)
        bridge.hover(rows[0].reply)
        XCTAssertTrue(hovered)
        XCTAssertTrue(rows[2].separator)
        XCTAssertFalse(rows[3].enabled)
        XCTAssertTrue(rows[4].destructive)
        bridge.pick(rows[4].reply)
        bridge.pick(rows[4].reply)
        XCTAssertEqual(picks, ["delete"])
    }
}
