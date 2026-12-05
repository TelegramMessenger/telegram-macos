import AppKit
import LoomCore
import TGUIKit
import XCTest
@testable import InputDataUI

final class MenuReturnRecordTests: XCTestCase {
    private func fields(_ value: Value?) throws -> [LoomRecord] {
        try XCTUnwrap(value?.asList).map { value in
            guard case let .record(record) = value else { throw Failure.unexpectedValue }
            return record
        }
    }

    private enum Failure: Error {
        case unexpectedValue
    }

    func testNativeReturnMetadataIsPreservedByRecordBridge() throws {
        let item = ContextMenuItem("Silent", handler: {})
        item.keyEquivalent = "\r"
        item.keyEquivalentModifierMask = [.command, .shift]
        let records = LoomContextMenuRecords(icon: { _ in nil }, spans: { _ in .null })
        let values = try fields(records.records([item]))
        XCTAssertEqual(values.count, 1)
        XCTAssertEqual(values[0]["key"], .string("⇧⌘↩"))
    }

    func testHiddenItemsCannotBecomeReturnTargets() throws {
        var invoked: [String] = []
        let hidden = ContextMenuItem("Hidden", handler: { invoked.append("hidden") })
        hidden.keyEquivalent = "\r"
        hidden.keyEquivalentModifierMask = [.command, .shift]
        hidden.isHidden = true
        let visible = ContextMenuItem("Visible", handler: { invoked.append("visible") })
        visible.keyEquivalent = "\r"
        visible.keyEquivalentModifierMask = [.command, .shift]
        let records = LoomContextMenuRecords(icon: { _ in nil }, spans: { _ in .null })
        let values = try fields(records.records([hidden, visible]))
        XCTAssertEqual(values.count, 1)
        records.pick(try XCTUnwrap(values[0]["id"]))
        records.pick(try XCTUnwrap(values[0]["id"]))
        XCTAssertEqual(invoked, ["visible"])
    }

    func testItemsDisabledOrHiddenAfterPresentationCannotInvoke() throws {
        for hidden in [false, true] {
            var invoked = false
            let item = ContextMenuItem("Silent", handler: { invoked = true })
            item.keyEquivalent = "\r"
            item.keyEquivalentModifierMask = [.command, .shift]
            let records = LoomContextMenuRecords(icon: { _ in nil }, spans: { _ in .null })
            let values = try fields(records.records([item]))
            if hidden { item.isHidden = true } else { item.isEnabled = false }
            records.pick(try XCTUnwrap(values[0]["id"]))
            XCTAssertFalse(invoked)
        }
    }

    func testKeypadLabelDisabledStateAndLegacyKeyArePreserved() throws {
        let enter = ContextMenuItem("Enter", handler: {})
        enter.keyEquivalent = "\u{3}"
        enter.keyEquivalentModifierMask = [.control, .option]
        enter.isEnabled = false
        let copy = ContextMenuItem("Copy", handler: {}, keyEquivalent: .cmdc)
        let records = LoomContextMenuRecords(icon: { _ in nil }, spans: { _ in .null })
        let values = try fields(records.records([enter, copy]))
        XCTAssertEqual(values[0]["key"], .string("⌃⌥⌤"))
        XCTAssertEqual(values[0]["enabled"], .bool(false))
        XCTAssertEqual(values[1]["key"], .string("⌘C"))
    }
}
