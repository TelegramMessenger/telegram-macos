import AppKit
import LocalAnimations
import LoomTelegram
import TGUIKit
import XCTest
@testable import StoriesUI

final class StoryViewerLoomMenusTests: XCTestCase {
    func testOnlyTaggedMenusAreHandledWhenTheirAnchorIsGone() throws {
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseUp, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
        let anchor = NSView(frame: .zero)
        let unrelated = ContextMenu()
        unrelated.name = "volume"
        XCTAssertFalse(StoryViewerLoomMenus.present(unrelated, event: event, for: anchor, media: { _, _ in nil }))

        let story = StoryViewerLoomMenus.make()
        var closed = 0
        story.onClose = { closed += 1 }
        XCTAssertTrue(StoryViewerLoomMenus.present(story, event: event, for: anchor, media: { _, _ in nil }))
        XCTAssertEqual(closed, 1)
    }

    func testContextRowsPreserveAnimationOrderAndTheSelectedHandler() throws {
        let menu = StoryViewerLoomMenus.make()
        var picks: [String] = []
        menu.addItem(ContextMenuItem("Copy Link", handler: { picks.append("copy") }, itemImage: MenuAnimation.menu_copy_link.value))
        menu.addItem(ContextMenuItem("Save", handler: { picks.append("save") }, itemImage: MenuAnimation.menu_save_as.value))
        menu.addItem(ContextSeparatorItem())
        let url = ContextMenuItem("https://example.com/story")
        url.isEnabled = false
        menu.addItem(url)
        menu.addItem(ContextMenuItem("Delete", handler: { picks.append("delete") }, itemMode: .destruct, itemImage: MenuAnimation.menu_delete.value))

        let bridge = StoryViewerLoomMenus.bridge(for: menu.presentation)
        let records = try XCTUnwrap(bridge.records(menu.contextItems))
        let rows = LoomMenuItem.parse(records)
        XCTAssertEqual(rows.map(\.title), ["Copy Link", "Save", "", "https://example.com/story", "Delete"])
        XCTAssertEqual(rows.map(\.icon), [MenuAnimation.menu_copy_link.rawValue, MenuAnimation.menu_save_as.rawValue, nil, nil, MenuAnimation.menu_delete.rawValue])
        XCTAssertTrue(rows[2].separator)
        XCTAssertFalse(rows[3].enabled)
        XCTAssertTrue(rows[4].destructive)
        bridge.pick(rows[4].reply)
        bridge.pick(rows[4].reply)
        XCTAssertEqual(picks, ["delete"])
    }
}
