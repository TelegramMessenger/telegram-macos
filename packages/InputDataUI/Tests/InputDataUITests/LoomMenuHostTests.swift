import Foundation
import LoomCompiler
import LoomCore
import LoomUI
import PlatformServices
import SwiftSignalKit
import XCTest
@testable import InputDataUI

final class LoomMenuHostTests: XCTestCase {
    func testDocumentReturnShortcutsReachNestedItemsAndRejectInvalidModifiers() throws {
        UITestBootstrap.install()
        let rows: Value = .list([
            .record(["title": .string("Silent"), "key": .string("⇧⌘↩"), "items": .list([
                .record(["title": .string("Nested"), "key": .string("⌃⌥↩")]),
                .record(["title": .string("Invalid"), "key": .string("⌘X↩")]),
                .record(["title": .string("Bare"), "key": .string("↩")]),
            ])]),
        ])
        let item = try XCTUnwrap(LoomMenuHost.items(rows, pick: { _ in }).first)
        XCTAssertEqual(item.keyEquivalent, "\r")
        XCTAssertEqual(item.keyEquivalentModifierMask, [.shift, .command])
        let children = try XCTUnwrap(item.documentSubmenu?.items)
        XCTAssertEqual(children.map { $0.keyEquivalent }, ["\r", "", ""])
        XCTAssertEqual(children.first?.keyEquivalentModifierMask, [.control, .option])
    }

    func testRowsBecomeMenuItemsWithKeysSubmenusCustomRowsAndPicks() throws {
        UITestBootstrap.install()
        var picks: [Value] = []
        let rows: Value = .list([
            .record(["title": .string("Reply"), "icon": .string("menu_reply"), "id": .string("reply"), "key": .string("⌘R")]),
            .record(["separator": .bool(true)]),
            .record(["title": .string("Edit"), "id": .string("edit"), "key": .string("⌘E"), "items": .list([
                .record(["title": .string("a.png"), "id": .list([.string("editGroup"), .int(0)])]),
            ])]),
            .record(["title": .string("Edited at 10:00")]),
            .record(["title": .string("Add Task"), "id": .string("addTask"), "lock": .bool(true)]),
            .record(["title": .string("Info"), "tail": .bool(false), "enabled": .bool(false)]),
            .record(["custom": .string("read")]),
            .record(["title": .string("Revert"), "id": .string("revert"), "destructive": .bool(true), "subtitle": .string("Back to the original")]),
            .record(["id": .string("volume"), "row": .string("slider"), "slider": .record(["value": .int(1)])]),
        ])
        let custom = ContextMenuItem("Read by 3")
        let items = LoomMenuHost.items(rows, custom: { fields in
            fields["custom"]?.asString == "read" ? [custom] : []
        }, pick: { picks.append($0) })

        XCTAssertEqual(items.count, 9)
        XCTAssertEqual(items.map { $0.title }, ["Reply", "", "Edit", "Edited at 10:00", "Add Task", "Info", "Read by 3", "Revert\nBack to the original", ""])
        XCTAssertEqual(items[0].keyEquivalentValue, .cmdr)
        XCTAssertTrue(items[1].isSeparatorItem)
        XCTAssertEqual(items[2].keyEquivalentValue, .cmde)
        let root = LoomMenuHost.menu(items)
        let submenu = try XCTUnwrap(items[2].documentSubmenu)
        XCTAssertTrue(items[2].owningMenu === root)
        XCTAssertTrue(submenu.supermenu === root)
        XCTAssertTrue(submenu.items.first?.owningMenu === submenu)
        XCTAssertEqual(submenu.items.map { $0.title }, ["a.png"])
        XCTAssertNil(items[3].handler)
        XCTAssertTrue(items[4].locked)
        XCTAssertFalse(items[5].removeTail || items[5].isEnabled)
        XCTAssertTrue(items[6] === custom && items[7].destructive)
        XCTAssertEqual(items[7].titleSpans.map(LoomSpans.plainText), "Revert\nBack to the original")

        items[0].handler?()
        submenu.items.first?.handler?()
        items[2].handler?()
        items[7].handler?()
        XCTAssertTrue(items[8].handler == nil && !items[8].rowEvent("slider", value: 1.5))
        XCTAssertEqual(picks, [.string("reply"), .list([.string("editGroup"), .int(0)]), .string("edit"), .string("revert"), .list([.string("volume"), .string("slider"), .double(1.5)])])
    }

    func testReplacingSubmenuAndRemovingItemDetachOldBindings() {
        UITestBootstrap.install()
        let item = ContextMenuItem("Edit")
        let first = LoomMenuHost.menu([ContextMenuItem("First")])
        let second = LoomMenuHost.menu([ContextMenuItem("Second")])
        let root = LoomMenuHost.menu([item])
        item.documentSubmenu = first
        XCTAssertTrue(first.supermenu === root)
        item.documentSubmenu = second
        XCTAssertNil(first.supermenu)
        XCTAssertTrue(second.supermenu === root)
        root.items = []
        XCTAssertNil(item.owningMenu)
        XCTAssertNil(second.supermenu)
    }

    func testDeferredSubmenuBindsLoadedRowsAndDeliversEntriesOnce() throws {
        UITestBootstrap.install()
        let item = ContextMenuItem("More")
        let submenu = LoomMenuHost()
        item.documentSubmenu = submenu
        let root = LoomMenuHost.menu([item])
        let host = LoomAppMenu(menu: root)
        var complete: (([ContextMenuItem]) -> Void)?
        submenu.asyncItemsProvider = { callback in
            complete = callback
            return EmptyDisposable
        }
        let entry = try XCTUnwrap(host.entries(root).first)
        XCTAssertTrue(entry.source === submenu)
        let load = try XCTUnwrap(entry.loadSubmenu)
        var deliveries: [[String]] = []
        load { deliveries.append($0.map(\.title)) }
        XCTAssertNil(submenu.asyncItemsProvider)
        XCTAssertTrue(deliveries.isEmpty)
        let child = ContextMenuItem("Reply")
        let deliver = try XCTUnwrap(complete)
        deliver([child])
        XCTAssertEqual(deliveries, [["Reply"]])
        load { deliveries.append($0.map(\.title)) }
        XCTAssertEqual(deliveries, [["Reply"], ["Reply"]])
        XCTAssertTrue(submenu.supermenu === root)
        XCTAssertTrue(child.owningMenu === submenu)
        XCTAssertEqual(host.entries(submenu).first?.title, child.title)
    }

    func testADateWithoutAMessageOffersNoReminder() {
        UITestBootstrap.install()
        let date = TextViewFormattedDateData(text: "", date: 0, fullDate: "Friday, 5 June", menuPick: { _ in })
        XCTAssertEqual([true, false].map { date.contextMenuItems(remind: $0).count }, [4, 3])
    }

    func testDatesInAMenuDocumentAreWrittenAsInTheRestOfTheApp() throws {
        UITestBootstrap.install()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("loom-menu-\(UUID().uuidString)"), id = "menu.dates"
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        let document = try LoomCompiler.compile("state result = \"\"\non written(time) { result = formatDate(time, \"dateTimeSeconds\") }\nRect()", trust: .app)
        let bundle = try LoomTestFixtures.bundle(at: root.appendingPathComponent("Menu.bundle"), id: id, binary: document.encoded())
        let formatter = DateFormatter()
        (formatter.locale, formatter.dateStyle, formatter.timeStyle) = (SystemLanguage.formats, .medium, .medium)
        let time = 1_766_574_000
        XCTAssertEqual(LoomMenuHost.evaluate(id, bundle: bundle, handler: "written", arguments: [.int(time)])?.asString, formatter.string(from: Date(timeIntervalSince1970: TimeInterval(time))))
    }
}
