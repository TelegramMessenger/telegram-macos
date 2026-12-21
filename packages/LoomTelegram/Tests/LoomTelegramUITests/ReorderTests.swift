import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
@testable import LoomTools
import LoomTelegram

final class ReorderTests: XCTestCase {
    private var events: [String] = []
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    static let source = """
    state items = [["id": "a", "t": "Alpha"], ["id": "b", "t": "Beta"], ["id": "c", "t": "Gamma"], ["id": "d", "t": "Delta"]]
    Screen {
        SectionGap()
        Card {
            for item, i in items key item.id {
                if i > 0 { RowSeparator() }
                Row(id: item.id) { RowTitle(text: item.t); Spacer() }.onTap { emit("open", item.id) }
            }.onMove { emit("move", from, to) }
        }
    }
    """

    static let lockedSource = """
    state items = [["id": "a", "t": "Alpha", "locked": false], ["id": "b", "t": "Beta", "locked": false], ["id": "c", "t": "Gamma", "locked": true], ["id": "d", "t": "Delta", "locked": true]]
    Screen {
        SectionGap()
        Card {
            for item, i in items key item.id {
                if i > 0 { RowSeparator() }
                Row(id: item.id) { RowTitle(text: item.t); Spacer() }.moveDisabled(item.locked)
            }.onMove { emit("move", from, to) }
        }
    }
    """

    static let chips = """
    state items = ["a", "b", "c", "d"]
    ScrollView(.horizontal) {
        HStack(spacing: 0) {
            for item, i in items key item { Rect().frame(width: 80, height: 40).background(.card).id(item).onTap { emit("open", item) } }.onMove { emit("move", from, to) }
        }
    }
    """

    static let tabs = """
    state items = ["a", "b", "c", "d"]
    ScrollView(.horizontal) {
        Rect().frame(width: 80, height: 40).id("fixed").onTap { emit("open", "fixed") }
        for item, i in items key item { Rect().frame(width: 80, height: 40).id(item).onTap { emit("open", item) } }.onMove(hold: true) { emit("move", from, to) }
    }
    """

    private final class OffsetControl: LoomNativeControl {
        let view = NSView()
        func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
        func frame(for rect: CGRect) -> CGRect { rect.insetBy(dx: 2, dy: 3) }
    }

    private func makeView(_ source: String = ReorderTests.source, height: CGFloat = 300, context: LoomUIContext = LoomUIContext(theme: .light, localize: { $0 })) throws -> LoomView {
        events = []
        let doc = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        let view = LoomView(document: try Document(data: doc.encoded()), context: context, frame: NSRect(x: 0, y: 0, width: 400, height: height))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        view.onEmit = { [weak self] name, args in self?.events.append(name + ":" + args.map(\.text).joined(separator: ",")) }
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    private func send(_ type: NSEvent.EventType, _ p: NSPoint, in view: LoomView) {
        let e = NSEvent.mouseEvent(with: type, location: view.convert(p, to: nil), modifierFlags: [], timestamp: 0, windowNumber: view.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        switch type {
        case .leftMouseDown: view.mouseDown(with: e)
        case .leftMouseDragged: view.mouseDragged(with: e)
        case .leftMouseUp: view.mouseUp(with: e)
        default: break
        }
    }

    private func row(_ view: LoomView, _ id: String) throws -> Element { try XCTUnwrap(view.element(id: id)) }
    private func center(_ view: LoomView, _ id: String) throws -> NSPoint { let r = view.rect(of: try row(view, id)); return NSPoint(x: r.midX, y: r.midY) }
    private func forEach(_ view: LoomView) throws -> Element { var f: Element?; view.runtime.root.forEachDescendant { if f == nil, $0.kind == .forEach { f = $0 } }; return try XCTUnwrap(f) }
    private func keys(_ view: LoomView) throws -> [String] { try forEach(view).children.map { $0.key.text } }
    private func lift(_ view: LoomView) -> LoomLift? {
        XCTAssertTrue(view.reorder?.lift?.host === view.subviews.first { $0 is LoomRaisedView && $0 !== view.raisedView })
        return view.reorder?.lift
    }
    private func waitUntil(timeout: TimeInterval = 5, _ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
    }
    private func drainMainQueue() {
        CATransaction.flush()
        let exp = expectation(description: "main queue drained")
        DispatchQueue.main.async { exp.fulfill() }
        wait(for: [exp], timeout: 5)
    }

    func testCompileDisplayOrderAndConfirmation() throws {
        XCTAssertThrowsError(try LoomCompiler.compile("Text(\"a\").onMove { emit(\"m\", from, to) }"))
        XCTAssertThrowsError(try LoomCompiler.compile("for x in range(3) { Text(\"a\") }.onTap { emit(\"t\") }"))
        let decoded = try Document(data: LoomCompiler.compile(ReorderTests.source, prelude: LoomPrelude.telegram).encoded())
        XCTAssertTrue(decoded.nodes.contains { $0.kind == .forEach && $0.props.contains { $0.key == .onMove } })

        let view = try makeView()
        XCTAssertTrue(view.acceptsFirstMouse(for: nil))
        let fe = try forEach(view)
        XCTAssertTrue(view.runtime.moveRow(fe, from: 0, to: 2))
        view.updateNow()
        XCTAssertEqual(try keys(view), ["b", "c", "a", "d"])
        XCTAssertEqual(fe.children.map { $0.locals.last?.asInt }, [0, 1, 2, 3])
        let frames = try ["a", "b", "c", "d"].map { view.rect(of: try row(view, $0)) }
        view.runtime.set("items", .list([["id": "b", "t": "Beta"], ["id": "c", "t": "Gamma"], ["id": "a", "t": "Alpha"], ["id": "d", "t": "Delta"]]))
        XCTAssertFalse(view.runtime.flush().changed.contains { $0 === fe && $0.dirty.contains(.children) })
        view.updateNow()
        XCTAssertNil(fe.displayOrder)
        XCTAssertEqual(try ["a", "b", "c", "d"].map { view.rect(of: try row(view, $0)) }, frames)

        view.runtime.moveRow(fe, from: 0, to: 3); view.updateNow()
        view.runtime.set("items", .list([["id": "a", "t": "Alpha"], ["id": "b", "t": "Beta"], ["id": "c", "t": "Gamma"]])); view.updateNow()
        XCTAssertEqual(try keys(view), ["a", "b", "c"])
        XCTAssertNil(fe.displayOrder)

        let selfConfirm = try makeView("""
        state items = ["a", "b", "c", "d"]
        func without(list, i) = slice(list, 0, i) + slice(list, i + 1, count(list))
        func moved(list, from, to) = slice(without(list, from), 0, to) + [list[from]] + slice(without(list, from), to, count(list) - 1)
        Screen { Card { for item, i in items key item { Row(id: item) { RowTitle(text: item) }; if i < count(items) - 1 { RowSeparator() } }.onMove { items = moved(items, from, to) } } }
        """)
        let sp = try center(selfConfirm, "a"), sc = try center(selfConfirm, "c")
        send(.leftMouseDown, sp, in: selfConfirm); send(.leftMouseDragged, NSPoint(x: sp.x, y: sp.y + 25), in: selfConfirm)
        send(.leftMouseDragged, sc, in: selfConfirm); send(.leftMouseUp, sc, in: selfConfirm)
        waitUntil { self.lift(selfConfirm) == nil }
        selfConfirm.updateNow()
        XCTAssertEqual(selfConfirm.runtime.value(of: "items"), .list(["b", "c", "a", "d"]))
        XCTAssertNil(try forEach(selfConfirm).displayOrder)
        XCTAssertEqual(events, [])
    }

    func testVerticalDragLifecycleShapeCancelAutoscrollAndTap() throws {
        let view = try makeView()
        let a = try row(view, "a"), card = try XCTUnwrap(a.renderObject as? CALayer).superlayer
        let start = try center(view, "a"), aRect = view.rect(of: a)
        send(.leftMouseDown, start, in: view)
        send(.leftMouseDragged, NSPoint(x: start.x, y: start.y + 10), in: view)
        XCTAssertNil(lift(view))
        send(.leftMouseDragged, NSPoint(x: start.x, y: start.y + 25), in: view)
        let lifted = try XCTUnwrap(lift(view))
        XCTAssertNil((a.renderObject as? CALayer)?.backgroundColor)
        XCTAssertTrue((a.renderObject as? CALayer)?.superlayer === lifted.content)
        XCTAssertEqual(lifted.plate.frame, aRect)
        let shape = try XCTUnwrap(lifted.shape.path)
        XCTAssertFalse(shape.contains(CGPoint(x: 1, y: 1)))
        let c = try center(view, "c")
        send(.leftMouseDragged, NSPoint(x: start.x, y: c.y), in: view)
        XCTAssertEqual(try keys(view), ["b", "c", "a", "d"])
        XCTAssertNotNil(lifted.plate.animation(forKey: "loom.reorder.follow"))
        send(.leftMouseUp, NSPoint(x: start.x, y: c.y), in: view)
        XCTAssertEqual(events, [])
        waitUntil { self.lift(view) == nil }
        XCTAssertEqual(events, ["move:0,2"])
        XCTAssertTrue((a.renderObject as? CALayer)?.superlayer === card)

        let v2 = try makeView()
        let p = try center(v2, "b")
        send(.leftMouseDown, p, in: v2); send(.leftMouseDragged, NSPoint(x: p.x + 30, y: p.y + 5), in: v2); send(.leftMouseUp, NSPoint(x: p.x + 30, y: p.y + 5), in: v2)
        XCTAssertEqual(events, [])
        send(.leftMouseDown, p, in: v2); send(.leftMouseDragged, NSPoint(x: p.x + 1, y: p.y), in: v2); send(.leftMouseUp, NSPoint(x: p.x + 1, y: p.y), in: v2)
        XCTAssertEqual(events, ["open:b"])

        let v3 = try makeView()
        let pb = try center(v3, "b")
        send(.leftMouseDown, pb, in: v3); send(.leftMouseDragged, NSPoint(x: pb.x, y: pb.y + 30), in: v3)
        XCTAssertNotNil(lift(v3))
        send(.leftMouseDragged, pb, in: v3); send(.leftMouseUp, pb, in: v3)
        waitUntil { self.lift(v3) == nil }
        XCTAssertEqual(events, [])
        XCTAssertEqual(try keys(v3), ["a", "b", "c", "d"])

        let v4 = try makeView()
        let pa = try center(v4, "a")
        send(.leftMouseDown, pa, in: v4); send(.leftMouseDragged, NSPoint(x: pa.x, y: pa.y + 50), in: v4)
        v4.runtime.set("items", .list([["id": "b", "t": "Beta"], ["id": "c", "t": "Gamma"]])); v4.updateNow()
        XCTAssertNil(lift(v4))
        send(.leftMouseUp, pa, in: v4); drainMainQueue()
        XCTAssertEqual(events, [])

        for follows in [false, true] {
            let av = try makeView(height: 120)
            av.hostedViewsFollowScroll = follows; av.updateNow()
            let scroll = try XCTUnwrap(av.firstScroll()), ap = try center(av, "a")
            send(.leftMouseDown, ap, in: av); send(.leftMouseDragged, NSPoint(x: ap.x, y: ap.y + 45), in: av)
            send(.leftMouseDragged, NSPoint(x: ap.x, y: 130), in: av)
            XCTAssertEqual(scroll.scrollOffset.y, 10)
            send(.leftMouseUp, NSPoint(x: ap.x, y: 130), in: av)
            waitUntil { self.lift(av) == nil }
        }
    }

    func testLockedRowsVoiceOverNativeControlsAndOutsideRows() throws {
        let view = try makeView(ReorderTests.lockedSource)
        let start = try center(view, "a"), bottom = try center(view, "d")
        send(.leftMouseDown, start, in: view); send(.leftMouseDragged, NSPoint(x: start.x, y: start.y + 25), in: view)
        send(.leftMouseDragged, NSPoint(x: start.x, y: bottom.y + 40), in: view)
        XCTAssertEqual(try keys(view), ["b", "a", "c", "d"])
        send(.leftMouseUp, NSPoint(x: start.x, y: bottom.y + 40), in: view)
        waitUntil { self.lift(view) == nil }
        XCTAssertEqual(events, ["move:0,1"])

        let c = try center(view, "c")
        send(.leftMouseDown, c, in: view); send(.leftMouseDragged, NSPoint(x: c.x, y: c.y - 25), in: view); send(.leftMouseDragged, NSPoint(x: c.x, y: start.y), in: view)
        XCTAssertNil(lift(view))
        send(.leftMouseUp, NSPoint(x: c.x, y: start.y), in: view); drainMainQueue()

        let lv = try makeView(ReorderTests.lockedSource)
        XCTAssertEqual(lv.moveActions(for: try row(lv, "b")).map(\.name), ["Move Up"])
        XCTAssertEqual(lv.moveActions(for: try row(lv, "c")).map(\.name), [])
        lv.runtime.set("items", .list([["id": "a", "t": "Alpha", "locked": false], ["id": "b", "t": "Beta", "locked": false], ["id": "c", "t": "Gamma", "locked": false], ["id": "d", "t": "Delta", "locked": true]]))
        lv.updateNow()
        XCTAssertEqual(lv.moveActions(for: try row(lv, "b")).map(\.name), ["Move Up", "Move Down"])

        let vo = try makeView()
        let down = try XCTUnwrap(vo.moveActions(for: try row(vo, "b")).last)
        XCTAssertTrue(down.handler?() ?? false)
        XCTAssertEqual(events, ["move:1,2"])
        XCTAssertEqual(try keys(vo), ["a", "c", "b", "d"])

        let ctx = LoomUIContext(theme: .light, localize: { $0 }, nativeControls: [.toggle], makeNativeControl: { e, _ in e.kind == .toggle ? OffsetControl() : nil })
        let nv = try makeView("state items = [[\"id\": \"a\"], [\"id\": \"b\"], [\"id\": \"c\"]]\nScreen { Card { for item, i in items key item.id { Row(id: item.id) { RowTitle(text: item.id); Spacer(); RowSwitch(on: true) }; if i < count(items) - 1 { RowSeparator() } }.onMove { emit(\"move\", from, to) } } }", context: ctx)
        var toggle: Element?
        try row(nv, "b").forEachDescendant { if $0.kind == .toggle { toggle = $0 } }
        let t = try XCTUnwrap(toggle), ctrl = try XCTUnwrap(nv.nativeView(for: t)), before = ctrl.convert(ctrl.bounds, to: nv)
        let np = NSPoint(x: 100, y: try center(nv, "b").y)
        send(.leftMouseDown, np, in: nv); send(.leftMouseDragged, NSPoint(x: np.x, y: np.y + 25), in: nv)
        let nl = try XCTUnwrap(lift(nv))
        XCTAssertTrue(ctrl.superview === nl.host)
        send(.leftMouseDragged, NSPoint(x: np.x, y: np.y + 30), in: nv)
        XCTAssertEqual(ctrl.convert(ctrl.bounds, to: nv).minY, before.minY + 30)
        send(.leftMouseUp, NSPoint(x: np.x, y: np.y + 30), in: nv)
        waitUntil { self.lift(nv) == nil }
        XCTAssertTrue(ctrl.isDescendant(of: nv))

        let out = try makeView("state items = [[\"id\": \"a\"], [\"id\": \"b\"]]\nScreen { Card { Row(id: \"top\") { RowTitle(text: \"Top\") }; for item in items key item.id { RowSeparator(); Row(id: item.id) { RowTitle(text: item.id) } }.onMove { emit(\"move\", from, to) } } }")
        let tp = try center(out, "top")
        send(.leftMouseDown, tp, in: out); send(.leftMouseDragged, NSPoint(x: tp.x, y: tp.y + 60), in: out)
        XCTAssertNil(lift(out))
        send(.leftMouseUp, NSPoint(x: tp.x, y: tp.y + 60), in: out)
    }

    func testHorizontalAndHoldReorder() throws {
        let view = try makeView(ReorderTests.chips, height: 60)
        let start = try center(view, "a"), aRect = view.rect(of: try row(view, "a")), c = try center(view, "c")
        send(.leftMouseDown, start, in: view)
        send(.leftMouseDragged, NSPoint(x: start.x + 30, y: start.y + 15), in: view)
        XCTAssertNil(lift(view))
        send(.leftMouseDragged, NSPoint(x: start.x + 45, y: start.y), in: view)
        let lifted = try XCTUnwrap(lift(view))
        send(.leftMouseDragged, NSPoint(x: c.x, y: start.y), in: view)
        XCTAssertEqual(lifted.plate.frame.minX, aRect.minX + c.x - start.x)
        XCTAssertEqual(try keys(view), ["b", "c", "a", "d"])
        send(.leftMouseUp, NSPoint(x: c.x, y: start.y), in: view)
        waitUntil { self.lift(view) == nil }
        XCTAssertEqual(events, ["move:0,2"])
        XCTAssertEqual(view.moveActions(for: try row(view, "c")).map(\.name), ["Move Earlier", "Move Later"])

        let originalSchedule = LoomView.scheduleLongPressWork
        var scheduled: [(delay: TimeInterval, item: DispatchWorkItem)] = []
        LoomView.scheduleLongPressWork = { delay, item in scheduled.append((delay, item)) }
        defer { LoomView.scheduleLongPressWork = originalSchedule }

        let tv = try makeView(ReorderTests.tabs, height: 60)
        let ts = try center(tv, "a"), tc = try center(tv, "c")
        send(.leftMouseDown, ts, in: tv)
        XCTAssertEqual(scheduled.first?.delay, LoomView.longPressDelay)
        send(.leftMouseDragged, NSPoint(x: ts.x + 60, y: ts.y), in: tv)
        XCTAssertNil(lift(tv))
        send(.leftMouseDragged, NSPoint(x: ts.x + 1, y: ts.y), in: tv)
        scheduled.removeFirst().item.perform()
        XCTAssertNil(try XCTUnwrap(lift(tv)).plate.backgroundColor)
        send(.leftMouseDragged, NSPoint(x: tc.x + 1, y: ts.y), in: tv)
        XCTAssertEqual(try keys(tv), ["b", "c", "a", "d"])
        send(.leftMouseUp, NSPoint(x: tc.x + 1, y: ts.y), in: tv)
        waitUntil { self.lift(tv) == nil }
        XCTAssertEqual(events, ["move:0,2"])

        let p = try center(tv, "b")
        send(.leftMouseDown, p, in: tv); send(.leftMouseUp, p, in: tv)
        let firstHold = scheduled.removeFirst().item
        XCTAssertTrue(firstHold.isCancelled); firstHold.perform()
        XCTAssertEqual(events.last, "open:b")
        send(.leftMouseDown, p, in: tv); send(.leftMouseDragged, NSPoint(x: p.x + 5, y: p.y), in: tv)
        scheduled.removeFirst().item.perform()
        XCTAssertNil(lift(tv))
        send(.leftMouseUp, NSPoint(x: p.x + 5, y: p.y), in: tv)
    }
}
