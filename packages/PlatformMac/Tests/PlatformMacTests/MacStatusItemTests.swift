import AppKit
import XCTest
@testable import PlatformMac

final class MacStatusItemTests: XCTestCase {
    private final class Command: NSObject {
        var picked = 0
        @objc func pick(_ sender: NSMenuItem) { picked += 1 }
    }

    private func isShown(_ item: NSStatusItem) -> Bool {
        item.button?.window?.isVisible == true
    }

    func testTheItemLivesInTheSystemBarUntilItIsRemovedOnce() throws {
        _ = NSApplication.shared
        let item = try XCTUnwrap(MacApplication().makeStatusItem())
        let native = try XCTUnwrap(item.nativeItem)
        XCTAssertTrue(native.statusBar === NSStatusBar.system)
        XCTAssertTrue(isShown(native))
        item.remove()
        XCTAssertNil(item.nativeItem)
        XCTAssertFalse(isShown(native))
        item.remove()
        XCTAssertNil(item.nativeItem)
    }

    func testTheMenuAttachedAtTheMacBoundaryRunsItsCommands() throws {
        _ = NSApplication.shared
        XCTAssertTrue(Platform.current.application is MacApplication)
        let slot = PlatformStatusItemSlot()
        slot.show(true)
        let native = try XCTUnwrap(slot.item?.nativeItem)
        XCTAssertTrue(isShown(native))
        let command = Command()
        let menu = NSMenu()
        menu.addItem(withTitle: "Quit", action: #selector(Command.pick(_:)), keyEquivalent: "").target = command
        native.menu = menu
        XCTAssertTrue(native.menu === menu)
        menu.performActionForItem(at: 0)
        XCTAssertEqual(command.picked, 1)
        slot.show(false)
        XCTAssertFalse(isShown(native))
    }
}
