import XCTest
import AppKit
import TGUIKit
import TGModernGrowingTextView
import GeneralRows
@testable import InputDataUI

final class InputDataRowAccessibilityTests: XCTestCase {
    private var window: NSWindow!

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
        TGUIKitAccessibility.isEnabled = true
        window = NSWindow(contentRect: NSMakeRect(0, 0, 400, 100), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
    }

    override func tearDown() {
        window.close()
        window = nil
        super.tearDown()
    }

    private func makeRow(text: String) -> InputDataRowView {
        let item = InputDataRowItem(NSMakeSize(400, 50), stableId: 0, mode: .plain, error: nil, viewType: .singleItem, currentText: text, placeholder: nil, inputPlaceholder: "Enter your username", filter: { $0 }, updated: { _ in }, limit: 64)
        _ = item.makeSize(400, oldWidth: 0)
        let row = InputDataRowView(frame: NSMakeRect(0, 0, 400, item.height))
        row.set(item: item, animated: false)
        row.layout()
        return row
    }

    func testTextViewNamesARealParentWhileOnScreen() {
        let row = makeRow(text: "")
        window.contentView?.addSubview(row)
        let input = row.textView.inputView
        guard let parent = input.accessibilityParent() as? NSView else {
            return XCTFail("a text view without a parent cannot be sent to VoiceOver and its field comes back empty")
        }
        XCTAssertTrue(input.isDescendant(of: parent))
        let siblings = (parent.accessibilityChildren() ?? []).map { $0 as AnyObject }
        XCTAssertTrue(siblings.contains { $0 === input })
    }

    func testTextViewHasNoParentOffScreen() {
        let row = makeRow(text: "")
        XCTAssertNil(row.textView.inputView.accessibilityParent())
    }

    func testTextViewIsNamedByThePlaceholder() {
        let row = makeRow(text: "telegram")
        XCTAssertEqual(row.textView.inputView.accessibilityLabel(), "Enter your username")
        XCTAssertEqual(row.textView.inputView.accessibilityRole(), .textArea)
    }

    func testPlaceholderIsNotReadTwice() {
        let row = makeRow(text: "")
        window.contentView?.addSubview(row)
        let texts = (row.textView.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityProtocol }.filter { $0.accessibilityRole() == .staticText }
        XCTAssertTrue(texts.isEmpty)
    }

    func testExplicitLabelWinsOverThePlaceholder() {
        let field: TGModernGrowingTextView = TGModernGrowingTextView(frame: NSMakeRect(0, 0, 200, 30), unscrollable: true)
        field.placeholderAttributedString = NSAttributedString(string: "Search")
        XCTAssertEqual(field.inputView.accessibilityLabel(), "Search")
        field.inputView.setAccessibilityLabel("Hex Color")
        XCTAssertEqual(field.inputView.accessibilityLabel(), "Hex Color")
    }

    func testAccessibilityNameKeepsThePlaceholderAsAHint() {
        let item = InputDataRowItem(NSMakeSize(400, 50), stableId: 0, mode: .plain, error: nil, viewType: .singleItem, currentText: "", placeholder: nil, inputPlaceholder: "admin", filter: { $0 }, updated: { _ in }, limit: 16)
        item.accessibilityName = "Member Tag"
        _ = item.makeSize(400, oldWidth: 0)
        let row = InputDataRowView(frame: NSMakeRect(0, 0, 400, item.height))
        row.set(item: item, animated: false)
        XCTAssertEqual(item.accessibilityLabel, "Member Tag")
        XCTAssertEqual(row.textView.inputView.accessibilityLabel(), "Member Tag")
        XCTAssertEqual(row.textView.inputView.accessibilityPlaceholderValue(), "admin")
        let plain = makeRow(text: "")
        XCTAssertNil(plain.textView.inputView.accessibilityPlaceholderValue())
    }

    func testVisibleRowLeavesTheFieldAsTheOnlyNamedElement() {
        let table = TableView(frame: NSMakeRect(0, 0, 400, 300))
        window.contentView = table
        let header = GeneralTextRowItem(NSMakeSize(400, 30), stableId: 0, text: "Add a shortcut for your quick reply.", viewType: .textTopItem)
        let input = InputDataRowItem(NSMakeSize(400, 50), stableId: 1, mode: .plain, error: nil, viewType: .singleItem, currentText: "", placeholder: nil, inputPlaceholder: "Shortcut", filter: { $0 }, updated: { _ in }, limit: 64)
        for item in [header, input] {
            _ = table.addItem(item: item)
        }
        table.layoutSubtreeIfNeeded()
        func descendants(_ children: [Any]?) -> [NSAccessibilityProtocol] {
            return (children ?? []).compactMap { $0 as? NSAccessibilityProtocol }.flatMap { [$0] + descendants($0.accessibilityChildren()) }
        }
        let rows = descendants(table.documentView?.accessibilityChildren())
        let labels = rows.compactMap { $0.accessibilityLabel() ?? ($0.accessibilityValue() as? String) }
        XCTAssertFalse(rows.contains { $0.accessibilityRole() == .group && $0.accessibilityLabel() == input.accessibilityLabel })
        XCTAssertTrue(rows.contains { $0.accessibilityRole() == .textArea })
        XCTAssertEqual(labels.filter { $0 == input.accessibilityLabel }.count, 2)
        XCTAssertTrue(input.accessibilityHasContent)
    }

    func testUntitledInputIsNamedByItsSectionHeader() {
        let table = TableView(frame: NSMakeRect(0, 0, 400, 300))
        window.contentView = table
        let header = GeneralTextRowItem(NSMakeSize(400, 30), stableId: 0, text: "LATEX", viewType: .textTopItem)
        let input = InputDataRowItem(NSMakeSize(400, 50), stableId: 1, mode: .plain, error: nil, viewType: .singleItem, currentText: "", placeholder: nil, inputPlaceholder: "E=mc^2", filter: { $0 }, updated: { _ in }, limit: 64)
        let description = GeneralTextRowItem(NSMakeSize(400, 30), stableId: 2, text: "Shown below the field", viewType: .textBottomItem)
        let second = InputDataRowItem(NSMakeSize(400, 50), stableId: 3, mode: .plain, error: nil, viewType: .singleItem, currentText: "", placeholder: nil, inputPlaceholder: "Name", filter: { $0 }, updated: { _ in }, limit: 64)
        for item in [header, input, description, second] {
            _ = table.addItem(item: item)
        }
        table.layoutSubtreeIfNeeded()
        XCTAssertEqual(input.accessibilityLabel, "Latex")
        XCTAssertEqual(second.accessibilityLabel, "Name")
    }
}
