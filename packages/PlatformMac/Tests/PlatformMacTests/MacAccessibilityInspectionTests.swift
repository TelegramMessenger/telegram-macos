import AppKit
import PlatformServices
import XCTest
@testable import PlatformMac

final class MacAccessibilityInspectionTests: XCTestCase {
    private final class Page: NSView {
        override var isFlipped: Bool { true }
        override var acceptsFirstResponder: Bool { true }
    }

    private final class Item: NSAccessibilityElement {
        var frame = NSRect.zero
        override func accessibilityFrame() -> NSRect { frame }
    }

    private final class PagedArea: NSAccessibilityElement {
        var page = 0
        override func accessibilityRole() -> NSAccessibility.Role? { .scrollArea }
        override func accessibilityValue() -> Any? { page }
        override func accessibilityActionNames() -> [NSAccessibility.Action] { ["AXScrollUpByPage", "AXScrollDownByPage"].map(NSAccessibility.Action.init(rawValue:)) }
        override func accessibilityPerformAction(_ action: NSAccessibility.Action) { page = min(4, max(0, page + (action.rawValue == "AXScrollDownByPage" ? 1 : -1))) }
    }

    private final class Node: PlatformAccessibilityNode {
        let role = PlatformAccessibilityRole.staticText
        let parent: Any? = nil
        var isSecure = false
    }

    private func inspect(_ object: AnyObject) throws -> PlatformInspectedElement {
        try XCTUnwrap(MacWorkspace().inspect(object))
    }

    private func makeWindow(showing view: NSView) -> NSWindow {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(view)
        return window
    }

    func testOnlyAccessibleObjectsAreInspected() {
        XCTAssertNil(MacWorkspace().inspect(NSObject()))
        XCTAssertNotNil(MacWorkspace().inspect(NSView()))
        XCTAssertNotNil(MacWorkspace().inspect(NSAccessibilityElement()))
    }

    func testRolesHavePlainNames() throws {
        let names: [(NSAccessibility.Role, NSAccessibility.Subrole?, String)] = [
            (.button, nil, "button"), (.button, .closeButton, "window_button"), (.checkBox, .switch, "switch"), (.radioButton, NSAccessibility.Subrole(rawValue: "AXTabButton"), "tab"),
            (.textField, nil, "text_field"), (.textField, .secureTextField, "secure_field"), (.textField, .searchField, "search_field"), (.staticText, nil, "text"),
            (.window, .dialog, "dialog"), (.scrollBar, nil, "chrome"), (NSAccessibility.Role(rawValue: "AXHeading"), nil, "heading"), (NSAccessibility.Role(rawValue: "AXPhoto"), nil, "photo")
        ]
        for (role, subrole, name) in names {
            let element = NSAccessibilityElement()
            element.setAccessibilityRole(role)
            element.setAccessibilitySubrole(subrole)
            XCTAssertEqual(try inspect(element).role, name)
        }
    }

    func testASecureNodeIsAPasswordField() throws {
        let node = Node(), element = try inspect(MacWorkspace().element(for: node))
        let roles: [(Bool, String)] = [(false, "text"), (true, "secure_field")]
        for (isSecure, role) in roles {
            node.isSecure = isSecure
            XCTAssertEqual(element.role, role)
        }
    }

    func testAViewKnowsWhereItIs() throws {
        let panel = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 200)), button = NSView(frame: NSRect(x: 10, y: 10, width: 50, height: 50))
        panel.addSubview(button)
        let element = try inspect(button)
        XCTAssertFalse(element.isOnScreen)
        let window = makeWindow(showing: panel)
        XCTAssertTrue(element.isOnScreen && element.isVisible(within: nil))
        XCTAssertEqual(element.windowFrame, window.frame)
        XCTAssertTrue(element.isInside(panel) && element.isInside(button))
        XCTAssertFalse(try inspect(panel).isInside(button))
        XCTAssertTrue(element.containers.contains { $0 === panel } && element.containers.last === window)
        panel.isHidden = true
        XCTAssertFalse(try element.isOnScreen || inspect(panel).isVisible(within: nil))
    }

    func testAnElementIsVisibleWhereItsFrameIs() throws {
        let item = Item(), bounds = NSRect(x: 0, y: 0, width: 100, height: 100), element = try inspect(item)
        XCTAssertTrue(element.isVisible(within: bounds))
        item.frame = NSRect(x: 90, y: 90, width: 20, height: 20)
        XCTAssertTrue(element.isVisible(within: bounds))
        item.frame = NSRect(x: 110, y: 0, width: 20, height: 20)
        XCTAssertFalse(element.isVisible(within: bounds))
        XCTAssertTrue(element.isVisible(within: nil))
    }

    func testScrollingGoesByPagesOfTheAreaAroundAnElement() throws {
        let area = PagedArea(), item = Item()
        XCTAssertEqual(try inspect(item).scroll(.down), .unavailable)
        item.setAccessibilityParent(area)
        let steps: [(PlatformScrollDirection?, PlatformScrollOutcome, Int)] = [(.down, .moved, 1), (.bottom, .moved, 4), (.down, .atEnd, 4), (.top, .moved, 0), (nil, .unknownDirection, 0)]
        for (direction, outcome, page) in steps {
            XCTAssertEqual(try inspect(item).scroll(direction), outcome)
            XCTAssertEqual(area.page, page)
        }
    }

    func testOnlyEditableTextIsReplaced() throws {
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 20)), field = NSTextField(string: "old")
        view.string = "old"
        let change = expectation(forNotification: NSControl.textDidChangeNotification, object: field)
        XCTAssertTrue(try inspect(view).replaceText(with: "new") && inspect(field).replaceText(with: "new"))
        wait(for: [change], timeout: 1)
        (view.isEditable, field.isEditable) = (false, false)
        XCTAssertFalse(try inspect(view).replaceText(with: "other") || inspect(field).replaceText(with: "other"))
        XCTAssertEqual([view.string, field.stringValue], ["new", "new"])
    }

    func testCustomActionsSayWhetherTheyWorked() throws {
        let element = NSAccessibilityElement()
        element.setAccessibilityCustomActions([NSAccessibilityCustomAction(name: "Pin") { true }, NSAccessibilityCustomAction(name: "Mute") { false }])
        let actions = try inspect(element).actions
        XCTAssertEqual(actions.map(\.name), ["Pin", "Mute"])
        XCTAssertEqual(actions.map { $0.perform() }, [.done, .failed])
    }

    func testAViewTakesTheFocus() throws {
        let page = Page(frame: NSRect(x: 0, y: 0, width: 100, height: 100)), window = makeWindow(showing: page)
        try inspect(page).focus()
        XCTAssertTrue(window.firstResponder === page)
    }
}
