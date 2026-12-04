import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@_spi(LoomTools) @testable import LoomUI
@testable import LoomTools
import LoomTelegram

final class AccessibilityTests: XCTestCase {
    let source = """
    state on = true
    state picked = 1
    state locked = false
    Screen {
        Header(text: "GENERAL")
        Card {
            LinkRow(title: "Language", id: "lang", value: "English")
            RowSeparator()
            SwitchRow(title: "Sounds", on: on, id: "sounds")
            RowSeparator()
            SwitchRow(title: "Locked", on: false, id: "locked", enabled: locked)
            RowSeparator()
            Row(id: "desc", height: 48) { RowTitleDesc(title: "Archive", desc: "Keep chats"); Spacer(); RowValue(text: "On"); RowNext() }
        }
        Header(text: "MODE")
        Card {
            Row(id: "a") { RowTitle(text: "Language"); Spacer(); RowCheck(on: picked == 0) }
            RowSeparator()
            Row(id: "b") { RowTitle(text: "Other"); Spacer(); RowCheck(on: picked == 1) }
            RowSeparator()
            SelectorRow(title: "Theme", value: "Day", id: "theme")
            RowSeparator()
            Row(id: "custom") { RowTitle(text: "Custom") }.accessibility("Spoken", value: "Value")
            RowSeparator()
            Row(id: "hidden") { RowTitle(text: "Hidden") }.accessibility(role: "none")
        }
        Footer(text: "[Learn more](https://telegram.org)")
        Footer(text: "Read [this](a) and [that](b).")
    }
    """

    func makeView() throws -> (LoomView, NSWindow) {
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram).encoded())
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 400, height: 900))
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        view.updateNow()
        return (view, window)
    }

    func elements(_ view: LoomView) -> [NSAccessibilityElement] {
        view.accessibilityChildrenThroughScrollAreas().compactMap { $0 as? NSAccessibilityElement }
    }

    func element(_ view: LoomView, _ label: String) -> NSAccessibilityElement? {
        elements(view).first { $0.accessibilityLabel() == label }
    }

    func testOffscreenAccessibilityRowProxyPreservesFrameAndActionReveal() throws {
        let source = """
        ScrollView {
            VStack(spacing: 0) {
                Rect().frame(width: 100, height: 30).id("proxy").accessibility("Proxy Row", role: "button")
                    .onAccessibilityPress { emit("press") }.onMenu { emit("menu") }
                    .accessibilityAction("Close") { emit("close") }
                Rect().frame(width: 100, height: 400)
            }
        }.frame(width: 100, height: 100).id("scroll")
        """
        let document = try LoomCompiler.compile(source, trust: .app)
        let frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        let view = LoomView(document: document, frame: frame, trust: .app)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = view
        view.updateNow()
        let scroll = try XCTUnwrap(view.element(id: "scroll"))
        let row = try XCTUnwrap(element(view, "Proxy Row") as? LoomAccessibilityElement)
        var events: [String] = []
        var offsets: [CGFloat] = []
        view.onEmit = { name, _ in
            events.append(name)
            offsets.append(scroll.scrollOffset.y)
        }
        let visibleFrame = row.accessibilityFrame()
        XCTAssertEqual(visibleFrame.size, CGSize(width: 100, height: 30))

        let actionNamesSelector = NSSelectorFromString("accessibilityActionNames")
        let performActionSelector = NSSelectorFromString("accessibilityPerformAction:")
        view.scroll(scroll, by: 140)
        XCTAssertEqual(row.accessibilityFrame(), .zero)
        XCTAssertFalse(row.responds(to: actionNamesSelector))
        XCTAssertFalse(row.responds(to: performActionSelector))
        XCTAssertTrue(row.accessibilityActionNames().isEmpty)
        row.accessibilityPerformAction(NSAccessibility.Action(rawValue: "AXScrollToVisible"))
        XCTAssertEqual(scroll.scrollOffset.y, 140)
        XCTAssertTrue(row.accessibilityPerformPress())
        XCTAssertTrue(row.accessibilityPerformShowMenu())
        XCTAssertEqual(events, ["press", "menu"])
        XCTAssertEqual(offsets, [140, 140])

        view.usesAccessibilityRowProxy = { $0.style.id == "proxy" }
        XCTAssertEqual(row.accessibilityFrame(), visibleFrame.offsetBy(dx: 0, dy: 140))
        XCTAssertEqual(row.hitTestFrame(), .zero)
        let scrollAction = NSAccessibility.Action(rawValue: "AXScrollToVisible")
        XCTAssertTrue(row.responds(to: actionNamesSelector))
        XCTAssertTrue(row.responds(to: performActionSelector))
        XCTAssertEqual(row.accessibilityActionNames(), [.press, .showMenu, scrollAction])
        let close = try XCTUnwrap(row.accessibilityCustomActions()?.first)
        XCTAssertTrue(close.handler?() ?? false)
        XCTAssertEqual(events.last, "close")
        XCTAssertEqual(offsets.last, 140)

        XCTAssertTrue(row.accessibilityPerformPress())
        XCTAssertEqual(events.last, "press")
        XCTAssertEqual(offsets.last, 0)
        XCTAssertEqual(scroll.scrollOffset.y, 0)
        view.scroll(scroll, by: 140)
        row.accessibilityPerformAction(.showMenu)
        XCTAssertEqual(events.last, "menu")
        XCTAssertEqual(offsets.last, 0)

        view.scroll(scroll, by: 140)
        row.accessibilityPerformAction(scrollAction)
        XCTAssertEqual(scroll.scrollOffset.y, 0)
        XCTAssertEqual(events, ["press", "menu", "close", "press", "menu"])

        view.scroll(scroll, by: 10)
        XCTAssertEqual(row.accessibilityFrame().height, 30)
        XCTAssertEqual(row.hitTestFrame().height, 20)
        row.setAccessibilityFocused(true)
        XCTAssertEqual(scroll.scrollOffset.y, 10)
        XCTAssertTrue(row.accessibilityPerformPress())
        XCTAssertEqual(offsets.last, 10)
        XCTAssertEqual(scroll.scrollOffset.y, 10)
    }


    func testActionlessGroupRowProxyRevealsWithoutActivatingAndExposesChildrenOnlyWhenVisible() throws {
        let source = """
        state shown = true
        ScrollView {
            VStack(spacing: 0) {
                if shown {
                    HStack {
                        Rect().frame(width: 45, height: 28).accessibility("Accept", role: "button").onTap { emit("accept") }
                        Rect().frame(width: 45, height: 28).accessibility("Revoke", role: "button").onTap { emit("revoke") }
                    }.frame(width: 100, height: 32).id("proxy").accessibility("New login", role: "groupWithChildren", value: "Desktop")
                }
                Rect().frame(width: 100, height: 400)
            }
        }.frame(width: 100, height: 100).id("scroll")
        """
        let frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        let document = try LoomCompiler.compile(source, trust: .app)
        let view = LoomView(document: document, frame: frame, trust: .app)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = view
        view.updateNow()
        let ordinary = try XCTUnwrap(element(view, "New login") as? LoomAccessibilityElement)
        let scroll = try XCTUnwrap(view.element(id: "scroll"))
        var events: [String] = []
        view.onEmit = { name, _ in events.append(name) }
        let press = #selector(NSAccessibilityElement.accessibilityPerformPress)
        let showMenu = #selector(NSAccessibilityElement.accessibilityPerformShowMenu)
        XCTAssertEqual(ordinary.accessibilityChildren()?.count, 2)
        view.usesAccessibilityRowProxy = { $0.style.id == "proxy" }
        XCTAssertFalse(ordinary.isAccessibilitySelectorAllowed(press))
        XCTAssertFalse(ordinary.isAccessibilitySelectorAllowed(showMenu))

        let model = NSObject()
        view.accessibilityRowProxyPolicy = { ("proxy", true, model) }
        let visible = try XCTUnwrap(element(view, "New login") as? LoomAccessibilityElement)
        XCTAssertTrue(visible.isAccessibilitySelectorAllowed(press))
        XCTAssertTrue(visible.isAccessibilitySelectorAllowed(showMenu))
        view.scroll(scroll, by: 120)
        XCTAssertEqual(visible.accessibilityFrame(), CGRect(x: 0, y: 0, width: 100, height: 32))
        let detachedChildren = try XCTUnwrap(visible.accessibilityChildren() as? [NSAccessibilityElement])
        XCTAssertEqual(detachedChildren.map { $0.accessibilityFrame() }, Array(repeating: CGRect(x: 0, y: 0, width: 45, height: 28), count: 2))
        XCTAssertFalse(visible.accessibilityPerformPress())
        XCTAssertFalse(visible.accessibilityPerformShowMenu())
        visible.setAccessibilityFocused(true)
        XCTAssertEqual(scroll.scrollOffset.y, 120)
        XCTAssertTrue(visible.accessibilityActionNames().isEmpty)
        let row = try XCTUnwrap(element(view, "New login") as? LoomAccessibilityElement)
        XCTAssertFalse(row === visible)
        XCTAssertNil(row.accessibilityChildren())
        let expectedActions: [NSAccessibility.Action] = [.press, .showMenu, NSAccessibility.Action(rawValue: "AXScrollToVisible")]
        XCTAssertEqual(row.accessibilityActionNames(), expectedActions)
        XCTAssertFalse(row.accessibilityPerformPress())
        XCTAssertEqual(scroll.scrollOffset.y, 0)
        let revealed = try XCTUnwrap(element(view, "New login") as? LoomAccessibilityElement)
        XCTAssertFalse(revealed === row)
        XCTAssertNil(row.accessibilityChildren())
        XCTAssertEqual(row.accessibilityActionNames(), expectedActions)
        XCTAssertTrue(revealed.accessibilityActionNames().isEmpty)
        let children = try XCTUnwrap(revealed.accessibilityChildren() as? [NSAccessibilityElement])
        XCTAssertEqual(children.map { $0.accessibilityLabel() }, ["Accept", "Revoke"])

        view.scroll(scroll, by: 120)
        XCTAssertTrue(row.accessibilityPerformShowMenu())
        XCTAssertEqual(scroll.scrollOffset.y, 0)
        XCTAssertTrue(events.isEmpty)
        for child in children { XCTAssertTrue(child.accessibilityPerformPress()) }
        XCTAssertEqual(events, ["accept", "revoke"])

        view.runtime.set("shown", .bool(false))
        view.updateNow()
        XCTAssertFalse(row.isAccessibilitySelectorAllowed(press))
        XCTAssertFalse(row.accessibilityPerformPress())
        XCTAssertFalse(row.accessibilityPerformShowMenu())
        XCTAssertEqual(events, ["accept", "revoke"])
    }

    func testAccessibilityRowProxyRetainsOnlyDesignatedLazyRowBeyondViewport() throws {
        let source = """
        state rows = []
        ScrollView {
            List(spacing: 0) {
                for row in rows key row.id {
                    if row.proxy {
                        Rect().frame(width: 100, height: 30).id(row.id)
                            .accessibility("Review", role: "groupWithChildren", value: "Desktop")
                    } else {
                        Rect().frame(width: 100, height: 30).id(row.id).accessibility(role: "none")
                    }
                }
            }
        }.frame(width: 100, height: 100).id("scroll")
        """
        let frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        let document = try LoomCompiler.compile(source, trust: .app)
        let view = LoomView(document: document, frame: frame, trust: .app)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = view
        view.lazyMargin = 0.25
        view.usesAccessibilityRowProxy = { $0.style.id == "review" }
        let filler = (0..<40).map { Value.record(["id": .string("filler-" + String($0))]) }
        let review: Value = .record(["id": "review", "proxy": true])
        let all: Value = .list(filler + [review])
        view.runtime.set("rows", all)
        view.updateNow()
        XCTAssertNil(view.element(id: "review"))

        var includesReview = true
        var model: NSObject? = NSObject()
        view.accessibilityRowProxyPolicy = { ("review", includesReview, model) }
        view.runtime.set("rows", .list(filler + [review, .record(["id": "new-tail"])]))
        view.updateNow()
        let proxy = try XCTUnwrap(element(view, "Review") as? LoomAccessibilityElement)
        let scroll = try XCTUnwrap(view.element(id: "scroll"))
        XCTAssertFalse(proxy.accessibilityFrame().isEmpty)
        XCTAssertEqual(proxy.hitTestFrame(), .zero)
        XCTAssertNil(view.element(id: "filler-35"))
        includesReview = false
        XCTAssertNotNil(view.element(id: "review"))
        XCTAssertNil(element(view, "Review"))
        XCTAssertFalse(proxy.accessibilityFrame().isEmpty)
        XCTAssertFalse(proxy.accessibilityPerformPress())
        XCTAssertGreaterThan(scroll.scrollOffset.y, 1_100)
        XCTAssertNil(element(view, "Review"))
        includesReview = true
        let revealed = try XCTUnwrap(element(view, "Review") as? LoomAccessibilityElement)
        XCTAssertFalse(revealed === proxy)
        XCTAssertTrue(proxy.isVirtualRowProxy)
        XCTAssertNil(proxy.accessibilityChildren())
        XCTAssertFalse(revealed.isVirtualRowProxy)

        model = NSObject()
        XCTAssertEqual(proxy.accessibilityFrame(), .zero)
        XCTAssertFalse(proxy.accessibilityPerformPress())
        let replacement = try XCTUnwrap(element(view, "Review") as? LoomAccessibilityElement)
        XCTAssertFalse(replacement === proxy)
        view.trust = .untrusted
        XCTAssertEqual(replacement.accessibilityFrame(), .zero)
        XCTAssertFalse(replacement.accessibilityPerformPress())
        if let ordinary = element(view, "Review") as? LoomAccessibilityElement {
            XCTAssertFalse(ordinary.hasRowProxyModel)
            XCTAssertFalse(ordinary === replacement)
        }
        view.trust = .app
        model = nil
        view.runtime.set("rows", .list(filler))
        view.updateNow()
        XCTAssertNil(element(view, "Review"))
        XCTAssertFalse(replacement.accessibilityPerformPress())
    }

    func testOffscreenAccessibilityRowProxyRevealsNestedScrollOwners() throws {
        let source = """
        ScrollView {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(spacing: 0) {
                        Rect().frame(width: 100, height: 30).id("proxy").accessibility("Nested Row", role: "button")
                            .onAccessibilityPress { emit("press") }.onMenu { emit("menu") }
                        Rect().frame(width: 100, height: 400)
                    }
                }.frame(width: 100, height: 50).id("inner")
                Rect().frame(width: 100, height: 400)
            }
        }.frame(width: 100, height: 100).id("outer")
        """
        let frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        let document = try LoomCompiler.compile(source, trust: .app)
        let view = LoomView(document: document, frame: frame, trust: .app)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = view
        view.usesAccessibilityRowProxy = { $0.style.id == "proxy" }
        view.updateNow()
        let row = try XCTUnwrap(element(view, "Nested Row") as? LoomAccessibilityElement)
        let outer = try XCTUnwrap(view.element(id: "outer"))
        let inner = try XCTUnwrap(view.element(id: "inner"))
        var emitted: [String] = []
        view.onEmit = { name, _ in
            XCTAssertEqual(outer.scrollOffset.y, 0)
            XCTAssertEqual(inner.scrollOffset.y, 0)
            emitted.append(name)
        }
        view.scroll(outer, by: 140)
        XCTAssertEqual(row.hitTestFrame(), .zero)
        XCTAssertFalse(row.accessibilityFrame().isEmpty)
        XCTAssertTrue(row.accessibilityPerformPress())
        XCTAssertFalse(row.hitTestFrame().isEmpty)
        view.scroll(outer, by: 140)
        view.scroll(inner, by: 120)
        XCTAssertEqual(row.hitTestFrame(), .zero)
        XCTAssertTrue(row.accessibilityPerformShowMenu())
        XCTAssertFalse(row.hitTestFrame().isEmpty)
        view.scroll(outer, by: 140)
        view.scroll(inner, by: 120)
        row.setAccessibilityFocused(true)
        XCTAssertEqual(outer.scrollOffset.y, 0)
        XCTAssertEqual(inner.scrollOffset.y, 0)
        XCTAssertFalse(row.hitTestFrame().isEmpty)
        XCTAssertEqual(emitted, ["press", "menu"])
    }

    func testDetachedOrReplacedAccessibilityRowProxyCannotDispatch() throws {
        let source = """
        state shown = true
        ScrollView {
            VStack(spacing: 0) {
                if shown {
                    Rect().frame(width: 100, height: 30).id("proxy").accessibility("Proxy Row", role: "button")
                        .onAccessibilityPress { emit("press") }.onMenu { emit("menu") }
                        .accessibilityAction("Close") { emit("close") }
                }
                Rect().frame(width: 100, height: 400)
            }
        }.frame(width: 100, height: 100).id("scroll")
        """
        let frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        let document = try LoomCompiler.compile(source, trust: .app)
        let view = LoomView(document: document, frame: frame, trust: .app)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = view
        view.usesAccessibilityRowProxy = { $0.style.id == "proxy" }
        view.updateNow()
        let row = try XCTUnwrap(element(view, "Proxy Row") as? LoomAccessibilityElement)
        let retainedElement = try XCTUnwrap(view.element(id: "proxy"))
        let scroll = try XCTUnwrap(view.element(id: "scroll"))
        let close = try XCTUnwrap(row.accessibilityCustomActions()?.first)
        let scrollAction = NSAccessibility.Action(rawValue: "AXScrollToVisible")
        var actions: [String] = []
        view.onEmit = { name, _ in actions.append(name) }
        view.scroll(scroll, by: 140)
        XCTAssertTrue(row.accessibilityActionNames().contains(scrollAction))
        view.isHidden = true
        XCTAssertNotNil(view.window)
        XCTAssertEqual(row.accessibilityFrame(), .zero)
        XCTAssertFalse(row.accessibilityPerformPress())
        XCTAssertFalse(row.accessibilityPerformShowMenu())
        row.accessibilityPerformAction(scrollAction)
        XCTAssertEqual(scroll.scrollOffset.y, 140)
        XCTAssertTrue(actions.isEmpty)
        view.isHidden = false
        window.contentView = NSView(frame: frame)
        XCTAssertTrue(view.accessibilityChildren()?.isEmpty ?? false)
        XCTAssertTrue(row.accessibilityActionNames().isEmpty)
        XCTAssertEqual(row.accessibilityFrame(), .zero)
        row.accessibilityPerformAction(scrollAction)
        XCTAssertFalse(row.accessibilityPerformPress())
        XCTAssertFalse(row.accessibilityPerformShowMenu())
        XCTAssertFalse(close.handler?() ?? false)
        row.setAccessibilityFocused(true)
        XCTAssertEqual(scroll.scrollOffset.y, 140)
        XCTAssertTrue(actions.isEmpty)

        window.contentView = view
        view.runtime.set("shown", .bool(false))
        view.updateNow()
        view.runtime.set("shown", .bool(true))
        view.updateNow()
        let replacement = try XCTUnwrap(element(view, "Proxy Row"))
        XCTAssertFalse(retainedElement === view.element(id: "proxy"))
        XCTAssertFalse(row === replacement)
        XCTAssertFalse(row.accessibilityPerformPress())
        XCTAssertFalse(row.accessibilityPerformShowMenu())
        XCTAssertEqual(row.accessibilityFrame(), .zero)
        XCTAssertTrue(row.accessibilityActionNames().isEmpty)
        XCTAssertFalse(row.responds(to: NSSelectorFromString("accessibilityPerformAction:")))
        row.accessibilityPerformAction(scrollAction)
        XCTAssertEqual(scroll.scrollOffset.y, 140)
        XCTAssertTrue(actions.isEmpty)
        XCTAssertTrue(replacement.accessibilityPerformPress())
        XCTAssertEqual(actions, ["press"])
        XCTAssertEqual(scroll.scrollOffset.y, 0)
    }

    func testAccessibilityRowProxyStopsDispatchWhenItsRowHidesOrIsRemovedDuringReveal() throws {
        let source = """
        state hidden = false
        state shown = true
        ScrollView {
            VStack(spacing: 0) {
                if shown {
                    VStack(spacing: 0) {
                        Rect().frame(width: 100, height: 30).id("proxy").accessibility("Proxy Row", role: "button")
                            .onAccessibilityPress { emit("press") }.onMenu { emit("menu") }
                    }.hidden(hidden)
                }
                Rect().frame(width: 100, height: 400)
            }
        }.frame(width: 100, height: 100).id("scroll")
        """
        let frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        let document = try LoomCompiler.compile(source, trust: .app)
        for showMenu in [false, true] {
            let view = LoomView(document: document, frame: frame, trust: .app)
            let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            window.contentView = view
            view.usesAccessibilityRowProxy = { $0.style.id == "proxy" }
            view.updateNow()
            let row = try XCTUnwrap(element(view, "Proxy Row"))
            let scroll = try XCTUnwrap(view.element(id: "scroll"))
            view.scroll(scroll, by: 140)
            var actions: [String] = []
            view.onEmit = { name, _ in actions.append(name) }
            view.runtime.set("hidden", .bool(true))
            view.updateNow()
            XCTAssertNil(element(view, "Proxy Row"))
            XCTAssertEqual(row.accessibilityFrame(), .zero)
            XCTAssertFalse(row.accessibilityPerformPress())
            XCTAssertFalse(row.accessibilityPerformShowMenu())
            XCTAssertTrue(actions.isEmpty)
            XCTAssertEqual(scroll.scrollOffset.y, 140)

            view.runtime.set("hidden", .bool(false))
            view.updateNow()
            let liveRow = try XCTUnwrap(element(view, "Proxy Row"))
            view.onScroll = { [weak view] _ in
                view?.runtime.set("shown", .bool(false))
                view?.updateNow()
            }
            let handled = showMenu ? liveRow.accessibilityPerformShowMenu() : liveRow.accessibilityPerformPress()
            XCTAssertFalse(handled)
            XCTAssertNil(view.element(id: "proxy"))
            XCTAssertTrue(actions.isEmpty)
        }
    }

    func testOptedAccessibilityRowWithOneFullLinkRevealsBeforeDispatch() throws {
        let source = """
        ScrollView {
            VStack(spacing: 0) {
                Text("[Proxy Link](example)").markdown().frame(width: 100, height: 30)
                    .id("proxy").onLink { emit("link", url) }
                Rect().frame(width: 100, height: 400)
            }
        }.frame(width: 100, height: 100).id("scroll")
        """
        let frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        let document = try LoomCompiler.compile(source, trust: .app)
        let view = LoomView(document: document, frame: frame, trust: .app)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = view
        view.usesAccessibilityRowProxy = { $0.style.id == "proxy" }
        view.updateNow()
        let row = try XCTUnwrap(element(view, "Proxy Link"))
        let scroll = try XCTUnwrap(view.element(id: "scroll"))
        var offsets: [CGFloat] = []
        view.onEmit = { name, _ in
            XCTAssertEqual(name, "link")
            offsets.append(scroll.scrollOffset.y)
        }
        view.scroll(scroll, by: 140)
        XCTAssertEqual(scroll.scrollOffset.y, 140)
        XCTAssertTrue(row.accessibilityPerformPress())
        XCTAssertEqual(offsets, [0])
    }

    func testAXPressOverridesOnlyAccessibilityAndFallsBack() throws {
        let source = """
        VStack {
            Button { Text("Override") }.frame(width: 120, height: 30).id("override")
                .onTap { emit("tap") }.onAccessibilityPress { emit("press") }
            Button { Text("Fallback") }.onTap { emit("fallback") }
            Button { Text("Disabled") }.disabled(true).onAccessibilityPress { emit("disabled") }
            Rect().frame(width: 120, height: 30).accessibility("Accessibility Only")
                .onAccessibilityPress { emit("accessibilityOnly") }
        }
        """
        for trust in [LoomTrust.app, .untrusted] {
            let encoded = try LoomCompiler.compile(source, trust: trust).encoded()
            let document = try Document(data: encoded)
            let frame = NSRect(x: 0, y: 0, width: 180, height: 180)
            let view = LoomView(document: document, frame: frame, trust: trust)
            let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = view
            var actions: [String] = []
            view.onEmit = { name, _ in actions.append(name) }
            view.updateNow()

            let override = try XCTUnwrap(element(view, "Override"))
            let fallback = try XCTUnwrap(element(view, "Fallback"))
            let disabled = try XCTUnwrap(element(view, "Disabled"))
            XCTAssertTrue(override.isAccessibilitySelectorAllowed(#selector(NSAccessibilityProtocol.accessibilityPerformPress)))
            XCTAssertTrue(override.accessibilityPerformPress())
            XCTAssertTrue(fallback.accessibilityPerformPress())
            XCTAssertFalse(disabled.isAccessibilitySelectorAllowed(#selector(NSAccessibilityProtocol.accessibilityPerformPress)))
            XCTAssertFalse(disabled.accessibilityPerformPress())
            XCTAssertEqual(actions, [trust == .app ? "press" : "tap", "fallback"])

            if trust == .app {
                let custom = try XCTUnwrap(element(view, "Accessibility Only"))
                XCTAssertTrue(custom.accessibilityPerformPress())
                XCTAssertEqual(actions.last, "accessibilityOnly")
            } else {
                XCTAssertNil(element(view, "Accessibility Only"))
            }

            let button = try XCTUnwrap(view.element(id: "override"))
            let rect = view.rect(of: button)
            let point = view.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
            actions.removeAll()
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
                if type == .leftMouseDown { view.mouseDown(with: event) }
                else { view.mouseUp(with: event) }
            }
            XCTAssertEqual(actions, ["tap"])
            view.focus(button)
            let enter = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
                isARepeat: false, keyCode: 36))
            view.keyDown(with: enter)
            XCTAssertEqual(actions, ["tap", "tap"])
            withExtendedLifetime(window) {}
        }
    }

    func testAXPressOnLinkedTextKeepsInlineLinkActionsAndHonorsDisabled() throws {
        let source = """
        state disabled = false
        VStack {
            Text("[Linked](route)").markdown().disabled(disabled).onLink { emit("link", url) }
                .onAccessibilityPress { emit("press") }
            Text("[First](one) or [Second](two)").markdown().onLink { emit("link", url) }
                .onAccessibilityPress { emit("parent") }
            Text("[Fallback link](fallback)").markdown().onLink { emit("link", url) }
        }
        """
        let document = try Document(data: LoomCompiler.compile(source, trust: .app).encoded())
        let frame = NSRect(x: 0, y: 0, width: 240, height: 200)
        let view = LoomView(document: document, frame: frame, trust: .app)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        var actions: [String] = []
        view.onEmit = { name, args in actions.append(([name] + args.map(\.text)).joined(separator: " ")) }
        view.updateNow()

        let linked = try XCTUnwrap(element(view, "Linked"))
        let group = try XCTUnwrap(element(view, "First or Second"))
        let fallback = try XCTUnwrap(element(view, "Fallback link"))
        XCTAssertEqual(linked.accessibilityRole(), .button)
        XCTAssertEqual(fallback.accessibilityRole(), .link)
        XCTAssertTrue(linked.accessibilityPerformPress())
        XCTAssertTrue(group.accessibilityPerformPress())
        let inline = try XCTUnwrap(group.accessibilityChildren()?.compactMap { $0 as? NSAccessibilityElement }.last)
        XCTAssertEqual(inline.accessibilityRole(), .link)
        XCTAssertTrue(inline.accessibilityPerformPress())
        XCTAssertTrue(fallback.accessibilityPerformPress())
        XCTAssertEqual(actions, ["press", "parent", "link two", "link fallback"])

        view.runtime.set("disabled", .bool(true))
        view.updateNow()
        XCTAssertFalse(linked.isAccessibilitySelectorAllowed(#selector(NSAccessibilityProtocol.accessibilityPerformPress)))
        XCTAssertFalse(linked.accessibilityPerformPress())
        XCTAssertEqual(actions, ["press", "parent", "link two", "link fallback"])
        withExtendedLifetime(window) {}
    }

    func testAXSelectedUsesExplicitOptInSeparatelyFromAXValue() throws {
        let source = """
        state selected = false
        VStack {
            ZStack { Text("Story") }
                .accessibility("Story", role: "button", value: "1 minute, 2 seconds, 0 views", selected: selected)
                .onTap { emit("toggle") }
            Text("Other").selected(true).accessibility("Other", role: "button", value: "Unrelated")
        }
        """
        let document = try Document(data: LoomCompiler.compile(source).encoded())
        let frame = CGRect(x: 0, y: 0, width: 380, height: 100)
        let view = LoomView(document: document, frame: frame)
        let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        view.updateNow()

        let elements = try XCTUnwrap(view.accessibilityChildren() as? [NSAccessibilityElement])
        let tile = try XCTUnwrap(elements.first { $0.accessibilityLabel() == "Story" })
        let other = try XCTUnwrap(elements.first { $0.accessibilityLabel() == "Other" })
        XCTAssertEqual(tile.accessibilityRole(), .button)
        XCTAssertEqual(tile.accessibilityValue() as? String, "1 minute, 2 seconds, 0 views")
        XCTAssertFalse(tile.isAccessibilitySelected())
        XCTAssertFalse(other.isAccessibilitySelected())

        view.runtime.set("selected", .bool(true))
        view.updateNow()
        XCTAssertEqual(tile.accessibilityValue() as? String, "1 minute, 2 seconds, 0 views")
        XCTAssertTrue(tile.isAccessibilitySelected())
        XCTAssertFalse(other.isAccessibilitySelected())
        XCTAssertTrue(tile.accessibilityPerformPress())

        view.runtime.set("selected", .bool(false))
        view.updateNow()
        XCTAssertFalse(tile.isAccessibilitySelected())
        withExtendedLifetime(window) {}
    }

    func testUnclippedAXFrameOptInDoesNotChangeAccessibilityHitTesting() throws {
        let source = """
        state usesUnclippedFrame = true
        VStack(spacing: 0) {
            Button { Text("Default") }.frame(width: 120, height: 30).offsetX(-30).id("default")
            Button { Text("Full") }.frame(width: 120, height: 30).offsetX(-30).id("full")
                .accessibility(unclippedFrame: usesUnclippedFrame)
        }.fillWidth()
        """
        let doc = try Document(data: LoomCompiler.compile(source, trust: .app).encoded())
        let frame = NSRect(x: 0, y: 0, width: 150, height: 100)
        for trust in [LoomTrust.app, .untrusted] {
            let view = LoomView(document: doc, frame: frame, trust: trust)
            let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.contentView = view
            view.updateNow()

            let defaultNode = try XCTUnwrap(view.elements(where: { $0.style.id == "default" }, limit: 1).first)
            let fullNode = try XCTUnwrap(view.elements(where: { $0.style.id == "full" }, limit: 1).first)
            let defaultAX = try XCTUnwrap(element(view, "Default"))
            let fullAX = try XCTUnwrap(element(view, "Full"))
            let defaultFrame = view.rect(of: defaultNode)
            let fullFrame = view.rect(of: fullNode)
            XCTAssertLessThan(defaultFrame.minX, 0)
            XCTAssertLessThan(fullFrame.minX, 0)
            XCTAssertEqual(window.convertFromScreen(defaultAX.accessibilityFrame()), view.convert(defaultFrame.intersection(view.bounds), to: nil))
            let expectedFullFrame = trust == .app ? fullFrame : fullFrame.intersection(view.bounds)
            XCTAssertEqual(window.convertFromScreen(fullAX.accessibilityFrame()), view.convert(expectedFullFrame, to: nil))

            let excluded = window.convertPoint(toScreen: view.convert(NSPoint(x: fullFrame.minX + 1, y: fullFrame.midY), to: nil))
            XCTAssertTrue(view.accessibilityHitTest(excluded) as? LoomView === view)
            let included = window.convertPoint(toScreen: view.convert(NSPoint(x: fullFrame.midX, y: fullFrame.midY), to: nil))
            XCTAssertEqual((view.accessibilityHitTest(included) as? NSAccessibilityElement)?.accessibilityLabel(), "Full")

            view.runtime.set("usesUnclippedFrame", .bool(false))
            view.updateNow()
            XCTAssertEqual(window.convertFromScreen(fullAX.accessibilityFrame()), view.convert(fullFrame.intersection(view.bounds), to: nil))
            withExtendedLifetime(window) {}
        }
    }

    func testRowsReadLikeLegacyRows() throws {
        let (view, window) = try makeView()
        let summary = elements(view).map { "\($0.accessibilityRole()!.rawValue)|\($0.accessibilityLabel() ?? "")|\(String(describing: $0.accessibilityValue() ?? ""))" }
        XCTAssertEqual(summary, [
            "AXStaticText|GENERAL|GENERAL",
            "AXButton|General, Language|English",
            "AXCheckBox|Sounds|1",
            "AXCheckBox|Locked|0",
            "AXButton|Archive|On",
            "AXStaticText|MODE|MODE",
            "AXRadioButton|Mode, Language|0",
            "AXRadioButton|Other|1",
            "AXButton|Theme|Day",
            "AXButton|Spoken|Value",
            "AXLink|Learn more|",
            "AXGroup|Read this and that.|",
        ])
        XCTAssertEqual(element(view, "Archive")?.accessibilityHelp(), "Keep chats")
        XCTAssertEqual(element(view, "Locked")?.isAccessibilityEnabled(), false)
        XCTAssertEqual(element(view, "Sounds")?.isAccessibilityEnabled(), true)
        _ = window
    }

    func testScrollRowsCannotCaptureAccessibilityHitAboveTheirViewport() throws {
        let source = #"""
        state query = ""
        VStack(spacing: 0) {
            TokenField("Search", text: $query, tokens: [["id": 1, "title": "Alex"]]).id("search").fillWidth()
            ScrollView {
                VStack(spacing: 0) {
                    for index in [0, 1, 2, 3, 4, 5] key index {
                        Button { Text("Result \(index)") }.frame(height: 40).fillWidth().id("result:\(index)")
                    }
                }.fillWidth()
            }.fillWidth().grow()
        }.fillWidth().fillHeight()
        """#
        let document = try Document(data: LoomCompiler.compile(source).encoded())
        let view = LoomView(document: document, frame: NSRect(x: 0, y: 0, width: 320, height: 160))
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = view
        view.updateNow()

        let scroll = try XCTUnwrap(view.firstScroll())
        view.scroll(scroll, toOffset: 50, animated: false)
        view.updateNow()

        let search = try XCTUnwrap(view.elements(where: { $0.style.id == "search" }, limit: 1).first)
        let native = try XCTUnwrap(view.nativeView(for: search))
        let searchPoint = window.convertPoint(toScreen: view.convert(NSPoint(x: 100, y: 15), to: nil))
        let children = try XCTUnwrap(native.accessibilityChildren())
        XCTAssertEqual(children.count, 2)
        let token = try XCTUnwrap(children.first as? NSAccessibilityElement)
        XCTAssertEqual(token.accessibilityLabel(), "Alex")
        let input = try XCTUnwrap(children.last as? NSView)
        let hit = view.accessibilityHitTest(searchPoint) as? NSView
        XCTAssertTrue(hit === input)
        let tokenFrame = token.accessibilityFrame()
        let tokenPoint = NSPoint(x: tokenFrame.midX, y: tokenFrame.midY)
        XCTAssertEqual((view.accessibilityHitTest(tokenPoint) as? NSAccessibilityElement)?.accessibilityLabel(), "Alex")
        let rowPoint = window.convertPoint(toScreen: view.convert(NSPoint(x: 100, y: 50), to: nil))
        let row = try XCTUnwrap(view.accessibilityHitTest(rowPoint) as? NSAccessibilityElement)
        XCTAssertEqual(row.accessibilityLabel(), "Result 1")
        XCTAssertNotNil(element(view, "Result 0"))
    }

    func testClippedNativeFieldDoesNotCaptureAccessibilityHitAboveItsViewport() throws {
        let source = """
        state fixed = ""
        state scrolled = ""
        VStack(spacing: 0) {
            TokenField("Fixed input", text: $fixed).id("fixed").fillWidth()
            ScrollView {
                VStack(spacing: 0) {
                    Spacer().frame(height: 40)
                    TokenField("Scrolling input", text: $scrolled).id("scrolled").fillWidth()
                    Spacer().frame(height: 300)
                }.fillWidth()
            }.grow().fillWidth()
        }.fillWidth().fillHeight()
        """
        let document = try Document(data: LoomCompiler.compile(source).encoded())
        for follows in [false, true] {
            let view = LoomView(document: document, frame: CGRect(x: 0, y: 0, width: 320, height: 160))
            view.hostedViewsFollowScroll = follows
            let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.contentView = view
            view.updateNow()
            let scroll = try XCTUnwrap(view.firstScroll())
            view.scroll(scroll, toOffset: 60, animated: false)
            view.updateNow()

            let fixedElement = try XCTUnwrap(view.element(id: "fixed"))
            let scrolledElement = try XCTUnwrap(view.element(id: "scrolled"))
            let fixed = try XCTUnwrap(view.nativeView(for: fixedElement))
            let scrolled = try XCTUnwrap(view.nativeView(for: scrolledElement))
            let fixedInput = try XCTUnwrap(fixed.accessibilityChildren()?.last as? NSView)
            let scrolledInput = try XCTUnwrap(scrolled.accessibilityChildren()?.last as? NSView)
            let clippedPoint = CGPoint(x: 150, y: 16)
            XCTAssertTrue(view.rect(of: scrolledElement).contains(clippedPoint))
            XCTAssertFalse(view.rect(of: scroll).contains(clippedPoint))
            let overlap = window.convertPoint(toScreen: view.convert(clippedPoint, to: nil))
            XCTAssertTrue((view.accessibilityHitTest(overlap) as? NSView) === fixedInput)
            let viewport = window.convertToScreen(view.convert(view.rect(of: scroll), to: nil))
            let visible = scrolledInput.accessibilityFrame().intersection(viewport)
            XCTAssertFalse(visible.isEmpty)
            let visiblePoint = CGPoint(x: visible.midX, y: visible.midY)
            XCTAssertTrue((view.accessibilityHitTest(visiblePoint) as? NSView) === scrolledInput)
            let top = view.accessibilityChildren() ?? []
            XCTAssertEqual(top.compactMap { $0 as? NSView }, [fixed])
            let area = try XCTUnwrap(top.compactMap { $0 as? LoomAccessibilityElement }.first { $0.scrollArea })
            XCTAssertEqual(area.accessibilityChildren()?.compactMap { $0 as? NSView }, [scrolled])
        }
    }

    func testNestedHorizontalScrollClipsAccessibilityHits() throws {
        let source = #"""
        ScrollView {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    Button { Text("Outside") }.frame(width: 60, height: 40).id("outside")
                    ScrollView(.horizontal) {
                        for n in [0, 1, 2, 3, 4, 5] key n {
                            Button { Text("Tile \(n)") }.frame(width: 40, height: 40).id("tile:\(n)")
                        }
                    }.frame(width: 100, height: 40).id("horizontal")
                }.fillWidth()
                Spacer().frame(height: 180)
            }.fillWidth()
        }.fillWidth().fillHeight()
        """#
        let document = try Document(data: LoomCompiler.compile(source).encoded())
        let view = LoomView(document: document, frame: NSRect(x: 0, y: 0, width: 320, height: 160))
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = view
        view.updateNow()

        let horizontal = try XCTUnwrap(view.elements(where: { $0.style.id == "horizontal" }, limit: 1).first)
        view.scroll(horizontal, byX: 80)
        view.updateNow()
        let outsideButton = try XCTUnwrap(view.elements(where: { $0.style.id == "outside" }, limit: 1).first)
        let outsideFrame = view.rect(of: outsideButton)
        let outsidePoint = NSPoint(x: outsideFrame.midX, y: outsideFrame.midY)
        let clipped = try XCTUnwrap(view.elements(where: { $0.style.id == "tile:1" }, limit: 1).first)
        XCTAssertTrue(view.rect(of: clipped).contains(outsidePoint))
        let outside = window.convertPoint(toScreen: view.convert(outsidePoint, to: nil))
        XCTAssertEqual((view.accessibilityHitTest(outside) as? NSAccessibilityElement)?.accessibilityLabel(), "Outside")
        let scrollFrame = view.rect(of: horizontal)
        let inside = window.convertPoint(toScreen: view.convert(NSPoint(x: scrollFrame.minX + 10, y: scrollFrame.midY), to: nil))
        XCTAssertEqual((view.accessibilityHitTest(inside) as? NSAccessibilityElement)?.accessibilityLabel(), "Tile 2")
    }

    func testElementsKeepTheirIdentityAndFollowState() throws {
        let (view, window) = try makeView()
        let sounds = element(view, "Sounds")!
        var events: [(String, [Value])] = []
        view.onEmit = { events.append(($0, $1)) }
        XCTAssertTrue(sounds.accessibilityPerformPress())
        XCTAssertEqual(events.first?.0, "toggle")
        XCTAssertEqual(events.first?.1, [.string("sounds")])
        view.runtime.set("on", .bool(false))
        view.updateNow()
        XCTAssertTrue(element(view, "Sounds") === sounds)
        XCTAssertEqual(sounds.accessibilityValue() as? NSNumber, 0)
        view.runtime.set("picked", .int(0))
        view.updateNow()
        XCTAssertEqual(element(view, "Mode, Language")?.accessibilityValue() as? NSNumber, 1)
        XCTAssertEqual(element(view, "Other")?.accessibilityValue() as? NSNumber, 0)
        XCTAssertTrue(element(view, "Locked")!.accessibilityPerformPress())
        XCTAssertEqual(events.last?.0, "disabled")
        _ = window
    }

    func testLinksAndMenus() throws {
        let (view, window) = try makeView()
        var events: [(String, [Value])] = []
        view.onEmit = { events.append(($0, $1)) }
        XCTAssertTrue(element(view, "Learn more")!.accessibilityPerformPress())
        XCTAssertEqual(events.last?.0, "link")
        XCTAssertEqual(events.last?.1, [.string("https://telegram.org")])
        let text = element(view, "Read this and that.")!
        let links = (text.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityElement }
        XCTAssertEqual(links.map { $0.accessibilityLabel() }, ["this", "that"])
        XCTAssertTrue(links[1].accessibilityPerformPress())
        XCTAssertEqual(events.last?.1, [.string("b")])
        let language = element(view, "General, Language")!
        XCTAssertTrue(language.isAccessibilitySelectorAllowed(#selector(NSAccessibilityElement.accessibilityPerformShowMenu)))
        XCTAssertTrue(language.accessibilityPerformShowMenu())
        XCTAssertEqual(events.last?.0, "menu")
        XCTAssertEqual(events.last?.1, [.string("lang")])
        XCTAssertFalse(language.accessibilityFrame().isEmpty)
        _ = window
    }

    func testExplicitGroupExposesChildrenAndKeepsDefaultGroupCollapsed() throws {
        let source = """
        state showActions = true
        VStack {
            VStack {
                if showActions {
                    Button { Text("Create") }.frame(width: 120, height: 30).onTap { emit("create") }.id("create")
                }
            }.frame(width: 200, height: 60).accessibility("Empty forum", role: "groupWithChildren")
            VStack {
                Button { Text("Unexposed") }.frame(width: 120, height: 30)
            }.frame(width: 200, height: 60).accessibility("Ordinary group", role: "group")
        }
        """
        let document = try Document(data: LoomCompiler.compile(source).encoded())
        let frame = CGRect(x: 0, y: 0, width: 300, height: 200)
        let view = LoomView(document: document, frame: frame)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.contentView = nil }

        var events: [String] = []
        view.onEmit = { name, _ in events.append(name) }
        view.updateNow()

        let groups = elements(view)
        XCTAssertEqual(groups.map { $0.accessibilityRole() }, [.group, .group])
        let nested = try XCTUnwrap(groups.first)
        let ordinary = try XCTUnwrap(groups.last)
        XCTAssertTrue((ordinary.accessibilityChildren() ?? []).isEmpty)
        let children = try XCTUnwrap(nested.accessibilityChildren() as? [NSAccessibilityElement])
        XCTAssertEqual(children.map { $0.accessibilityLabel() }, ["Create"])
        let action = try XCTUnwrap(children.first)
        XCTAssertEqual(action.accessibilityRole(), .button)
        XCTAssertTrue((action.accessibilityParent() as AnyObject?) === nested)
        let box = action.accessibilityFrame()
        let point = CGPoint(x: box.midX, y: box.midY)
        XCTAssertTrue((view.accessibilityHitTest(point) as AnyObject?) === action)
        XCTAssertTrue(action.accessibilityPerformPress())
        XCTAssertEqual(events, ["create"])

        view.runtime.set("showActions", .bool(false))
        view.updateNow()
        XCTAssertTrue((nested.accessibilityChildren() ?? []).isEmpty)
    }

    func testButtonWithChildrenExposesValueOnlyActionAndPreservesButtonDefault() throws {
        let source = """
        state showZone = true
        VStack {
            ZStack(alignment: .topLeading) {
                Text("Decorative summary").accessibility(role: "none")
                if showZone {
                    ZStack {
                        Text("my time").accessibility(role: "none")
                    }.frame(width: 64, height: 20).margin(leading: 120, top: 36)
                        .accessibility(role: "staticTextValue", value: "my time")
                        .onTap { emit("timezone") }
                }
            }.frame(width: 200, height: 60).accessibility("business hours", role: "buttonWithChildren", value: "Open")
                .onTap { emit("disclosure") }
            VStack {
                Button { Text("Unexposed") }.frame(width: 120, height: 30)
            }.frame(width: 200, height: 60).accessibility("Ordinary button", role: "button")
        }
        """
        let document = try Document(data: LoomCompiler.compile(source).encoded())
        let frame = CGRect(x: 0, y: 0, width: 300, height: 200)
        for scale: CGFloat in [1, 2] {
            let view = LoomView(document: document, frame: frame)
            let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = view
            defer { window.contentView = nil }
            view.setDeveloperRasterScale(scale)
            view.updateNow()

            var events: [String] = []
            view.onEmit = { name, _ in events.append(name) }
            let buttons = elements(view)
            XCTAssertEqual(buttons.map { $0.accessibilityRole() }, [.button, .button])
            let hours = try XCTUnwrap(buttons.first)
            XCTAssertEqual(hours.accessibilityLabel(), "business hours")
            XCTAssertEqual(hours.accessibilityValue() as? String, "Open")
            let ordinary = try XCTUnwrap(buttons.last)
            XCTAssertTrue((ordinary.accessibilityChildren() ?? []).isEmpty)

            let children = try XCTUnwrap(hours.accessibilityChildren() as? [NSAccessibilityElement])
            XCTAssertEqual(children.count, 1)
            let timezone = try XCTUnwrap(children.first)
            XCTAssertEqual(timezone.accessibilityRole(), .staticText)
            XCTAssertNil(timezone.accessibilityLabel())
            XCTAssertEqual(timezone.accessibilityValue() as? String, "my time")
            XCTAssertTrue((timezone.accessibilityParent() as AnyObject?) === hours)
            XCTAssertTrue(timezone.isAccessibilitySelectorAllowed(#selector(NSAccessibilityElement.accessibilityPerformPress)))
            let rect = timezone.accessibilityFrame()
            let point = CGPoint(x: rect.midX, y: rect.midY)
            XCTAssertTrue((view.accessibilityHitTest(point) as AnyObject?) === timezone)
            XCTAssertTrue(timezone.accessibilityPerformPress())
            XCTAssertTrue(hours.accessibilityPerformPress())
            XCTAssertEqual(events, ["timezone", "disclosure"])

            view.runtime.set("showZone", .bool(false))
            view.updateNow()
            XCTAssertTrue((hours.accessibilityChildren() ?? []).isEmpty)
        }
    }

    func testNothingIsBuiltUntilAsked() throws {
        let (view, window) = try makeView()
        XCTAssertTrue(view.accessibilityElements.isEmpty)
        _ = elements(view)
        XCTAssertFalse(view.accessibilityElements.isEmpty)
        _ = window
    }
}
