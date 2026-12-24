import AppKit
import XCTest
@testable import PlatformMac

final class MacStatusItemTests: XCTestCase {
    private func isShown(_ item: NSStatusItem) -> Bool {
        item.button?.window?.isVisible == true
    }

    func testTheItemLivesInTheSystemBarUntilItIsRemovedOnce() throws {
        _ = NSApplication.shared
        let item = try XCTUnwrap(MacApplication().makeStatusItem())
        let native = try XCTUnwrap((item as? MacStatusItem)?.item)
        XCTAssertTrue(native.statusBar === NSStatusBar.system)
        XCTAssertTrue(isShown(native))
        item.remove()
        XCTAssertNil((item as? MacStatusItem)?.item)
        XCTAssertFalse(isShown(native))
        item.remove()
        XCTAssertNil((item as? MacStatusItem)?.item)
    }

    func testTheMenuIsBuiltOnEveryOpenAndRunsThePickedAction() throws {
        _ = NSApplication.shared
        let slot = PlatformStatusItemSlot()
        slot.show(true)
        let item = try XCTUnwrap(slot.item as? MacStatusItem), native = try XCTUnwrap(item.item), menu = try XCTUnwrap(native.menu)
        XCTAssertTrue(isShown(native))
        let icon = NSImage(size: CGSize(width: 16, height: 16)), photo = NSImage(size: CGSize(width: 16, height: 16))
        item.setImage(icon, isTemplate: true)
        XCTAssertEqual(native.image?.isTemplate, true)
        XCTAssertFalse(icon.isTemplate)
        var rows = [PlatformStatusMenuItem(id: "a", title: "Alice", isChecked: true, nativeImage: photo), .separator, PlatformStatusMenuItem(id: "q", title: "Quit")], picked: [String] = []
        item.onMenuOpen = { rows }
        item.onMenuAction = { picked.append($0) }
        item.menuNeedsUpdate(menu)
        XCTAssertEqual(menu.items.map(\.title), ["Alice", "", "Quit"])
        XCTAssertEqual(menu.items.map(\.state), [.on, .off, .off])
        XCTAssertTrue(menu.items[0].image === photo && menu.items[1].isSeparatorItem && menu.items[2].isEnabled)
        menu.performActionForItem(at: 2)
        rows.removeFirst(2)
        item.menuNeedsUpdate(menu)
        XCTAssertEqual(menu.items.map(\.title), ["Quit"])
        menu.performActionForItem(at: 0)
        XCTAssertEqual(picked, ["q", "q"])
        slot.show(false)
        XCTAssertFalse(isShown(native))
    }
}
