import XCTest
import AppKit
@testable import TGUIKit
@testable import ChatUI

final class ChatCompactEventLogServiceMenuTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func layout(_ string: String) -> TextViewLayout {
        let layout = TextViewLayout(NSAttributedString(string: string))
        layout.measure(width: 300)
        return layout
    }

    private func moderation(_ titles: [String]) -> [ContextMenuItem] {
        titles.map { ContextMenuItem($0, handler: {}) }
    }

    private func titles(_ items: [ContextMenuItem]) -> [String] {
        items.map { $0.isSeparatorItem ? "-" : $0.title }
    }

    func testServiceRowWithoutModerationStillOffersCopy() {
        let items = ChatCompactEventLogServiceItem.menuItems(layout: layout("Admin edited message:"), point: NSMakePoint(5, 5), window: nil, moderation: [])
        XCTAssertEqual(items.count, 1)
        XCTAssertFalse(items[0].isSeparatorItem)
    }

    func testModerationItemsFollowCopyAfterSeparator() {
        let items = ChatCompactEventLogServiceItem.menuItems(layout: layout("Admin banned User"), point: nil, window: nil, moderation: moderation(["Ban", "Restrict"]))
        XCTAssertEqual(titles(items).dropFirst(), ["-", "Ban", "Restrict"])
    }

    func testEmptyTextKeepsOnlyModerationWithoutSeparator() {
        let items = ChatCompactEventLogServiceItem.menuItems(layout: layout(""), point: nil, window: nil, moderation: moderation(["Ban"]))
        XCTAssertEqual(titles(items), ["Ban"])
    }

    func testNothingToOfferGivesNoMenu() {
        XCTAssertTrue(ChatCompactEventLogServiceItem.menuItems(layout: nil, point: nil, window: nil, moderation: []).isEmpty)
    }

    func testTranslateComesRightAfterCopy() {
        let text = layout("Admin edited message:")
        text.interactions.translate = { _, _ in ContextMenuItem("Translate", handler: {}) }
        let window = Window(contentRect: NSRect(x: -10_000, y: -10_000, width: 100, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
        let items = ChatCompactEventLogServiceItem.menuItems(layout: text, point: NSMakePoint(5, 5), window: window, moderation: moderation(["Ban"]))
        XCTAssertEqual(titles(items).dropFirst(), ["Translate", "-", "Ban"])
    }

    private func linked(_ name: String, tail: String) -> (layout: TextViewLayout, opened: () -> [String]) {
        let attributed = NSMutableAttributedString(string: name + tail, attributes: [.font: NSFont.systemFont(ofSize: 13)])
        attributed.add(link: "peer:42", for: NSRange(location: 0, length: name.count), color: .blue)
        let layout = TextViewLayout(attributed)
        var opened: [String] = []
        layout.interactions.processURL = { opened.append(String(describing: $0)) }
        layout.measure(width: 300)
        return (layout, { opened })
    }

    func testClickOnNameOpensItsLink() {
        let (layout, opened) = linked("Admin", tail: " edited message:")
        XCTAssertTrue(ChatCompactEventLogServiceItem.openLink(layout: layout, point: NSMakePoint(8, layout.layoutSize.height / 2)))
        XCTAssertEqual(opened(), ["peer:42"])
    }

    func testClickOutsideTheNameDoesNothing() {
        let (layout, opened) = linked("Admin", tail: " edited message:")
        XCTAssertFalse(ChatCompactEventLogServiceItem.openLink(layout: layout, point: NSMakePoint(layout.layoutSize.width - 2, layout.layoutSize.height / 2)))
        XCTAssertTrue(opened().isEmpty)
    }
}
