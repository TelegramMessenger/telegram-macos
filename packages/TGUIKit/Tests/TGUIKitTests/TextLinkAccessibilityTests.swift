import XCTest
import AppKit
@testable import TGUIKit

final class TextLinkAccessibilityTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TGUIKitTestBootstrap.install()
        TGUIKitAccessibility.isEnabled = true
    }

    private func linkedText(_ opened: @escaping (Any) -> Void) -> (TextView, TextViewLayout) {
        let string = NSMutableAttributedString(string: "Forgot your password? Reset it", attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.black])
        string.addAttribute(.link, value: "reset", range: NSMakeRange(22, 8))
        let layout = TextViewLayout(string)
        layout.interactions = TextViewInteractions(processURL: opened)
        layout.measure(width: 300)
        let text = TextView(frame: NSMakeRect(0, 0, 300, 40))
        text.update(layout)
        return (text, layout)
    }

    func testTextExposesItsLinksAsPressableLinks() {
        var opened: [String] = []
        let (text, _) = linkedText { opened.append($0 as? String ?? "") }
        let links = text.accessibilityLinkElements
        XCTAssertEqual(links.map { $0.accessibilityLabel() }, ["Reset it"])
        XCTAssertEqual(links.first?.accessibilityRole(), .link)
        XCTAssertTrue((text.accessibilityChildren() ?? []).contains { ($0 as AnyObject) === links.first })
        XCTAssertTrue((links.first?.accessibilityParent() as AnyObject?) === text)
        XCTAssertTrue(links.first?.accessibilityPerformPress() ?? false)
        XCTAssertEqual(opened, ["reset"])
        XCTAssertTrue(text.accessibilityLinkElements.first === links.first)
    }

    func testLinkNameDropsItsTrailingChevron() {
        let string = NSMutableAttributedString(string: "Fees apply. Change Fee >", attributes: [.font: NSFont.systemFont(ofSize: 13)])
        string.addAttribute(.link, value: "fee", range: NSMakeRange(12, 12))
        let layout = TextViewLayout(string)
        XCTAssertEqual(layout.accessibilityLinks.map { $0.text }, ["Change Fee"])
        XCTAssertEqual(TGUIKitAccessibility.trimmingTrailingChevron("Learn More ›"), "Learn More")
        XCTAssertEqual(TGUIKitAccessibility.trimmingTrailingChevron(">"), ">")
        XCTAssertEqual(TGUIKitAccessibility.trimmingTrailingChevron("a > b"), "a > b")
    }

    func testRowTextDropsItsTrailingChevron() {
        let item = ChevronRowItem(NSMakeSize(300, 40))
        XCTAssertEqual(item.accessibilitySpokenLabel, "Message Fee")
        XCTAssertEqual(item.accessibilitySpokenValue as? String, "You receive 85%. Change Fee")
    }

    func testLinkFrameCoversTheLinkText() {
        let (_, layout) = linkedText { _ in }
        let frame = layout.linkFrame(NSMakeRange(22, 8))
        let line = layout.lines[0]
        XCTAssertNotNil(frame)
        XCTAssertLessThanOrEqual(frame!.minY, 2)
        XCTAssertGreaterThan(frame!.height, 10)
        XCTAssertGreaterThan(frame!.minX, 50)
        XCTAssertLessThanOrEqual(frame!.maxX, line.frame.maxX + 1)
    }

    func testTextWithoutLinksHasNoLinkChildren() {
        let text = TextView(frame: NSMakeRect(0, 0, 300, 40))
        let layout = TextViewLayout(.initialize(string: "Plain", color: .black, font: .systemFont(ofSize: 13)))
        layout.measure(width: 300)
        text.update(layout)
        XCTAssertTrue(text.accessibilityLinkElements.isEmpty)
    }

    func testRepeatedTextIsDroppedButItsLinksStay() {
        let (text, _) = linkedText { _ in }
        let row = View(frame: NSMakeRect(0, 0, 300, 40))
        row.addSubview(text)
        let children = TGUIKitAccessibility.removingRepeatedText([text], spoken: ["Forgot your password? Reset it"])
        XCTAssertEqual(children.count, 1)
        let link = children.first as? TextViewLinkAccessibilityElement
        XCTAssertEqual(link?.accessibilityLabel(), "Reset it")
        XCTAssertFalse((link?.accessibilityParent() as AnyObject?) === text)
    }

    func testFlattenedRowOffersEachLinkAsAnAction() {
        var opened: [String] = []
        let (text, _) = linkedText { opened.append($0 as? String ?? "") }
        let row = TableRowView(frame: NSMakeRect(0, 0, 300, 40))
        row.set(item: FlatRowItem(NSMakeSize(300, 40), stableId: 0), animated: false)
        row.addSubview(text)
        let actions = row.accessibilityCustomActions() ?? []
        let action = actions.first { $0.name == "Reset it" }
        XCTAssertNotNil(action)
        XCTAssertTrue(action?.handler?() ?? false)
        XCTAssertEqual(opened, ["reset"])
    }
}

private final class FlatRowItem: TableRowItem {
    override var accessibilityLabel: String? {
        return "Password"
    }

    override var accessibilityRole: NSAccessibility.Role? {
        return .button
    }

    override var accessibilityIncludesChildren: Bool {
        return false
    }
}

private final class ChevronRowItem: TableRowItem {
    override var accessibilityLabel: String? {
        return "Message Fee"
    }

    override var accessibilityValue: String? {
        return "You receive 85%. Change Fee >"
    }
}
