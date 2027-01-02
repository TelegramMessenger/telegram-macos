import AppKit
import CoreText
import QuartzCore
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
@testable import LoomTools
import LoomTelegram

extension MenuPresenterTests {
    private final class MenuTestWindow: NSWindow, LoomMenuPanel.Viewport { let menuVisibleFrame = CGRect(x: 0, y: 0, width: 1440, height: 900) }

    func host() -> (NSWindow, NSView) {
        let window = MenuTestWindow(contentRect: NSRect(x: 200, y: 200, width: 500, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        return (window, window.contentView!)
    }

    func nativeClick(_ window: NSWindow, _ type: NSEvent.EventType = .rightMouseDown, at point: NSPoint = NSPoint(x: 100, y: 300), eventNumber: Int = 0, modifiers: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: point, modifierFlags: modifiers, timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: eventNumber, clickCount: 1, pressure: 1)!
    }
    func click(_ window: NSWindow, _ type: NSEvent.EventType = .rightMouseDown, at point: NSPoint = NSPoint(x: 100, y: 300), eventNumber: Int = 0, modifiers: NSEvent.ModifierFlags = []) -> LoomInputEvent {
        let raw = nativeClick(window, type, at: point, eventNumber: eventNumber, modifiers: modifiers)
        return raw.window != nil ? raw : HostEvent(raw.eventKind, in: window, at: point, number: eventNumber, modifiers: raw.eventModifiers)
    }
    func key(_ code: UInt16, _ chars: String = "", flags: NSEvent.ModifierFlags = [], window: NSWindow) -> LoomInputEvent {
        let raw = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!
        return raw.window != nil ? raw : HostEvent(.keyDown, in: window, key: code, characters: chars, modifiers: raw.eventModifiers)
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

    func appearancePivot(_ point: NSPoint, menu: NSRect, panel: LoomMenuPanel) -> NSPoint {
        let x = point.x - menu.minX - LoomMenuSurface.inset
        let y = point.y - menu.minY - LoomMenuSurface.inset
        return NSPoint(x: min(max(x, 0), panel.frame.width), y: min(max(panel.frame.height - y, 0), panel.frame.height))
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
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: LoomFont.systemFont(ofSize: 13)]))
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
                LoomPlatformView.openPage(document: Self.iconDocument, context: .init(theme: theme, localize: { $0 }), initialState: ["items": items], trust: .app)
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
        let pivot = appearancePivot(trigger, menu: frame, panel: level.surface.panel)
        XCTAssertEqual(transform.m41, scaleDelta * pivot.x, accuracy: 0.001)
        XCTAssertEqual(transform.m42, scaleDelta * pivot.y, accuracy: 0.001)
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
        let pivot = appearancePivot(cursor, menu: positionedFrame, panel: level.surface.panel)
        XCTAssertEqual(transform.m41, scaleDelta * pivot.x, accuracy: 0.001)
        XCTAssertEqual(transform.m42, scaleDelta * pivot.y, accuracy: 0.001)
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
        parent.level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue - 1)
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
            let moved = nativeClick(sender, .mouseMoved, at: location)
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
            NSApp.sendEvent(nativeClick(sender, .leftMouseDown, at: location))
            NSApp.sendEvent(nativeClick(sender, .leftMouseUp, at: location))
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
        let strip = try XCTUnwrap(menu.topPanel?.view.appKitView)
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
        var announcedContent: (any LoomPageView)?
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
        let owner = LoomAttributedText(frame: NSRect(x: 10, y: 10, width: 40, height: 30))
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
        let inside = click(panel, .leftMouseDown, at: point)
        XCTAssertNotNil(menu.handle(inside))
        XCTAssertFalse(menu.isClosed)
        LoomMenuPresenter.keepOpenOnNextMouseUp(for: strip)
        LoomMenuPresenter.keepOpenOnNextMouseUp(for: view)
        let up = click(panel, .leftMouseUp, at: point)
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
        XCTAssertNotNil(plain.topPanel?.view.appKitView?.superview?.layer?.animation(forKey: "transform"))
        XCTAssertNotNil(plain.topPanel?.view.appKitView?.superview?.layer?.animation(forKey: "opacity"))
        plain.close()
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
        let strip = try screenFrame(XCTUnwrap(menu.topPanel?.view.appKitView?.superview))
        XCTAssertLessThanOrEqual(strip.maxX, visible.maxX)
        let margin = LoomMenuShadowLayer.inset
        XCTAssertEqual(root.window.frame, after.union(strip).insetBy(dx: -margin, dy: -margin).integral)
        menu.close()
        window.orderOut(nil)
    }

    func testClosedMenusAreReleased() {
        let (window, view) = host()
        weak var weakPresenter: LoomMenuPresenter?
        weak var weakContent: (any LoomPageView)?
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
