import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
@testable import LoomTools
import LoomTelegram

final class ReorderTests: XCTestCase {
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
                Row(id: item.id) { RowTitle(text: item.t); Spacer() }
            }.onMove { emit("move", from, to) }
        }
    }
    """

    private final class OffsetControl: LoomNativeControl {
        let view = NSView()
        func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
        func frame(for rect: CGRect) -> CGRect { rect.insetBy(dx: 2, dy: 3) }
    }

    private func makeView(_ source: String = ReorderTests.source, height: CGFloat = 300, context: LoomUIContext = LoomUIContext(theme: .light, localize: { $0 })) throws -> LoomView {
        let doc = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        let view = LoomView(document: try Document(data: doc.encoded()), context: context, frame: NSRect(x: 0, y: 0, width: 400, height: height))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: height), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    private func event(_ type: NSEvent.EventType, _ p: NSPoint, in view: LoomView) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: view.convert(p, to: nil), modifierFlags: [], timestamp: 0, windowNumber: view.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    private func row(_ view: LoomView, _ id: String) throws -> Element {
        try XCTUnwrap(view.element(id: id))
    }

    private func center(_ view: LoomView, _ id: String) throws -> NSPoint {
        let r = view.rect(of: try row(view, id))
        return NSPoint(x: r.midX, y: r.midY)
    }

    private func forEach(_ view: LoomView) throws -> Element {
        var found: Element?
        view.runtime.root.forEachDescendant { if found == nil, $0.kind == .forEach { found = $0 } }
        return try XCTUnwrap(found)
    }

    private func keys(_ view: LoomView) throws -> [String] {
        try forEach(view).children.map { $0.key.text }
    }

    private func lift(_ view: LoomView) -> NSView? {
        view.subviews.first { $0 is LoomLiftView }
    }

    private func waitUntil(timeout: TimeInterval = 5, _ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.005))
        }
    }

    private func drainMainQueue() {
        CATransaction.flush()
        let drained = expectation(description: "main queue drained")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 5)
    }

    func testOnMoveCompilesOnlyOnForLoops() throws {
        XCTAssertNoThrow(try LoomCompiler.compile(ReorderTests.source, prelude: LoomPrelude.telegram))
        XCTAssertThrowsError(try LoomCompiler.compile("Text(\"a\").onMove { emit(\"m\", from, to) }"))
        XCTAssertThrowsError(try LoomCompiler.compile("for x in range(3) { Text(\"a\") }.onTap { emit(\"t\") }"))
        let doc = try LoomCompiler.compile(ReorderTests.source, prelude: LoomPrelude.telegram)
        let decoded = try Document(data: doc.encoded())
        XCTAssertTrue(decoded.nodes.contains { $0.kind == .forEach && $0.props.contains { $0.key == .onMove } })
    }

    func testMoveRowKeepsKeysAndUpdatesIndexes() throws {
        let view = try makeView()
        let fe = try forEach(view)
        XCTAssertTrue(view.runtime.moveRow(fe, from: 0, to: 2))
        view.updateNow()
        XCTAssertEqual(try keys(view), ["b", "c", "a", "d"])
        XCTAssertEqual(fe.children.map { $0.locals.last?.asInt }, [0, 1, 2, 3])
        func dividers(_ g: Element) -> Int { var n = 0; g.forEachDescendant { if $0.kind == .divider { n += 1 } }; return n }
        XCTAssertEqual(fe.children.map(dividers), [0, 1, 1, 1])
        let b = try row(view, "b")
        XCTAssertLessThan(view.rect(of: b).minY, view.rect(of: try row(view, "a")).minY)
    }

    func testConfirmedOrderDoesNotMoveAgain() throws {
        let view = try makeView()
        let fe = try forEach(view)
        view.runtime.moveRow(fe, from: 0, to: 2)
        view.updateNow()
        let frames = try ["a", "b", "c", "d"].map { view.rect(of: try row(view, $0)) }
        view.runtime.set("items", .list([["id": "b", "t": "Beta"], ["id": "c", "t": "Gamma"], ["id": "a", "t": "Alpha"], ["id": "d", "t": "Delta"]]))
        let result = view.runtime.flush()
        XCTAssertFalse(result.changed.contains { $0 === fe && $0.dirty.contains(.children) })
        view.updateNow()
        XCTAssertNil(fe.displayOrder)
        XCTAssertEqual(try ["a", "b", "c", "d"].map { view.rect(of: try row(view, $0)) }, frames)
    }

    func testListChangeDropsTheDisplayOrder() throws {
        let view = try makeView()
        let fe = try forEach(view)
        view.runtime.moveRow(fe, from: 0, to: 3)
        view.updateNow()
        XCTAssertEqual(try keys(view), ["b", "c", "d", "a"])
        view.runtime.set("items", .list([["id": "a", "t": "Alpha"], ["id": "b", "t": "Beta"], ["id": "c", "t": "Gamma"]]))
        view.updateNow()
        XCTAssertEqual(try keys(view), ["a", "b", "c"])
        XCTAssertNil(fe.displayOrder)
    }

    func testDragLiftsSlidesAndDrops() throws {
        let view = try makeView()
        var events: [String] = []
        view.onEmit = { name, args in events.append(name + ":" + args.map { $0.text }.joined(separator: ",")) }
        let a = try row(view, "a")
        let card = try XCTUnwrap(a.renderObject as? CALayer).superlayer
        let start = try center(view, "a")
        let aRect = view.rect(of: a)
        view.mouseDown(with: event(.leftMouseDown, start, in: view))
        XCTAssertNotNil(a.renderObject.flatMap { ($0 as? CALayer)?.backgroundColor })
        view.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: start.x, y: start.y + 10), in: view))
        XCTAssertNil(lift(view), "the drag starts only when the pointer leaves the row")
        view.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: start.x, y: start.y + 25), in: view))
        let lifted = try XCTUnwrap(lift(view) as? LoomLiftView)
        XCTAssertNil((a.renderObject as? CALayer)?.backgroundColor, "starting the drag clears the press highlight")
        XCTAssertTrue((a.renderObject as? CALayer)?.superlayer === lifted.content)
        XCTAssertEqual(lifted.frame, view.bounds, "the lift view never moves; its plate layer does")
        XCTAssertEqual(lifted.plate.frame, aRect)
        let c = try center(view, "c")
        view.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: start.x, y: c.y), in: view))
        XCTAssertEqual(try keys(view), ["b", "c", "a", "d"])
        let bLayer = try XCTUnwrap(try row(view, "b").renderObject as? CALayer)
        let slide = try XCTUnwrap((bLayer.animationKeys() ?? []).compactMap { bLayer.animation(forKey: $0) as? CABasicAnimation }.first { $0.keyPath == "position" })
        XCTAssertEqual(slide.duration, 0.25)
        XCTAssertEqual(slide.timingFunction, CAMediaTimingFunction(name: .default))
        XCTAssertTrue(slide.isAdditive, "slides compose with motion already in flight")
        XCTAssertEqual(lifted.plate.frame.minY, (aRect.minY + c.y - start.y).rounded())
        XCTAssertNotNil(lifted.plate.animation(forKey: "loom.reorder.follow"), "the first move springs to the pointer")
        var hiddenDivider = false
        try forEach(view).children[2].forEachDescendant { d in if d.kind == .divider, (d.renderObject as? CALayer)?.isHidden == true { hiddenDivider = true } }
        XCTAssertTrue(hiddenDivider, "the lifted row hides its separator")
        view.mouseUp(with: event(.leftMouseUp, NSPoint(x: start.x, y: c.y), in: view))
        XCTAssertEqual(events, [], "the move is reported after the row lands")
        waitUntil { self.lift(view) == nil }
        XCTAssertNil(lift(view))
        XCTAssertEqual(events, ["move:0,2"])
        XCTAssertTrue((a.renderObject as? CALayer)?.superlayer === card)
        var visibleDividers = 0
        try forEach(view).children[2].forEachDescendant { d in if d.kind == .divider, (d.renderObject as? CALayer)?.isHidden == false { visibleDividers += 1 } }
        XCTAssertEqual(visibleDividers, 1)
        XCTAssertEqual(view.rect(of: a).minY, view.rect(of: try row(view, "c")).maxY + 1)
    }

    func testTapWithoutDragStillOpens() throws {
        let view = try makeView()
        var events: [String] = []
        view.onEmit = { name, args in events.append(name + ":" + args.map { $0.text }.joined(separator: ",")) }
        let p = try center(view, "b")
        view.mouseDown(with: event(.leftMouseDown, p, in: view))
        view.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: p.x + 30, y: p.y + 5), in: view))
        view.mouseUp(with: event(.leftMouseUp, NSPoint(x: p.x + 30, y: p.y + 5), in: view))
        XCTAssertEqual(events, ["open:b"])
        XCTAssertNil(lift(view))
    }

    func testDropOnTheSameSlotReportsNothing() throws {
        let view = try makeView()
        var events: [String] = []
        view.onEmit = { name, _ in events.append(name) }
        let p = try center(view, "b")
        view.mouseDown(with: event(.leftMouseDown, p, in: view))
        view.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: p.x, y: p.y + 30), in: view))
        XCTAssertNotNil(lift(view))
        view.mouseDragged(with: event(.leftMouseDragged, p, in: view))
        view.mouseUp(with: event(.leftMouseUp, p, in: view))
        waitUntil { self.lift(view) == nil }
        XCTAssertEqual(events, [])
        XCTAssertEqual(try keys(view), ["a", "b", "c", "d"])
        XCTAssertNil(lift(view))
    }

    func testListChangeDuringADragCancelsIt() throws {
        let view = try makeView()
        var events: [String] = []
        view.onEmit = { name, _ in events.append(name) }
        let p = try center(view, "a")
        view.mouseDown(with: event(.leftMouseDown, p, in: view))
        view.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: p.x, y: p.y + 50), in: view))
        XCTAssertNotNil(lift(view))
        view.runtime.set("items", .list([["id": "b", "t": "Beta"], ["id": "c", "t": "Gamma"]]))
        view.updateNow()
        XCTAssertNil(lift(view))
        view.mouseUp(with: event(.leftMouseUp, p, in: view))
        drainMainQueue()
        XCTAssertEqual(events, [])
        XCTAssertEqual(try keys(view), ["b", "c"])
    }

    func testAutoscrollPastTheBottomEdge() throws {
        let view = try makeView(height: 120)
        let scroll = try XCTUnwrap(view.firstScroll())
        let p = try center(view, "a")
        view.mouseDown(with: event(.leftMouseDown, p, in: view))
        view.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: p.x, y: p.y + 45), in: view))
        XCTAssertEqual(scroll.scrollOffset.y, 0)
        view.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: p.x, y: 130), in: view))
        XCTAssertEqual(scroll.scrollOffset.y, 10)
        view.mouseUp(with: event(.leftMouseUp, NSPoint(x: p.x, y: 130), in: view))
        waitUntil { self.lift(view) == nil }
    }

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

    func testMoveDisabledRowsStayOutOfTheDrag() throws {
        let view = try makeView(ReorderTests.lockedSource)
        var events: [String] = []
        view.onEmit = { name, args in events.append(name + ":" + args.map { $0.text }.joined(separator: ",")) }
        let start = try center(view, "a")
        let bottom = try center(view, "d")
        view.mouseDown(with: event(.leftMouseDown, start, in: view))
        view.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: start.x, y: start.y + 25), in: view))
        XCTAssertNotNil(lift(view))
        view.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: start.x, y: bottom.y + 40), in: view))
        XCTAssertEqual(try keys(view), ["b", "a", "c", "d"], "the hole stops at the last movable row")
        view.mouseUp(with: event(.leftMouseUp, NSPoint(x: start.x, y: bottom.y + 40), in: view))
        waitUntil { self.lift(view) == nil }
        XCTAssertNil(lift(view))
        XCTAssertEqual(events, ["move:0,1"])

        let c = try center(view, "c")
        view.mouseDown(with: event(.leftMouseDown, c, in: view))
        view.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: c.x, y: c.y - 25), in: view))
        view.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: c.x, y: start.y), in: view))
        XCTAssertNil(lift(view), "a move-disabled row doesn't lift")
        view.mouseUp(with: event(.leftMouseUp, NSPoint(x: c.x, y: start.y), in: view))
        drainMainQueue()
        XCTAssertEqual(try keys(view), ["b", "a", "c", "d"])
        XCTAssertEqual(events, ["move:0,1"])
    }

    func testMoveDisabledFollowsStateAndLimitsVoiceOver() throws {
        let view = try makeView(ReorderTests.lockedSource)
        XCTAssertEqual(view.moveActions(for: try row(view, "a")).map(\.name), ["Move Down"])
        XCTAssertEqual(view.moveActions(for: try row(view, "b")).map(\.name), ["Move Up"])
        XCTAssertEqual(view.moveActions(for: try row(view, "c")).map(\.name), [])
        view.runtime.set("items", .list([["id": "a", "t": "Alpha", "locked": false], ["id": "b", "t": "Beta", "locked": false], ["id": "c", "t": "Gamma", "locked": false], ["id": "d", "t": "Delta", "locked": true]]))
        view.updateNow()
        XCTAssertEqual(try keys(view), ["a", "b", "c", "d"], "a row that becomes movable updates in place")
        XCTAssertEqual(view.moveActions(for: try row(view, "b")).map(\.name), ["Move Up", "Move Down"])
        XCTAssertEqual(view.moveActions(for: try row(view, "c")).map(\.name), ["Move Up"])
    }

    func testVoiceOverMoveActions() throws {
        let view = try makeView()
        var events: [String] = []
        view.onEmit = { name, args in events.append(name + ":" + args.map { $0.text }.joined(separator: ",")) }
        XCTAssertEqual(view.moveActions(for: try row(view, "a")).map(\.name), ["Move Down"])
        XCTAssertEqual(view.moveActions(for: try row(view, "b")).map(\.name), ["Move Up", "Move Down"])
        XCTAssertEqual(view.moveActions(for: try row(view, "d")).map(\.name), ["Move Up"])
        let down = try XCTUnwrap(view.moveActions(for: try row(view, "b")).last)
        XCTAssertTrue(down.handler?() ?? false)
        XCTAssertEqual(events, ["move:1,2"])
        XCTAssertEqual(try keys(view), ["a", "c", "b", "d"])
        let elements = view.accessibilityChildren() as? [NSAccessibilityElement] ?? []
        XCTAssertTrue(elements.contains { ($0.accessibilityCustomActions() ?? []).map(\.name) == ["Move Up", "Move Down"] })
    }

    func testFirstClickInAnInactiveWindowReachesTheView() throws {
        let view = try makeView()
        XCTAssertTrue(view.acceptsFirstMouse(for: nil), "TGUIKit views accept the first mouse, so a drag in an inactive window starts at once")
    }

    func testNativeControlsTravelWithTheLiftedRow() throws {
        let context = LoomUIContext(theme: .light, localize: { $0 }, nativeControls: [.toggle], makeNativeControl: { e, _ in e.kind == .toggle ? OffsetControl() : nil })
        let view = try makeView("""
        state items = [["id": "a"], ["id": "b"], ["id": "c"]]
        Screen { Card { for item, i in items key item.id { Row(id: item.id) { RowTitle(text: item.id); Spacer(); RowSwitch(on: true) }; if i < count(items) - 1 { RowSeparator() } }.onMove { emit("move", from, to) } } }
        """, context: context)
        var toggle: Element?
        try row(view, "b").forEachDescendant { if $0.kind == .toggle { toggle = $0 } }
        let t = try XCTUnwrap(toggle)
        let control = try XCTUnwrap(view.nativeView(for: t))
        let before = control.convert(control.bounds, to: view)
        XCTAssertEqual(before, view.rect(of: t).insetBy(dx: 2, dy: 3))
        let p = NSPoint(x: 100, y: try center(view, "b").y)
        view.mouseDown(with: event(.leftMouseDown, p, in: view))
        view.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: p.x, y: p.y + 25), in: view))
        let lifted = try XCTUnwrap(lift(view))
        XCTAssertTrue(control.superview === lifted, "the native control rides in the lift view, above other rows' controls")
        XCTAssertEqual(control.convert(control.bounds, to: view), before, "lifting moves nothing on screen")
        view.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: p.x, y: p.y + 30), in: view))
        XCTAssertEqual(control.convert(control.bounds, to: view).minY, before.minY + 30)
        view.mouseUp(with: event(.leftMouseUp, NSPoint(x: p.x, y: p.y + 30), in: view))
        waitUntil { self.lift(view) == nil }
        XCTAssertFalse(control.superview === lifted)
        XCTAssertTrue(control.isDescendant(of: view))
        XCTAssertEqual(control.convert(control.bounds, to: view), view.rect(of: t).insetBy(dx: 2, dy: 3))
    }

    func testAutoscrollOnAPageWhoseHostedViewsFollowTheScroll() throws {
        let view = try makeView(height: 120)
        view.hostedViewsFollowScroll = true
        view.updateNow()
        let scroll = try XCTUnwrap(view.firstScroll())
        let p = try center(view, "a")
        view.mouseDown(with: event(.leftMouseDown, p, in: view))
        view.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: p.x, y: p.y + 45), in: view))
        view.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: p.x, y: 130), in: view))
        XCTAssertEqual(scroll.scrollOffset.y, 10)
        view.mouseUp(with: event(.leftMouseUp, NSPoint(x: p.x, y: 130), in: view))
        waitUntil { self.lift(view) == nil }
        XCTAssertNil(lift(view))
    }

    func testTheLiftedRowTakesTheShapeOfItsSlot() throws {
        let view = try makeView()
        let p = try center(view, "a")
        view.mouseDown(with: event(.leftMouseDown, p, in: view))
        view.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: p.x, y: p.y + 25), in: view))
        let lifted = try XCTUnwrap(lift(view) as? LoomLiftView)
        let shape = try XCTUnwrap(lifted.shape.path)
        let h = lifted.plate.bounds.height
        XCTAssertFalse(shape.contains(CGPoint(x: 1, y: 1)), "the first slot keeps the card's top corners")
        XCTAssertTrue(shape.contains(CGPoint(x: 1, y: h - 1)))
        view.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: p.x, y: p.y + 400), in: view))
        XCTAssertEqual(try keys(view), ["b", "c", "d", "a"])
        let last = try XCTUnwrap(lifted.shape.path)
        XCTAssertTrue(last.contains(CGPoint(x: 1, y: 1)), "a middle-to-last move squares the top corners")
        XCTAssertFalse(last.contains(CGPoint(x: 1, y: h - 2)), "and rounds the bottom ones like the card")
        let gap = try XCTUnwrap(view.renderer.reorderGap)
        let fe = try forEach(view)
        let slot = try XCTUnwrap(view.slotRect(fe.children[3]))
        XCTAssertEqual(gap.superlayer.map { view.content.convert(gap.frame, from: $0) }, slot, "the gap fills the slot the row will land in")
        view.mouseUp(with: event(.leftMouseUp, NSPoint(x: p.x, y: p.y + 400), in: view))
        waitUntil { self.lift(view) == nil }
        XCTAssertNil(view.renderer.reorderGap?.superlayer)
    }

    func testTheScreenCanConfirmTheOrderItself() throws {
        let view = try makeView("""
        state items = ["a", "b", "c", "d"]
        func without(list, i) = slice(list, 0, i) + slice(list, i + 1, count(list))
        func moved(list, from, to) = slice(without(list, from), 0, to) + [list[from]] + slice(without(list, from), to, count(list) - 1)
        Screen { Card { for item, i in items key item { Row(id: item) { RowTitle(text: item) }; if i < count(items) - 1 { RowSeparator() } }.onMove { items = moved(items, from, to) } } }
        """)
        var events: [String] = []
        view.onEmit = { name, _ in events.append(name) }
        let p = try center(view, "a")
        view.mouseDown(with: event(.leftMouseDown, p, in: view))
        view.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: p.x, y: p.y + 25), in: view))
        view.mouseDragged(with: event(.leftMouseDragged, try center(view, "c"), in: view))
        view.mouseUp(with: event(.leftMouseUp, try center(view, "c"), in: view))
        waitUntil { self.lift(view) == nil }
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "items"), .list(["b", "c", "a", "d"]))
        XCTAssertNil(try forEach(view).displayOrder)
        XCTAssertEqual(try keys(view), ["b", "c", "a", "d"])
        XCTAssertNil((try row(view, "b").renderObject as? CALayer)?.animation(forKey: "position"), "confirming the dropped order moves nothing")
        XCTAssertEqual(events, [])
    }

    func testRowsOutsideTheLoopDoNotDrag() throws {
        let view = try makeView("""
        state items = [["id": "a"], ["id": "b"]]
        Screen {
            Card {
                Row(id: "top") { RowTitle(text: "Top") }
                for item in items key item.id { RowSeparator(); Row(id: item.id) { RowTitle(text: item.id) } }.onMove { emit("move", from, to) }
            }
        }
        """)
        let p = try center(view, "top")
        view.mouseDown(with: event(.leftMouseDown, p, in: view))
        view.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: p.x, y: p.y + 60), in: view))
        XCTAssertNil(lift(view))
        view.mouseUp(with: event(.leftMouseUp, NSPoint(x: p.x, y: p.y + 60), in: view))
    }

    static let chips = """
    state items = ["a", "b", "c", "d"]
    ScrollView(.horizontal) {
        HStack(spacing: 0) {
            for item, i in items key item {
                Rect().frame(width: 80, height: 40).background(.card).id(item).onTap { emit("open", item) }
            }.onMove { emit("move", from, to) }
        }
    }
    """

    static let tabs = """
    state items = ["a", "b", "c", "d"]
    ScrollView(.horizontal) {
        Rect().frame(width: 80, height: 40).id("fixed").onTap { emit("open", "fixed") }
        for item, i in items key item {
            Rect().frame(width: 80, height: 40).id(item).onTap { emit("open", item) }
        }.onMove(hold: true) { emit("move", from, to) }
    }
    """

    func testHorizontalDragFollowsXSlidesAndDrops() throws {
        let view = try makeView(ReorderTests.chips, height: 60)
        var events: [String] = []
        view.onEmit = { name, args in events.append(name + ":" + args.map { $0.text }.joined(separator: ",")) }
        let start = try center(view, "a")
        let aRect = view.rect(of: try row(view, "a"))
        view.mouseDown(with: event(.leftMouseDown, start, in: view))
        view.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: start.x + 30, y: start.y + 15), in: view))
        XCTAssertNil(lift(view), "the drag starts only when the pointer leaves the chip sideways")
        view.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: start.x + 45, y: start.y), in: view))
        let lifted = try XCTUnwrap(lift(view) as? LoomLiftView)
        XCTAssertEqual(lifted.plate.frame, aRect)
        let c = try center(view, "c")
        view.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: c.x, y: start.y), in: view))
        XCTAssertEqual(lifted.plate.frame.minX, aRect.minX + c.x - start.x)
        XCTAssertEqual(lifted.plate.frame.minY, aRect.minY)
        XCTAssertNotNil(lifted.plate.animation(forKey: "loom.reorder.follow"), "the first move springs to the pointer")
        XCTAssertEqual(try keys(view), ["b", "c", "a", "d"])
        view.mouseUp(with: event(.leftMouseUp, NSPoint(x: c.x, y: start.y), in: view))
        waitUntil { self.lift(view) == nil }
        XCTAssertNil(lift(view))
        XCTAssertEqual(events, ["move:0,2"])
        XCTAssertEqual(view.rect(of: try row(view, "a")).minX, view.rect(of: try row(view, "c")).maxX)
        XCTAssertEqual(view.moveActions(for: try row(view, "c")).map(\.name), ["Move Earlier", "Move Later"])
    }

    func testHoldStartsTheTabDragWithoutAPlateAndDropsWithoutATap() throws {
        let originalSchedule = LoomView.scheduleLongPressWork
        var scheduled: [(delay: TimeInterval, item: DispatchWorkItem)] = []
        LoomView.scheduleLongPressWork = { delay, item in scheduled.append((delay, item)) }
        defer { LoomView.scheduleLongPressWork = originalSchedule }
        let view = try makeView(ReorderTests.tabs, height: 60)
        var events: [String] = []
        view.onEmit = { name, args in events.append(name + ":" + args.map { $0.text }.joined(separator: ",")) }
        let start = try center(view, "a")
        let aRect = view.rect(of: try row(view, "a"))
        view.mouseDown(with: event(.leftMouseDown, start, in: view))
        XCTAssertEqual(scheduled.count, 1)
        XCTAssertEqual(scheduled.first?.delay, LoomView.longPressDelay)
        view.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: start.x + 60, y: start.y), in: view))
        XCTAssertNil(lift(view), "without the hold a drag does not reorder")
        view.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: start.x + 1, y: start.y), in: view))
        scheduled.removeFirst().item.perform()
        let lifted = try XCTUnwrap(lift(view) as? LoomLiftView)
        XCTAssertNil(lifted.plate.backgroundColor, "tabs move without a plate, as ScrollableSegmentView")
        let c = try center(view, "c")
        view.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: c.x + 1, y: start.y), in: view))
        XCTAssertEqual(lifted.plate.frame.minX, aRect.minX + c.x - start.x)
        XCTAssertNil(lifted.plate.animation(forKey: "loom.reorder.follow"), "the tab follows the pointer directly")
        XCTAssertEqual(try keys(view), ["b", "c", "a", "d"])
        let bLayer = try XCTUnwrap(try row(view, "b").renderObject as? CALayer)
        let slide = try XCTUnwrap((bLayer.animationKeys() ?? []).compactMap { bLayer.animation(forKey: $0) as? CABasicAnimation }.first { $0.keyPath == "position" })
        XCTAssertEqual(slide.duration, 0.2)
        XCTAssertEqual(slide.timingFunction, CAMediaTimingFunction(name: .easeOut))
        view.mouseUp(with: event(.leftMouseUp, NSPoint(x: c.x + 1, y: start.y), in: view))
        waitUntil { self.lift(view) == nil }
        XCTAssertNil(lift(view))
        XCTAssertEqual(events, ["move:0,2"], "the press does not tap")
        view.mouseDown(with: event(.leftMouseDown, try center(view, "fixed"), in: view))
        XCTAssertTrue(scheduled.isEmpty)
        XCTAssertNil(lift(view), "items outside the loop do not move")
        view.mouseUp(with: event(.leftMouseUp, try center(view, "fixed"), in: view))
        XCTAssertEqual(events, ["move:0,2", "open:fixed"])
    }

    func testAHoldThatMovesAwayFirstStaysATap() throws {
        let originalSchedule = LoomView.scheduleLongPressWork
        var scheduled: [(delay: TimeInterval, item: DispatchWorkItem)] = []
        LoomView.scheduleLongPressWork = { delay, item in scheduled.append((delay, item)) }
        defer { LoomView.scheduleLongPressWork = originalSchedule }
        let view = try makeView(ReorderTests.tabs, height: 60)
        var events: [String] = []
        view.onEmit = { name, args in events.append(name + ":" + args.map { $0.text }.joined(separator: ",")) }
        let p = try center(view, "b")
        view.mouseDown(with: event(.leftMouseDown, p, in: view))
        XCTAssertEqual(scheduled.count, 1)
        view.mouseUp(with: event(.leftMouseUp, p, in: view))
        let firstHold = scheduled.removeFirst().item
        XCTAssertTrue(firstHold.isCancelled)
        firstHold.perform()
        XCTAssertNil(lift(view))
        XCTAssertEqual(events, ["open:b"])
        view.mouseDown(with: event(.leftMouseDown, p, in: view))
        XCTAssertEqual(scheduled.count, 1)
        view.mouseDragged(with: event(.leftMouseDragged, NSPoint(x: p.x + 5, y: p.y), in: view))
        scheduled.removeFirst().item.perform()
        XCTAssertNil(lift(view), "a pointer more than 2 pt away when the hold fires cancels it, as TGUIKit Control")
        view.mouseUp(with: event(.leftMouseUp, NSPoint(x: p.x + 5, y: p.y), in: view))
    }
}
