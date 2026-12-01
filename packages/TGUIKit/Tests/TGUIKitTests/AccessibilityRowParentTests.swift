import XCTest
import AppKit
@testable import TGUIKit

final class AccessibilityRowParentTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TGUIKitTestBootstrap.install()
    }

    func testViewInsideRowOfColumnlessTableReportsTheRow() {
        let table = NSTableView(frame: NSRect(x: 0, y: 0, width: 200, height: 200))
        XCTAssertTrue(table.tableColumns.isEmpty)
        let row = TableRowView(frame: NSRect(x: 0, y: 0, width: 200, height: 40))
        table.addSubview(row)
        let view = View(frame: NSRect(x: 0, y: 0, width: 200, height: 40))
        row.addSubview(view)
        let parent = view.accessibilityParent() as AnyObject?
        XCTAssertTrue(parent === table, "a row without its own label is flattened into the list, so its views belong to the list")
    }

    func testViewInsideLabeledRowReportsTheRowStandIn() {
        let table = NSTableView(frame: NSRect(x: 0, y: 0, width: 200, height: 200))
        let row = TableRowView(frame: NSRect(x: 0, y: 0, width: 200, height: 40))
        row.set(item: LabeledParentRowItem(NSMakeSize(200, 40), stableId: 0), animated: false)
        table.addSubview(row)
        let view = View(frame: NSRect(x: 0, y: 0, width: 200, height: 40))
        row.addSubview(view)
        XCTAssertTrue((view.accessibilityParent() as AnyObject?) === row.accessibilityStandIn)
        XCTAssertTrue((row.accessibilityStandIn.accessibilityParent() as AnyObject?) === table)
        XCTAssertEqual(row.accessibilityStandIn.accessibilityLabel(), "Labeled")
        XCTAssertTrue((row.accessibilityHitTest(NSPoint(x: -1000, y: -1000)) as AnyObject?) !== row)
    }

    func testParentIsNilWhenAccessibilityIsOff() {
        let row = TableRowView(frame: NSRect(x: 0, y: 0, width: 200, height: 40))
        let view = View(frame: .zero)
        row.addSubview(view)
        TGUIKitAccessibility.isEnabled = false
        defer { TGUIKitAccessibility.isEnabled = true }
        XCTAssertNil(view.accessibilityParent())
    }
}

private final class LabeledParentRowItem: TableRowItem {
    override var accessibilityLabel: String? {
        return "Labeled"
    }
}
