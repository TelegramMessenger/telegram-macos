import AppKit
import XCTest
@testable import TGUIKit

final class NavigationSectionInsetsTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TGUIKitTestBootstrap.install()
    }

    func testNavigationAndSearchSectionsForwardInsetsBeforeLoading() {
        let first = ViewController()
        let second = ViewController()
        let sections = SectionViewController(sections: [SectionControllerItem(title: { "First" }, controller: first), SectionControllerItem(title: { "Second" }, controller: second)])
        let window = Window(contentRect: NSMakeRect(0, 0, 380, 700), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let navigation = NavigationViewController(sections, window)
        navigation.cleanupAfterDeinit = false
        let insets = NSEdgeInsets(top: 0, left: 0, bottom: 56, right: 0)
        navigation.updateContainerContentInsets(insets, transition: .immediate)
        XCTAssertEqual(first.containerContentInsets.bottom, 56)
        XCTAssertEqual(second.containerContentInsets.bottom, 56)
        XCTAssertFalse(first.isLoaded())
        XCTAssertFalse(second.isLoaded())
        navigation.updateContainerContentInsets(NSEdgeInsets(), transition: .immediate)
        XCTAssertEqual(first.containerContentInsets.bottom, 0)
        XCTAssertEqual(second.containerContentInsets.bottom, 0)
    }
}
