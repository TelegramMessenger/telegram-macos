import AppKit
import ColorPalette
import LoomCore
import LoomNavigation
import LoomUI
import XCTest
@testable import TGUIKit

final class NavigationBehaviorMatrixTests: XCTestCase {
    private class Page: ViewController {
        let search = NSTextField()
        let screen = LoomView(document: Document(nodes: [Node(kind: .vstack)]))
        var removals = 0
        var searches = 0
        var takesEscape = false
        var blocked = false
        var suppressSameClass = false
        var pageScroll = 0.0

        override var abolishWhenNavigationSame: Bool { suppressSameClass }
        override var barIsReal: Bool { true }

        override func viewDidLoad() {
            super.viewDidLoad()
            screen.frame = view.bounds
            screen.autoresizingMask = [.width, .height]
            view.addSubview(screen)
            search.frame = NSRect(x: 20, y: 90, width: 160, height: 24)
            view.addSubview(search)
            readyOnce()
        }

        override func escapeKeyAction() -> KeyHandlerResult {
            guard takesEscape else { return .rejected }
            searches += 1
            takesEscape = false
            return .invoked
        }

        override func invokeNavigationBack() -> Bool { !blocked }
        override func didRemovedFromStack() { removals += 1 }
    }

    private final class ChatPage: Page {}

    private final class IdentityPage: Page {
        var identity = "a"
        override var navigationIdentity: String { identity }
    }

    private final class PageMountProbe: NSView {
        var positions: [CGFloat] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            var ancestor = superview
            while let view = ancestor {
                if let container = view as? NavigationViewController.ControllerContainer {
                    positions.append(container.frame.minX)
                    return
                }
                ancestor = view.superview
            }
        }
    }

    private final class PolicyPage: Page, NavigationBackBehavior {
        let commandBackKeyPassThrough: Bool
        let swipeBackUsesDistanceThreshold: Bool
        let committedSwipeBackBypassesBackHandler: Bool

        init(commandBackKeyPassThrough: Bool = false, swipeBackUsesDistanceThreshold: Bool = false, committedSwipeBackBypassesBackHandler: Bool = false) {
            self.commandBackKeyPassThrough = commandBackKeyPassThrough
            self.swipeBackUsesDistanceThreshold = swipeBackUsesDistanceThreshold
            self.committedSwipeBackBypassesBackHandler = committedSwipeBackBypassesBackHandler
            super.init()
        }
    }

    private final class SplitPane: LoomSplitPane {
        let controller: ViewController

        init(_ controller: ViewController) { self.controller = controller }

        var splitPaneView: NSView { controller.view }

        func splitPanePrepare(frame: NSRect) { controller.loadViewIfNeeded(frame) }

        func splitPaneSetSlot(leading: CGFloat, trailing: CGFloat, relayout: Bool) {
            controller.setSlotInsets(leading: leading, trailing: trailing, relayout: relayout)
        }
    }

    private final class Overlay: ModalViewController {
        override func viewDidLoad() {
            super.viewDidLoad()
            readyOnce()
        }
    }

    private final class PointerWindow: HeadlessNavigationWindow {
        override var mouseLocationOutsideOfEventStream: NSPoint { NSPoint(x: 600, y: 310) }
    }

    private final class Fixture {
        let window: PointerWindow
        let root = Page()
        let navigation: NavigationViewController

        init(major: Bool, width: CGFloat = 800) {
            window = PointerWindow(contentRect: NSRect(x: 20, y: 20, width: width, height: 620), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            if major {
                navigation = MajorNavigationController(ChatPage.self, root, window)
            } else {
                navigation = NavigationViewController(root, window)
            }
            navigation.loadViewIfNeeded(window.contentView!.bounds)
            window.contentView = navigation.view
            window.orderBack(nil)
            navigation.viewWillAppear(false)
            navigation.viewDidAppear(false)
            pump(0.04)
        }

        func close() {
            navigation.viewWillDisappear(false)
            window.close()
        }

        func pump(_ time: TimeInterval) {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: time))
        }

        func swipe(_ delta: CGFloat, phase: Int64, at timestamp: TimeInterval? = nil) {
            let direction = System.isScrollInverted ? delta : -delta
            guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: Int32(direction), wheel3: 0) else {
                XCTFail("Could not make trackpad event")
                return
            }
            if let timestamp {
                event.timestamp = CGEventTimestamp(timestamp * 1_000_000_000)
            }
            event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
            guard let scroll = NSEvent(cgEvent: event) else {
                XCTFail("Could not wrap trackpad event")
                return
            }
            window.sendEvent(scroll)
        }
    }

    override func setUp() {
        super.setUp()
        TGUIKitTestBootstrap.install()
    }

    private func runPair<T: Equatable>(major: Bool = false, _ test: (Fixture) throws -> T) {
        let fixture = Fixture(major: major)
        defer { fixture.close() }
        do {
            _ = try test(fixture)
        } catch {
            XCTFail("\(error)")
        }
    }

    func testPushPopPopToRootAndReusedPageState() {
        runPair { fixture in
            let nav = fixture.navigation
            var trace: [Int] = [nav.stackCount]
            let chat = ChatPage()
            let profile = Page()
            let comments = Page()
            nav.push(chat, false)
            chat.pageScroll = 182
            nav.stackInsert(profile, at: 1)
            nav.push(comments, false)
            trace.append(nav.stackCount)
            nav.back(animated: false)
            XCTAssertTrue(nav.controller === chat)
            XCTAssertEqual(chat.pageScroll, 182)
            XCTAssertEqual(comments.removals, 1)
            trace.append(nav.stackCount)
            nav.close(animated: false)
            XCTAssertTrue(nav.controller === fixture.root)
            trace.append(contentsOf: [nav.stackCount, profile.removals, chat.removals])
            XCTAssertEqual(trace, [1, 4, 3, 1, 1, 1])
            return trace
        }
    }

    func testNavigationIdentityDefaultsToClassNameAndCanBeOverridden() {
        XCTAssertEqual(ChatPage().navigationIdentity, ChatPage().className)
        let first = IdentityPage()
        let second = IdentityPage()
        XCTAssertEqual(first.navigationIdentity, second.navigationIdentity)
        second.identity = "b"
        XCTAssertNotEqual(first.navigationIdentity, second.navigationIdentity)
    }

    func testMajorReplacementEmptySameChatAndAlwaysAnimate() {
        runPair(major: true) { fixture in
            let nav = fixture.navigation as! MajorNavigationController
            let first = ChatPage()
            let second = ChatPage()
            nav.push(first)
            fixture.pump(0.04)
            XCTAssertTrue(nav.controller === first)
            XCTAssertFalse(nav.isLocked)
            nav.push(first, false)
            fixture.pump(0.04)
            let countAfterReopen = nav.stackCount
            let duplicate = ChatPage()
            duplicate.suppressSameClass = true
            nav.push(duplicate)
            XCTAssertTrue(nav.controller === first)
            nav.push(second)
            fixture.pump(0.04)
            XCTAssertTrue(nav.controller === second)
            XCTAssertFalse(nav.isLocked)
            XCTAssertEqual(first.removals, 1)
            nav.alwaysAnimate = true
            nav.back(animated: false)
            XCTAssertTrue(nav.isLocked)
            fixture.pump(0.5)
            XCTAssertTrue(nav.controller === fixture.root)
            XCTAssertFalse(nav.isLocked)
            return [countAfterReopen, first.removals, second.removals, nav.stackCount]
        }
    }

    func testMajorNavigationKeepsContentInsetsThroughNarrowAndAvatarWidths() {
        runPair(major: true) { fixture in
            let nav = fixture.navigation
            let chat = ChatPage()
            nav.push(chat, false)
            fixture.pump(0.04)
            var trace: [CGFloat] = []
            let widths: [(CGFloat, CGFloat, CGFloat)] = [(800, 280, 120), (650, 76, 120), (380, 0, 0)]
            for (width, leading, trailing) in widths {
                nav.slotLeadingInset = leading
                nav.slotTrailingInset = trailing
                nav.view.frame.size.width = width
                nav.viewDidResized(nav.view.frame.size)
                let actual = chat.view.frame
                XCTAssertEqual(actual.minX, leading)
                XCTAssertEqual(actual.width, width - leading - trailing)
                trace.append(contentsOf: [actual.minX, actual.width])
            }
            nav.back(animated: false)
            XCTAssertTrue(nav.controller === fixture.root)
            XCTAssertEqual(nav.stackCount, 1)
            XCTAssertEqual(fixture.root.view.frame.width, 380)
            return trace
        }
    }

    func testLoomSplitCollapseKeepsPushedChatAndRestoresList() {
        runPair(major: true) { fixture in
            let navigation = fixture.navigation
            let split = LoomSplitView(frame: navigation.view.bounds)
            split.canChangeState = false
            fixture.window.contentView = split
            let list = Page()
            let listPane = SplitPane(list)
            let chatPane = SplitPane(navigation)
            split.add(pane: chatPane, proportion: .init(min: 350, max: .greatestFiniteMagnitude))
            let chat = ChatPage()
            navigation.push(chat, false)
            fixture.pump(0.04)
            var widths: [CGFloat] = []
            for (state, sidebarWidth) in [(LoomSplitState.dual, CGFloat(280)), (.minimisize, 76), (.single, 0), (.dual, 280)] {
                if split.contains(pane: listPane) { split.remove(pane: listPane) }
                split.state = state
                if sidebarWidth > 0 {
                    split.insert(pane: listPane, proportion: .init(min: sidebarWidth, max: sidebarWidth), at: 0)
                }
                split.needsLayout = true
                split.layoutSubtreeIfNeeded()
                XCTAssertTrue(navigation.controller === chat)
                XCTAssertEqual(chat.view.frame.minX, sidebarWidth)
                XCTAssertEqual(chat.view.frame.width, 800 - sidebarWidth)
                XCTAssertEqual(list.view.superview === split, sidebarWidth > 0)
                widths.append(chat.view.frame.width)
            }
            navigation.back(animated: false)
            XCTAssertTrue(navigation.controller === fixture.root)
            XCTAssertTrue(list.view.superview === split)
            return widths
        }
    }

    func testNestedSearchConsumesEscapeBeforeBack() {
        runPair(major: true) { fixture in
            let nav = fixture.navigation
            let search = Page()
            nav.push(search, false)
            fixture.pump(0.04)
            search.takesEscape = true
            XCTAssertEqual(nav.escapeKeyAction(), .invoked)
            XCTAssertTrue(nav.controller === search)
            XCTAssertEqual(nav.escapeKeyAction(), .invoked)
            fixture.pump(0.5)
            XCTAssertTrue(nav.controller === fixture.root)
            return [search.searches, search.removals, nav.stackCount]
        }
    }

    func testCommandBracketAndFieldFocusRestore() {
        runPair(major: true) { fixture in
            let nav = fixture.navigation
            fixture.window.orderFrontRegardless()
            XCTAssertTrue(fixture.window.makeFirstResponder(fixture.root.search))
            let page = Page()
            nav.push(page, false)
            fixture.pump(0.05)
            let event = try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [.command],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: fixture.window.windowNumber,
                context: nil, characters: "[", charactersIgnoringModifiers: "[", isARepeat: false, keyCode: 33
            ))
            (nav as? MajorNavigationController)?.alwaysAnimate = true
            for _ in 0..<10 { fixture.window.sendEvent(event) }
            let deadline = Date(timeIntervalSinceNow: 1.5)
            while nav.isLocked && Date() < deadline { fixture.pump(0.025) }
            XCTAssertFalse(nav.isLocked)
            XCTAssertTrue(nav.controller === fixture.root)
            XCTAssertTrue(fixture.window.firstResponder === fixture.root.search.currentEditor())
            return nav.stackCount
        }
    }

    func testCommandBackKeyCanPassThroughOnOnlyTheActivePage() {
        runPair(major: true) { fixture in
            let navigation = fixture.navigation
            let settings = PolicyPage(commandBackKeyPassThrough: true)
            func send(_ keyCode: UInt16, _ characters: String, modifiers: NSEvent.ModifierFlags = []) throws {
                let event = try XCTUnwrap(NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: modifiers,
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: fixture.window.windowNumber,
                    context: nil, characters: characters, charactersIgnoringModifiers: characters,
                    isARepeat: false, keyCode: keyCode
                ))
                fixture.window.sendEvent(event)
                fixture.pump(0.5)
            }

            navigation.push(settings, false)
            fixture.pump(0.05)
            try send(33, "[", modifiers: .command)
            XCTAssertTrue(navigation.controller === settings)

            try send(123, "\u{F702}")
            XCTAssertTrue(navigation.controller === fixture.root)

            navigation.push(settings, false)
            fixture.pump(0.05)
            try send(53, "\u{1B}")
            XCTAssertTrue(navigation.controller === fixture.root)

            navigation.push(Page(), false)
            fixture.pump(0.05)
            try send(33, "[", modifiers: .command)
            XCTAssertTrue(navigation.controller === fixture.root)
            return navigation.stackCount
        }
    }

    func testHeaderAndThemeChangeDuringPushWithResizeAndRTL() {
        runPair { fixture in
            let nav = fixture.navigation
            let page = Page()
            nav.view.userInterfaceLayoutDirection = .rightToLeft
            let header = NavigationHeader(32) { header, _, _ in
                let view = NavigationHeaderView(header)
                view.ready.set(.single(true))
                return (view, 32)
            }
            nav.set(header: header)
            nav.push(page)
            XCTAssertTrue(nav.isLocked)
            header.show(true, contextObject: "visible")
            let rightItem = TextButtonBarView(controller: page, text: "Done")
            page.swapNavigationBar(leftView: nil, centerView: nil, rightView: rightItem, animation: .crossfade)
            let previousTheme = presentation
            let night = PresentationTheme(colors: nightAccentPalette, search: previousTheme.search, inputTheme: previousTheme.inputTheme)
            defer { updateTheme(previousTheme) }
            updateTheme(night)
            nav.updateLocalizationAndTheme(theme: night)
            nav.view.frame.size.width = 670
            nav.viewDidResized(nav.view.frame.size)
            fixture.pump(0.5)
            XCTAssertTrue(nav.controller === page)
            XCTAssertFalse(nav.isLocked)
            XCTAssertEqual(nav.existingContainerOf(page)?.frame.minY, 32)
            XCTAssertEqual(header.view.frame.width, 670)
            XCTAssertTrue(rightItem.isDescendant(of: nav.navigationBar))
            XCTAssertEqual(nav.view.userInterfaceLayoutDirection, .rightToLeft)
            return [nav.barInset, header.view.frame.width]
        }
    }

    func testGlobalCallPlayerAndAdditionalHeaderInsetsAcrossPushPopAndResize() {
        runPair { fixture in
            let nav = fixture.navigation
            func make(_ header: NavigationHeader, _: Any, _ old: NavigationHeaderView?) -> (NavigationHeaderView, CGFloat) {
                let view = old ?? NavigationHeaderView(header)
                view.ready.set(.single(true))
                return (view, header.height)
            }
            let call = CallNavigationHeader(24, initializer: make)
            let player = NavigationHeader(32, initializer: make)
            let additional = AdditionalNavigationHeader(20, initializer: make)
            nav.set(callHeader: call)
            nav.set(header: player)
            nav.set(additionalHeader: additional)
            var trace: [CGFloat] = []
            player.show(false, contextObject: "playing")
            trace.append(nav.barInset)
            call.show(false, contextObject: "joining")
            additional.show(false, contextObject: "visible")
            call.updateRealHeight(30, animated: false)
            trace.append(contentsOf: [call.view.frame.minY, player.view.frame.minY, additional.view.frame.minY, nav.headerOverflow])
            let pushed = Page()
            nav.push(pushed, false)
            XCTAssertEqual(nav.existingContainerOf(pushed)?.frame.minY, 76)
            nav.viewDidResized(NSSize(width: 640, height: 620))
            trace.append(contentsOf: [call.view.frame.width, player.view.frame.width, nav.barInset])
            nav.back(animated: false)
            XCTAssertEqual(nav.existingContainerOf(fixture.root)?.frame.minY, 76)
            call.hide(false)
            player.show(false, contextObject: "paused")
            additional.hide(false)
            trace.append(nav.barInset)
            player.hide(false)
            trace.append(nav.barInset)
            XCTAssertEqual(trace, [32, 0, 30, 62, 6, 640, 640, 76, 32, 0])
            return trace
        }
    }

    func testSwipeCancelCommitAndBackVeto() {
        runPair { fixture in
            let nav = fixture.navigation
            let page = Page()
            nav.push(page, false)
            fixture.pump(0.04)
            func track(_ amount: CGFloat) {
                fixture.swipe(4, phase: 1)
                fixture.swipe(4, phase: 2)
                fixture.swipe(amount, phase: 2)
                fixture.swipe(amount, phase: 2)
            }
            track(30)
            XCTAssertTrue(fixture.window.inLiveSwiping)
            fixture.window.abortSwiping()
            XCTAssertTrue(nav.controller === page)
            XCTAssertFalse(nav.isLocked)
            page.blocked = true
            nav.back()
            XCTAssertTrue(nav.controller === page)
            page.blocked = false
            fixture.pump(0.04)
            track(115)
            fixture.swipe(0, phase: 4)
            fixture.pump(0.5)
            XCTAssertTrue(nav.controller === fixture.root)
            return [page.removals, nav.stackCount]
        }
    }

    func testRightClickDuringSwipeEndsTheSwipe() {
        runPair { fixture in
            let nav = fixture.navigation
            let page = Page()
            nav.push(page, false)
            fixture.pump(0.04)
            fixture.swipe(4, phase: 1)
            fixture.swipe(4, phase: 2)
            fixture.swipe(30, phase: 2)
            fixture.swipe(30, phase: 2)
            XCTAssertTrue(fixture.window.inLiveSwiping)
            guard let rightClick = NSEvent.mouseEvent(with: .rightMouseDown, location: NSPoint(x: 600, y: 310), modifierFlags: [],
                                                      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: fixture.window.windowNumber,
                                                      context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else {
                XCTFail("Could not make right mouse down event")
                return 0
            }
            fixture.window.sendEvent(rightClick)
            fixture.pump(0.5)
            XCTAssertFalse(fixture.window.inLiveSwiping)
            XCTAssertTrue(nav.controller === page)
            return nav.stackCount
        }
    }

    func testSwipeReleaseCanUseTheLegacyThresholdOnOnlyTheActivePage() {
        runPair(major: true) { fixture in
            let navigation = fixture.navigation
            let settings = PolicyPage(swipeBackUsesDistanceThreshold: true)
            func release(_ firstDelta: CGFloat, _ secondDelta: CGFloat, phase: Int64 = 4) {
                var time = ProcessInfo.processInfo.systemUptime
                for (delta, eventPhase) in [(4, 1), (4, 2), (firstDelta, 2), (secondDelta, 2), (0, phase)] {
                    fixture.swipe(delta, phase: eventPhase, at: time)
                    time += 0.016
                }
                fixture.pump(0.5)
                XCTAssertFalse(fixture.window.inLiveSwiping)
                XCTAssertFalse(navigation.isLocked)
            }

            navigation.push(settings, false)
            fixture.pump(0.05)
            release(46, 46)
            XCTAssertTrue(navigation.controller === settings)
            release(100, 100)
            XCTAssertTrue(navigation.controller === settings)
            release(100, 101)
            XCTAssertTrue(navigation.controller === fixture.root)

            navigation.push(settings, false)
            fixture.pump(0.05)
            release(100, 101, phase: 8)
            XCTAssertTrue(navigation.controller === fixture.root)

            navigation.push(Page(), false)
            fixture.pump(0.05)
            release(46, 46)
            XCTAssertTrue(navigation.controller === fixture.root)
            return navigation.stackCount
        }
    }

    func testOnlyCommittedOptedInSwipeBypassesBackHandler() {
        runPair(major: true) { fixture in
            let nav = fixture.navigation
            let guardedPage = PolicyPage(swipeBackUsesDistanceThreshold: true, committedSwipeBackBypassesBackHandler: true)
            guardedPage.blocked = true

            func swipe(_ delta: CGFloat) {
                fixture.swipe(4, phase: 1)
                fixture.swipe(4, phase: 2)
                fixture.swipe(delta, phase: 2)
                fixture.swipe(delta, phase: 2)
                XCTAssertTrue(fixture.window.inLiveSwiping)
                fixture.swipe(0, phase: 4)
                fixture.pump(0.5)
                XCTAssertFalse(fixture.window.inLiveSwiping)
                XCTAssertFalse(nav.isLocked)
            }

            nav.push(guardedPage, false)
            fixture.pump(0.05)
            nav.back(animated: false)
            XCTAssertTrue(nav.controller === guardedPage)
            let escape = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: fixture.window.windowNumber,
                context: nil, characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53))
            fixture.window.sendEvent(escape)
            XCTAssertTrue(nav.controller === guardedPage)
            swipe(46)
            XCTAssertTrue(nav.controller === guardedPage)
            XCTAssertEqual(guardedPage.removals, 0)
            swipe(115)
            XCTAssertTrue(nav.controller === fixture.root)
            XCTAssertEqual(guardedPage.removals, 1)

            let defaultPage = PolicyPage(swipeBackUsesDistanceThreshold: true)
            defaultPage.blocked = true
            nav.push(defaultPage, false)
            fixture.pump(0.05)
            swipe(115)
            XCTAssertTrue(nav.controller === defaultPage)
            XCTAssertEqual(defaultPage.removals, 0)
            return nav.stackCount
        }
    }

    func testHeaderChangesDuringSwipePreserveProgressAndSettleInsets() {
        runPair { fixture in
            let nav = fixture.navigation
            let page = Page()
            nav.push(page, false)
            let header = NavigationHeader(32) { header, _, _ in
                let view = NavigationHeaderView(header)
                view.ready.set(.single(true))
                return (view, 32)
            }
            nav.set(header: header)
            fixture.swipe(4, phase: 1)
            fixture.swipe(4, phase: 2)
            fixture.swipe(80, phase: 2)
            let container = nav.containerOf(page)
            let progress = container.frame.minX
            XCTAssertGreaterThan(progress, 0)
            header.show(false, contextObject: "playing")
            XCTAssertEqual(container.frame.minX, progress)
            XCTAssertEqual(container.frame.minY, 32)
            fixture.window.abortSwiping()
            XCTAssertTrue(nav.controller === page)
            XCTAssertEqual(container.frame.minX, 0)
            XCTAssertEqual(container.frame.minY, 32)
            nav.back(animated: false)
            XCTAssertTrue(nav.controller === fixture.root)
            let rootFrame = nav.containerOf(fixture.root).frame
            XCTAssertEqual(rootFrame.minY, 32)
            return rootFrame
        }
    }

    func testCoveredNavigationRejectsSwipeAndPreservesTop() {
        runPair { fixture in
            let nav = fixture.navigation
            let page = Page()
            nav.push(page, false)
            let overlay = Overlay()
            overlay._frameRect = NSRect(x: 0, y: 0, width: 280, height: 180)
            showModal(with: overlay, for: fixture.window, animated: false)
            fixture.pump(0.1)
            XCTAssertTrue(hasModals(fixture.window))
            fixture.swipe(4, phase: 1)
            fixture.swipe(4, phase: 2)
            fixture.swipe(130, phase: 2)
            fixture.swipe(130, phase: 2)
            XCTAssertFalse(fixture.window.inLiveSwiping)
            fixture.window.abortSwiping()
            XCTAssertTrue(nav.controller === page)
            closeAllModals(window: fixture.window)
            fixture.pump(0.35)
            XCTAssertTrue(nav.controller === page)
            return nav.stackCount
        }
    }

    func testPopoverDismissalKeepsNavigationTop() {
        runPair { fixture in
            let nav = fixture.navigation
            let page = Page()
            nav.push(page, false)
            let anchor = Control(frame: NSRect(x: 40, y: 140, width: 90, height: 30))
            page.view.addSubview(anchor)
            let popover = Page()
            popover._frameRect = NSRect(x: 0, y: 0, width: 220, height: 140)
            showPopover(for: anchor, with: popover, delayBeforeShown: 0, static: true, closeOnMouseExit: false)
            fixture.pump(0.1)
            XCTAssertTrue(hasPopover(fixture.window))
            fixture.swipe(4, phase: 1)
            XCTAssertFalse(nav.isLocked)
            fixture.window.abortSwiping()
            XCTAssertTrue(nav.controller === page)
            popover.closePopover()
            fixture.pump(0.35)
            XCTAssertFalse(hasPopover(fixture.window))
            return nav.stackCount
        }
    }

    func testSheetBlocksBackSwipe() {
        runPair { fixture in
            let nav = fixture.navigation
            let page = Page()
            nav.push(page, false)
            fixture.window.orderFrontRegardless()
            let sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 220, height: 140), styleMask: [.titled], backing: .buffered, defer: false)
            sheet.isReleasedWhenClosed = false
            let nativeSheet = fixture.window.screen != nil
            if nativeSheet {
                fixture.window.beginSheet(sheet)
                fixture.pump(0.1)
            } else {
                fixture.window.simulatedSheets = [sheet]
            }
            defer {
                if nativeSheet, fixture.window.sheets.contains(sheet) { fixture.window.endSheet(sheet) }
                fixture.window.simulatedSheets = []
                sheet.close()
            }
            XCTAssertTrue(fixture.window.sheets.contains(sheet))
            fixture.swipe(4, phase: 1)
            fixture.swipe(4, phase: 2)
            fixture.swipe(130, phase: 2)
            fixture.swipe(130, phase: 2)
            fixture.swipe(0, phase: 4)
            XCTAssertFalse(fixture.window.inLiveSwiping)
            XCTAssertTrue(nav.controller === page)
            return nav.stackCount
        }
    }

    func testPushAndPopSoftwareFramesAt120Hz() {
        runPair { fixture in
            let navigation = fixture.navigation
            fixture.root.bar = .init(height: 0)
            fixture.root.view.background = .systemBlue
            let page = Page()
            page.bar = .init(height: 0)
            page.view.background = .systemRed

            func capture(incoming: Page, outgoing: Page, start: CGFloat, end: CGFloat) throws -> [Data] {
                let incomingContainer = navigation.containerOf(incoming)
                let outgoingContainer = navigation.containerOf(outgoing)
                let stageView = navigation.containerView
                XCTAssertTrue(incomingContainer.superview === stageView)
                XCTAssertTrue(outgoingContainer.superview === stageView)
                let incomingLayer = try XCTUnwrap(incomingContainer.layer)
                let outgoingLayer = try XCTUnwrap(outgoingContainer.layer)
                let stage = try XCTUnwrap(stageView.layer)
                let stageChildren = stageView.subviews.compactMap(\.layer)
                for layer in [incomingLayer, outgoingLayer] {
                    _ = try XCTUnwrap(layer.animation(forKey: "position") as? CASpringAnimation)
                }
                let clock = NavigationTestClock()
                let ticks = Int((incoming.animationStyle.duration * NavigationTestClock.frequency).rounded())
                var images: [Data] = []
                var previous = start
                var overBudget = 0
                for tick in 0...ticks {
                    let started = CACurrentMediaTime()
                    var frame = SoftwareAnimationFrame(elapsed: clock.time)
                    let softwareStage = frame.layer(stage)
                    let x = frame.layer(incomingLayer).frame.minX
                    if tick == 0 { XCTAssertEqual(x, start, accuracy: 0.01) }
                    if tick == ticks { XCTAssertEqual(x, end, accuracy: 0.01) }
                    if (1..<ticks).contains(tick) {
                        XCTAssertGreaterThan(x, min(start, end))
                        XCTAssertLessThan(x, max(start, end))
                        XCTAssertTrue(start > end ? x < previous : x > previous)
                    }
                    previous = x
                    softwareStage.sublayers = stageChildren.map { frame.layer($0) }
                    let image = try XCTUnwrap(frame.image(of: stage))
                    if tick % (ticks / 4) == 0 {
                        let bytes = try XCTUnwrap(image.dataProvider?.data) as Data
                        images.append(bytes)
                    }
                    if CACurrentMediaTime() - started > 1 / NavigationTestClock.frequency { overBudget += 1 }
                    if tick < ticks { clock.step() }
                }
                XCTAssertEqual(clock.frame, ticks)
                XCTAssertEqual(Set(images).count, 5)
                print("software Loom \(start > end ? "push" : "pop"): \(overBudget)/\(ticks + 1) frames exceeded the 120 Hz budget")
                return images
            }

            let push = try withUncommittedLayerUpdates {
                navigation.push(page)
                XCTAssertTrue(navigation.isLocked)
                let frames = try capture(incoming: page, outgoing: fixture.root, start: 800, end: 0)
                return frames
            }
            fixture.pump(0.5)
            XCTAssertFalse(navigation.isLocked)
            let pop = try withUncommittedLayerUpdates {
                navigation.back()
                XCTAssertTrue(navigation.isLocked)
                let frames = try capture(incoming: fixture.root, outgoing: page, start: -267, end: 0)
                return frames
            }
            fixture.pump(0.5)
            XCTAssertTrue(navigation.controller === fixture.root)
            XCTAssertFalse(navigation.isLocked)
            return push + pop
        }
    }

    func testMenuConsumesTheGestureBeforeNavigation() {
        runPair { fixture in
            let nav = fixture.navigation
            let page = Page()
            nav.push(page, false)
            let previousExternal = AppMenu.external
            AppMenu.external = (isShown: { _ in true }, closeAll: {})
            defer { AppMenu.external = previousExternal }
            fixture.swipe(4, phase: 1)
            XCTAssertFalse(nav.isLocked)
            fixture.window.abortSwiping()
            XCTAssertTrue(nav.controller === page)
            return nav.stackCount
        }
    }

    func testLoomSwipeVelocityAndLongCancellation() {
        let stage = LoomNavigationStage(frame: NSRect(x: 0, y: 0, width: 600, height: 500))
        stage.startTrackingSwipe(at: 1)
        stage.trackSwipe(delta: 50, at: 1.016)
        stage.trackSwipe(delta: 44, at: 1.032)
        XCTAssertTrue(stage.shouldCommitSwipe(distance: 94, at: 1.04, cancelled: false))
        XCTAssertFalse(stage.shouldCommitSwipe(distance: 94, at: 1.2, cancelled: false))
        XCTAssertFalse(stage.shouldCommitSwipe(distance: 310, at: 1.04, cancelled: true))
        stage.trackSwipe(delta: -70, at: 1.05)
        XCTAssertFalse(stage.shouldCommitSwipe(distance: 24, at: 1.06, cancelled: false))
    }

    func testCompactPushMountsTheChatAtTheRightEdgeBeforeAnimating() {
        let fixture = Fixture(major: true, width: 590)
        defer { fixture.close() }
        let navigation = fixture.navigation
        let chat = ChatPage()
        chat.loadViewIfNeeded(navigation.bounds)
        let mount = PageMountProbe()
        chat.view.addSubview(mount)

        navigation.push(chat, true, style: .push)
        fixture.pump(0.04)
        XCTAssertEqual(mount.positions, [590])

        fixture.pump(0.5)
        XCTAssertTrue(navigation.controller === chat)
        XCTAssertEqual(navigation.existingContainerOf(chat)?.frame.minX, 0)
        XCTAssertFalse(navigation.isLocked)
    }

    func testPushWhilePoppingAndRepeatedBackDuringSlide() {
        runPair { fixture in
            let nav = fixture.navigation
            nav.push(Page(), false)
            nav.push(Page(), false)
            nav.back()
            for _ in 0..<10 { nav.back() }
            XCTAssertEqual(nav.stackCount, 2)
            let next = Page()
            nav.push(next)
            fixture.pump(0.5)
            XCTAssertTrue(nav.controller === next)
            XCTAssertFalse(nav.isLocked)
            XCTAssertNotNil(nav.existingContainerOf(next)?.superview)
            return nav.stackCount
        }
    }

    func testSlideUsesLegacySpringAndParallaxEndpoints() throws {
        func motion(from start: CGFloat, to end: CGFloat, loom: Bool) throws -> [CGFloat] {
            let page = View(frame: NSRect(x: start, y: 0, width: 800, height: 620))
            page.wantsLayer = true
            if loom {
                LoomNavigationStage.move(page, to: end, duration: 0.3)
            } else {
                page._change(pos: NSPoint(x: end, y: 0), animated: true, duration: 0.3, timingFunction: .spring)
            }
            let animation = try XCTUnwrap(page.layer?.animation(forKey: "position") as? CASpringAnimation)
            let offset = animation.isAdditive ? page.frame.minX : 0
            let from = try XCTUnwrap(animation.fromValue as? NSValue).pointValue.x + offset
            let to = try XCTUnwrap(animation.toValue as? NSValue).pointValue.x + offset
            XCTAssertEqual([from, to], [start, end])
            return [animation.mass, animation.stiffness, animation.damping, animation.initialVelocity, CGFloat(animation.duration), CGFloat(animation.speed)]
        }

        for fullSlide in [false, true] {
            let legacyRetreat = CGFloat(fullSlide ? -800 : -267)
            let loomRetreat = LoomNavigationStage.retreat(width: 800, fullSlide: fullSlide)
            XCTAssertEqual(loomRetreat, legacyRetreat)
            for (start, end) in [(800, 0), (0, legacyRetreat), (legacyRetreat, 0), (0, 800)] {
                XCTAssertEqual(try motion(from: start, to: end, loom: false), try motion(from: start, to: end, loom: true))
            }
        }
    }

    func testLoomPushAndPopBackdropUseTheBetaSpring() {
        runPair { fixture in
            let navigation = fixture.navigation
            let page = Page()

            func checkFade(of controller: Page, from: Double, to: Double) throws {
                let layer = try XCTUnwrap(navigation.containerOf(controller).backdropView.layer)
                let animation = try XCTUnwrap(layer.animation(forKey: "opacity") as? CABasicAnimation)
                XCTAssertEqual((animation.fromValue as? NSNumber)?.doubleValue, from)
                XCTAssertEqual((animation.toValue as? NSNumber)?.doubleValue, to)
                let duration = navigation.scaledAnimationDuration(navigation.controller.animationStyle.duration) / 3
                let fade = try XCTUnwrap(animation as? CASpringAnimation)
                let beta = try XCTUnwrap(makeSpringAnimation("opacity") as? CASpringAnimation)
                XCTAssertEqual(fade.mass, beta.mass)
                XCTAssertEqual(fade.stiffness, beta.stiffness)
                XCTAssertEqual(fade.damping, beta.damping)
                XCTAssertEqual(fade.initialVelocity, beta.initialVelocity)
                XCTAssertEqual(fade.duration / Double(fade.speed), duration, accuracy: 0.0001)
            }

            try withUncommittedLayerUpdates {
                navigation.push(page)
                try checkFade(of: page, from: 0, to: 1)
            }
            fixture.pump(0.5)
            try withUncommittedLayerUpdates {
                navigation.back()
                try checkFade(of: page, from: 1, to: 0)
            }
            fixture.pump(0.5)
            XCTAssertTrue(navigation.controller === fixture.root)
            return navigation.stackCount
        }
    }

    func testReleaseFiftyControllersViewsAndRuntimesWithEachGlobalHeader() {
        runPair { fixture in
            let nav = fixture.navigation
            func make(_ header: NavigationHeader, _: Any, _: NavigationHeaderView?) -> (NavigationHeaderView, CGFloat) {
                let view = NavigationHeaderView(header)
                view.ready.set(.single(true))
                return (view, header.height)
            }
            let call = CallNavigationHeader(24, initializer: make)
            let player = NavigationHeader(32, initializer: make)
            let additional = AdditionalNavigationHeader(20, initializer: make)
            nav.set(callHeader: call)
            nav.set(header: player)
            nav.set(additionalHeader: additional)
            return [call, player, additional].map { header in
                var released: [() -> (controller: Bool, view: Bool, runtime: Bool)] = []
                header.show(false, contextObject: "visible")
                for _ in 0..<50 {
                    autoreleasepool {
                        let page = Page()
                        let view = page.screen
                        let runtime = view.runtime
                        released.append { [weak page, weak view, weak runtime] in
                            (page == nil, view == nil, runtime == nil)
                        }
                        nav.push(page, false)
                    }
                }
                XCTAssertEqual(nav.stackCount, 51)
                autoreleasepool {
                    for _ in 0..<50 { nav.back(animated: false) }
                    fixture.pump(0.1)
                    header.hide(false)
                }
                XCTAssertTrue(nav.controller === fixture.root)
                let result = released.map { $0() }
                XCTAssertEqual(result.filter(\.controller).count, 50)
                XCTAssertEqual(result.filter(\.view).count, 50)
                XCTAssertEqual(result.filter(\.runtime).count, 50)
                let count = result.filter { $0.controller && $0.view && $0.runtime }.count
                XCTAssertEqual(count, 50)
                return count
            }
        }
    }
}
