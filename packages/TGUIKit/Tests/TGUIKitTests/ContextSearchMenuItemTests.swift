import AppKit
import XCTest
@testable import TGUIKit

final class ContextSearchMenuItemTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TGUIKitTestBootstrap.install()
    }

    func testShowsPlaceholderUntilQueryIsTyped() {
        let item = ContextSearchMenuItem(placeholder: "Search", updated: { _ in })
        XCTAssertEqual(item.attributedTitle?.string, "Search")
        item.update(query: "Dra")
        XCTAssertEqual(item.query, "Dra")
        XCTAssertEqual(item.attributedTitle?.string, "Dra")
        item.update(query: "")
        XCTAssertEqual(item.attributedTitle?.string, "Search")
    }

    func testNotifiesOnlyWhenQueryChanges() {
        var received: [String] = []
        let item = ContextSearchMenuItem(placeholder: "Search", updated: { received.append($0) })
        item.update(query: "a")
        item.update(query: "a")
        item.update(query: "")
        XCTAssertEqual(received, ["a", ""])
    }
}
