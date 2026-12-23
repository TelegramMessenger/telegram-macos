import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@_spi(LoomTools) @testable import LoomUI
@testable import LoomTools
import LoomTelegram

final class AccessibilityTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.contentView = nil; $0.close() }
        windows = []
        super.tearDown()
    }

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

    private func mount(
        _ src: String,
        size: CGSize = CGSize(width: 100, height: 100),
        prelude: String? = nil,
        trust: LoomTrust = .app,
        style: NSWindow.StyleMask = [.borderless],
        proxyId: String? = nil,
        update: Bool = true
    ) throws -> (LoomView, NSWindow) {
        let doc = try Document(data: LoomCompiler.compile(src, prelude: prelude, trust: trust).encoded())
        let view = LoomView(document: doc, frame: NSRect(origin: .zero, size: size), trust: trust)
        let window = NSWindow(contentRect: view.frame, styleMask: style, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        if let proxyId { view.usesAccessibilityRowProxy = { $0.style.id == proxyId } }
        if update { view.updateNow() }
        return (view, window)
    }

    private func elements(_ view: LoomView) -> [NSAccessibilityElement] {
        view.accessibilityChildrenThroughScrollAreas().compactMap { $0 as? NSAccessibilityElement }
    }

    private func element(_ view: LoomView, _ label: String) -> NSAccessibilityElement? {
        elements(view).first { $0.accessibilityLabel() == label }
    }

    func testOffscreenAccessibilityRowProxyPreservesFrameAndActionReveal() throws {
        let (view, _) = try mount("""
        ScrollView {
            VStack(spacing: 0) {
                Rect().frame(width: 100, height: 30).id("proxy").accessibility("Proxy Row", role: "button")
                    .onAccessibilityPress { emit("press") }.onMenu { emit("menu") }
                    .accessibilityAction("Close") { emit("close") }
                Rect().frame(width: 100, height: 400)
            }
        }.frame(width: 100, height: 100).id("scroll")
        """)
        let scroll = try XCTUnwrap(view.element(id: "scroll"))
        let row = try XCTUnwrap(element(view, "Proxy Row") as? LoomAccessibilityElement)
        var events: [String] = []
        var offsets: [CGFloat] = []
        view.onEmit = { name, _ in events.append(name); offsets.append(scroll.scrollOffset.y) }
        let visibleFrame = row.accessibilityFrame()
        XCTAssertEqual(visibleFrame.size, CGSize(width: 100, height: 30))

        let actionNamesSel = NSSelectorFromString("accessibilityActionNames")
        let performActionSel = NSSelectorFromString("accessibilityPerformAction:")
        let scrollAction = NSAccessibility.Action(rawValue: "AXScrollToVisible")
        view.scroll(scroll, by: 140)
        XCTAssertEqual(row.accessibilityFrame(), .zero)
        XCTAssertFalse(row.responds(to: actionNamesSel))
        XCTAssertFalse(row.responds(to: performActionSel))
        XCTAssertTrue(row.accessibilityActionNames().isEmpty)
        row.accessibilityPerformAction(scrollAction)
        XCTAssertEqual(scroll.scrollOffset.y, 140)
        XCTAssertTrue(row.accessibilityPerformPress())
        XCTAssertTrue(row.accessibilityPerformShowMenu())
        XCTAssertEqual(events, ["press", "menu"])
        XCTAssertEqual(offsets, [140, 140])

        view.usesAccessibilityRowProxy = { $0.style.id == "proxy" }
        XCTAssertEqual(row.accessibilityFrame(), visibleFrame.offsetBy(dx: 0, dy: 140))
        XCTAssertEqual(row.hitTestFrame(), .zero)
        XCTAssertTrue(row.responds(to: actionNamesSel))
        XCTAssertTrue(row.responds(to: performActionSel))
        XCTAssertEqual(row.accessibilityActionNames(), [.press, .showMenu, scrollAction])
        XCTAssertTrue(try XCTUnwrap(row.accessibilityCustomActions()?.first).handler?() ?? false)
        XCTAssertTrue((events.last, offsets.last) == ("close", 140))

        XCTAssertTrue(row.accessibilityPerformPress())
        XCTAssertTrue((events.last, offsets.last, scroll.scrollOffset.y) == ("press", 0, 0))
        view.scroll(scroll, by: 140)
        row.accessibilityPerformAction(.showMenu)
        XCTAssertTrue((events.last, offsets.last, scroll.scrollOffset.y) == ("menu", 0, 0))

        view.scroll(scroll, by: 140)
        row.accessibilityPerformAction(scrollAction)
        XCTAssertEqual(scroll.scrollOffset.y, 0)
        XCTAssertEqual(events, ["press", "menu", "close", "press", "menu"])

        view.scroll(scroll, by: 10)
        XCTAssertTrue((row.accessibilityFrame().height, row.hitTestFrame().height) == (30, 20))
        row.setAccessibilityFocused(true)
        XCTAssertEqual(scroll.scrollOffset.y, 10)
        XCTAssertTrue(row.accessibilityPerformPress())
        XCTAssertTrue((offsets.last, scroll.scrollOffset.y) == (10, 10))
    }

    func testActionlessGroupRowProxyRevealsWithoutActivatingAndExposesChildrenOnlyWhenVisible() throws {
        let (view, _) = try mount("""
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
        """)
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
        XCTAssertEqual((visible.accessibilityChildren() as? [NSAccessibilityElement])?.map { $0.accessibilityFrame() }, Array(repeating: CGRect(x: 0, y: 0, width: 45, height: 28), count: 2))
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
        let (view, _) = try mount("""
        state rows = []
        ScrollView {
            List(spacing: 0) {
                for row in rows key row.id {
                    if row.proxy { Rect().frame(width: 100, height: 30).id(row.id).accessibility("Review", role: "groupWithChildren", value: "Desktop") }
                    else { Rect().frame(width: 100, height: 30).id(row.id).accessibility(role: "none") }
                }
            }
        }.frame(width: 100, height: 100).id("scroll")
        """, proxyId: "review", update: false)
        view.lazyMargin = 0.25
        let filler = (0..<40).map { Value.record(["id": .string("filler-\($0)")]) }
        let review: Value = .record(["id": "review", "proxy": true])
        view.runtime.set("rows", .list(filler + [review]))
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
        XCTAssertFalse(proxy.accessibilityPerformPress())
        XCTAssertGreaterThan(scroll.scrollOffset.y, 1_100)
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

    func testAccessibilityRowProxyNestedScrollDetachHideAndLinkReveal() throws {
        let (nested, _) = try mount("""
        ScrollView {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(spacing: 0) {
                        Rect().frame(width: 100, height: 30).id("proxy").accessibility("Nested Row", role: "button").onAccessibilityPress { emit("press") }.onMenu { emit("menu") }
                        Rect().frame(width: 100, height: 400)
                    }
                }.frame(width: 100, height: 50).id("inner")
                Rect().frame(width: 100, height: 400)
            }
        }.frame(width: 100, height: 100).id("outer")
        """, proxyId: "proxy")
        let nestedRow = try XCTUnwrap(element(nested, "Nested Row") as? LoomAccessibilityElement)
        let outer = try XCTUnwrap(nested.element(id: "outer"))
        let inner = try XCTUnwrap(nested.element(id: "inner"))
        var emitted: [String] = []
        nested.onEmit = { name, _ in XCTAssertTrue((outer.scrollOffset.y, inner.scrollOffset.y) == (0, 0)); emitted.append(name) }
        nested.scroll(outer, by: 140)
        XCTAssertEqual(nestedRow.hitTestFrame(), .zero)
        XCTAssertTrue(nestedRow.accessibilityPerformPress())
        nested.scroll(outer, by: 140); nested.scroll(inner, by: 120)
        XCTAssertTrue(nestedRow.accessibilityPerformShowMenu())
        nested.scroll(outer, by: 140); nested.scroll(inner, by: 120)
        nestedRow.setAccessibilityFocused(true)
        XCTAssertTrue((outer.scrollOffset.y, inner.scrollOffset.y) == (0, 0))
        XCTAssertEqual(emitted, ["press", "menu"])

        let (detached, window) = try mount("""
        state shown = true
        ScrollView {
            VStack(spacing: 0) {
                if shown {
                    Rect().frame(width: 100, height: 30).id("proxy").accessibility("Proxy Row", role: "button")
                        .onAccessibilityPress { emit("press") }.onMenu { emit("menu") }.accessibilityAction("Close") { emit("close") }
                }
                Rect().frame(width: 100, height: 400)
            }
        }.frame(width: 100, height: 100).id("scroll")
        """, proxyId: "proxy")
        let row = try XCTUnwrap(element(detached, "Proxy Row") as? LoomAccessibilityElement)
        let retained = try XCTUnwrap(detached.element(id: "proxy"))
        let scroll = try XCTUnwrap(detached.element(id: "scroll"))
        let close = try XCTUnwrap(row.accessibilityCustomActions()?.first)
        let scrollAction = NSAccessibility.Action(rawValue: "AXScrollToVisible")
        var actions: [String] = []
        detached.onEmit = { name, _ in actions.append(name) }
        detached.scroll(scroll, by: 140)
        XCTAssertTrue(row.accessibilityActionNames().contains(scrollAction))
        detached.isHidden = true
        XCTAssertEqual(row.accessibilityFrame(), .zero)
        XCTAssertFalse(row.accessibilityPerformPress())
        XCTAssertFalse(row.accessibilityPerformShowMenu())
        row.accessibilityPerformAction(scrollAction)
        XCTAssertEqual(scroll.scrollOffset.y, 140)
        detached.isHidden = false
        window.contentView = NSView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        XCTAssertTrue(detached.accessibilityChildren()?.isEmpty ?? false)
        XCTAssertTrue(row.accessibilityActionNames().isEmpty)
        XCTAssertFalse(row.accessibilityPerformPress())
        XCTAssertFalse(close.handler?() ?? false)
        row.setAccessibilityFocused(true)
        XCTAssertTrue(actions.isEmpty)
        window.contentView = detached
        detached.runtime.set("shown", .bool(false)); detached.updateNow()
        detached.runtime.set("shown", .bool(true)); detached.updateNow()
        let replacement = try XCTUnwrap(element(detached, "Proxy Row"))
        XCTAssertFalse(retained === detached.element(id: "proxy"))
        XCTAssertFalse(row === replacement)
        XCTAssertFalse(row.accessibilityPerformPress())
        XCTAssertTrue(replacement.accessibilityPerformPress())
        XCTAssertEqual(actions, ["press"])

        let hideSrc = """
        state hidden = false
        state shown = true
        ScrollView {
            VStack(spacing: 0) {
                if shown { VStack(spacing: 0) { Rect().frame(width: 100, height: 30).id("proxy").accessibility("Proxy Row", role: "button").onAccessibilityPress { emit("press") }.onMenu { emit("menu") } }.hidden(hidden) }
                Rect().frame(width: 100, height: 400)
            }
        }.frame(width: 100, height: 100).id("scroll")
        """
        for showMenu in [false, true] {
            let (v, _) = try mount(hideSrc, proxyId: "proxy")
            let r = try XCTUnwrap(element(v, "Proxy Row"))
            let s = try XCTUnwrap(v.element(id: "scroll"))
            v.scroll(s, by: 140)
            var got: [String] = []
            v.onEmit = { name, _ in got.append(name) }
            v.runtime.set("hidden", .bool(true)); v.updateNow()
            XCTAssertNil(element(v, "Proxy Row"))
            XCTAssertFalse(r.accessibilityPerformPress())
            v.runtime.set("hidden", .bool(false)); v.updateNow()
            let live = try XCTUnwrap(element(v, "Proxy Row"))
            v.onScroll = { [weak v] _ in v?.runtime.set("shown", .bool(false)); v?.updateNow() }
            XCTAssertFalse(showMenu ? live.accessibilityPerformShowMenu() : live.accessibilityPerformPress())
            XCTAssertNil(v.element(id: "proxy"))
            XCTAssertTrue(got.isEmpty)
        }

        let (linkView, _) = try mount("""
        ScrollView {
            VStack(spacing: 0) {
                Text("[Proxy Link](example)").markdown().frame(width: 100, height: 30).id("proxy").onLink { emit("link", url) }
                Rect().frame(width: 100, height: 400)
            }
        }.frame(width: 100, height: 100).id("scroll")
        """, proxyId: "proxy")
        let linkRow = try XCTUnwrap(element(linkView, "Proxy Link"))
        let linkScroll = try XCTUnwrap(linkView.element(id: "scroll"))
        var linkOffsets: [CGFloat] = []
        linkView.onEmit = { name, _ in XCTAssertEqual(name, "link"); linkOffsets.append(linkScroll.scrollOffset.y) }
        linkView.scroll(linkScroll, by: 140)
        XCTAssertTrue(linkRow.accessibilityPerformPress())
        XCTAssertEqual(linkOffsets, [0])
    }

    func testAXPressSelectedAndUnclippedFrameRespectTrustAndDisabled() throws {
        let pressSrc = """
        VStack {
            Button { Text("Override") }.frame(width: 120, height: 30).id("override").onTap { emit("tap") }.onAccessibilityPress { emit("press") }
            Button { Text("Fallback") }.onTap { emit("fallback") }
            Button { Text("Disabled") }.disabled(true).onAccessibilityPress { emit("disabled") }
            Rect().frame(width: 120, height: 30).accessibility("Accessibility Only").onAccessibilityPress { emit("accessibilityOnly") }
        }
        """
        for trust in [LoomTrust.app, .untrusted] {
            let (view, window) = try mount(pressSrc, size: CGSize(width: 180, height: 180), trust: trust)
            var actions: [String] = []
            view.onEmit = { name, _ in actions.append(name) }
            let override = try XCTUnwrap(element(view, "Override"))
            let fallback = try XCTUnwrap(element(view, "Fallback"))
            let disabled = try XCTUnwrap(element(view, "Disabled"))
            XCTAssertTrue(override.accessibilityPerformPress())
            XCTAssertTrue(fallback.accessibilityPerformPress())
            XCTAssertFalse(disabled.isAccessibilitySelectorAllowed(#selector(NSAccessibilityProtocol.accessibilityPerformPress)))
            XCTAssertFalse(disabled.accessibilityPerformPress())
            XCTAssertEqual(actions, [trust == .app ? "press" : "tap", "fallback"])
            if trust == .app {
                XCTAssertTrue(try XCTUnwrap(element(view, "Accessibility Only")).accessibilityPerformPress())
                XCTAssertEqual(actions.last, "accessibilityOnly")
            } else {
                XCTAssertFalse(try XCTUnwrap(element(view, "Accessibility Only")).accessibilityPerformPress())
                XCTAssertEqual(actions.last, "fallback")
            }
            let button = try XCTUnwrap(view.element(id: "override"))
            let rect = view.rect(of: button)
            let point = view.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
            actions.removeAll()
            view.mouseDown(with: try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)))
            view.mouseUp(with: try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseUp, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)))
            view.focus(button)
            view.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)))
            XCTAssertEqual(actions, ["tap", "tap"])
        }

        let (linkView, _) = try mount("""
        state disabled = false
        VStack {
            Text("[Linked](route)").markdown().disabled(disabled).onLink { emit("link", url) }.onAccessibilityPress { emit("press") }
            Text("[First](one) or [Second](two)").markdown().onLink { emit("link", url) }.onAccessibilityPress { emit("parent") }
            Text("[Fallback link](fallback)").markdown().onLink { emit("link", url) }
        }
        """, size: CGSize(width: 240, height: 200))
        var linkActions: [String] = []
        linkView.onEmit = { name, args in linkActions.append(([name] + args.map(\.text)).joined(separator: " ")) }
        let linked = try XCTUnwrap(element(linkView, "Linked"))
        let group = try XCTUnwrap(element(linkView, "First or Second"))
        let fb = try XCTUnwrap(element(linkView, "Fallback link"))
        XCTAssertTrue((linked.accessibilityRole(), fb.accessibilityRole()) == (.button, .link))
        XCTAssertTrue(linked.accessibilityPerformPress())
        XCTAssertTrue(group.accessibilityPerformPress())
        XCTAssertTrue(try XCTUnwrap(group.accessibilityChildren()?.compactMap { $0 as? NSAccessibilityElement }.last).accessibilityPerformPress())
        XCTAssertTrue(fb.accessibilityPerformPress())
        XCTAssertEqual(linkActions, ["press", "parent", "link two", "link fallback"])
        linkView.runtime.set("disabled", .bool(true)); linkView.updateNow()
        XCTAssertFalse(linked.accessibilityPerformPress())

        let (selView, _) = try mount("""
        state selected = false
        VStack {
            ZStack { Text("Story") }.accessibility("Story", role: "button", value: "1m", selected: selected).onTap { emit("toggle") }
            Text("Other").selected(true).accessibility("Other", role: "button", value: "Unrelated")
        }
        """, size: CGSize(width: 380, height: 100), style: [.titled])
        let tile = try XCTUnwrap(element(selView, "Story"))
        let other = try XCTUnwrap(element(selView, "Other"))
        XCTAssertFalse(tile.isAccessibilitySelected())
        XCTAssertFalse(other.isAccessibilitySelected())
        selView.runtime.set("selected", .bool(true)); selView.updateNow()
        XCTAssertEqual(tile.accessibilityValue() as? String, "1m")
        XCTAssertTrue(tile.isAccessibilitySelected())
        XCTAssertFalse(other.isAccessibilitySelected())
        selView.runtime.set("selected", .bool(false)); selView.updateNow()
        XCTAssertFalse(tile.isAccessibilitySelected())

        let unclippedSrc = """
        state usesUnclippedFrame = true
        VStack(spacing: 0) {
            Button { Text("Default") }.frame(width: 120, height: 30).offsetX(-30).id("default")
            Button { Text("Full") }.frame(width: 120, height: 30).offsetX(-30).id("full").accessibility(unclippedFrame: usesUnclippedFrame)
        }.fillWidth()
        """
        for trust in [LoomTrust.app, .untrusted] {
            let (view, window) = try mount(unclippedSrc, size: CGSize(width: 150, height: 100), trust: trust)
            let defNode = try XCTUnwrap(view.element(id: "default"))
            let fullNode = try XCTUnwrap(view.element(id: "full"))
            let defAX = try XCTUnwrap(element(view, "Default"))
            let fullAX = try XCTUnwrap(element(view, "Full"))
            let fullFrame = view.rect(of: fullNode)
            XCTAssertEqual(window.convertFromScreen(defAX.accessibilityFrame()), view.convert(view.rect(of: defNode).intersection(view.bounds), to: nil))
            XCTAssertEqual(window.convertFromScreen(fullAX.accessibilityFrame()), view.convert(trust == .app ? fullFrame : fullFrame.intersection(view.bounds), to: nil))
            let excluded = window.convertPoint(toScreen: view.convert(NSPoint(x: fullFrame.minX + 1, y: fullFrame.midY), to: nil))
            XCTAssertTrue(view.accessibilityHitTest(excluded) as? LoomView === view)
            let included = window.convertPoint(toScreen: view.convert(NSPoint(x: fullFrame.midX, y: fullFrame.midY), to: nil))
            XCTAssertEqual((view.accessibilityHitTest(included) as? NSAccessibilityElement)?.accessibilityLabel(), "Full")
            view.runtime.set("usesUnclippedFrame", .bool(false)); view.updateNow()
            XCTAssertEqual(window.convertFromScreen(fullAX.accessibilityFrame()), view.convert(fullFrame.intersection(view.bounds), to: nil))
        }
    }

    func testRowsIdentityLinksMenusAndLazyConstruction() throws {
        let (view, _) = try mount(source, size: CGSize(width: 400, height: 900), prelude: LoomPrelude.telegram, style: [.titled])
        XCTAssertTrue(view.accessibilityElements.isEmpty)
        let summary = elements(view).map { "\($0.accessibilityRole()!.rawValue)|\($0.accessibilityLabel() ?? "")|\(String(describing: $0.accessibilityValue() ?? ""))" }
        XCTAssertEqual(summary, [
            "AXStaticText|GENERAL|GENERAL", "AXButton|General, Language|English", "AXCheckBox|Sounds|1", "AXCheckBox|Locked|0",
            "AXButton|Archive|On", "AXStaticText|MODE|MODE", "AXRadioButton|Mode, Language|0", "AXRadioButton|Other|1",
            "AXButton|Theme|Day", "AXButton|Spoken|Value", "AXLink|Learn more|", "AXGroup|Read this and that.|",
        ])
        XCTAssertEqual(element(view, "Archive")?.accessibilityHelp(), "Keep chats")
        XCTAssertEqual(element(view, "Locked")?.isAccessibilityEnabled(), false)
        XCTAssertEqual(element(view, "Sounds")?.isAccessibilityEnabled(), true)

        let sounds = try XCTUnwrap(element(view, "Sounds"))
        var events: [(String, [Value])] = []
        view.onEmit = { events.append(($0, $1)) }
        XCTAssertTrue(sounds.accessibilityPerformPress())
        XCTAssertEqual(events.first?.0, "toggle")
        XCTAssertEqual(events.first?.1, [.string("sounds")])
        view.runtime.set("on", .bool(false)); view.updateNow()
        XCTAssertTrue(element(view, "Sounds") === sounds)
        XCTAssertEqual(sounds.accessibilityValue() as? NSNumber, 0)
        view.runtime.set("picked", .int(0)); view.updateNow()
        XCTAssertEqual(element(view, "Mode, Language")?.accessibilityValue() as? NSNumber, 1)
        XCTAssertTrue(element(view, "Locked")!.accessibilityPerformPress())
        XCTAssertEqual(events.last?.0, "disabled")

        XCTAssertTrue(element(view, "Learn more")!.accessibilityPerformPress())
        XCTAssertEqual(events.last?.1, [.string("https://telegram.org")])
        let links = (element(view, "Read this and that.")!.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityElement }
        XCTAssertEqual(links.map { $0.accessibilityLabel() }, ["this", "that"])
        XCTAssertTrue(links[1].accessibilityPerformPress())
        XCTAssertEqual(events.last?.1, [.string("b")])
        let lang = element(view, "General, Language")!
        XCTAssertTrue(lang.accessibilityPerformShowMenu())
        XCTAssertEqual(events.last?.0, "menu")
        XCTAssertEqual(events.last?.1, [.string("lang")])
        XCTAssertFalse(lang.accessibilityFrame().isEmpty)
    }

    func testScrollClippingAndNestedGroupButtonChildren() throws {
        let (v1, w1) = try mount(#"""
        state query = ""
        VStack(spacing: 0) {
            TokenField("Search", text: $query, tokens: [["id": 1, "title": "Alex"]]).id("search").fillWidth()
            ScrollView {
                VStack(spacing: 0) {
                    for index in [0, 1, 2, 3, 4, 5] key index { Button { Text("Result \(index)") }.frame(height: 40).fillWidth().id("result:\(index)") }
                }.fillWidth()
            }.fillWidth().grow()
        }.fillWidth().fillHeight()
        """#, size: CGSize(width: 320, height: 160))
        v1.scroll(try XCTUnwrap(v1.firstScroll()), toOffset: 50, animated: false); v1.updateNow()
        let search = try XCTUnwrap(v1.element(id: "search"))
        let input = try XCTUnwrap(v1.nativeView(for: search))
        let searchPt = w1.convertPoint(toScreen: v1.convert(NSPoint(x: 100, y: 15), to: nil))
        XCTAssertTrue(v1.accessibilityHitTest(searchPt) as AnyObject === input)
        let tokFrame = w1.convertToScreen(v1.convert(try XCTUnwrap(v1.tokenRect(search, token: 1)), to: nil))
        XCTAssertEqual((v1.accessibilityHitTest(NSPoint(x: tokFrame.midX, y: tokFrame.midY)) as? NSAccessibilityElement)?.accessibilityLabel(), "Alex")
        let rowPt = w1.convertPoint(toScreen: v1.convert(NSPoint(x: 100, y: 50), to: nil))
        XCTAssertEqual((v1.accessibilityHitTest(rowPt) as? NSAccessibilityElement)?.accessibilityLabel(), "Result 1")

        let clipNativeSrc = """
        state fixed = ""
        state scrolled = ""
        VStack(spacing: 0) {
            TokenField("Fixed input", text: $fixed).id("fixed").fillWidth()
            ScrollView { VStack(spacing: 0) { Spacer().frame(height: 40); TokenField("Scrolling input", text: $scrolled).id("scrolled").fillWidth(); Spacer().frame(height: 300) }.fillWidth() }.grow().fillWidth()
        }.fillWidth().fillHeight()
        """
        for follows in [false, true] {
            let (v, w) = try mount(clipNativeSrc, size: CGSize(width: 320, height: 160), update: false)
            v.hostedViewsFollowScroll = follows; v.updateNow()
            let scroll = try XCTUnwrap(v.firstScroll())
            v.scroll(scroll, toOffset: 60, animated: false); v.updateNow()
            let fixed = try XCTUnwrap(v.nativeView(for: try XCTUnwrap(v.element(id: "fixed"))))
            let scrolled = try XCTUnwrap(v.nativeView(for: try XCTUnwrap(v.element(id: "scrolled"))))
            XCTAssertTrue((v.accessibilityHitTest(w.convertPoint(toScreen: v.convert(CGPoint(x: 150, y: 16), to: nil))) as? NSView) === fixed)
            let visible = scrolled.accessibilityFrame().intersection(w.convertToScreen(v.convert(v.rect(of: scroll), to: nil)))
            XCTAssertTrue((v.accessibilityHitTest(CGPoint(x: visible.midX, y: visible.midY)) as? NSView) === scrolled)
            let area = try XCTUnwrap((v.accessibilityChildren() ?? []).compactMap { $0 as? LoomAccessibilityElement }.first { $0.scrollArea })
            XCTAssertEqual(area.accessibilityChildren()?.compactMap { $0 as? NSView }, [scrolled])
        }

        let (v2, w2) = try mount(#"""
        ScrollView {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    Button { Text("Outside") }.frame(width: 60, height: 40).id("outside")
                    ScrollView(.horizontal) { for n in [0, 1, 2, 3, 4, 5] key n { Button { Text("Tile \(n)") }.frame(width: 40, height: 40).id("tile:\(n)") } }.frame(width: 100, height: 40).id("horizontal")
                }.fillWidth()
                Spacer().frame(height: 180)
            }.fillWidth()
        }.fillWidth().fillHeight()
        """#, size: CGSize(width: 320, height: 160))
        let h = try XCTUnwrap(v2.element(id: "horizontal"))
        v2.scroll(h, byX: 80); v2.updateNow()
        let outFrame = v2.rect(of: try XCTUnwrap(v2.element(id: "outside")))
        XCTAssertEqual((v2.accessibilityHitTest(w2.convertPoint(toScreen: v2.convert(NSPoint(x: outFrame.midX, y: outFrame.midY), to: nil))) as? NSAccessibilityElement)?.accessibilityLabel(), "Outside")
        let sFrame = v2.rect(of: h)
        XCTAssertEqual((v2.accessibilityHitTest(w2.convertPoint(toScreen: v2.convert(NSPoint(x: sFrame.minX + 10, y: sFrame.midY), to: nil))) as? NSAccessibilityElement)?.accessibilityLabel(), "Tile 2")

        let (grpView, _) = try mount("""
        state showActions = true
        VStack {
            VStack { if showActions { Button { Text("Create") }.frame(width: 120, height: 30).onTap { emit("create") }.id("create") } }.frame(width: 200, height: 60).accessibility("Empty forum", role: "groupWithChildren")
            VStack { Button { Text("Unexposed") }.frame(width: 120, height: 30) }.frame(width: 200, height: 60).accessibility("Ordinary group", role: "group")
        }
        """, size: CGSize(width: 300, height: 200))
        var grpEvents: [String] = []
        grpView.onEmit = { name, _ in grpEvents.append(name) }
        let groups = elements(grpView)
        XCTAssertEqual(groups.map { $0.accessibilityRole() }, [.group, .group])
        XCTAssertTrue((groups[1].accessibilityChildren() ?? []).isEmpty)
        let create = try XCTUnwrap((groups[0].accessibilityChildren() as? [NSAccessibilityElement])?.first)
        XCTAssertTrue((grpView.accessibilityHitTest(CGPoint(x: create.accessibilityFrame().midX, y: create.accessibilityFrame().midY)) as AnyObject?) === create)
        XCTAssertTrue(create.accessibilityPerformPress())
        XCTAssertEqual(grpEvents, ["create"])
        grpView.runtime.set("showActions", .bool(false)); grpView.updateNow()
        XCTAssertTrue((groups[0].accessibilityChildren() ?? []).isEmpty)

        let btnChildSrc = """
        state showZone = true
        VStack {
            ZStack(alignment: .topLeading) {
                Text("Decorative summary").accessibility(role: "none")
                if showZone { ZStack { Text("my time").accessibility(role: "none") }.frame(width: 64, height: 20).margin(leading: 120, top: 36).accessibility(role: "staticTextValue", value: "my time").onTap { emit("timezone") } }
            }.frame(width: 200, height: 60).accessibility("business hours", role: "buttonWithChildren", value: "Open").onTap { emit("disclosure") }
            VStack { Button { Text("Unexposed") }.frame(width: 120, height: 30) }.frame(width: 200, height: 60).accessibility("Ordinary button", role: "button")
        }
        """
        for scale: CGFloat in [1, 2] {
            let (v, _) = try mount(btnChildSrc, size: CGSize(width: 300, height: 200), update: false)
            v.setDeveloperRasterScale(scale); v.updateNow()
            var ev: [String] = []
            v.onEmit = { name, _ in ev.append(name) }
            let btns = elements(v)
            XCTAssertTrue((btns[1].accessibilityChildren() ?? []).isEmpty)
            let tz = try XCTUnwrap((btns[0].accessibilityChildren() as? [NSAccessibilityElement])?.first)
            XCTAssertTrue((tz.accessibilityRole(), tz.accessibilityLabel(), tz.accessibilityValue() as? String) == (.staticText, nil, "my time"))
            XCTAssertTrue((v.accessibilityHitTest(CGPoint(x: tz.accessibilityFrame().midX, y: tz.accessibilityFrame().midY)) as AnyObject?) === tz)
            XCTAssertTrue(tz.accessibilityPerformPress())
            XCTAssertTrue(btns[0].accessibilityPerformPress())
            XCTAssertEqual(ev, ["timezone", "disclosure"])
            v.runtime.set("showZone", .bool(false)); v.updateNow()
            XCTAssertTrue((btns[0].accessibilityChildren() ?? []).isEmpty)
        }
    }
}
