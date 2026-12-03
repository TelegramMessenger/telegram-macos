import AppKit
import XCTest
@testable import TGUIKit

final class NavigationBarLeadingInsetTests: XCTestCase {
    private final class Page: ViewController {
        override var barIsReal: Bool { true }

        override func viewDidLoad() {
            super.viewDidLoad()
            readyOnce()
        }
    }

    private let edgeInset: CGFloat = 12

    private func makeNavigation() -> (NSWindow, NavigationViewController, Page) {
        let window = HeadlessNavigationWindow(contentRect: NSRect(x: 20, y: 20, width: 420, height: 620), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let navigation = NavigationViewController(Page(), window)
        navigation.loadViewIfNeeded(window.contentView!.bounds)
        window.contentView = navigation.view
        window.orderBack(nil)
        navigation.viewWillAppear(false)
        navigation.viewDidAppear(false)
        let pushed = Page()
        navigation.push(pushed, false)
        settle()
        return (window, navigation, pushed)
    }

    private func settle() {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
    }

    private func backButtonMinX(_ navigation: NavigationViewController, _ page: Page) -> CGFloat {
        navigation.navigationBar.layoutSubtreeIfNeeded()
        return page.leftBarView.frame.minX
    }

    override func setUp() {
        super.setUp()
        TGUIKitTestBootstrap.install()
    }

    func testPushedPageBackButtonKeepsEdgeInsetWithoutLeadingPosition() {
        let (window, navigation, page) = makeNavigation()
        defer { window.close() }
        XCTAssertEqual(page.leftBarView.superview === navigation.navigationBar, true)
        XCTAssertEqual(backButtonMinX(navigation, page), edgeInset)
    }

    func testPushedPageBackButtonShiftsByNavigationLeadingPosition() {
        let (window, navigation, page) = makeNavigation()
        defer { window.close() }
        navigation.navigationBarLeftPosition = 62
        settle()
        XCTAssertEqual(backButtonMinX(navigation, page), 62 + edgeInset)
    }

    func testPushedPageBackButtonFollowsLeadingPositionChanges() {
        let (window, navigation, page) = makeNavigation()
        defer { window.close() }
        navigation.navigationBarLeftPosition = 62
        settle()
        XCTAssertEqual(backButtonMinX(navigation, page), 62 + edgeInset)
        navigation.navigationBarLeftPosition = 0
        settle()
        XCTAssertEqual(backButtonMinX(navigation, page), edgeInset)
    }

    func testLeadingPositionKeepsRightButtonAndCenterTitleInPlace() {
        let (window, navigation, page) = makeNavigation()
        defer { window.close() }
        let width = navigation.navigationBar.frame.width
        let centerBefore = page.centerBarView.frame
        let rightBefore = page.rightBarView.frame
        navigation.navigationBarLeftPosition = 62
        settle()
        navigation.navigationBar.layoutSubtreeIfNeeded()
        XCTAssertEqual(page.centerBarView.frame, centerBefore)
        XCTAssertEqual(page.rightBarView.frame.maxX, rightBefore.maxX)
        XCTAssertEqual(page.centerBarView.frame.width, width)
    }
}
