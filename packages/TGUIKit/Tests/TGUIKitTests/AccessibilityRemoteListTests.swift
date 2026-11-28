import XCTest
import AppKit
@testable import TGUIKit

private final class LabeledRowItem: TableRowItem {
    let title: String

    init(_ initialSize: NSSize, stableId: AnyHashable, title: String) {
        self.title = title
        super.init(initialSize, stableId: stableId)
    }

    override var accessibilityLabel: String? {
        return title
    }
}

private final class SelectableDelegate: TableViewDelegate {
    func selectionDidChange(row: Int, item: TableRowItem, byClick: Bool, isNew: Bool) {}
    func selectionWillChange(row: Int, item: TableRowItem, byClick: Bool) -> Bool { return true }
    func isSelectable(row: Int, item: TableRowItem) -> Bool { return true }
}

final class AccessibilityRemoteListTests: XCTestCase {
    private var window: NSWindow!
    private var table: TableView!

    override func setUp() {
        super.setUp()
        TGUIKitTestBootstrap.install()
        TGUIKitAccessibility.isEnabled = true
        window = NSWindow(contentRect: NSMakeRect(0, 0, 320, 480), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        table = TableView(frame: NSMakeRect(0, 0, 320, 480))
        window.contentView?.addSubview(table)
        for index in 0 ..< 40 {
            _ = table.addItem(item: LabeledRowItem(NSMakeSize(320, 60), stableId: index, title: "Row \(index)"))
        }
        table.layoutSubtreeIfNeeded()
    }

    override func tearDown() {
        window.close()
        window = nil
        table = nil
        super.tearDown()
    }

    func testBottomUpListReadsTopToBottom() {
        let bottomUp = TableView(frame: NSMakeRect(0, 0, 320, 480), isFlipped: false)
        window.contentView?.addSubview(bottomUp)
        for index in 0 ..< 40 {
            _ = bottomUp.addItem(item: LabeledRowItem(NSMakeSize(320, 60), stableId: index, title: "Row \(index)"))
        }
        bottomUp.layoutSubtreeIfNeeded()
        let list = bottomUp.tableView
        let children = list.accessibilityChildren() ?? []
        XCTAssertEqual(children.count, 40)
        let frames = children.compactMap { ($0 as? NSAccessibilityProtocol)?.accessibilityFrame() }
        XCTAssertEqual(frames.count, 40)
        for (upper, lower) in zip(frames, frames.dropFirst()) {
            XCTAssertGreaterThanOrEqual(upper.minY, lower.maxY - 1, "screen coordinates grow upward, so each next row must sit lower")
        }
        let first = children.first as AnyObject
        XCTAssertEqual(list.accessibilityIndex(ofChild: first), 0)
        bottomUp.removeFromSuperview()
    }

    func testTopDownListKeepsItsOrder() {
        let frames = (table.tableView.accessibilityChildren() ?? []).compactMap { ($0 as? NSAccessibilityProtocol)?.accessibilityFrame() }
        XCTAssertEqual(frames.count, 40)
        for (upper, lower) in zip(frames, frames.dropFirst()) {
            XCTAssertGreaterThanOrEqual(upper.minY, lower.maxY - 1)
        }
    }

    func testRowViewReportsTheListAsItsParent() {
        let list = table.tableView
        let rowView = list.rowView(atRow: 0, makeIfNecessary: false) as? TableRowView
        XCTAssertNotNil(rowView)
        XCTAssertTrue((rowView?.accessibilityParent() as AnyObject?) === list, "a row that names AppKit's hidden row wrapper as its parent makes VoiceOver drop the whole list")
        XCTAssertEqual(rowView?.accessibilityIsIgnored(), false)
    }

    func testLegacyArrayQueriesReturnTheSameRowsAsChildren() {
        let list = table.tableView
        let children = list.accessibilityChildren() ?? []
        XCTAssertEqual(children.count, 40)
        for attribute in [NSAccessibility.Attribute.children, .rows, .visibleRows] {
            XCTAssertEqual(list.accessibilityArrayAttributeCount(attribute), children.count, attribute.rawValue)
            let all = list.accessibilityAttributeValue(attribute) as? [Any]
            XCTAssertEqual(all?.count, children.count, attribute.rawValue)
        }
        let page = list.accessibilityArrayAttributeValues(.children, index: 5, maxCount: 3)
        XCTAssertEqual(page.count, 3)
        for (offset, element) in page.enumerated() {
            XCTAssertTrue((element as AnyObject) === (children[5 + offset] as AnyObject))
        }
        XCTAssertTrue(list.accessibilityArrayAttributeValues(.children, index: 100, maxCount: 3).isEmpty)
        XCTAssertEqual(list.accessibilityArrayAttributeCount(.columns), 0)
    }

    func testEveryRowElementNamesTheListAsItsParent() {
        let list = table.tableView
        for child in list.accessibilityChildren() ?? [] {
            let parent = (child as? NSAccessibilityProtocol)?.accessibilityParent() as AnyObject?
            XCTAssertTrue(parent === list)
            XCTAssertEqual((child as? NSAccessibilityProtocol)?.accessibilityLabel()?.hasPrefix("Row "), true)
        }
    }

    func testLegacyQueriesFallBackWhenAccessibilityIsOff() {
        TGUIKitAccessibility.isEnabled = false
        defer { TGUIKitAccessibility.isEnabled = true }
        let list = table.tableView
        XCTAssertNil(list.accessibilityChildren())
        XCTAssertEqual(list.accessibilityArrayAttributeCount(.columns), list.tableColumns.count)
    }

    func testSelectedRowIsReportedAsSelected() {
        let list = table.tableView
        let delegate = SelectableDelegate()
        table.delegate = delegate
        XCTAssertTrue(table.select(item: table.item(at: 3), notify: false))
        let children = list.accessibilityChildren() ?? []
        let selected = children.enumerated().filter { ($0.element as? NSAccessibilityProtocol)?.isAccessibilitySelected() == true }.map { $0.offset }
        XCTAssertEqual(selected, [3])
    }

    func testControlInsidePlainRowHasAnIndexInTheList() {
        let plain = TableView(frame: NSMakeRect(0, 0, 320, 480))
        window.contentView?.addSubview(plain)
        _ = plain.addItem(item: LabeledRowItem(NSMakeSize(320, 60), stableId: 0, title: "Header"))
        _ = plain.addItem(item: TableRowItem(NSMakeSize(320, 60), stableId: 1))
        plain.layoutSubtreeIfNeeded()
        let list = plain.tableView
        guard let rowView = list.rowView(atRow: 1, makeIfNecessary: false) else {
            return XCTFail("the plain row must be on screen")
        }
        let control = Control(frame: NSMakeRect(10, 10, 100, 20))
        control.setAccessibilityLabel("Premium")
        rowView.addSubview(control)
        let children = list.accessibilityChildren() ?? []
        guard let index = children.firstIndex(where: { ($0 as AnyObject) === control }) else {
            return XCTFail("the control in the plain row must be a child of the list")
        }
        XCTAssertEqual(list.accessibilityIndex(ofChild: control), index, "without an index AppKit cannot send the control to VoiceOver and the whole list comes back empty")
    }

    func testMenuListReportsMenuRoleAndCancels() {
        let list = table.tableView
        let cancel = #selector(NSAccessibilityProtocol.accessibilityPerformCancel)
        XCTAssertEqual(list.accessibilityRole(), .list)
        XCTAssertFalse(list.isAccessibilitySelectorAllowed(cancel), "a plain list must not offer a cancel action")
        var cancelled = 0
        table.accessibilityListRole = .menu
        table.accessibilityCancel = {
            cancelled += 1
            return true
        }
        XCTAssertEqual(list.accessibilityRole(), .menu)
        XCTAssertTrue(list.isAccessibilitySelectorAllowed(cancel))
        XCTAssertTrue(list.accessibilityPerformCancel())
        XCTAssertEqual(cancelled, 1)
    }
}
