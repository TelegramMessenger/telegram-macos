import AppKit
import InputDataUI
import LoomTelegram
import TGUIKit
import XCTest
@testable import StoriesUI

private final class TestMenuIconDrawable: NSView, AppMenuItemImageDrawable {
    let iconName: String

    init(iconName: String) {
        self.iconName = iconName
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updateState(_ controlState: ControlState) {}
    func setColor(_ color: NSColor) {}
    func isEqual(to other: ContextMenuItem) -> Bool { false }
}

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
        let previousIcon = LoomAppMenuHooks.menuAnimationIcon
        let previousLottie = LoomAppMenuHooks.lottie
        LoomAppMenuHooks.menuAnimationIcon = { name in
            { _, _ in TestMenuIconDrawable(iconName: name) }
        }
        LoomAppMenuHooks.lottie = { item, color in
            (item.itemImage?(color, item) as? TestMenuIconDrawable)?.iconName
        }
        defer {
            LoomAppMenuHooks.menuAnimationIcon = previousIcon
            LoomAppMenuHooks.lottie = previousLottie
        }

        let menu = StoryViewerLoomMenus.make()
        var picks: [String] = []
        menu.addItem(ContextMenuItem("Copy Link", handler: { picks.append("copy") }, itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_copy_link")))
        menu.addItem(ContextMenuItem("Save", handler: { picks.append("save") }, itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_save_as")))
        menu.addItem(ContextSeparatorItem())
        let url = ContextMenuItem("https://example.com/story")
        url.isEnabled = false
        menu.addItem(url)
        menu.addItem(ContextMenuItem("Delete", handler: { picks.append("delete") }, itemMode: .destruct, itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_delete")))

        let bridge = StoryViewerLoomMenus.bridge(for: menu.presentation)
        let records = try XCTUnwrap(bridge.records(menu.contextItems))
        let rows = LoomMenuItem.parse(records)
        XCTAssertEqual(rows.map(\.title), ["Copy Link", "Save", "", "https://example.com/story", "Delete"])
        XCTAssertEqual(rows.map(\.icon), ["menu_copy_link", "menu_save_as", nil, nil, "menu_delete"])
        XCTAssertTrue(rows[2].separator)
        XCTAssertFalse(rows[3].enabled)
        XCTAssertTrue(rows[4].destructive)
        bridge.pick(rows[4].reply)
        bridge.pick(rows[4].reply)
        XCTAssertEqual(picks, ["delete"])
    }
}
