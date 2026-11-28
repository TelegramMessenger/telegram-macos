import XCTest
import AppKit
@testable import TGUIKit

final class AccessibilityReadingOrderTests: XCTestCase {
    private var window: NSWindow!
    private var container: View!

    override func setUp() {
        super.setUp()
        TGUIKitTestBootstrap.install()
        TGUIKitAccessibility.isEnabled = true
        window = NSWindow(contentRect: NSMakeRect(100, 100, 320, 480), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        container = View(frame: NSMakeRect(0, 0, 320, 480))
        window.contentView?.addSubview(container)
    }

    override func tearDown() {
        window.close()
        window = nil
        container = nil
        super.tearDown()
    }

    private func label(_ text: String, _ frame: NSRect) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.frame = frame
        container.addSubview(field)
        return field
    }

    private func spoken() -> [String] {
        return (container.accessibilityChildren() ?? []).compactMap { child in
            guard let element = child as? NSAccessibilityProtocol else { return nil }
            return (element.accessibilityValue() as? String) ?? element.accessibilityLabel()
        }
    }

    func testViewsAddedBottomFirstAreReadTopFirst() {
        _ = label("Description", NSMakeRect(20, 40, 280, 20))
        _ = label("Title", NSMakeRect(20, 10, 280, 20))
        XCTAssertEqual(spoken(), ["Title", "Description"])
    }

    func testSideBySideViewsAreReadLeftToRight() {
        _ = label("Sticker", NSMakeRect(20, 40, 60, 60))
        _ = label("Clear", NSMakeRect(220, 10, 80, 20))
        _ = label("Recent", NSMakeRect(20, 10, 120, 20))
        XCTAssertEqual(spoken(), ["Recent", "Clear", "Sticker"])
    }

    func testButtonsFloatingOverTheTopOfAListAreReadBeforeIt() {
        let pane = NSScrollView(frame: NSMakeRect(0, 0, 320, 480))
        container.addSubview(pane)
        let close = NSButton(title: "Close", target: nil, action: nil)
        close.frame = NSMakeRect(16, 16, 36, 36)
        container.addSubview(close)
        let done = NSButton(title: "Done", target: nil, action: nil)
        done.frame = NSMakeRect(16, 420, 288, 40)
        container.addSubview(done)
        let names = (container.accessibilityChildren() ?? []).compactMap { child -> String? in
            guard let element = child as? NSAccessibilityProtocol else { return nil }
            return element.accessibilityRole() == .scrollArea ? "List" : (element.accessibilityTitle() ?? element.accessibilityLabel())
        }
        XCTAssertEqual(names, ["Close", "List", "Done"])
    }

    func testContainersHoldingListsKeepTheirOrder() {
        let pane = NSScrollView(frame: NSMakeRect(10, 40, 300, 400))
        container.addSubview(pane)
        _ = label("Header", NSMakeRect(10, 10, 300, 20))
        let children = container.accessibilityChildren() ?? []
        XCTAssertEqual(children.count, 2)
        XCTAssertTrue((children.first as AnyObject) === pane, "panes such as lists are laid out by their window, so their authored order is kept")
    }

    func testCorrectOrderIsLeftAlone() {
        _ = label("Name", NSMakeRect(200, 10, 100, 20))
        _ = label("Avatar", NSMakeRect(20, 30, 60, 60))
        XCTAssertEqual(spoken(), ["Name", "Avatar"], "different columns never count as an inversion, so the authored order stays")
    }
}

private final class LabeledStickItem: TableStickItem {
    let title: String?

    init(_ size: NSSize, title: String?) {
        self.title = title
        super.init(size)
    }

    required init(_ initialSize: NSSize) {
        self.title = nil
        super.init(initialSize)
    }

    override var accessibilityLabel: String? {
        return title
    }
}

final class AccessibilityStickyHeaderTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TGUIKitTestBootstrap.install()
        TGUIKitAccessibility.isEnabled = true
    }

    func testFloatingCopyOfALabeledRowIsHidden() {
        let view = TableStickView(frame: NSMakeRect(0, 0, 320, 30))
        view.set(item: LabeledStickItem(NSMakeSize(320, 30), title: "13 October"), animated: false)
        view.header = true
        XCTAssertFalse(view.isAccessibilityElement())
        XCTAssertEqual(view.accessibilityChildren()?.count, 0)
    }

    func testInListRowAndUnlabeledFloatingHeaderStayReachable() {
        let list = NSTableView(frame: NSMakeRect(0, 0, 320, 300))
        let row = TableStickView(frame: NSMakeRect(0, 0, 320, 30))
        list.addSubview(row)
        row.set(item: LabeledStickItem(NSMakeSize(320, 30), title: "13 October"), animated: false)
        XCTAssertTrue(row.isAccessibilityElement())
        let unlabeled = TableStickView(frame: NSMakeRect(0, 0, 320, 30))
        unlabeled.set(item: LabeledStickItem(NSMakeSize(320, 30), title: nil), animated: false)
        unlabeled.addSubview(NSTextField(labelWithString: "Topic"))
        unlabeled.header = true
        XCTAssertEqual(unlabeled.accessibilityChildren()?.count, 1, "with no row in the list to speak for it, the floating header must keep its content")
    }
}
