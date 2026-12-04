import XCTest
import SwiftSignalKit
import TGUIKit
import LocalAnimations
import LoomCore
import LoomUI
import InputDataUI
@testable import ChatListUI

final class MainTabBarCapsuleTests: XCTestCase {
    private let legacyBehaviors = [
        "Reordering keeps the selected tab selected without switching pages (no didChangedIndex) and saves the order once (didReorderTabs)",
        "After a reorder every tab keeps its own hover handlers (the settings prewarm follows the settings tab)",
        "Right click on a tab runs that tab's long-hover handler with the in-window anchor control at its position",
        "A second click on the selected tab scrolls the page up",
        "Selecting a tab goes through MainTabContainerHost and drives the mounted page",
        "Animated tabs keep their Lottie sticker; plain tabs keep their normal and selected images",
        "Badges: the AI assistant count caps at 99+ on red with white text; no badge at zero",
        "The capsule sits 20 pt from the sides, 16 pt from the bottom, 48 pt tall and at most 500 wide; content is inset 64 pt",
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

    private func image() -> CGImage {
        generateImage(NSMakeSize(24, 24), contextGenerator: { size, ctx in
            ctx.clear(CGRect(origin: .zero, size: size))
        })!
    }

    private func makeTabs(_ titles: [String], longHover: ((String, Control) -> Void)? = nil) -> (MainTabContainerHost, [Page], [TabItem]) {
        let host = MainTabContainerHost()
        host.bar = .init(height: 0)
        host._frameRect = NSRect(x: 0, y: 0, width: 400, height: 700)
        host.loadViewIfNeeded()
        var pages: [Page] = []
        let items = titles.map { title -> TabItem in
            let page = Page()
            page.bar = .init(height: 0)
            pages.append(page)
            let item = TabItem(image: image(), selectedImage: image(), controller: page, longHoverHandler: longHover.map { handler in { control in handler(title, control) } })
            item.accessibilityTitle = title
            host.add(tab: item)
            return item
        }
        host.allowsTabReordering = true
        host.view.layoutSubtreeIfNeeded()
        return (host, pages, items)
    }

    func testAReorderKeepsTheSelectedTabWithoutSwitchingPages() {
        let (host, pages, items) = makeTabs(["A", "B", "C", "D"])
        host.select(index: 1)
        var changes: [Int] = []
        host.didChangedIndex = { changes.append($0) }
        var saves = 0
        host.didReorderTabs = { saves += 1 }
        host.moveTab(from: 0, to: 2)
        XCTAssertEqual((0 ..< host.count).map { host.tab(at: $0).accessibilityTitle }, ["B", "C", "A", "D"])
        XCTAssertTrue(host.tab(at: host.selectedTabIndex) === items[1])
        XCTAssertTrue(host.current === pages[1])
        XCTAssertEqual(host.selectedTabIndex, 0)
        XCTAssertEqual(changes, [])
        XCTAssertEqual(saves, 1)
        host.moveTab(from: 3, to: 0)
        XCTAssertEqual((0 ..< host.count).map { host.tab(at: $0).accessibilityTitle }, ["D", "B", "C", "A"])
        XCTAssertTrue(host.tab(at: host.selectedTabIndex) === items[1])
        XCTAssertTrue(host.current === pages[1])
        XCTAssertEqual(saves, 2)
    }

    func testHoverHandlersFollowTheirTabAfterAReorder() {
        let (host, _, _) = makeTabs(["A", "B", "C"])
        var hovered: [String] = []
        host.control(for: 2).set(handler: { _ in hovered.append("C+") }, for: .Hover)
        host.control(for: 2).set(handler: { _ in hovered.append("C-") }, for: .Normal)
        host.moveTab(from: 2, to: 0)
        host.hoverTab(at: 1, hovering: true)
        host.hoverTab(at: 1, hovering: false)
        XCTAssertEqual(hovered, [])
        host.hoverTab(at: 0, hovering: true)
        host.hoverTab(at: 0, hovering: false)
        XCTAssertEqual(hovered, ["C+", "C-"])
    }

    func testRightClickRunsTheTabsLongHoverHandlerWithItsAnchor() {
        var opened: [(String, Control)] = []
        let (host, _, _) = makeTabs(["A", "B"], longHover: { title, control in opened.append((title, control)) })
        host.longHoverTab(at: 1)
        XCTAssertEqual(opened.map(\.0), ["B"])
        XCTAssertTrue(opened.first?.1 === host.control(for: 1))
        XCTAssertTrue(host.anchorControl(for: 1) === host.control(for: 1))
        host.longHoverTab(at: 5)
        XCTAssertEqual(opened.count, 1)
    }

    func testRepeatAndSelectGoThroughTheContainer() {
        let (host, pages, _) = makeTabs(["A", "B", "C"])
        host.select(index: 0)
        var changes: [Int] = []
        host.didChangedIndex = { changes.append($0) }
        let model = MainTabBarModel(container: host, context: nil, menus: nil)
        model.event("repeatTab", [.int(0)])
        XCTAssertEqual(pages[0].scrollups, 1, legacyBehaviors[3])
        model.select(2)
        XCTAssertEqual(changes, [2], legacyBehaviors[4])
        XCTAssertEqual(host.selectedTabIndex, 2, legacyBehaviors[4])
        XCTAssertTrue(host.current === pages[2], legacyBehaviors[4])
        model.select(9)
        XCTAssertEqual(changes, [2], legacyBehaviors[4])
    }

    func testTheInstalledCapsuleDrivesTheTabContainerHost() throws {
        let (host, pages, _) = makeTabs(["A", "B", "C"])
        let environment = LoomUIEnvironment(overrideTrust: .untrusted) {
            LoomUIContext(theme: .light, localize: { $0 })
        }
        guard let chrome = makeMainTabBarChrome(container: host, context: nil, environment: environment, menus: nil) else {
            throw XCTSkip("main.tabbar did not load")
        }
        host.surface.install(chrome)
        host.updateFrame(NSRect(x: 0, y: 0, width: 400, height: 700), transition: .immediate)
        host.select(index: 2)
        XCTAssertTrue(host.current === pages[2], legacyBehaviors[4])
        XCTAssertEqual(host.selectedTabIndex, 2, legacyBehaviors[4])
        host.select(index: 0)
        XCTAssertTrue(host.current === pages[0], legacyBehaviors[4])
    }

    func testRecordsCarryIconsTitlesAndBadges() {
        let (host, _, items) = makeTabs(["Assistant"])
        let animated = TabAnimatedItem(.tab_calls, image: image(), selectedImage: image(), controller: ViewController())
        animated.accessibilityTitle = "Calls"
        host.add(tab: animated)
        let menus = MainTabBarMenus()
        let model = MainTabBarModel(container: host, context: nil, menus: menus)
        let count = ValuePromise<Int>(150, ignoreRepeated: true)
        menus.setBadgeCount(count.get(), for: items[0].controller)
        let exp = expectation(description: "badge")
        DispatchQueue.main.async { exp.fulfill() }
        wait(for: [exp], timeout: 1)
        let records = model.records()
        XCTAssertEqual(records.count, 2)
        func field(_ v: Value, _ k: String) -> String { if case let .record(r) = v { return r[k]?.asString ?? "" }; return "" }
        XCTAssertEqual(field(records[0], "title"), "Assistant")
        XCTAssertEqual(field(records[0], "icon"), "image")
        XCTAssertNotEqual(field(records[0], "image"), field(records[0], "selectedImage"))
        XCTAssertEqual(field(records[0], "badge"), "99+")
        XCTAssertEqual(field(records[0], "badgeInk"), "#ffffffff")
        XCTAssertEqual(field(records[1], "icon"), "lottie")
        XCTAssertTrue(field(records[1], "lottie").hasSuffix(LocalAnimatedSticker.tab_calls.rawValue))
        XCTAssertEqual(field(records[1], "badge"), "")
        XCTAssertNotEqual(field(records[0], "key"), field(records[1], "key"))
        count.set(0)
        let cleared = expectation(description: "cleared")
        DispatchQueue.main.async { cleared.fulfill() }
        wait(for: [cleared], timeout: 1)
        XCTAssertEqual(field(model.records()[0], "badge"), "")
    }

    func testScaleChangesRealignExistingCapsuleAndMenuAnchors() throws {
        final class ScaleWindow: NSWindow {
            var scale: CGFloat = 1
            override var backingScaleFactor: CGFloat { scale }
        }

        let size = NSSize(width: 380, height: 700)
        let frame = NSRect(origin: .zero, size: size)
        let (host, pages, _) = makeTabs(["Contacts", "Calls", "Settings"])
        let environment = LoomUIEnvironment(overrideTrust: .untrusted) {
            LoomUIContext(theme: .light, localize: { $0 })
        }
        let chrome = try XCTUnwrap(makeMainTabBarChrome(container: host, context: nil, environment: environment, menus: nil))
        let window = ScaleWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.contentView = nil; window.close() }
        window.contentView = host.view
        host.surface.install(chrome)
        host.updateFrame(frame, transition: .immediate)
        host.select(index: 1)
        let loomView = try XCTUnwrap(chrome.screen.loomView)

        for reorder in [false, true] {
            host.allowsTabReordering = reorder
            for scale: CGFloat in [1, 2, 1] {
                window.scale = scale
                chrome.view.viewDidChangeBackingProperties()
                loomView.viewDidChangeBackingProperties()
                let refreshed = expectation(description: "backing geometry at \(scale)×")
                DispatchQueue.main.async { refreshed.fulfill() }
                wait(for: [refreshed], timeout: 1)
                loomView.updateNow()

                let expected = MainTabBarGeometry.itemFrames(in: size, count: 3, reorder: reorder, scale: scale)
                XCTAssertEqual(loomView.runtime.value(of: "scale"), .double(Double(scale)))
                XCTAssertEqual((0..<3).map { host.anchorControl(for: $0).frame }, expected)
                for index in 0..<3 {
                    let key = MainTabBarModel.key(host.tab(at: index))
                    let item = try XCTUnwrap(loomView.element(id: "tabs.item." + key))
                    XCTAssertEqual(loomView.rect(of: item), expected[index])
                }
                XCTAssertTrue(host.current === pages[1])
                XCTAssertEqual(host.selectedTabIndex, 1)
            }
        }
    }

    func testTheCapsuleGeometryMatchesTheLegacyLayout() {
        XCTAssertEqual(MainTabBarGeometry.capsule(in: NSMakeSize(380, 700), scale: 2), NSMakeRect(20, 636, 340, 48))
        XCTAssertEqual(MainTabBarGeometry.capsule(in: NSMakeSize(801, 700), scale: 2), NSMakeRect(150.5, 636, 500, 48))
        XCTAssertEqual(MainTabBarGeometry.contentBottomInset, 64)
        let frames = MainTabBarGeometry.itemFrames(in: NSMakeSize(380, 700), count: 3, reorder: false, scale: 2)
        XCTAssertEqual(frames.map(\.minX), [24, 134.5, 245])
        XCTAssertEqual(frames.map(\.width), [110.5, 110.5, 111])
        XCTAssertEqual(frames.first?.minY, 640)
        XCTAssertEqual(frames.first?.height, 40)
        XCTAssertEqual(MainTabBarGeometry.itemFrames(in: NSMakeSize(380, 700), count: 3, reorder: true, scale: 2).map(\.width), [110.5, 110.5, 110.5])
    }
}
