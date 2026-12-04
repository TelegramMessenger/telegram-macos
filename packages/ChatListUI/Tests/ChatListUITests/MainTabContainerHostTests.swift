import AppKit
import LoomCore
import XCTest
@testable import TGUIKit
@testable import ChatListUI

final class MainTabContainerHostTests: XCTestCase {
    private let legacyBehaviors = [
        "The first select mounts the page without a fade, calls willAppear/didAppear and reports the index through didChangedIndex",
        "Switching tabs resigns the first responder, sends willDisappear/didDisappear to the old page, fades it out over 0.15 s and fades the new page in",
        "The old page leaves the view only after its fade and only if it was not selected again; its controller keeps its state",
        "select(index:) on the selected index with its page shown does nothing; with no page shown it mounts the page; an out-of-range index is ignored",
        "Pages sit below the tab bar, and clicks outside the capsule reach the page",
        "Inserting at or before the selection shifts the selected index without a page swap; added and inserted tabs get the 64 pt bottom inset",
        "Removing the selected tab selects its neighbour and swaps the page; removing an earlier tab shifts the selection",
        "Replacing a tab keeps its anchor control (Hover/Normal handlers) and inherits its accessibility title",
        "A reorder keeps the selection on the same tab and calls didReorderTabs",
        "hideTabView hides the bar, drops the inset to 0, reframes the current page and pushes the inset to every tab",
        "A pick in the tab bar selects through the container; a second click on the selected tab scrolls the page up",
        "The bar's anchor controls and frames always match the container's tabs after every operation",
        "Theme reaches the tab bar and only the loaded tab controllers, and the shown page view also through the container view walk",
        "updateFrame resizes every page, including one that is still fading out",
        "navigationController follows the current page",
        "makeMainTabContainer always returns MainTabContainerHost hosting MainTabContainerLoomBar",
    ]

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private final class Page: ViewController {
        var events: [String] = []

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            events.append("willAppear")
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            events.append("didAppear")
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            events.append("willDisappear")
        }

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            events.append("didDisappear")
        }

        override func scrollup(force: Bool = false) {
            events.append("scrollup")
        }

        override func updateLocalizationAndTheme(theme: PresentationTheme) {
            super.updateLocalizationAndTheme(theme: theme)
            events.append("theme")
        }
    }

    private final class ThemedView: View {
        var count = 0

        override func updateLocalizationAndTheme(theme: PresentationTheme) {
            super.updateLocalizationAndTheme(theme: theme)
            count += 1
        }
    }

    private static let image: CGImage = {
        let context = CGContext(data: nil, width: 24, height: 24, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(NSColor.gray.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 24, height: 24))
        return context.makeImage()!
    }()

    private func makeTab(_ controller: ViewController) -> TabItem {
        controller.bar = .init(height: 0)
        return TabItem(image: MainTabContainerHostTests.image, selectedImage: MainTabContainerHostTests.image, controller: controller)
    }

    private func makeHost(pages: [Page]) -> MainTabContainerHost {
        let host = MainTabContainerHost()
        host.bar = .init(height: 0)
        host._frameRect = NSMakeRect(0, 0, 380, 700)
        host.loadViewIfNeeded()
        for page in pages {
            host.add(tab: makeTab(page))
        }
        host.view.layoutSubtreeIfNeeded()
        return host
    }

    private func pages(_ count: Int) -> [Page] {
        return (0 ..< count).map { _ in Page() }
    }

    private func assertBarMatches(_ host: MainTabContainerHost, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(host.surface.anchors.count, host.count, file: file, line: line)
        for index in 0 ..< host.count {
            XCTAssertTrue(host.control(for: index) === host.surface.anchors[index], "tab \(index)", file: file, line: line)
        }
        let frames = MainTabBarGeometry.itemFrames(in: host.bounds.size, count: host.count, reorder: host.allowsTabReordering)
        XCTAssertEqual((0 ..< host.count).map { host.control(for: $0).frame }, frames, file: file, line: line)
    }

    func testFirstSelectMountsThePageWithoutAFade() {
        let pages = pages(3)
        let host = makeHost(pages: pages)
        var reported: [Int] = []
        host.didChangedIndex = { reported.append($0) }
        host.select(index: 1)
        XCTAssertTrue(host.current === pages[1])
        XCTAssertTrue(pages[1].view.superview === host.view)
        XCTAssertEqual(pages[1].view.frame, host.bounds)
        XCTAssertEqual(pages[1].events, ["willAppear", "didAppear"])
        XCTAssertNil(pages[1].view.layer?.animation(forKey: "opacity"))
        XCTAssertEqual(reported, [1])
        assertBarMatches(host)
    }

    func testSwitchingFadesTheOldPageOutAndTheNewPageIn() throws {
        let pages = pages(3)
        let host = makeHost(pages: pages)
        host.select(index: 0)
        pages[0].events = []
        host.select(index: 2)
        XCTAssertTrue(host.current === pages[2])
        XCTAssertEqual(pages[0].events, ["willDisappear", "didDisappear"])
        XCTAssertEqual(pages[2].events, ["willAppear", "didAppear"])
        let fadeOut = try XCTUnwrap(pages[0].view.layer?.animation(forKey: "opacity"))
        XCTAssertEqual(fadeOut.duration, 0.15, accuracy: 0.001)
        XCTAssertNotNil(pages[2].view.layer?.animation(forKey: "opacity"))
        XCTAssertTrue(pages[0].view.superview === host.view)
        assertBarMatches(host)
    }

    func testSwitchResignsTheFirstResponder() {
        let pages = pages(2)
        let host = makeHost(pages: pages)
        let window = Window(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView?.addSubview(host.view)
        host.select(index: 0)
        let field = NSTextField(frame: NSMakeRect(0, 0, 100, 20))
        pages[0].view.addSubview(field)
        XCTAssertTrue(window.makeFirstResponder(field))
        host.select(index: 1)
        XCTAssertFalse(window.firstResponder === field || (window.firstResponder as? NSText)?.delegate === field)
        window.contentView = nil
    }

    func testReselectingAPageCancelsItsPendingRemoval() {
        let pages = pages(2)
        let host = makeHost(pages: pages)
        host.select(index: 0)
        host.select(index: 1)
        host.select(index: 0)
        XCTAssertTrue(host.current === pages[0])
        XCTAssertTrue(pages[0].view.superview === host.view)
        let fade = pages[0].view.layer?.animation(forKey: "opacity") as? CABasicAnimation
        XCTAssertEqual((fade?.toValue as? NSNumber)?.floatValue, 1)
    }

    func testSelectGuards() {
        let pages = pages(3)
        let host = makeHost(pages: pages)
        var reported: [Int] = []
        host.didChangedIndex = { reported.append($0) }
        XCTAssertEqual(host.selectedTabIndex, 0)
        host.select(index: 0)
        XCTAssertTrue(host.current === pages[0])
        host.select(index: 0)
        host.select(index: 7)
        host.select(index: -1)
        XCTAssertEqual(reported, [0])
        XCTAssertEqual(pages[0].events, ["willAppear", "didAppear"])
        assertBarMatches(host)
    }

    func testPagesSitBelowTheBarAndClicksOutsideTheCapsuleReachThePage() {
        let pages = pages(2)
        let host = makeHost(pages: pages)
        host.select(index: 0)
        let content = View(frame: pages[0].view.bounds)
        pages[0].view.addSubview(content)
        XCTAssertTrue(host.view.subviews.last === host.surface.view)
        XCTAssertTrue(host.view.subviews.firstIndex(of: pages[0].view)! < host.view.subviews.firstIndex(of: host.surface.view)!)
        let hit = host.view.hitTest(NSMakePoint(190, 300))
        XCTAssertNotNil(hit)
        XCTAssertTrue(hit?.isDescendant(of: pages[0].view) == true)
    }

    func testInsertShiftsTheSelectionWithoutASwapAndGivesTheInset() {
        let pages = pages(2)
        let host = makeHost(pages: pages)
        XCTAssertEqual(pages[0].containerContentInsets.bottom, 64)
        host.select(index: 1)
        var reported: [Int] = []
        host.didChangedIndex = { reported.append($0) }
        let inserted = Page()
        host.insert(tab: makeTab(inserted), at: 0)
        XCTAssertEqual(host.selectedTabIndex, 2)
        XCTAssertTrue(host.current === pages[1])
        XCTAssertEqual(reported, [])
        XCTAssertEqual(inserted.containerContentInsets.bottom, 64)
        XCTAssertEqual(host.index(of: inserted), 0)
        assertBarMatches(host)
        host.insert(tab: makeTab(Page()), at: 9)
        XCTAssertEqual(host.count, 3)
    }

    func testRemovingTheSelectedTabShowsItsNeighbour() {
        let pages = pages(3)
        let host = makeHost(pages: pages)
        var reported: [Int] = []
        host.didChangedIndex = { reported.append($0) }
        host.select(index: 2)
        host.remove(at: 2)
        XCTAssertEqual(host.selectedTabIndex, 1)
        XCTAssertTrue(host.current === pages[1])
        XCTAssertEqual(reported, [2, 1])
        assertBarMatches(host)
        host.remove(at: 0)
        XCTAssertEqual(host.selectedTabIndex, 0)
        XCTAssertTrue(host.current === pages[1])
        XCTAssertEqual(reported, [2, 1])
        assertBarMatches(host)
    }

    func testReplaceKeepsTheAnchorControlAndTheAccessibilityTitle() {
        let pages = pages(2)
        let host = makeHost(pages: pages)
        host.tab(at: 1).accessibilityTitle = "Settings"
        let anchor = host.control(for: 1)
        var hovered = 0
        anchor.set(handler: { _ in hovered += 1 }, for: .Hover)
        let replacement = makeTab(pages[1])
        host.replace(tab: replacement, at: 1)
        XCTAssertTrue(host.tab(at: 1) === replacement)
        XCTAssertEqual(replacement.accessibilityTitle, "Settings")
        XCTAssertTrue(host.control(for: 1) === anchor)
        anchor.controlState = .Hover
        XCTAssertEqual(hovered, 1)
        assertBarMatches(host)
    }

    func testReorderKeepsTheSelectionOnItsTab() {
        let pages = pages(3)
        let host = makeHost(pages: pages)
        host.select(index: 0)
        var reordered = 0
        host.didReorderTabs = { reordered += 1 }
        host.moveTab(from: 0, to: 2)
        XCTAssertEqual(host.selectedTabIndex, 2)
        XCTAssertTrue(host.tab(at: 2).controller === pages[0])
        XCTAssertTrue(host.tab(at: 0).controller === pages[1])
        XCTAssertEqual(reordered, 1)
        host.moveTab(from: 1, to: 1)
        XCTAssertEqual(reordered, 1)
    }

    func testDragReorderInTheBarMovesTheContainerTabsAndSavesOnce() {
        let pages = pages(4)
        let host = makeHost(pages: pages)
        host.allowsTabReordering = true
        host.select(index: 0)
        var reordered = 0
        host.didReorderTabs = { reordered += 1 }
        let dragged = host.control(for: 2)
        let model = MainTabBarModel(container: host, context: nil, menus: nil)
        model.event("moveTab", [.int(2), .int(3)])
        XCTAssertEqual(reordered, 1)
        XCTAssertTrue(host.tab(at: 3).controller === pages[2])
        XCTAssertTrue(host.tab(at: 2).controller === pages[3])
        XCTAssertTrue(host.control(for: 3) === dragged)
        XCTAssertEqual(host.selectedTabIndex, 0)
        XCTAssertTrue(host.current === pages[0])
        assertBarMatches(host)
    }

    func testHideTabViewDropsTheInsetAndReframesTheCurrentPage() {
        let pages = pages(2)
        let host = makeHost(pages: pages)
        host.select(index: 0)
        pages[0].view.frame = NSMakeRect(0, 0, 10, 10)
        host.hideTabView(true)
        XCTAssertEqual(host.contentBottomInset, 0)
        XCTAssertEqual(pages[0].view.frame, host.bounds)
        XCTAssertEqual(pages.map { $0.containerContentInsets.bottom }, [0, 0])
        assertBarMatches(host)
        host.hideTabView(false)
        XCTAssertEqual(host.contentBottomInset, 64)
        XCTAssertEqual(pages.map { $0.containerContentInsets.bottom }, [64, 64])
        assertBarMatches(host)
    }

    func testBarPickSelectsThroughTheContainerAndRepeatClickScrollsUp() {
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
        XCTAssertEqual(pages[2].events.last, "scrollup")
        assertBarMatches(host)
    }

    func testThemeReachesOnlyLoadedPagesAndTheShownPageView() {
        let pages = pages(2)
        let host = makeHost(pages: pages)
        host.select(index: 0)
        let themed = ThemedView(frame: .zero)
        pages[0].view.addSubview(themed)
        host.updateLocalizationAndTheme(theme: presentation)
        XCTAssertEqual(themed.count, 2)
        XCTAssertTrue(pages[0].events.contains("theme"))
        XCTAssertFalse(pages[1].events.contains("theme"))
        XCTAssertFalse(pages[1].isLoaded())
    }

    func testUpdateFrameResizesEveryPage() {
        let pages = pages(2)
        let host = makeHost(pages: pages)
        host.select(index: 0)
        host.select(index: 1)
        let frame = NSMakeRect(0, 0, 500, 800)
        host.updateFrame(frame, transition: .immediate)
        XCTAssertEqual(pages[0].view.frame, frame)
        XCTAssertEqual(pages[1].view.frame, frame)
        XCTAssertEqual(host.surface.view.frame, frame)
    }

    func testNavigationControllerFollowsTheCurrentPage() {
        let pages = pages(2)
        let host = makeHost(pages: pages)
        let window = Window(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        let navigation = NavigationViewController(ViewController(), window)
        host.navigationController = navigation
        host.select(index: 1)
        XCTAssertTrue(pages[1].navigationController === navigation)
    }

    func testFactoryAlwaysReturnsMainTabContainerHost() {
        let host = makeMainTabContainer()
        host._frameRect = NSMakeRect(0, 0, 380, 700)
        host.loadViewIfNeeded()
        XCTAssertTrue(host.surface.view.superview === host.view)
        XCTAssertEqual(host.surface.anchors.count, 0)
    }
}
