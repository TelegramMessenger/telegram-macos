import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
@testable import LoomTools
import LoomTelegram

final class ReorderTests: WindowTestCase {
    private var events: [String] = []

    private static func table(_ items: String, _ modifier: String) -> String {
        """
        state items = \(items)
        Screen { SectionGap(); Card {
            for item, i in items key item.id {
                if i > 0 { RowSeparator() }; Row(id: item.id) { RowTitle(text: item.t); Spacer() }.\(modifier)
            }.onMove { emit("move", from, to) }
        } }
        """
    }

    static let source = table(#"[["id": "a", "t": "Alpha"], ["id": "b", "t": "Beta"], ["id": "c", "t": "Gamma"], ["id": "d", "t": "Delta"]]"#, #"onTap { emit("open", item.id) }"#)
    static let lockedSource = table(#"[["id": "a", "t": "Alpha", "locked": false], ["id": "b", "t": "Beta", "locked": false], ["id": "c", "t": "Gamma", "locked": true], ["id": "d", "t": "Delta", "locked": true]]"#, "moveDisabled(item.locked)")

    private static let chipRows = #"for item, i in items key item { Rect().frame(width: 80, height: 40).background(.card).id(item).onTap { emit("open", item) } }"#
    static let chips = #"state items = ["a", "b", "c", "d"]; ScrollView(.horizontal) { HStack(spacing: 0) { \#(chipRows).onMove { emit("move", from, to) } } }"#
    static let tabs = #"state items = ["a", "b", "c", "d"]; ScrollView(.horizontal) { Rect().frame(width: 80, height: 40).id("fixed").onTap { emit("open", "fixed") }; \#(chipRows).onMove(hold: true) { emit("move", from, to) } }"#

    private final class OffsetControl: LoomNativeControl {
        let view = makeTestPlatformView()
        func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
        func frame(for rect: CGRect) -> CGRect { rect.insetBy(dx: 2, dy: 3) }
    }

    private func makeView(_ source: String = ReorderTests.source, height: CGFloat = 300, context: LoomUIContext = plainContext()) throws -> LoomView {
        events = []; time = Date().timeIntervalSince1970
        let view = try testView(source, 400, height, context: context)
        view.onEmit = { [weak self] name, args in self?.events.append(name + ":" + args.map(\.text).joined(separator: ",")) }
        view.rustPage?.clock = { [weak self] in self?.time ?? 0 }
        return mountTestView(view, windows: &windows)
    }

    private func row(_ view: LoomView, _ id: String) throws -> Element { try XCTUnwrap(view.element(id: id)) }
    private func center(_ view: LoomView, _ id: String) throws -> CGPoint { let r = view.rect(of: try row(view, id)); return CGPoint(x: r.midX, y: r.midY) }
    private func forEach(_ view: LoomView) throws -> Element { var f: Element?; view.runtime.root.forEachDescendant { if f == nil, $0.kind == .forEach { f = $0 } }; return try XCTUnwrap(f) }
    private func order(_ view: LoomView) throws -> (list: Int, pending: Bool, keys: [String], ids: [UInt64], indices: [Int?]) {
        view.rustPage?.flushPendingSync()
        var data = try XCTUnwrap(view.rustPage?.observe([.string("rowOrder"), .int(Int(forEach(view).node)), .int(0)]))
        let list = try XCTUnwrap(data.count()), pending = try XCTUnwrap(data.byte()) != 0
        var keys = [String](), ids = [UInt64](), indices = [Int?]()
        while !data.isAtEnd {
            keys.append(try XCTUnwrap(data.value()).text)
            ids.append(try XCTUnwrap(data.integer(8)))
            indices.append(try XCTUnwrap(data.value()).asInt)
        }
        return (list, pending, keys, ids, indices)
    }
    private func keys(_ view: LoomView) throws -> [String] { try order(view).keys }
    private func moveFirst(_ view: LoomView, to: Int) throws -> Bool {
        try (view.runtime.pageSession as? LoomRustSession)?.accept([.string("send"), .double(ProcessInfo.processInfo.systemUptime), .list([.int(6), .int(order(view).list), .int(0), .int(to)])]) != nil
    }
    private var time: TimeInterval = 0
    private func step(_ view: LoomView, _ seconds: Double = 0) {
        guard let page = view.rustPage else { return XCTFail("Missing page") }
        time += seconds; page.sync(.motion); page.flushPendingSync()
    }
    private func lift(_ view: LoomView) -> CALayer? {
        view.rustPage?.flushPendingSync()
        let host = view.rustPage?.liftHost
        XCTAssertTrue(host === view.subviews.first { "\(type(of: $0))" == "LoomRaisedView" && $0 !== view.raisedView })
        var plate = host?.layer?.sublayers?.first
        while let layer = plate, !layer.masksToBounds { plate = layer.sublayers?.first }
        return plate
    }
    private func finish(_ view: LoomView) {
        step(view, 1); view.rustPage?.prepareSnapshot()
        XCTAssertNil(lift(view))
        var state = view.rustPage?.observe([.string("reordering")])
        XCTAssertEqual(state?.byte(), 0)
    }
    private func actions(_ v: LoomView, _ id: String) throws -> [NSAccessibilityCustomAction] {
        let rows = v.accessibilityChildrenThroughScrollAreas().compactMap { $0 as? LoomAccessibilityElement }
        return try XCTUnwrap(rows.first { $0.element?.style.id == id }).accessibilityCustomActions() ?? []
    }
    private func drag(_ view: LoomView, from: CGPoint, via: CGPoint? = nil, to: CGPoint, release: Bool = false) {
        sendMouse(.leftMouseDown, from, in: view)
        if let via { sendMouse(.leftMouseDragged, via, in: view) }
        sendMouse(.leftMouseDragged, to, in: view)
        if release { sendMouse(.leftMouseUp, to, in: view) }
    }
    private func drainMainQueue() {
        CATransaction.flush()
        let done = expectation(description: "main queue drained")
        DispatchQueue.main.async { done.fulfill() }; wait(for: [done], timeout: 5)
    }

    func testCompileDisplayOrderAndConfirmation() throws {
        XCTAssertThrowsError(try LoomCompiler.compile("Text(\"a\").onMove { emit(\"m\", from, to) }"))
        XCTAssertThrowsError(try LoomCompiler.compile("for x in range(3) { Text(\"a\") }.onTap { emit(\"t\") }"))
        let decoded = try Document(data: LoomCompiler.compile(ReorderTests.source, prelude: LoomPrelude.telegram).encoded())
        XCTAssertTrue(decoded.nodes.contains { $0.kind == .forEach && $0.props.contains { $0.key == .onMove } })

        let view = try makeView()
        XCTAssertTrue(view.acceptsFirstMouse(for: nil))
        let fe = try forEach(view)
        XCTAssertTrue(try moveFirst(view, to: 2))
        view.updateNow()
        XCTAssertEqual(try keys(view), ["b", "c", "a", "d"])
        let moved = try order(view)
        XCTAssertEqual(moved.indices, [0, 1, 2, 3])
        XCTAssertTrue(moved.pending)
        let frames = try ["a", "b", "c", "d"].map { view.rect(of: try row(view, $0)) }
        view.runtime.set("items", .list([["id": "b", "t": "Beta"], ["id": "c", "t": "Gamma"], ["id": "a", "t": "Alpha"], ["id": "d", "t": "Delta"]]))
        XCTAssertFalse(view.runtime.flush().changed.contains { $0 === fe && $0.dirty.contains(.children) })
        view.updateNow()
        XCTAssertFalse(try order(view).pending)
        XCTAssertEqual(try order(view).ids, moved.ids)
        XCTAssertEqual(try ["a", "b", "c", "d"].map { view.rect(of: try row(view, $0)) }, frames)

        XCTAssertTrue(try moveFirst(view, to: 3)); view.updateNow()
        view.runtime.set("items", .list([["id": "a", "t": "Alpha"], ["id": "b", "t": "Beta"], ["id": "c", "t": "Gamma"]])); view.updateNow()
        XCTAssertEqual(try keys(view), ["a", "b", "c"])
        XCTAssertFalse(try order(view).pending)

        let selfConfirm = try makeView("""
        state items = ["a", "b", "c", "d"]
        func without(list, i) = slice(list, 0, i) + slice(list, i + 1, count(list))
        func moved(list, from, to) = slice(without(list, from), 0, to) + [list[from]] + slice(without(list, from), to, count(list) - 1)
        Screen { Card { for item, i in items key item { Row(id: item) { RowTitle(text: item) }; if i < count(items) - 1 { RowSeparator() } }.onMove { items = moved(items, from, to) } } }
        """)
        let sp = try center(selfConfirm, "a"), sc = try center(selfConfirm, "c")
        drag(selfConfirm, from: sp, via: CGPoint(x: sp.x, y: sp.y + 25), to: sc, release: true)
        finish(selfConfirm)
        selfConfirm.updateNow()
        XCTAssertEqual(selfConfirm.runtime.value(of: "items"), .list(["b", "c", "a", "d"]))
        XCTAssertFalse(try order(selfConfirm).pending)
        XCTAssertEqual(events, [])
    }

    func testVerticalDragLifecycleShapeCancelAutoscrollAndTap() throws {
        let view = try makeView()
        let a = try row(view, "a"), content = try XCTUnwrap(view.attachmentLayers(id: "a").last), card = content.superlayer
        let start = try center(view, "a"), aRect = view.rect(of: a)
        drag(view, from: start, to: CGPoint(x: start.x, y: start.y + 10))
        XCTAssertNil(lift(view))
        sendMouse(.leftMouseDragged, CGPoint(x: start.x, y: start.y + 25), in: view)
        let lifted = try XCTUnwrap(lift(view))
        let clip = try XCTUnwrap(lifted.sublayers?.first)
        XCTAssertNil(content.backgroundColor)
        XCTAssertTrue(content.superlayer === clip)
        func frame() -> CGRect { lifted.convert(lifted.bounds, to: view.rustPage?.liftHost?.layer) }
        XCTAssertEqual(frame(), aRect)
        XCTAssertTrue(clip.masksToBounds)
        let shape = CGPath(roundedRect: clip.convert(clip.bounds, to: lifted).offsetBy(dx: -lifted.bounds.minX, dy: -lifted.bounds.minY), cornerWidth: clip.cornerRadius, cornerHeight: clip.cornerRadius, transform: nil)
        XCTAssertFalse(shape.contains(CGPoint(x: 1, y: 1)))
        let c = try center(view, "c")
        sendMouse(.leftMouseDragged, CGPoint(x: start.x, y: c.y), in: view)
        XCTAssertEqual(try keys(view), ["b", "c", "a", "d"])
        let y = frame().minY
        step(view, 0.03)
        XCTAssertGreaterThan(frame().minY, y)
        XCTAssertLessThan(frame().midY, c.y)
        sendMouse(.leftMouseUp, CGPoint(x: start.x, y: c.y), in: view)
        XCTAssertEqual(events, [])
        finish(view)
        XCTAssertEqual(events, ["move:0,2"])
        XCTAssertTrue(content.superlayer === card)

        let v2 = try makeView()
        let p = try center(v2, "b")
        drag(v2, from: p, to: CGPoint(x: p.x + 30, y: p.y + 5), release: true)
        XCTAssertEqual(events, [])
        drag(v2, from: p, to: CGPoint(x: p.x + 1, y: p.y), release: true)
        XCTAssertEqual(events, ["open:b"])

        let v3 = try makeView()
        let pb = try center(v3, "b")
        drag(v3, from: pb, to: CGPoint(x: pb.x, y: pb.y + 30))
        XCTAssertNotNil(lift(v3))
        sendMouse(.leftMouseDragged, pb, in: v3)
        sendMouse(.leftMouseUp, pb, in: v3)
        finish(v3)
        XCTAssertEqual(events, [])
        XCTAssertEqual(try keys(v3), ["a", "b", "c", "d"])

        let v4 = try makeView()
        let pa = try center(v4, "a")
        drag(v4, from: pa, to: CGPoint(x: pa.x, y: pa.y + 50))
        v4.runtime.set("items", .list([["id": "b", "t": "Beta"], ["id": "c", "t": "Gamma"]])); v4.updateNow()
        XCTAssertNil(lift(v4))
        sendMouse(.leftMouseUp, pa, in: v4)
        drainMainQueue()
        XCTAssertEqual(events, [])

        for follows in [false, true] {
            let av = try makeView(height: 120)
            av.hostedViewsFollowScroll = follows; av.updateNow()
            let scroll = try XCTUnwrap(av.firstScroll()), ap = try center(av, "a")
            drag(av, from: ap, via: CGPoint(x: ap.x, y: ap.y + 45), to: CGPoint(x: ap.x, y: 130))
            av.rustPage?.flushPendingSync()
            XCTAssertEqual(scroll.scrollOffset.y, 10)
            sendMouse(.leftMouseUp, CGPoint(x: ap.x, y: 130), in: av)
            finish(av)
        }
    }

    func testLockedRowsVoiceOverNativeControlsAndOutsideRows() throws {
        let view = try makeView(ReorderTests.lockedSource)
        let start = try center(view, "a"), bottom = try center(view, "d")
        drag(view, from: start, via: CGPoint(x: start.x, y: start.y + 25), to: CGPoint(x: start.x, y: bottom.y + 40))
        XCTAssertEqual(try keys(view), ["b", "a", "c", "d"])
        sendMouse(.leftMouseUp, CGPoint(x: start.x, y: bottom.y + 40), in: view)
        finish(view)
        XCTAssertEqual(events, ["move:0,1"])

        let c = try center(view, "c")
        drag(view, from: c, via: CGPoint(x: c.x, y: c.y - 25), to: CGPoint(x: c.x, y: start.y))
        XCTAssertNil(lift(view))
        sendMouse(.leftMouseUp, CGPoint(x: c.x, y: start.y), in: view)
        drainMainQueue()

        let lv = try makeView(ReorderTests.lockedSource)
        XCTAssertEqual(try actions(lv, "b").map(\.name), ["Move Up"])
        XCTAssertEqual(try actions(lv, "c").map(\.name), [])
        lv.setAndUpdate("items", .list([["id": "a", "t": "Alpha", "locked": false], ["id": "b", "t": "Beta", "locked": false], ["id": "c", "t": "Gamma", "locked": false], ["id": "d", "t": "Delta", "locked": true]]))
        XCTAssertEqual(try actions(lv, "b").map(\.name), ["Move Up", "Move Down"])

        let vo = try makeView()
        let down = try XCTUnwrap(actions(vo, "b").last)
        XCTAssertTrue(down.handler?() ?? false)
        XCTAssertEqual(events, ["move:1,2"])
        XCTAssertEqual(try keys(vo), ["a", "c", "b", "d"])

        let ctx = LoomUIContext(theme: .light, localize: { $0 }, nativeControls: [.toggle], makeNativeControl: { e, _ in e.kind == .toggle ? OffsetControl() : nil })
        let nv = try makeView("state items = [[\"id\": \"a\"], [\"id\": \"b\"], [\"id\": \"c\"]]\nScreen { Card { for item, i in items key item.id { Row(id: item.id) { RowTitle(text: item.id); Spacer(); RowSwitch(on: true) }; if i < count(items) - 1 { RowSeparator() } }.onMove { emit(\"move\", from, to) } } }", context: ctx)
        var toggle: Element?
        try row(nv, "b").forEachDescendant { if $0.kind == .toggle { toggle = $0 } }
        let t = try XCTUnwrap(toggle), ctrl = try XCTUnwrap(nv.nativeView(for: t)), before = ctrl.convert(ctrl.bounds, to: nv)
        let np = CGPoint(x: 100, y: try center(nv, "b").y)
        drag(nv, from: np, to: CGPoint(x: np.x, y: np.y + 25))
        XCTAssertNotNil(lift(nv))
        XCTAssertTrue(ctrl.superview === nv.rustPage?.liftHost)
        sendMouse(.leftMouseDragged, CGPoint(x: np.x, y: np.y + 30), in: nv)
        step(nv, 0.5)
        XCTAssertEqual(ctrl.convert(ctrl.bounds, to: nv).minY, before.minY + 30)
        sendMouse(.leftMouseUp, CGPoint(x: np.x, y: np.y + 30), in: nv)
        finish(nv)
        XCTAssertTrue(ctrl.isDescendant(of: nv))

        let out = try makeView("state items = [[\"id\": \"a\"], [\"id\": \"b\"]]\nScreen { Card { Row(id: \"top\") { RowTitle(text: \"Top\") }; for item in items key item.id { RowSeparator(); Row(id: item.id) { RowTitle(text: item.id) } }.onMove { emit(\"move\", from, to) } } }")
        let tp = try center(out, "top")
        drag(out, from: tp, to: CGPoint(x: tp.x, y: tp.y + 60))
        XCTAssertNil(lift(out))
        sendMouse(.leftMouseUp, CGPoint(x: tp.x, y: tp.y + 60), in: out)
    }

    func testHorizontalAndHoldReorder() throws {
        let view = try makeView(ReorderTests.chips, height: 60)
        let start = try center(view, "a"), aRect = view.rect(of: try row(view, "a")), c = try center(view, "c")
        drag(view, from: start, to: CGPoint(x: start.x + 30, y: start.y + 15))
        XCTAssertNil(lift(view))
        sendMouse(.leftMouseDragged, CGPoint(x: start.x + 45, y: start.y), in: view)
        let lifted = try XCTUnwrap(lift(view))
        sendMouse(.leftMouseDragged, CGPoint(x: c.x, y: start.y), in: view)
        step(view, 0.5)
        XCTAssertEqual(lifted.convert(lifted.bounds, to: view.rustPage?.liftHost?.layer).minX, aRect.minX + c.x - start.x)
        XCTAssertEqual(try keys(view), ["b", "c", "a", "d"])
        sendMouse(.leftMouseUp, CGPoint(x: c.x, y: start.y), in: view)
        finish(view)
        XCTAssertEqual(events, ["move:0,2"])
        XCTAssertEqual(try actions(view, "c").map(\.name), ["Move Earlier", "Move Later"])

        let originalSchedule = LoomView.scheduleLongPressWork
        var scheduled: [(delay: TimeInterval, item: DispatchWorkItem)] = []
        LoomView.scheduleLongPressWork = { delay, item in scheduled.append((delay, item)) }
        defer { LoomView.scheduleLongPressWork = originalSchedule }

        let tv = try makeView(ReorderTests.tabs, height: 60)
        let ts = try center(tv, "a"), tc = try center(tv, "c")
        sendMouse(.leftMouseDown, ts, in: tv)
        XCTAssertEqual(scheduled.first?.delay, LoomView.longPressDelay)
        sendMouse(.leftMouseDragged, CGPoint(x: ts.x + 60, y: ts.y), in: tv)
        XCTAssertNil(lift(tv))
        sendMouse(.leftMouseDragged, CGPoint(x: ts.x + 1, y: ts.y), in: tv)
        try XCTUnwrap(scheduled.isEmpty ? nil : scheduled.removeFirst()).item.perform()
        XCTAssertNil(try XCTUnwrap(lift(tv)).backgroundColor)
        sendMouse(.leftMouseDragged, CGPoint(x: tc.x + 1, y: ts.y), in: tv)
        XCTAssertEqual(try keys(tv), ["b", "c", "a", "d"])
        sendMouse(.leftMouseUp, CGPoint(x: tc.x + 1, y: ts.y), in: tv)
        finish(tv)
        XCTAssertEqual(events, ["move:0,2"])

        let p = try center(tv, "b")
        sendMouse(.leftMouseDown, p, in: tv)
        sendMouse(.leftMouseUp, p, in: tv)
        let firstHold = try XCTUnwrap(scheduled.isEmpty ? nil : scheduled.removeFirst()).item
        XCTAssertTrue(firstHold.isCancelled); firstHold.perform()
        XCTAssertEqual(events.last, "open:b")
        drag(tv, from: p, to: CGPoint(x: p.x + 5, y: p.y))
        try XCTUnwrap(scheduled.isEmpty ? nil : scheduled.removeFirst()).item.perform()
        XCTAssertNil(lift(tv))
        sendMouse(.leftMouseUp, CGPoint(x: p.x + 5, y: p.y), in: tv)
    }
}
