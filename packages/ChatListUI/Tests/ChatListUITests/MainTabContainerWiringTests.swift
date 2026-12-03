import AppKit
import XCTest
import LoomCore
import LoomUI
import InputDataUI
@testable import TGUIKit
@testable import ChatListUI

final class MainTabContainerWiringTests: XCTestCase {
    private let legacyBehaviors = [
        "makeMainTabContainer always returns MainTabContainerHost hosting the Loom capsule directly",
        "Every tab has an anchor control from the moment it is added, before the chrome is installed (settings Hover/Normal prewarm handlers are set first)",
        "An anchor control and its handlers stay with their tab through insert, remove, replace and reorder",
        "A right click (.RightDown on the anchor) runs that tab's long-hover handler with the anchor control",
        "Hovering an item drives the Hover/Normal state of that tab's anchor control",
        "Anchor controls sit at the capsule item frames, never take clicks, stay invisible and are hidden from VoiceOver",
        "A reorder in the capsule moves the container's tabs, keeps the selection and its page, and saves the order once",
        "A pick in the capsule selects through the container (page swap, didChangedIndex); a repeat click scrolls the page up",
        "Before the chrome exists select(index:) selects directly through the container",
        "hideTabView drops the bottom inset to 0 and back to 64",
    ]

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private final class Page: ViewController {
        var scrollups = 0

        override func scrollup(force: Bool = false) {
            scrollups += 1
        }
    }

    private static let image: CGImage = {
        let context = CGContext(data: nil, width: 24, height: 24, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(NSColor.gray.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 24, height: 24))
        return context.makeImage()!
    }()

    private func makeTab(_ controller: ViewController, longHover: ((Control) -> Void)? = nil) -> TabItem {
        controller.bar = .init(height: 0)
        return TabItem(image: MainTabContainerWiringTests.image, selectedImage: MainTabContainerWiringTests.image, controller: controller, longHoverHandler: longHover)
    }

    private func makeHost(pages: [Page], longHover: ((Int, Control) -> Void)? = nil) -> MainTabContainerHost {
        let host = MainTabContainerHost()
        host.bar = .init(height: 0)
        host._frameRect = NSMakeRect(0, 0, 380, 700)
        host.loadViewIfNeeded()
        for (index, page) in pages.enumerated() {
            host.add(tab: makeTab(page, longHover: longHover.map { handler in { control in handler(index, control) } }))
        }
        host.view.layoutSubtreeIfNeeded()
        return host
    }

    private func pages(_ count: Int) -> [Page] {
        return (0 ..< count).map { _ in Page() }
    }

    private func loomBar(_ host: MainTabContainerHost) -> MainTabContainerLoomBar {
        return host.surface
    }

    func testFactoryAlwaysHostsTheLoomBar() {
        let host = makeMainTabContainer()
        host._frameRect = NSMakeRect(0, 0, 380, 700)
        host.loadViewIfNeeded()
        XCTAssertTrue(host.surface.view.superview === host.view)
        XCTAssertNil(host.surface.chrome)
    }

    func testEveryTabHasAnAnchorBeforeTheChromeIsInstalled() {
        let pages = pages(3)
        let host = makeHost(pages: pages)
        let bar = loomBar(host)
        XCTAssertNil(bar.chrome)
        XCTAssertEqual(bar.anchors.count, 3)
        XCTAssertEqual(Set((0 ..< 3).map { ObjectIdentifier(host.control(for: $0)) }).count, 3)
        for index in 0 ..< 3 {
            XCTAssertNotNil(host.control(for: index).superview)
        }
    }

    func testAnchorsFollowTheirTabThroughInsertRemoveReplaceAndReorder() {
        let pages = pages(3)
        let host = makeHost(pages: pages)
        let settings = host.control(for: 2)
        var hovered: [String] = []
        settings.set(handler: { _ in hovered.append("+") }, for: .Hover)
        settings.set(handler: { _ in hovered.append("-") }, for: .Normal)

        host.insert(tab: makeTab(Page()), at: 0)
        XCTAssertTrue(host.control(for: 3) === settings)
        host.remove(at: 1)
        XCTAssertTrue(host.control(for: 2) === settings)
        host.replace(tab: makeTab(pages[2]), at: 2)
        XCTAssertTrue(host.control(for: 2) === settings)
        host.moveTab(from: 2, to: 0)
        XCTAssertTrue(host.control(for: 0) === settings)
        XCTAssertTrue(host.tab(at: 0).controller === pages[2])
        XCTAssertEqual(loomBar(host).anchors.count, host.count)

        host.hoverTab(at: 1, hovering: true)
        host.hoverTab(at: 1, hovering: false)
        XCTAssertEqual(hovered, [])
        host.hoverTab(at: 0, hovering: true)
        host.hoverTab(at: 0, hovering: false)
        XCTAssertEqual(hovered, ["+", "-"])
    }

    func testRightClickRunsTheTabsLongHoverHandlerWithItsAnchor() {
        var opened: [(Int, Control)] = []
        let host = makeHost(pages: pages(3), longHover: { index, control in opened.append((index, control)) })
        host.longHoverTab(at: 1)
        XCTAssertEqual(opened.map(\.0), [1])
        XCTAssertTrue(opened.last?.1 === host.control(for: 1))
        host.moveTab(from: 1, to: 2)
        host.longHoverTab(at: 2)
        XCTAssertEqual(opened.map(\.0), [1, 1])
        XCTAssertTrue(opened.last?.1 === host.control(for: 2))
        host.control(for: 0).send(event: .RightDown)
        XCTAssertEqual(opened.map(\.0), [1, 1, 0])
        host.longHoverTab(at: 7)
        XCTAssertEqual(opened.count, 3)
    }

    func testAnchorsSitAtTheItemFramesAndStayOutOfTheWay() throws {
        let host = makeHost(pages: pages(3))
        let frames = MainTabBarGeometry.itemFrames(in: host.bounds.size, count: 3, reorder: false)
        XCTAssertEqual((0 ..< 3).map { host.control(for: $0).frame }, frames)
        host.allowsTabReordering = true
        XCTAssertEqual((0 ..< 3).map { host.control(for: $0).frame }, MainTabBarGeometry.itemFrames(in: host.bounds.size, count: 3, reorder: true))
        host.updateFrame(NSMakeRect(0, 0, 900, 800), transition: .immediate)
        XCTAssertEqual((0 ..< 3).map { host.control(for: $0).frame }, MainTabBarGeometry.itemFrames(in: NSMakeSize(900, 800), count: 3, reorder: true))

        let anchor = host.control(for: 1)
        let anchors = try XCTUnwrap(anchor.superview)
        XCTAssertTrue(anchors.isHidden)
        XCTAssertNil(anchors.hitTest(NSMakePoint(anchor.frame.midX, anchor.frame.midY)))
        XCTAssertFalse(anchor.isAccessibilityElement())
        XCTAssertFalse(anchors.isAccessibilityElement())
        XCTAssertEqual(anchors.accessibilityChildren()?.count ?? 0, 0)
        let point = host.view.convert(NSMakePoint(anchor.frame.midX, anchor.frame.midY), from: anchors)
        let hit = host.view.hitTest(point)
        XCTAssertFalse(hit === anchor)
        XCTAssertFalse(hit?.isDescendant(of: anchors) ?? false)
    }

    func testInstalledChromeHostsTheAnchorsAtItsItemFrames() throws {
        let pages = pages(3)
        let host = makeHost(pages: pages)
        let settings = host.control(for: 2)
        let environment = LoomUIEnvironment(overrideTrust: .untrusted) {
            LoomUIContext(theme: .light, localize: { $0 })
        }
        guard let chrome = makeMainTabBarChrome(container: host, context: nil, environment: environment, menus: nil) else {
            throw XCTSkip("main.tabbar did not load")
        }
        let bar = loomBar(host)
        bar.install(chrome)
        XCTAssertTrue(bar.chrome === chrome)
        XCTAssertTrue(chrome.view.superview === host.surface.view)
        XCTAssertTrue(host.control(for: 2) === settings)
        for index in 0 ..< 3 {
            XCTAssertTrue(host.control(for: index).superview === chrome.anchors)
        }
        XCTAssertEqual((0 ..< 3).map { host.control(for: $0).frame }, chrome.itemFrames)
        var reported: [Int] = []
        host.didChangedIndex = { reported.append($0) }
        host.select(index: 1)
        XCTAssertTrue(host.current === pages[1])
        host.select(index: 1)
        XCTAssertEqual(reported, [1])
        host.moveTab(from: 2, to: 0)
        XCTAssertTrue(host.control(for: 0) === settings)
        XCTAssertTrue(settings.superview === chrome.anchors)
        XCTAssertTrue(host.current === pages[1])
        host.insert(tab: makeTab(Page()), at: 1)
        XCTAssertTrue(host.control(for: 1).superview === chrome.anchors)
        XCTAssertEqual((0 ..< 4).map { host.control(for: $0).frame }, chrome.itemFrames)
        host.hideTabView(true)
        XCTAssertNil(chrome.view.hitTest(NSMakePoint(host.bounds.midX, host.bounds.height - 40)))
    }

    func testReorderInTheCapsuleGoesThroughTheContainer() {
        let pages = pages(4)
        let host = makeHost(pages: pages)
        host.allowsTabReordering = true
        host.select(index: 1)
        var reordered = 0
        host.didReorderTabs = { reordered += 1 }
        var reported: [Int] = []
        host.didChangedIndex = { reported.append($0) }
        let moved = host.control(for: 0)
        let model = MainTabBarModel(container: host, context: nil, menus: nil)
        model.event("moveTab", [.int(0), .int(2)])
        XCTAssertEqual(reordered, 1)
        XCTAssertTrue(host.tab(at: 2).controller === pages[0])
        XCTAssertTrue(host.tab(at: 0).controller === pages[1])
        XCTAssertEqual(host.selectedTabIndex, 0)
        XCTAssertTrue(host.current === pages[1])
        XCTAssertEqual(reported, [])
        XCTAssertTrue(host.control(for: 2) === moved)
        XCTAssertEqual(loomBar(host).anchors.count, 4)
        model.event("moveTab", [.int(1), .int(1)])
        XCTAssertEqual(reordered, 1)
    }

    func testPickAndRepeatGoThroughTheContainer() {
        let pages = pages(3)
        let host = makeHost(pages: pages)
        host.select(index: 0)
        var reported: [Int] = []
        host.didChangedIndex = { reported.append($0) }
        let model = MainTabBarModel(container: host, context: nil, menus: nil)
        model.select(2)
        XCTAssertTrue(host.current === pages[2])
        XCTAssertEqual(host.selectedTabIndex, 2)
        XCTAssertEqual(reported, [2])
        model.event("repeatTab", [.int(2)])
        XCTAssertEqual(pages[2].scrollups, 1)
        XCTAssertEqual(pages[0].scrollups, 0)
    }

    func testSelectBeforeTheChromeSelectsDirectly() {
        let pages = pages(3)
        let host = makeHost(pages: pages)
        var reported: [Int] = []
        host.didChangedIndex = { reported.append($0) }
        host.select(index: 0)
        XCTAssertTrue(host.current === pages[0])
        host.select(index: 0)
        host.select(index: 9)
        host.select(index: 1)
        XCTAssertTrue(host.current === pages[1])
        XCTAssertEqual(reported, [0, 1])
    }

    func testHideTabViewDropsTheInset() {
        let pages = pages(2)
        let host = makeHost(pages: pages)
        XCTAssertEqual(host.contentBottomInset, 64)
        host.hideTabView(true)
        XCTAssertEqual(host.contentBottomInset, 0)
        XCTAssertEqual(pages.map { $0.containerContentInsets.bottom }, [0, 0])
        host.hideTabView(false)
        XCTAssertEqual(pages.map { $0.containerContentInsets.bottom }, [64, 64])
    }
}
