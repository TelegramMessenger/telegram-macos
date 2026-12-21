import AppKit
import XCTest
import LoomUI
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
    func testStickItemsAreIdentitiesThatNeverAnchor() {
        let first = LabeledStickItem(NSMakeSize(320, 30), title: "a")
        let second = LabeledStickItem(NSMakeSize(320, 30), title: "a")
        XCTAssertEqual(first, first)
        XCTAssertNotEqual(first, second)
        XCTAssertFalse(first.canBeAnchor)
        XCTAssertEqual(first.height, 30)
        XCTAssertTrue(ObjectIdentifier(first.viewClass()) == ObjectIdentifier(LoomView.self))
    }
}
