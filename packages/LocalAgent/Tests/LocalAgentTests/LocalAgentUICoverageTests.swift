import AppKit
import XCTest
import LocalAgent

private final class CoverageRootView: NSView {
    var elements: [NSObject] = []

    override func isAccessibilityElement() -> Bool {
        return false
    }

    override func accessibilityChildren() -> [Any]? {
        return elements
    }
}

final class LocalAgentUICoverageTests: LocalAgentTestCase {
    private var window: NSWindow!
    private var root: CoverageRootView!

    override func setUp() {
        super.setUp()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        root = CoverageRootView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        window.contentView?.addSubview(root)
    }

    override func tearDown() {
        root.removeFromSuperview()
        window.close()
        window = nil
        root = nil
        super.tearDown()
    }

    private func element(_ role: NSAccessibility.Role, label: String?) -> NSAccessibilityElement {
        let element = NSAccessibilityElement()
        element.setAccessibilityRole(role)
        element.setAccessibilityLabel(label)
        element.setAccessibilityElement(true)
        element.setAccessibilityEnabled(true)
        element.setAccessibilityParent(root)
        return element
    }

    func testLabeledControlsAreFullyAccessible() {
        root.elements = [element(.staticText, label: "Notifications"), element(.button, label: "Done"), element(.checkBox, label: "Show previews")]
        XCTAssertTrue(LocalAgentUIControl.isFullyAccessible(root, screen: ["SettingsUI.NotificationSettingsController"]))
    }

    func testAnUnlabeledButtonBreaksCoverage() {
        root.elements = [element(.button, label: "Done"), element(.button, label: nil)]
        XCTAssertFalse(LocalAgentUIControl.isFullyAccessible(root, screen: ["SettingsUI.NotificationSettingsController"]))
    }

    func testBlankRowsDoNotBreakCoverage() {
        root.elements = [element(.button, label: "Done"), element(.row, label: nil), element(.cell, label: nil)]
        XCTAssertTrue(LocalAgentUIControl.isFullyAccessible(root, screen: ["SettingsUI.NotificationSettingsController"]))
    }

    func testAFieldWithOnlyAPlaceholderCounts() {
        let field = element(.textField, label: nil)
        field.setAccessibilityPlaceholderValue("Search")
        root.elements = [element(.button, label: "Done"), field]
        XCTAssertNil(LocalAgentUIControl.coverageGap(root, screen: ["SettingsUI.NotificationSettingsController"]))
    }

    func testTextOnlyIsNotADropTarget() {
        root.elements = [element(.staticText, label: "Nothing to press here")]
        XCTAssertFalse(LocalAgentUIControl.isFullyAccessible(root, screen: ["SettingsUI.AboutController"]))
    }

    func testProtectedScreensAreNotFullyAccessible() {
        root.elements = [element(.button, label: "Send")]
        XCTAssertFalse(LocalAgentUIControl.isFullyAccessible(root, screen: ["WalletUI.WalletController"]))
    }

    func testDetachedViewsAreNotFullyAccessible() {
        root.elements = [element(.button, label: "Done")]
        root.removeFromSuperview()
        XCTAssertFalse(LocalAgentUIControl.isFullyAccessible(root, screen: []))
    }
}
