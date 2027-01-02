import Foundation
import XCTest
import LoomUI
@testable import ChatUI

private final class LabeledStickItem: ChatHistoryStickItem {
    let title: String?

    init(_ size: CGSize, title: String?) {
        self.title = title
        super.init(size)
    }

    required init(_ initialSize: CGSize) {
        self.title = nil
        super.init(initialSize)
    }

    override var accessibilityLabel: String? {
        return title
    }
}

final class ChatHistoryStickRowTests: XCTestCase {
    func testStickItemsNeverAnchor() {
        let item = LabeledStickItem(CGSize(width: 320, height: 30), title: "a")
        XCTAssertFalse(item.canBeAnchor)
        XCTAssertEqual(item.height, 30)
        XCTAssertTrue(ObjectIdentifier(item.viewClass()) == ObjectIdentifier(LoomPageHostView.self))
    }
}
