import AppKit
import CoreText
import QuartzCore
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
@testable import LoomTools
import LoomTelegram

final class MenuPresenterTests: XCTestCase {
    static let document: Document = try! Document(data: LoomCompiler.compile("state items = []\nstate selected = -1\nMenu(items: items, selected: selected)", prelude: LoomPrelude.telegram).encoded())

    func entry(_ title: String, enabled: Bool = true, key: String = "", submenu: [LoomMenuEntry] = [], lottie: String = "") -> LoomMenuEntry {
        var fields: [String: Value] = ["title": .string(title)]
        if !enabled { fields["enabled"] = .bool(false) }
        if !key.isEmpty { fields["key"] = .string(key) }
        if !submenu.isEmpty { fields["items"] = .list(submenu.map { $0.data }) }
        if !lottie.isEmpty { fields["lottie"] = .string(lottie) }
        return LoomMenuEntry(title: title, enabled: enabled, key: key, submenu: submenu, data: .record(LoomRecord(fields)))
    }

    var separator: LoomMenuEntry { LoomMenuEntry(title: "", separator: true, data: .record(LoomRecord(["separator": .bool(true)]))) }

    func makeContent(_ items: Value) -> LoomView {
        LoomView(document: MenuPresenterTests.document, initialState: ["items": items])
    }

    func host() -> (NSWindow, NSView) {
        let window = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 500, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 500, height: 400))
        window.contentView = view
        return (window, view)
    }

    func click(_ window: NSWindow, _ type: NSEvent.EventType = .rightMouseDown, at point: NSPoint = NSPoint(x: 100, y: 300), eventNumber: Int = 0) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: eventNumber, clickCount: 1, pressure: 1)!
    }

    func key(_ code: UInt16, _ chars: String = "", flags: NSEvent.ModifierFlags = [], window: NSWindow) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!
    }

    func pump(until done: () -> Bool, timeout: Double = 10) {
        let end = Date().addingTimeInterval(timeout)
        while !done() && Date() < end {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
    }

    func drainMainQueue(timeout: Double = 10) {
        var drained = false
        DispatchQueue.main.async { drained = true }
        pump(until: { drained }, timeout: timeout)
        XCTAssertTrue(drained)
    }

    func screenFrame(_ view: NSView) throws -> NSRect {
        try XCTUnwrap(view.window).convertToScreen(view.convert(view.bounds, to: nil))
    }

    func presenter(_ entries: [LoomMenuEntry]) -> LoomMenuPresenter {
        LoomMenuPresenter(entries: entries, style: .init(backdrop: .veil, dark: false, fill: CGColor(gray: 1, alpha: 1)), makeContent: makeContent)
    }

    func testPurifyDropsEdgeAndDoubleSeparators() {
        let items = [separator, entry("A"), separator, separator, entry("B"), separator]
        XCTAssertEqual(LoomMenuEntry.purify(items).map { $0.separator ? "-" : $0.title }, ["A", "-", "B"])
    }

    func testKeyboardNavigationSkipsSeparatorsAndStopsAtTheEnds() {
        let items = [entry("A"), separator, entry("B", enabled: false), entry("C")]
        XCTAssertEqual(LoomMenuNavigation.next(items, from: nil), 0)
        XCTAssertEqual(LoomMenuNavigation.next(items, from: 0), 2)
        XCTAssertEqual(LoomMenuNavigation.next(items, from: 3), 3)
        XCTAssertEqual(LoomMenuNavigation.previous(items, from: nil), 3)
        XCTAssertEqual(LoomMenuNavigation.previous(items, from: 2), 0)
        XCTAssertEqual(LoomMenuNavigation.previous(items, from: 0), 0)
    }

    func testTypeToSearchMatchesTitlePrefixesIgnoringCaseAndEmoji() {
        let items = [entry("Reply"), entry("🔥 Report"), entry("Forward")]
        XCTAssertEqual(LoomMenuNavigation.search(items, query: "rep"), 0)
        XCTAssertEqual(LoomMenuNavigation.search(items, query: "repo"), 1)
        XCTAssertEqual(LoomMenuNavigation.search(items, query: "F"), 2)
        XCTAssertNil(LoomMenuNavigation.search(items, query: "x"))
    }

    func testShowSizesThePanelFromTheWidestRow() throws {
        let (window, view) = host()
        let menu = presenter([entry("Hi"), entry("Yo")])
        menu.show(event: click(window), from: view)
        XCTAssertEqual(menu.levels.count, 1)
        let panel = try XCTUnwrap(menu.levels.first?.surface.panel)
        XCTAssertEqual(panel.frame.width, LoomMenuLayout.minWidth)
        XCTAssertEqual(panel.frame.height, 28 * 2 + 10)
        XCTAssertEqual(menu.levels.first?.frame.size, NSSize(width: 140, height: 106))
        menu.close()
    }

    func testMessageMenuSurfaceFitsItsWidestRow() throws {
        let (window, view) = host()
        defer { window.close() }
        let chevron = try XCTUnwrap(CGContext(data: nil, width: 6, height: 10, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
        var theme = LoomTheme.light
        theme.imageScale = 1
        theme.images = { $0 == "icon.menuMore" ? chevron : nil }

        let submenu = [entry("Open")]
        var seen = entry("5 Seen", submenu: submenu)
        guard case .record(var fields) = seen.data else { return XCTFail("Missing read-receipt row") }
        fields["lottie"] = .string("menu_seen")
        fields["accessory"] = .record(["image": .string("avatars"), "width": .int(52), "height": .int(18), "gap": .int(4)])
        seen.data = .record(fields)
        let items = [entry("Reply", key: "⌘R", lottie: "menu_reply"), entry("Copy Text"), entry("Copy Message Link"),
                     entry("Copy Media", key: "⌘C"), entry("Save As…", key: "⌘S"), entry("Edit", key: "⌘E"),
                     entry("Forward", submenu: submenu), entry("Select"), seen, entry("Delete")]
        let debugItem = entry("Copy Media Id (dev)")

        func textWidth(_ text: String) -> CGFloat {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 13)]))
            return ceil(CTLineGetTypographicBounds(line, nil, nil, nil))
        }

        for entries in [items, items + [debugItem]] {
            let widestContent = try XCTUnwrap(entries.map { item in
                let shortcut = item.key.isEmpty ? 0 : 20 + textWidth(item.key)
                let chevron: CGFloat = item.submenu.isEmpty ? 0 : 23 + 2 + 6
                let accessory: CGFloat = item.title == seen.title ? 52 + 4 : 0
                return textWidth(item.title) + shortcut + chevron + accessory
            }.max())
            let width = max(100, 24 + widestContent + 28)
            let menu = LoomMenuPresenter(entries: entries, style: .init(backdrop: .veil, dark: false, fill: CGColor(gray: 1, alpha: 1))) { items in
                LoomView(document: Self.iconDocument, theme: theme, initialState: ["items": items], trust: .app)
            }
            menu.show(event: click(window), from: view)
            defer { menu.close() }
            let surface = try XCTUnwrap(menu.levels.first?.surface)
            XCTAssertEqual(surface.panel.frame.width, width)
            XCTAssertEqual(surface.frame.width, width + 40)
        }
    }

    func testSyntheticOpeningSpringUsesTheAnchorThatPositionedTheMenu() throws {
        let (window, view) = host()
        let menu = presenter([entry("Copy")])
        let event = click(window)
        menu.show(event: event, from: view)
        defer { menu.close() }
        let level = try XCTUnwrap(menu.levels.first)
        let animation = try XCTUnwrap(level.surface.panel.layer?.animation(forKey: "bubbleScale") as? CAKeyframeAnimation)
        let transform = try XCTUnwrap(animation.values?.first as? NSValue).caTransform3DValue
        let trigger = window.convertPoint(toScreen: event.locationInWindow)
        let frame = level.frame
        let scaleDelta = 1 - LoomMenuPanel.appearScale
        XCTAssertEqual(transform.m41, scaleDelta * (trigger.x - frame.minX - LoomMenuSurface.inset), accuracy: 0.001)
        XCTAssertEqual(transform.m42, scaleDelta * (trigger.y - frame.minY - LoomMenuSurface.inset), accuracy: 0.001)
    }

    func testPointerOpeningMatchesReleaseCursorPivotWithoutMovingTheMenu() throws {
        let (window, view) = host()
        let anchor = presenter([entry("Copy")])
        anchor.show(event: click(window), from: view)
        let positionedFrame = try XCTUnwrap(anchor.levels.first?.frame)
        anchor.close()

        let menu = presenter([entry("Copy")])
        let event = click(window, eventNumber: 21)
        var accessoryCursor: NSPoint?
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 180, height: 60))
        menu.topPanel = LoomMenuPresenter.TopPanel(view: accessory, appear: { accessoryCursor = $0 })
        let cursor = NSEvent.mouseLocation
        menu.show(event: event, from: view)
        defer { menu.close() }
        guard NSEvent.mouseLocation == cursor else { throw XCTSkip("Cursor moved during presentation") }

        let level = try XCTUnwrap(menu.levels.first)
        let animation = try XCTUnwrap(level.surface.panel.layer?.animation(forKey: "bubbleScale") as? CAKeyframeAnimation)
        let transform = try XCTUnwrap(animation.values?.first as? NSValue).caTransform3DValue
        XCTAssertEqual(level.frame, positionedFrame)
        let scaleDelta = 1 - LoomMenuPanel.appearScale
        XCTAssertEqual(transform.m41, scaleDelta * (cursor.x - positionedFrame.minX - LoomMenuSurface.inset), accuracy: 0.001)
        XCTAssertEqual(transform.m42, scaleDelta * (cursor.y - positionedFrame.minY - LoomMenuSurface.inset), accuracy: 0.001)
        let accessoryWindow = try XCTUnwrap(accessory.window)
        XCTAssertEqual(accessoryCursor, accessory.convert(accessoryWindow.convertPoint(fromScreen: cursor), from: nil))
    }

    func testEveryLevelHostsItsPanelAtTheLevelFrame() throws {
        let (window, view) = host()
        let menu = presenter([entry("Copy")])
        menu.topPanel = LoomMenuPresenter.TopPanel(view: NSView(frame: NSRect(x: 0, y: 0, width: 180, height: 60)))
        menu.show(event: click(window), from: view)
        defer { menu.close() }
        let host = try XCTUnwrap(menu.windows.first)
        let content = try XCTUnwrap(host.contentView)
        let rects = try content.subviews.filter { $0.subviews.first?.identifier == LoomMenuPanel.identifier }.map(screenFrame)
        XCTAssertEqual(rects, menu.levels.map(\.frame))
    }

    func testHostFitsTheTopPanelAndSubmenuUntilItsFadeFinishes() throws {
        let (window, view) = host()
        defer { window.close() }
        let source = NSObject()
        var more = entry("More", submenu: [entry("A wider submenu item")])
        more.source = source
        let menu = presenter([more])
        let strip = NSView(frame: NSRect(x: 0, y: 0, width: 240, height: 60))
        menu.topPanel = .init(view: strip)
        menu.show(event: click(window), from: view)
        defer { menu.close() }
        let root = try XCTUnwrap(menu.levels.first)
        let frame = root.frame
        let accessory = try screenFrame(XCTUnwrap(strip.superview))
        let margin = LoomMenuShadowLayer.inset
        let initial = frame.union(accessory).insetBy(dx: -margin, dy: -margin).integral
        XCTAssertEqual(root.window.frame, initial)

        menu.presentSubmenu(from: root, row: 0)
        XCTAssertEqual(menu.levels.count, 2)
        let child = try XCTUnwrap(menu.levels.last)
        XCTAssertTrue(child.window === root.window)
        XCTAssertEqual(root.frame, frame)
        XCTAssertEqual(try screenFrame(XCTUnwrap(strip.superview)), accessory)
        let expanded = frame.union(accessory).union(child.frame).insetBy(dx: -margin, dy: -margin).integral
        XCTAssertGreaterThan(expanded.width, initial.width)
        XCTAssertEqual(root.window.frame, expanded)
        menu.update(source: source, entries: [])
        XCTAssertEqual(menu.levels.count, 1)
        XCTAssertEqual(root.window.frame, expanded)
        pump(until: { child.surface.panel.window == nil })
        XCTAssertEqual(root.window.frame, initial)
        XCTAssertEqual(root.frame, frame)
    }

    func testOutsideClicksScrollAndHoverReachTheParentInItsOwnCoordinates() throws {
        final class ParentWindow: NSWindow {
            var input: [NSEvent] = []
            override func sendEvent(_ event: NSEvent) {
                switch event.type {
                case .leftMouseDown, .leftMouseUp, .scrollWheel, .mouseMoved:
                    input.append(event)
                default:
                    super.sendEvent(event)
                }
            }
        }
        let parent = ParentWindow(contentRect: NSRect(x: 200, y: 200, width: 600, height: 400),
                                  styleMask: .titled, backing: .buffered, defer: false)
        parent.isReleasedWhenClosed = false
        parent.level = .floating
        parent.orderFrontRegardless()
        defer { parent.close() }
        let view = try XCTUnwrap(parent.contentView)
        enum Location: CaseIterable { case beyondHost, shadow, accessoryMargin }
        for position in Location.allCases {
            let menu = presenter([entry("Copy")])
            let strip = NSView(frame: NSRect(x: 0, y: 0, width: 240, height: 60))
            menu.topPanel = .init(view: strip, extra: 40)
            menu.show(event: click(parent), from: view)
            defer { menu.close() }
            let level = try XCTUnwrap(menu.levels.first)
            let host = level.window
            let screen: NSPoint
            switch position {
            case .beyondHost:
                screen = NSPoint(x: host.frame.maxX + 15, y: level.frame.midY)
            case .shadow:
                screen = NSPoint(x: level.frame.minX + 10, y: level.frame.minY + 5)
            case .accessoryMargin:
                let accessory = try screenFrame(XCTUnwrap(strip.superview))
                screen = NSPoint(x: accessory.maxX - 5, y: accessory.minY + 5)
                XCTAssertFalse(try screenFrame(strip).contains(screen))
            }
            XCTAssertEqual(host.frame.contains(screen), position != .beyondHost)
            XCTAssertFalse(level.contains(screen))
            let below = position == .beyondHost ? 0 : host.windowNumber
            pump(until: { NSWindow.windowNumber(at: screen, belowWindowWithWindowNumber: below) == parent.windowNumber })
            XCTAssertEqual(NSWindow.windowNumber(at: screen, belowWindowWithWindowNumber: below), parent.windowNumber)
            let sender = position == .beyondHost ? parent : host
            let location = sender.convertPoint(fromScreen: screen)
            let moved = click(sender, .mouseMoved, at: location)
            let cg = try XCTUnwrap(moved.cgEvent?.copy())
            cg.type = .scrollWheel
            cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: 2)
            cg.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: -13)
            cg.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: 5)
            let wheel = try XCTUnwrap(NSEvent(cgEvent: cg))
            parent.input.removeAll()
            NSApp.sendEvent(moved)
            NSApp.sendEvent(wheel)
            XCTAssertFalse(menu.isClosed)
            NSApp.sendEvent(click(sender, .leftMouseDown, at: location))
            NSApp.sendEvent(click(sender, .leftMouseUp, at: location))
            XCTAssertTrue(menu.isClosed)
            XCTAssertEqual(parent.input.map(\.type), [.mouseMoved, .scrollWheel, .leftMouseDown, .leftMouseUp])
            let receivedWheel = try XCTUnwrap(parent.input.first { $0.type == .scrollWheel })
            XCTAssertTrue(receivedWheel.hasPreciseScrollingDeltas)
            XCTAssertEqual(receivedWheel.phase, .changed)
            XCTAssertEqual(receivedWheel.scrollingDeltaX, 5)
            XCTAssertEqual(receivedWheel.scrollingDeltaY, -13)
            for received in parent.input {
                XCTAssertTrue(received.window === parent)
                XCTAssertEqual(received.locationInWindow, parent.convertPoint(fromScreen: screen))
            }
        }
    }

    func testAnotherRightClickPassesThroughAndRetiresTheOldMenuImmediately() throws {
        let (window, view) = host()
        let menu = presenter([entry("Copy")])
        menu.show(event: click(window), from: view)
        defer { menu.close() }
        let oldWindow = try XCTUnwrap(menu.windows.first)
        let nextClick = click(window)

        XCTAssertTrue(menu.handle(nextClick) === nextClick)
        XCTAssertTrue(menu.isClosed)
        XCTAssertFalse(oldWindow.isVisible)
        XCTAssertNil(oldWindow.contentView)
    }

    func testReopeningHidesThePreviousFadeIncludingTheReactionAccessory() throws {
        let (window, view) = host()
        let previous = presenter([entry("Copy")])
        previous.topPanel = LoomMenuPresenter.TopPanel(view: NSView(frame: NSRect(x: 0, y: 0, width: 180, height: 60)))
        previous.show(event: click(window), from: view)
        let oldWindows = previous.windows
        XCTAssertEqual(oldWindows.count, 1)
        previous.close()
        XCTAssertTrue(oldWindows.allSatisfy { $0.contentView != nil })

        let replacement = presenter([entry("Reply")])
        replacement.show(event: click(window), from: view)
        defer { replacement.close() }

        XCTAssertTrue(oldWindows.allSatisfy { !$0.isVisible && $0.contentView == nil })
        XCTAssertEqual(replacement.windows.count, 1)
    }

    func testClickingARowPicksItAndCloses() throws {
        let (window, view) = host()
        let menu = presenter([entry("Reply"), entry("Copy"), entry("Off", enabled: false)])
        var picked: [[Int]] = []
        var closed = 0
        menu.onPick = { picked.append($0) }
        menu.onClose = { closed += 1 }
        menu.show(event: click(window), from: view)
        let level = try XCTUnwrap(menu.levels.first)
        let content = level.content
        let row = try XCTUnwrap(content.element(id: "menu.1"))
        let rect = content.rect(of: row)
        let point = content.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: level.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            if type == .leftMouseDown { content.mouseDown(with: event) } else { content.mouseUp(with: event) }
        }
        XCTAssertEqual(picked, [[1]])
        XCTAssertEqual(closed, 1)
        XCTAssertTrue(menu.isClosed)
        menu.activate(level, row: 2, byMouse: true)
        XCTAssertEqual(picked.count, 1)
    }

    func testNativeKeyboardRoutingLeavesEventsForTheirOwnWindows() throws {
        let (window, view) = host()
        let (otherWindow, _) = host()
        defer {
            window.close()
            otherWindow.close()
        }
        let menu = presenter([entry("Reply"), entry("Copy", key: "⌘C")])
        menu.usesWindowKeyboardRouting = true
        var picked: [[Int]] = []
        menu.onPick = { picked.append($0) }
        menu.show(event: click(window), from: view)
        let level = try XCTUnwrap(menu.levels.first)
        XCTAssertNotNil(menu.handle(key(125, window: window)))
        XCTAssertNotNil(menu.handle(key(53, "\u{1b}", window: otherWindow)))
        XCTAssertNil(level.selected)
        XCTAssertFalse(menu.isClosed)
        XCTAssertTrue(menu.handleKeyDown(key(125, window: window)))
        XCTAssertEqual(level.selected, 0)
        menu.invokeKeyEquivalent("⌘C")
        pump(until: { !picked.isEmpty && menu.isClosed })
        XCTAssertEqual(picked, [[1]])
        XCTAssertTrue(menu.isClosed)
    }

    func testShortcutSidePanelReceivesBothPartsOfItsClick() {
        let (window, view) = host()
        let (sideWindow, _) = host()
        defer {
            window.close()
            sideWindow.close()
        }
        let menu = presenter([entry("Reply")])
        menu.blocksParentInput = true
        menu.sidePanelWindow = sideWindow
        menu.show(event: click(window), from: view)
        XCTAssertNotNil(menu.handle(click(sideWindow, .leftMouseDown)))
        XCTAssertNotNil(menu.handle(click(sideWindow, .leftMouseUp)))
        XCTAssertFalse(menu.isClosed)
        menu.close()
    }

    func testParentInputShieldConsumesOpeningReleaseAndOutsideClickPairs() throws {
        let (window, view) = host()
        defer { window.close() }
        for (down, up, modifiers) in [
            (NSEvent.EventType.leftMouseDown, NSEvent.EventType.leftMouseUp, NSEvent.ModifierFlags()),
            (.leftMouseDown, .leftMouseUp, .control),
            (.rightMouseDown, .rightMouseUp, NSEvent.ModifierFlags()),
        ] {
            func pointer(_ type: NSEvent.EventType) throws -> NSEvent {
                try XCTUnwrap(NSEvent.mouseEvent(with: type, location: NSPoint(x: 420, y: 40), modifierFlags: modifiers, timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            }
            let menu = presenter([entry("Copy Link")])
            menu.blocksParentInput = true
            menu.show(event: click(window), from: view)

            XCTAssertNil(menu.handle(try pointer(up)))
            XCTAssertFalse(menu.isClosed)
            XCTAssertNil(menu.handle(try pointer(down)))
            XCTAssertFalse(menu.isClosed)
            XCTAssertNil(menu.handle(try pointer(up)))
            XCTAssertTrue(menu.isClosed)
        }
    }

    func testParentInputShieldKeepsMenuKeysAndReactionPanelEvents() throws {
        let (window, view) = host()
        let (otherWindow, _) = host()
        defer {
            window.close()
            otherWindow.close()
        }
        let menu = presenter([entry("Copy Link"), entry("Share")])
        menu.blocksParentInput = true
        menu.topPanel = LoomMenuPresenter.TopPanel(view: NSView(frame: NSRect(x: 0, y: 0, width: 180, height: 60)))
        var picked: [[Int]] = []
        menu.onPick = { picked.append($0) }
        menu.show(event: click(window), from: view)

        XCTAssertNil(menu.handle(key(48, "\t", window: window)))
        XCTAssertNil(menu.handle(key(51, "\u{7f}", window: window)))
        XCTAssertNotNil(menu.handle(key(48, "\t", window: otherWindow)))
        let reactionWindow = try XCTUnwrap(menu.topPanelWindow)
        let strip = try XCTUnwrap(menu.topPanel?.view)
        let point = strip.convert(NSPoint(x: strip.bounds.midX, y: strip.bounds.midY), to: nil)
        XCTAssertNotNil(menu.handle(click(reactionWindow, .leftMouseDown, at: point)))
        LoomMenuPresenter.keepOpenOnNextMouseUp()
        XCTAssertNotNil(menu.handle(click(reactionWindow, .leftMouseUp, at: point)))
        XCTAssertFalse(menu.isClosed)

        XCTAssertNil(menu.handle(key(125, window: window)))
        XCTAssertNil(menu.handle(key(125, window: window)))
        XCTAssertNil(menu.handle(key(36, "\r", window: window)))
        XCTAssertEqual(picked, [[1]])
        XCTAssertTrue(menu.isClosed)
    }

    func testParentInputShieldYieldsToExpandedReactionPicker() throws {
        let (window, view) = host()
        let (expandedWindow, expandedView) = host()
        defer {
            window.close()
            expandedWindow.close()
        }
        let strip = NSView(frame: NSRect(x: 0, y: 0, width: 180, height: 60))
        let menu = presenter([entry("Copy Link")])
        menu.blocksParentInput = true
        menu.topPanel = LoomMenuPresenter.TopPanel(view: strip)
        menu.show(event: click(window), from: view)
        XCTAssertTrue(strip.window === menu.topPanelWindow)
        strip.removeFromSuperview()
        expandedView.addSubview(strip)
        XCTAssertTrue(strip.window === expandedWindow)

        XCTAssertNotNil(menu.handle(key(53, window: window)))
        XCTAssertNotNil(menu.handle(key(53, window: expandedWindow)))
        XCTAssertNil(menu.handle(key(48, "\t", window: window)))
        XCTAssertNotNil(menu.handle(click(window, .leftMouseDown)))
        XCTAssertNotNil(menu.handle(click(window, .leftMouseUp)))
        XCTAssertNotNil(menu.handle(click(window, .rightMouseDown)))
        XCTAssertNotNil(menu.handle(click(window, .rightMouseUp)))
        XCTAssertFalse(menu.isClosed)
        menu.close()
    }

    func testCustomAccessibilityAnnouncementReceivesTheOpenedMenu() throws {
        let (window, view) = host()
        defer { window.close() }
        let menu = presenter([entry("Copy Link"), entry("Share")])
        var announcedContent: LoomView?
        var announcedLabel: String?
        menu.announceAccessibility = { content in
            announcedContent = content
            announcedLabel = (content.accessibilityChildren()?.first as? NSAccessibilityElement)?.accessibilityLabel()
        }
        menu.show(event: click(window), from: view)
        XCTAssertTrue(announcedContent === menu.levels.first?.content)
        XCTAssertEqual(announcedLabel, "Copy Link")
        XCTAssertNil(menu.levels.first?.selected)
        menu.close()
    }

    func testMorphOwnerIsRegisteredForThePickAndClearedAfterClose() throws {
        let (window, view) = host()
        let owner = NSView(frame: NSRect(x: 10, y: 10, width: 40, height: 30))
        view.addSubview(owner)
        let menu = presenter([entry("Reply"), entry("Copy")])
        menu.morphOwner = owner
        var ownerAtPick: NSView?
        menu.onPick = { _ in ownerAtPick = LoomModalMorphContext.consumeOwner() }
        menu.show(event: click(window), from: view)
        menu.activate(try XCTUnwrap(menu.levels.first), row: 0, byMouse: true)
        XCTAssertTrue(ownerAtPick === owner)
        let dismissed = presenter([entry("Reply")])
        dismissed.morphOwner = owner
        dismissed.show(event: click(window), from: view)
        dismissed.close()
        drainMainQueue()
        XCTAssertNil(LoomModalMorphContext.consumeOwner())
        LoomModalMorphContext.clear()
    }

    func testKeysMoveTheSelectionSearchAndActivate() throws {
        let (window, view) = host()
        let menu = presenter([entry("Reply"), separator, entry("Forward"), entry("Save", key: "⌘S")])
        var picked: [[Int]] = []
        menu.onPick = { picked.append($0) }
        menu.show(event: click(window), from: view)
        let level = try XCTUnwrap(menu.levels.first)
        XCTAssertNil(menu.handle(key(125, window: window)))
        XCTAssertEqual(level.selected, 0)
        XCTAssertEqual(level.content.runtime.value(of: "selected"), .int(0))
        _ = menu.handle(key(125, window: window))
        XCTAssertEqual(level.selected, 2)
        _ = menu.handle(key(126, window: window))
        XCTAssertEqual(level.selected, 0)
        _ = menu.handle(key(3, "f", window: window))
        XCTAssertEqual(level.selected, 2)
        _ = menu.handle(key(36, "\r", window: window))
        XCTAssertEqual(picked, [[2]])
        XCTAssertTrue(menu.isClosed)
    }

    func testKeyEquivalentAndEscape() throws {
        let (window, view) = host()
        let menu = presenter([entry("Reply"), entry("Save", key: "⌘S")])
        var picked: [[Int]] = []
        menu.onPick = { picked.append($0) }
        menu.show(event: click(window), from: view)
        XCTAssertNil(menu.handle(key(1, "s", flags: .command, window: window)))
        pump(until: { !picked.isEmpty && menu.isClosed })
        XCTAssertEqual(picked, [[1]])
        let other = presenter([entry("Reply")])
        other.show(event: click(window), from: view)
        XCTAssertNil(other.handle(key(53, "\u{1b}", window: window)))
        XCTAssertTrue(other.isClosed)
    }

    func testOutsideClickClosesOnTheSecondMouseUp() {
        let (window, view) = host()
        let menu = presenter([entry("Reply")])
        menu.show(event: click(window), from: view)
        XCTAssertNotNil(menu.handle(click(window, .rightMouseUp)))
        XCTAssertFalse(menu.isClosed)
        XCTAssertNotNil(menu.handle(click(window, .leftMouseDown)))
        let up = click(window, .leftMouseUp)
        XCTAssertTrue(menu.handle(up) === up)
        XCTAssertTrue(menu.isClosed)
    }

    func testSubmenuPicksReportThePath() throws {
        let (window, view) = host()
        let menu = presenter([entry("Reply"), entry("More", submenu: [entry("One"), entry("Two")])])
        var picked: [[Int]] = []
        menu.onPick = { picked.append($0) }
        menu.show(event: click(window), from: view)
        let root = try XCTUnwrap(menu.levels.first)
        _ = menu.handle(key(125, window: window))
        _ = menu.handle(key(125, window: window))
        _ = menu.handle(key(36, "\r", window: window))
        XCTAssertEqual(menu.levels.count, 2)
        XCTAssertEqual(root.selected, 1)
        XCTAssertEqual(menu.levels.last?.selected, 0)
        _ = menu.handle(key(125, window: window))
        _ = menu.handle(key(36, "\r", window: window))
        XCTAssertEqual(picked, [[1, 1]])
    }

    static let iconDocument: Document = try! Document(data: LoomCompiler.compile("state items = []\nstate selected = -1\nstate hovered = -1\nMenu(items: items, selected: selected, hovered: hovered)", prelude: LoomPrelude.telegram).encoded())

    func testNameMarkKeepsItsWidthAndTwoPointGapInTheSingleLineMenu() throws {
        let mark: Value = .record(["source": .string("peerStatus:42"), "width": .double(36), "height": .double(16), "label": .string("Scam")])
        let items: Value = .list([.record(["title": .string("Maya"), "nameMark": mark])])
        let view = LoomView(document: Self.iconDocument, initialState: ["items": items], frame: CGRect(x: 0, y: 0, width: 200, height: 52), trust: .app)
        view.updateNow()
        let row = try XCTUnwrap(view.element(id: "menu.0"))
        var title: Element?
        var media: Element?
        row.forEachDescendant { element in
            if element.kind == .text { title = element }
            if element.style.image == "peerStatus:42" { media = element }
        }
        let titleFrame = view.rect(of: try XCTUnwrap(title))
        let markFrame = view.rect(of: try XCTUnwrap(media))
        XCTAssertEqual(markFrame.minX - titleFrame.maxX, 2, accuracy: 0.5)
        XCTAssertEqual(markFrame.size, CGSize(width: 36, height: 16))
        XCTAssertEqual(markFrame.midY, view.rect(of: row).midY, accuracy: 0.5)
    }

    final class IconControl: LoomNativeControl {
        let view = NSView(frame: .zero)
        var sources: [String] = []
        var tint: ColorRef?
        func update(_ element: Element, theme: LoomTheme, animated: Bool) {
            sources.append(element.style.image)
            tint = element.style.foreground
        }
    }

    func iconEntry(_ title: String, lottie: String = "", enabled: Bool = true) -> LoomMenuEntry {
        LoomMenuEntry(title: title, enabled: enabled, data: .record(LoomRecord(["title": .string(title), "lottie": .string(lottie), "enabled": .bool(enabled)])))
    }

    func iconPresenter(_ entries: [LoomMenuEntry], controls: @escaping (IconControl) -> Void) -> LoomMenuPresenter {
        LoomMenuPresenter(entries: entries, style: .init(backdrop: .veil, dark: false, fill: CGColor(gray: 1, alpha: 1))) { items in
            let view = LoomView(document: MenuPresenterTests.iconDocument, initialState: ["items": items], media: { _, _ in
                let control = IconControl()
                controls(control)
                return control
            }, trust: .app)
            return view
        }
    }

    func textX(_ content: LoomView, _ row: Int) throws -> CGFloat {
        let element = try XCTUnwrap(content.element(id: "menu.\(row)"))
        var text: Element?
        element.forEachDescendant { e in if text == nil, e.kind == .text { text = e } }
        return content.rect(of: try XCTUnwrap(text)).minX
    }

    func testLottieIconsTakeTheirBlocksIconSpaceAndPlayWhenHovered() throws {
        let (window, view) = host()
        var controls: [IconControl] = []
        let menu = iconPresenter([iconEntry("Copy", lottie: "menu_copy"), iconEntry("Plain"), separator, iconEntry("No icons"), separator, iconEntry("Other"), iconEntry("Off", lottie: "menu_delete", enabled: false)]) { controls.append($0) }
        menu.show(event: click(window), from: view)
        let level = try XCTUnwrap(menu.levels.first)
        level.content.updateNow()
        XCTAssertEqual(controls.count, 2)
        let copy = try XCTUnwrap(controls.first { $0.sources.contains { $0.hasPrefix("lottie:menu_copy") } })
        let delete = try XCTUnwrap(controls.first { $0.sources.contains { $0.hasPrefix("lottie:menu_delete") } })
        XCTAssertEqual(copy.sources.last, "lottie:menu_copy:menu")
        XCTAssertEqual(copy.tint, ColorRef(string: "text@0.85"))
        XCTAssertEqual(delete.tint, ColorRef(string: "secondary@0.75"))
        XCTAssertEqual(try textX(level.content, 1), try textX(level.content, 0))
        XCTAssertEqual(try textX(level.content, 5), try textX(level.content, 0))
        XCTAssertEqual(try textX(level.content, 0) - textX(level.content, 3), 24)
        menu.hover(level, 6)
        level.content.updateNow()
        XCTAssertEqual(delete.sources.last, "lottie:menu_delete:menu")
        menu.hover(level, 0)
        level.content.updateNow()
        XCTAssertEqual(level.content.runtime.value(of: "hovered"), .int(0))
        XCTAssertEqual(copy.sources.last, "lottie:menu_copy:menu:hot")
        menu.hover(level, nil)
        level.content.updateNow()
        XCTAssertEqual(copy.sources.last, "lottie:menu_copy:menu")
        menu.close()
    }

    func testPickedRowIsSetDuringPick() throws {
        let (window, view) = host()
        let menu = presenter([entry("Reply"), entry("Copy")])
        var seen: (String, CGFloat)?
        menu.onPick = { [weak menu] _ in
            guard let picked = menu?.pickedRow else { return }
            seen = (picked.entry.title, picked.rect.height)
        }
        menu.show(event: click(window), from: view)
        let level = try XCTUnwrap(menu.levels.first)
        XCTAssertEqual(level.content.accessibilityRole(), .menu)
        menu.activate(level, row: 1, byMouse: true)
        XCTAssertEqual(seen?.0, "Copy")
        XCTAssertEqual(seen?.1, 28)
        XCTAssertNil(menu.pickedRow)
    }

    func hoverEntry(_ title: String, hovers: Bool = true, enabled: Bool = true) -> LoomMenuEntry {
        var e = entry(title, enabled: enabled)
        e.hovers = hovers
        return e
    }

    func testTextOnlyHoverKeepsOneRowAndOneIcon() throws {
        let (window, view) = host()
        let item = LoomMenuEntry(title: "Live Captions", data: .record(["title": "Live Captions", "hoverText": "Enabled", "lottie": "menu_voice"]))
        var controls: [IconControl] = []
        let menu = iconPresenter([item]) { controls.append($0) }
        menu.show(event: click(window), from: view)
        defer { menu.close() }
        let level = try XCTUnwrap(menu.levels.first)
        for hovered in [false, true, false] {
            menu.hover(level, hovered ? 0 : nil)
            level.content.updateNow()
            let row = try XCTUnwrap(level.content.element(id: "menu.0"))
            XCTAssertEqual(level.content.rect(of: row).height, 28)
            var labels: [String: CGFloat] = [:]
            row.forEachDescendant { element in
                if element.kind == .text { labels[element.style.text] = element.parent?.style.opacity }
            }
            XCTAssertEqual(labels["Live Captions"], hovered ? 0 : 1)
            XCTAssertEqual(labels["Enabled"], hovered ? 1 : 0)
            XCTAssertEqual(controls.count, 1)
        }
    }

    func testReadReceiptHoverReservesRoomForTheIconAndFullTimestamp() throws {
        let timestamp = "today at 19:36 in this time zone"
        let titleWidth = ceil((timestamp as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium)]).width)
        let base: [String: Value] = [
            "title": .string("Reader"),
            "minTitle": .double(Double(titleWidth))
        ]
        let withTimestamp = base.merging(["hoverText": .string(timestamp), "hoverLottie": .string("menu_seen")]) { _, new in new }
        let nameOnly = makeContent(.list([.record(LoomRecord(base))]))
        let receipt = makeContent(.list([.record(LoomRecord(withTimestamp))]))
        let nameSize = LoomMenuLayout.measure(nameOnly, maxHeight: 600, screenHeight: 900)
        let receiptSize = LoomMenuLayout.measure(receipt, maxHeight: 600, screenHeight: 900)
        XCTAssertGreaterThanOrEqual(receiptSize.width - nameSize.width, 19)
    }

    func testHoverFiresOnceThePointerRestsOnARowWithItsPath() throws {
        let (window, view) = host()
        let menu = presenter([entry("Mute"), entry("Sound", submenu: [hoverEntry("Default"), hoverEntry("None"), hoverEntry("Off", enabled: false), entry("Plain")])])
        var hovered: [([Int], String)] = []
        menu.onHover = { hovered.append(($0, $1.title)) }
        menu.show(event: click(window), from: view)
        let root = try XCTUnwrap(menu.levels.first)
        menu.presentSubmenu(from: root, row: 1)
        let sub = try XCTUnwrap(menu.levels.last)
        menu.arm(sub, 0)
        let firstTimer = try XCTUnwrap(sub.hoverTimer)
        XCTAssertTrue(firstTimer.isValid)
        let beforeArm = Date()
        menu.arm(sub, 1)
        let afterArm = Date()
        XCTAssertFalse(firstTimer.isValid)
        let secondTimer = try XCTUnwrap(sub.hoverTimer)
        XCTAssertTrue(secondTimer !== firstTimer)
        XCTAssertTrue(secondTimer.isValid)
        XCTAssertGreaterThanOrEqual(secondTimer.fireDate.timeIntervalSince(beforeArm), LoomMenuPresenter.hoverDelay - 0.01)
        XCTAssertLessThanOrEqual(secondTimer.fireDate.timeIntervalSince(afterArm), LoomMenuPresenter.hoverDelay + 0.01)
        XCTAssertTrue(hovered.isEmpty)
        secondTimer.fire()
        XCTAssertNil(sub.hoverTimer)
        XCTAssertEqual(hovered.map { $0.0 }, [[1, 1]])
        XCTAssertEqual(hovered.map { $0.1 }, ["None"])
        menu.arm(sub, 1)
        XCTAssertNil(sub.hoverTimer)
        XCTAssertEqual(hovered.count, 1)
        for row in [2, 3] {
            menu.arm(sub, row)
            XCTAssertNil(sub.hoverTimer)
        }
        XCTAssertEqual(hovered.count, 1)
        menu.arm(sub, 0)
        let cancelledTimer = try XCTUnwrap(sub.hoverTimer)
        XCTAssertTrue(cancelledTimer.isValid)
        menu.arm(sub, nil)
        XCTAssertNil(sub.hoverTimer)
        XCTAssertFalse(cancelledTimer.isValid)
        XCTAssertEqual(hovered.count, 1)
        menu.arm(sub, 0)
        let closedTimer = try XCTUnwrap(sub.hoverTimer)
        XCTAssertTrue(closedTimer.isValid)
        menu.close()
        XCTAssertNil(sub.hoverTimer)
        XCTAssertFalse(closedTimer.isValid)
        XCTAssertEqual(hovered.count, 1)
    }

    func testHoverIsNotArmedWithoutAHandlerAndPicksDisarm() throws {
        let (window, view) = host()
        let menu = presenter([hoverEntry("Default"), hoverEntry("None")])
        menu.show(event: click(window), from: view)
        let level = try XCTUnwrap(menu.levels.first)
        menu.arm(level, 0)
        XCTAssertNil(level.hoverTimer)
        var hovered = 0
        var picked: [[Int]] = []
        let other = presenter([hoverEntry("Default"), hoverEntry("None")])
        other.onHover = { _, _ in hovered += 1 }
        other.onPick = { picked.append($0) }
        other.show(event: click(window), from: view)
        let otherLevel = try XCTUnwrap(other.levels.first)
        other.arm(otherLevel, 1)
        let timer = try XCTUnwrap(otherLevel.hoverTimer)
        XCTAssertTrue(timer.isValid)
        other.activate(otherLevel, row: 1, byMouse: true)
        XCTAssertNil(otherLevel.hoverTimer)
        XCTAssertFalse(timer.isValid)
        XCTAssertEqual(picked, [[1]])
        XCTAssertEqual(hovered, 0)
        menu.close()
    }

    func testSpansTitlesDrawRichTextAndKeepTheTitleForVoiceOver() throws {
        let (window, view) = host()
        let spans: Value = .list([.record(LoomRecord(["text": .string("🎉"), "emoji": .string("42")])), .record(LoomRecord(["text": .string(" Work"), "color": .string("#112233ff")]))])
        let rich = LoomMenuEntry(title: "🎉 Work", data: .record(LoomRecord(["title": .string("🎉 Work"), "spans": spans, "checked": .bool(true)])))
        let menu = presenter([rich, entry("Plain")])
        menu.show(event: click(window), from: view)
        let level = try XCTUnwrap(menu.levels.first)
        level.content.updateNow()
        func text(_ row: Int) throws -> Element {
            var found: Element?
            try XCTUnwrap(level.content.element(id: "menu.\(row)")).forEachDescendant { e in if found == nil, e.kind == .text { found = e } }
            return try XCTUnwrap(found)
        }
        XCTAssertEqual(try text(0).style.spans, spans)
        XCTAssertEqual(try text(1).style.spans, .null)
        XCTAssertEqual(LoomMenuNavigation.search(level.entries, query: "wo"), 0)
        XCTAssertEqual(level.content.rect(of: try XCTUnwrap(level.content.element(id: "menu.0"))).height, 28)
        menu.close()
    }

    func testTopPanelSitsAboveTheMenuLikeLegacyAndClosesWithIt() throws {
        let (window, view) = host()
        let menu = presenter([entry("Send Without Sound"), entry("Schedule Message")])
        let strip = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: 70))
        var backdrop: CGFloat?
        menu.topPanel = LoomMenuPresenter.TopPanel(view: strip, extra: 40, shown: { backdrop = $0 })
        menu.show(event: click(window), from: view)
        let root = try XCTUnwrap(menu.levels.first)
        let panel = try XCTUnwrap(menu.topPanelWindow)
        let rect = root.frame
        let stripFrame = try screenFrame(XCTUnwrap(strip.superview))
        XCTAssertEqual(stripFrame, NSRect(x: rect.maxX - 260 + 40 - LoomMenuSurface.inset, y: rect.maxY - 25 - 40, width: 260, height: 110))
        XCTAssertEqual(LoomMenuPresenter.topPanelFrame(menu: rect, size: strip.frame.size, extra: 40), stripFrame)
        XCTAssertEqual(strip.frame.origin, NSPoint(x: 0, y: 40))
        XCTAssertTrue(strip.window === panel)
        XCTAssertEqual(backdrop, root.surface.panel.bounds.height)
        XCTAssertTrue(menu.windows.contains { $0 === panel })
        let point = panel.convertPoint(fromScreen: NSPoint(x: stripFrame.minX + 20, y: stripFrame.minY + 60))
        let inside = NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        XCTAssertNotNil(menu.handle(inside))
        XCTAssertFalse(menu.isClosed)
        LoomMenuPresenter.keepOpenOnNextMouseUp(for: strip)
        LoomMenuPresenter.keepOpenOnNextMouseUp(for: view)
        let up = NSEvent.mouseEvent(with: .leftMouseUp, location: point, modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        XCTAssertNotNil(menu.handle(up))
        drainMainQueue()
        XCTAssertFalse(menu.isClosed)
        XCTAssertNotNil(menu.handle(up))
        drainMainQueue()
        XCTAssertTrue(menu.isClosed)
        XCTAssertNil(menu.topPanelWindow)
    }

    func testTopPanelAppearHookGetsTheOpeningClickInTheView() throws {
        let (window, view) = host()
        let menu = presenter([entry("Reply")])
        let strip = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 60))
        strip.wantsLayer = true
        var cursor: NSPoint?
        menu.topPanel = LoomMenuPresenter.TopPanel(view: strip, appear: { cursor = $0 })
        let event = click(window)
        menu.show(event: event, from: view)
        let panel = try XCTUnwrap(menu.topPanelWindow)
        let trigger = window.convertPoint(toScreen: event.locationInWindow)
        XCTAssertEqual(cursor, strip.convert(panel.convertPoint(fromScreen: trigger), from: nil))
        XCTAssertNil(strip.superview?.layer?.animation(forKey: "transform"))
        menu.close()
        let plain = presenter([entry("Reply")])
        plain.topPanel = LoomMenuPresenter.TopPanel(view: NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 60)))
        plain.show(event: click(window), from: view)
        XCTAssertNotNil(plain.topPanel?.view.superview?.layer?.animation(forKey: "transform"))
        XCTAssertNotNil(plain.topPanel?.view.superview?.layer?.animation(forKey: "opacity"))
        plain.close()
    }

    func testWrappedRowsGrowWithTheirLinesAndKeepTheirWidth() throws {
        let (window, view) = host()
        let info = "The language you speak while dictating. Automatic uses this chat's language and your system languages."
        let wrapped = LoomMenuEntry(title: info, enabled: false, data: .record(LoomRecord(["title": .string(info), "enabled": .bool(false), "wrap": .int(240)])))
        let menu = presenter([wrapped, entry("Automatic")])
        menu.show(event: click(window), from: view)
        let level = try XCTUnwrap(menu.levels.first)
        level.content.updateNow()
        let row = level.content.rect(of: try XCTUnwrap(level.content.element(id: "menu.0")))
        XCTAssertGreaterThan(row.height, 28 * 2)
        XCTAssertEqual(level.content.rect(of: try XCTUnwrap(level.content.element(id: "menu.1"))).height, 28)
        XCTAssertLessThanOrEqual(level.surface.panel.frame.width, 240)
        XCTAssertGreaterThan(level.surface.panel.frame.width, 200)
        menu.close()
    }

    func testReadRowKeepsItsWidthWhileItsStatsLoad() throws {
        let title = 96.0
        let reserved = 52.0
        func row(title text: String, submenu: Bool, slot: Double, avatars: Double?, loading: Bool = false) -> LoomMenuEntry {
            var accessory: [String: Value] = ["slot": .double(slot), "height": .int(18), "gap": .int(4)]
            if let avatars {
                accessory["image"] = .string("avatars")
                accessory["width"] = .double(avatars)
            }
            var fields: [String: Value] = ["title": .string(text), "full": .bool(true), "lottie": .string("menu_reactions"), "arrowSpace": .bool(true), "accessory": .record(LoomRecord(accessory))]
            if loading {
                fields["loading"] = .string("#80808080")
                fields["extra"] = .double(title + 23)
            } else {
                fields["minTitle"] = .double(title + reserved - slot)
                fields["fixedTitle"] = .bool(true)
            }
            var e = entry(text, submenu: submenu ? [entry("Reader")] : [])
            if submenu { fields["items"] = .list([entry("Reader").data]) }
            e.data = .record(LoomRecord(fields))
            return e
        }
        let states = [
            row(title: "2 Reacted", submenu: false, slot: 52, avatars: nil),
            row(title: "", submenu: false, slot: 52, avatars: 52, loading: true),
            row(title: "1/11 Reacted", submenu: true, slot: 18, avatars: nil),
            row(title: "1/11 Reacted", submenu: true, slot: 18, avatars: 18),
            row(title: "2 Seen", submenu: true, slot: 35, avatars: 35),
            row(title: "A reader with a name far too long to fit in here", submenu: true, slot: 18, avatars: 18),
            row(title: "Nobody Viewed", submenu: false, slot: 0, avatars: nil)
        ]
        let widths = states.map { LoomMenuLayout.measure(makeContent(.list([$0.data])), maxHeight: 600, screenHeight: 900).width }
        for width in widths { XCTAssertEqual(width, widths[0], accuracy: 0.5, "\(widths)") }
    }

    func testMenuStaysOnScreenWhenAnAsyncRowWidensIt() throws {
        let screen = try XCTUnwrap(NSScreen.main)
        let visible = screen.visibleFrame
        let window = NSWindow(contentRect: NSRect(x: visible.maxX - 400, y: visible.minY + 300, width: 400, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
        window.contentView = view
        window.orderFront(nil)
        let source = NSObject()
        let menu = presenter([entry("Reply"), entry("Reacted")])
        menu.rootSource = source
        menu.topPanel = LoomMenuPresenter.TopPanel(view: NSView(frame: NSRect(x: 0, y: 0, width: 260, height: 60)))
        let event = NSEvent.mouseEvent(with: .rightMouseDown, location: NSPoint(x: 230, y: 300), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        menu.show(event: event, from: view)
        let root = try XCTUnwrap(menu.levels.first)
        let before = root.frame
        XCTAssertLessThanOrEqual(before.maxX, visible.maxX)
        menu.update(source: source, entries: [entry("Reply"), entry("Reacted by many people in this very long group")])
        let after = root.frame
        XCTAssertGreaterThan(after.width, before.width)
        XCTAssertLessThanOrEqual(after.maxX, visible.maxX)
        XCTAssertGreaterThanOrEqual(after.minX, visible.minX)
        let strip = try screenFrame(XCTUnwrap(menu.topPanel?.view.superview))
        XCTAssertLessThanOrEqual(strip.maxX, visible.maxX)
        let margin = LoomMenuShadowLayer.inset
        XCTAssertEqual(root.window.frame, after.union(strip).insetBy(dx: -margin, dy: -margin).integral)
        menu.close()
        window.orderOut(nil)
    }

    func testClosedMenusAreReleased() {
        let (window, view) = host()
        weak var weakPresenter: LoomMenuPresenter?
        weak var weakContent: LoomView?
        weak var weakWindow: NSWindow?
        autoreleasepool {
            let menu = presenter([entry("Reply"), entry("More", submenu: [entry("One")])])
            menu.show(event: click(window), from: view)
            if let root = menu.levels.first { menu.presentSubmenu(from: root, row: 1) }
            weakPresenter = menu
            weakContent = menu.levels.last?.content
            weakWindow = menu.levels.last?.window
            menu.close()
        }
        pump(until: { weakPresenter == nil && weakContent == nil && weakWindow == nil })
        XCTAssertNil(weakPresenter)
        XCTAssertNil(weakContent)
        XCTAssertNil(weakWindow)
    }
}
