import AppKit
import LoomUI
import XCTest
@testable import ChatUI

final class ChatLoomHistoryListSparseMacTests: XCTestCase {
    func testAScreenReaderFindsAndPressesTheTranslatedLinks() throws {
        UITestBootstrap.install()
        for theme in [LoomTheme.light, .dark] {
            let (list, view) = try ChatLoomHistoryListSparseTests.openEventLog(theme: theme)
            defer { withExtendedLifetime(list) {} }
            let window = UITestBootstrap.window(size: view.bounds.size, deferred: false)
            window.contentView = view
            defer { window.contentView = nil }
            view.updateNow()
            func elements(_ children: [Any]?) -> [NSAccessibilityElement] {
                (children ?? []).compactMap { $0 as? NSAccessibilityElement }.flatMap { [$0] + elements($0.accessibilityChildren()) }
            }
            let links = elements(view.accessibilityChildren()).filter { $0.accessibilityRole() == .link }
            XCTAssertEqual(links.compactMap { $0.accessibilityLabel() }.suffix(2), ["(@ana)", "Ana 🐈"])
            for _ in 0..<2 { view.runtime.handle("key", ["up"]) }
            XCTAssertEqual(view.runtime.value(of: "focusedLink"), "peer:9")
            let link = try XCTUnwrap(links.last), frame = link.accessibilityFrame()
            let hit = view.accessibilityHitTest(CGPoint(x: frame.midX, y: frame.midY)) as? NSAccessibilityElement
            XCTAssertEqual(hit?.accessibilityLabel(), "Ana 🐈")
            XCTAssertTrue(link.accessibilityPerformPress())
        }
    }
}
