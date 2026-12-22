import AppKit
import LoomCore
import LoomAppKit; import Colors
import XCTest
@testable import InputDataUI

final class MenuReturnRecordTests: XCTestCase {
    private func fields(_ value: Value?) throws -> [LoomRecord] {
        let list = try XCTUnwrap(value?.asList), records = list.compactMap { value -> LoomRecord? in if case let .record(record) = value { record } else { nil } }
        XCTAssertEqual(records.count, list.count)
        return records
    }

    private func returnItem(_ title: String, key: String = "\r", modifiers: NSEvent.ModifierFlags = [.command, .shift], handler: @escaping () -> Void = {}) -> ContextMenuItem {
        let item = ContextMenuItem(title, handler: handler)
        (item.keyEquivalent, item.keyEquivalentModifierMask) = (key, modifiers)
        return item
    }

    func testNativeReturnMetadataIsPreservedByRecordBridge() throws {
        let values = try fields(LoomContextMenuRecords().records([returnItem("Silent")]))
        XCTAssertEqual(values.count, 1)
        XCTAssertEqual(values[0]["key"], .string("⇧⌘↩"))
    }

    func testHiddenItemsCannotBecomeReturnTargets() throws {
        var invoked: [String] = []
        let hidden = returnItem("Hidden") { invoked.append("hidden") }, visible = returnItem("Visible") { invoked.append("visible") }
        hidden.isHidden = true
        let records = LoomContextMenuRecords()
        let values = try fields(records.records([hidden, visible]))
        XCTAssertEqual(values.count, 1)
        records.pick(try XCTUnwrap(values[0]["id"]))
        records.pick(try XCTUnwrap(values[0]["id"]))
        XCTAssertEqual(invoked, ["visible"])
    }

    func testItemsDisabledOrHiddenAfterPresentationCannotInvoke() throws {
        for hidden in [false, true] {
            var invoked = false
            let item = returnItem("Silent") { invoked = true }
            let records = LoomContextMenuRecords()
            let values = try fields(records.records([item]))
            if hidden { item.isHidden = true } else { item.isEnabled = false }
            records.pick(try XCTUnwrap(values[0]["id"]))
            XCTAssertFalse(invoked)
        }
    }

    func testKeypadLabelDisabledStateAndLegacyKeyArePreserved() throws {
        let enter = returnItem("Enter", key: "\u{3}", modifiers: [.control, .option])
        enter.isEnabled = false
        let copy = ContextMenuItem("Copy", handler: {}, keyEquivalent: .cmdc)
        let records = LoomContextMenuRecords()
        let values = try fields(records.records([enter, copy]))
        XCTAssertEqual(values[0]["key"], .string("⌃⌥⌤"))
        XCTAssertEqual(values[0]["enabled"], .bool(false))
        XCTAssertEqual(values[1]["key"], .string("⌘C"))
    }
}
