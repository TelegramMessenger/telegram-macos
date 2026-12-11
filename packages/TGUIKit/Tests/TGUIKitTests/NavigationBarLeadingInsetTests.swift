import AppKit
import SwiftSignalKit
import XCTest
@testable import TGUIKit

final class NavigationBarLeadingInsetTests: XCTestCase {
    private final class Page: ViewController {
        override var barIsReal: Bool { true }

        override func backSettings() -> (String, CGImage?) {
            ("Back", testImage(CGSize(width: 14, height: 14)))
        }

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

    func testMajorNavigationReportsPushAndPopAfterPropagatingInsets() {
        let window = HeadlessNavigationWindow(contentRect: NSMakeRect(0, 0, 420, 620), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let root = Page()
        let navigation = MajorNavigationController(ViewController.self, root, window)
        navigation.loadViewIfNeeded(window.contentView!.bounds)
        window.contentView = navigation.view
        navigation.viewWillAppear(false)
        navigation.viewDidAppear(false)
        navigation.updateContainerContentInsets(NSEdgeInsets(top: 7), transition: .immediate)
        var changes: [ViewController] = []
        navigation.controllerDidChange = { [unowned navigation] in
            changes.append(navigation.controller)
            XCTAssertEqual(navigation.controller.containerContentInsets.top, 7)
        }
        let pushed = Page()
        navigation.push(pushed, false)
        settle()
        navigation.back(animated: false)
        settle()
        XCTAssertEqual(changes, [pushed, root])
    }

    func testCornerButtonsFitAndHitTheirVisibleFramesAfterLayoutChanges() throws {
        let controller = Page()
        let updates = ValuePromise(NavigationBarButtonMetrics.standard)
        let previousLayout = NavigationBarView.buttonLayout
        defer { NavigationBarView.buttonLayout = previousLayout }
        NavigationBarView.buttonLayout = { key in
            XCTAssertEqual(key, "profileButtons")
            return updates.get()
        }
        let bar = NavigationBarView(frame: NSMakeRect(0, 0, 420, 64), buttonLayout: "profileButtons")
        let host = View(frame: NSMakeRect(0, 0, 520, 200))
        host.addSubview(bar)
        let back = BackNavigationBar(controller)
        let actions = StackedBarView(controller: controller)
        let edit = try XCTUnwrap(actions.addButton(text: "Edit") as? TextButton)
        let center = BarView(controller: controller)
        center.isEventLess = true
        bar.switchLeftView(back, animation: .none)
        bar.switchCenterView(center, animation: .none)
        bar.switchRightView(actions, animation: .none)
        func frame(_ view: NSView) -> CGRect { bar.convert(view.bounds, from: view) }
        func hits(_ button: NSView, _ point: CGPoint) -> Bool {
            guard let target = bar.hitTest(host.convert(point, from: bar)) else { return false }
            return target === button || target.isDescendant(of: button)
        }

        let originalEdit = frame(edit)
        XCTAssertEqual(frame(back.button), CGRect(x: 12, y: 12, width: 40, height: 40))
        XCTAssertEqual(originalEdit.maxX, 408)
        var metrics = NavigationBarButtonMetrics()
        metrics.height = 36
        metrics.horizontalPadding = 6
        metrics.topInset = 8
        metrics.leadingInset = 7
        metrics.trailingInset = 9
        metrics.cornerRadius = 5
        updates.set(metrics)
        bar.layoutSubtreeIfNeeded()
        XCTAssertEqual(frame(back.button), CGRect(x: 7, y: 8, width: 36, height: 36))
        XCTAssertEqual(frame(edit).width, originalEdit.width - 8)
        XCTAssertEqual((edit.additionalGlassEffectView as? LiquidGlassView)?.cornerRadius, 5)
        XCTAssertEqual((back.button.interactiveGlassView as? LiquidGlassView)?.cornerRadius, 5)
        XCTAssertTrue(hits(back.button, CGPoint(x: 9, y: 10)))
        XCTAssertFalse(hits(back.button, CGPoint(x: 48, y: 48)))
        edit.set(text: "Done", for: .Normal)
        bar.setFrameSize(NSSize(width: 520, height: 64))
        bar.layout()
        let done = frame(edit)
        XCTAssertEqual(done.minY, 8)
        XCTAssertEqual(done.maxX, 511)
        XCTAssertEqual(done.height, 36)
        XCTAssertTrue(hits(edit, CGPoint(x: done.midX, y: done.midY)))
        XCTAssertFalse(hits(edit, CGPoint(x: done.midX, y: done.maxY + 2)))
        let ghost = try XCTUnwrap(edit.additionalGlassEffectView)
        XCTAssertEqual(frame(ghost), done)
        let more = actions.insertButton(at: 0, image: testImage(CGSize(width: 14, height: 14)))
        bar.layout()
        let moreFrame = frame(more)
        XCTAssertEqual(moreFrame.size, CGSize(width: 36, height: 36))
        XCTAssertTrue(hits(more, CGPoint(x: moreFrame.minX + 1, y: moreFrame.midY)))

        let image = ImageBarView(controller: controller, testImage(CGSize(width: 12, height: 12)))
        bar.switchRightView(image, animation: .crossfade)
        XCTAssertEqual(frame(image.button), CGRect(x: 475, y: 8, width: 36, height: 36))
        XCTAssertTrue(hits(image.button, CGPoint(x: 478, y: 10)))
        updates.set(.standard)
        bar.layoutSubtreeIfNeeded()
        XCTAssertEqual(frame(back.button), CGRect(x: 12, y: 12, width: 40, height: 40))
        bar.switchRightView(actions, animation: .none)
        let standardMore = frame(more)
        XCTAssertEqual(frame(actions).minX, standardMore.minX)
        XCTAssertTrue(hits(more, CGPoint(x: standardMore.minX + 1, y: standardMore.midY)))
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
