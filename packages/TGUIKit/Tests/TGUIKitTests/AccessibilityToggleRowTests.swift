import XCTest
import AppKit
@testable import TGUIKit

final class AccessibilityToggleRowTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TGUIKitTestBootstrap.install()
        TGUIKitAccessibility.isEnabled = true
    }

    private func row(_ item: TableRowItem) -> TableRowView {
        let row = TableRowView(frame: NSRect(x: 0, y: 0, width: 200, height: 40))
        row.set(item: item, animated: false)
        return row
    }

    func testCheckboxReportsItsStateAndSpeaksTheDetailWithTheName() {
        let item = ToggleRowItem(NSMakeSize(200, 40), stableId: 0)
        item.role = .checkBox
        item.detail = "online"
        item.state = true
        let view = row(item)
        XCTAssertEqual(view.accessibilityLabel(), "Anna, online")
        XCTAssertEqual(view.accessibilityValue() as? NSNumber, 1)
        item.state = false
        XCTAssertEqual(view.accessibilityValue() as? NSNumber, 0)
    }

    func testRadioButtonWithoutDetailKeepsItsName() {
        let item = ToggleRowItem(NSMakeSize(200, 40), stableId: 0)
        item.role = .radioButton
        item.state = true
        let view = row(item)
        XCTAssertEqual(view.accessibilityLabel(), "Anna")
        XCTAssertEqual(view.accessibilityValue() as? NSNumber, 1)
    }

    func testButtonKeepsItsTextValue() {
        let item = ToggleRowItem(NSMakeSize(200, 40), stableId: 0)
        item.role = .button
        item.detail = "online"
        item.state = true
        let view = row(item)
        XCTAssertEqual(view.accessibilityLabel(), "Anna")
        XCTAssertEqual(view.accessibilityValue() as? String, "online")
    }
}

private final class ToggleRowItem: TableRowItem {
    var role: NSAccessibility.Role = .checkBox
    var detail: String?
    var state: Bool?

    override var accessibilityLabel: String? {
        return "Anna"
    }

    override var accessibilityValue: String? {
        return detail
    }

    override var accessibilityRole: NSAccessibility.Role? {
        return role
    }

    override var accessibilityToggleState: Bool? {
        return state
    }
}
