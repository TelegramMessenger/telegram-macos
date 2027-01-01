import LoomCore
import XCTest
@testable import InputDataUI

final class MenuReturnRecordTests: XCTestCase {
    private func rows(_ items: [ContextMenuItem]) throws -> (menu: LoomAppMenu, records: [LoomRecord]) {
        let host = LoomMenuHost.menu(items), menu = LoomAppMenu(menu: host)
        let records = menu.entries(host).compactMap { entry -> LoomRecord? in if case let .record(record) = entry.data { record } else { nil } }
        return (menu, records)
    }

    private func returnItem(_ title: String, key: String = "\r", modifiers: LoomModifierFlags = [.command, .shift], handler: @escaping () -> Void = {}) -> ContextMenuItem {
        let item = ContextMenuItem(title, handler: handler)
        (item.keyEquivalent, item.keyEquivalentModifierMask) = (key, modifiers)
        return item
    }

    func testNativeReturnMetadataIsPreservedByRecordBridge() throws {
        let values = try rows([returnItem("Silent")]).records
        XCTAssertEqual(values.count, 1)
        XCTAssertEqual(values[0]["key"], .string("⇧⌘↩"))
    }

    func testHiddenItemsCannotBecomeReturnTargets() throws {
        var invoked: [String] = []
        let hidden = returnItem("Hidden") { invoked.append("hidden") }, visible = returnItem("Visible") { invoked.append("visible") }
        hidden.isHidden = true
        let (menu, values) = try rows([hidden, visible])
        XCTAssertEqual(values.count, 1)
        menu.pick(try XCTUnwrap(values[0]["pick"]?.asInt))
        XCTAssertEqual(invoked, ["visible"])
    }

    func testItemsDisabledOrHiddenAfterPresentationCannotInvoke() throws {
        for hidden in [false, true] {
            var invoked = false
            let item = returnItem("Silent") { invoked = true }
            let (menu, values) = try rows([item])
            if hidden { item.isHidden = true } else { item.isEnabled = false }
            menu.pick(try XCTUnwrap(values[0]["pick"]?.asInt))
            XCTAssertFalse(invoked)
        }
    }

    func testKeypadLabelDisabledStateAndLegacyKeyArePreserved() throws {
        let enter = returnItem("Enter", key: "\u{3}", modifiers: [.control, .option])
        enter.isEnabled = false
        let copy = ContextMenuItem("Copy", handler: {}, keyEquivalent: .cmdc)
        let values = try rows([enter, copy]).records
        XCTAssertEqual(values[0]["key"], .string("⌃⌥⌤"))
        XCTAssertEqual(values[0]["enabled"], .bool(false))
        XCTAssertEqual(values[1]["key"], .string("⌘C"))
    }
}
