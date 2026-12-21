import AppKit
import LoomCore
import LoomUI
import LoomAppKit; import Colors
import XCTest
@testable import InputDataUI

final class LoomTooltipTests: XCTestCase {
    private func elements(_ root: Any) -> [NSAccessibilityElement] {
        let children: [Any]
        if let view = root as? NSView {
            children = view.accessibilityChildren() ?? []
        } else if let element = root as? NSAccessibilityElement {
            children = element.accessibilityChildren() ?? []
        } else {
            children = []
        }
        return children.flatMap { child -> [NSAccessibilityElement] in
            ((child as? NSAccessibilityElement).map { [$0] } ?? []) + elements(child)
        }
    }

    func testModalButtonFooterSizesToItsTextAndOpensItsLink() throws {
        UITestBootstrap.install()
        let enabled = Platform.accessibilityTreeEnabled
        Platform.accessibilityTreeEnabled = true
        defer { Platform.accessibilityTreeEnabled = enabled }

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        var opened: [String] = []
        let context = LoomUIContext(theme: .light, localize: { $0 })
        let footer = try XCTUnwrap(LoomScreens.footerView(text: "Open [account settings](settings) now", width: 80, context: context) { opened.append($0) })
        window.contentView?.addSubview(footer)
        footer.updateNow()

        XCTAssertGreaterThan(footer.frame.width, 0)
        XCTAssertLessThanOrEqual(footer.frame.width, 80)
        XCTAssertGreaterThan(footer.frame.height, 15)
        let links = elements(footer).filter { $0.accessibilityRole() == .link }
        let link = try XCTUnwrap(links.first)
        XCTAssertEqual(links.count, 1)
        XCTAssertEqual(link.accessibilityLabel(), "account settings")
        XCTAssertTrue(link.accessibilityPerformPress())
        XCTAssertEqual(opened, ["settings"])
    }
}
