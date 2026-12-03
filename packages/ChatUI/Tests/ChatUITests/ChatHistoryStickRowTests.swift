import AppKit
import XCTest
import HostedRows
import TGUIKit
@testable import ChatUI

private final class LabeledStickItem: ChatHistoryStickItem {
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

final class ChatHistoryStickRowTests: XCTestCase {
    private var wasEnabled = false

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
        wasEnabled = TGUIKitAccessibility.isEnabled
        TGUIKitAccessibility.isEnabled = true
    }

    override func tearDown() {
        TGUIKitAccessibility.isEnabled = wasEnabled
        super.tearDown()
    }

    func testFloatingCopyOfALabeledRowIsHidden() {
        let view = ChatHistoryStickView(frame: NSMakeRect(0, 0, 320, 30))
        view.set(item: LabeledStickItem(NSMakeSize(320, 30), title: "13 October"), animated: false)
        view.header = true
        XCTAssertFalse(view.isAccessibilityElement())
        XCTAssertEqual(view.accessibilityChildren()?.count, 0)
    }

    func testInListRowAndUnlabeledFloatingHeaderStayReachable() {
        let list = NSTableView(frame: NSMakeRect(0, 0, 320, 300))
        let row = ChatHistoryStickView(frame: NSMakeRect(0, 0, 320, 30))
        list.addSubview(row)
        row.set(item: LabeledStickItem(NSMakeSize(320, 30), title: "13 October"), animated: false)
        XCTAssertTrue(row.isAccessibilityElement())
        let unlabeled = ChatHistoryStickView(frame: NSMakeRect(0, 0, 320, 30))
        unlabeled.set(item: LabeledStickItem(NSMakeSize(320, 30), title: nil), animated: false)
        unlabeled.addSubview(NSTextField(labelWithString: "Topic"))
        unlabeled.header = true
        XCTAssertEqual(unlabeled.accessibilityChildren()?.count, 1, "with no row in the list to speak for it, the floating header must keep its content")
    }

    func testStickItemsAreIdentitiesThatNeverAnchor() {
        let first = LabeledStickItem(NSMakeSize(320, 30), title: "a")
        let second = LabeledStickItem(NSMakeSize(320, 30), title: "a")
        XCTAssertEqual(first, first)
        XCTAssertNotEqual(first, second)
        XCTAssertFalse(first.canBeAnchor)
        XCTAssertEqual(first.height, 30)
        XCTAssertTrue(ObjectIdentifier(first.viewClass()) == ObjectIdentifier(ChatHistoryStickView.self))
    }
}
