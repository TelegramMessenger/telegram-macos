import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class VerticalSliderTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private static let volume = "ZStack(alignment: .topLeading) { Slider(value: $v, step: 0.1, vertical: true).tint(\"#0000ff\").background(\"#00ff00\").foreground(\"#ffffff\").borderColor(\"#ff0000\").offTint(\"#888888\").padding(h: 6, v: 11).frame(width: 30, height: 100) }.frame(width: 60, height: 140)"

    private func makeView(_ source: String, value: Double = 0.8) throws -> LoomView {
        let doc = try LoomCompiler.compile("state v = \(value)\n" + source, prelude: LoomPrelude.telegram)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(x: 0, y: 0, width: 60, height: 140))
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    private func slider(_ view: LoomView) throws -> Element {
        var found: Element?
        view.runtime.root.forEachDescendant { if found == nil, $0.kind == .slider { found = $0 } }
        return try XCTUnwrap(found)
    }

    private func value(_ view: LoomView) -> Double { view.runtime.value(of: "v")?.asDouble ?? -1 }

    private func mouse(_ type: NSEvent.EventType, _ view: LoomView, _ e: Element, _ local: CGPoint) -> NSEvent {
        let r = view.rect(of: e)
        let p = view.convert(NSPoint(x: r.minX + local.x, y: r.minY + local.y), to: nil)
        return NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: 0, windowNumber: view.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    private func wheel(_ view: LoomView, _ e: Element, _ delta: Int32) throws {
        let event = try XCTUnwrap(NSEvent(cgEvent: try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: delta, wheel2: 0, wheel3: 0))))
        let r = view.rect(of: e)
        view.scrollWheel(with: event, at: CGPoint(x: r.midX, y: r.midY))
        view.updateNow()
    }

    func testLaysOutLikeHorizontalSliderControl() throws {
        let view = try makeView(Self.volume)
        let e = try slider(view)
        let layer = try XCTUnwrap(e.renderObject as? BarLayer)
        XCTAssertEqual(layer.bounds.size, CGSize(width: 30, height: 100))
        XCTAssertEqual(layer.track.frame, CGRect(x: 13, y: 20, width: 4, height: 60))
        XCTAssertEqual(layer.track.cornerRadius, 2)
        XCTAssertEqual(layer.knob.frame, CGRect(x: 6, y: 23, width: 18, height: 18))
        XCTAssertEqual(layer.fill.frame, CGRect(x: 13, y: 32, width: 4, height: 48))
        XCTAssertEqual(layer.knob.cornerRadius, 9)
        XCTAssertEqual(layer.knob.borderWidth, 2)
        XCTAssertEqual(layer.knob.borderColor, LoomTheme.rgb(0xff0000))
        XCTAssertEqual(layer.knob.backgroundColor, LoomTheme.rgb(0xffffff))
        XCTAssertEqual(layer.fill.backgroundColor, LoomTheme.rgb(0x0000ff))
        XCTAssertEqual(layer.track.backgroundColor, LoomTheme.rgb(0x00ff00))
        XCTAssertEqual(layer.knob.shadowRadius, 5)
        XCTAssertEqual(layer.knob.shadowOffset, CGSize(width: 0, height: 2))
        XCTAssertEqual(layer.knob.shadowOpacity, 1)
        XCTAssertNil(layer.knob.contents)

        view.runtime.set("v", .double(0))
        view.updateNow()
        XCTAssertEqual(layer.knob.frame.minY, 71)
        XCTAssertEqual(layer.fill.frame.height, 0)
        XCTAssertEqual(layer.knob.borderColor, LoomTheme.rgb(0x888888), "the ring takes offTint at the minimum, as legacy's grayIcon border at 0")

        view.runtime.set("v", .double(1))
        view.updateNow()
        XCTAssertEqual(layer.knob.frame.minY, 11)
        XCTAssertEqual(layer.fill.frame, CGRect(x: 13, y: 20, width: 4, height: 60))
    }

    func testHorizontalSliderKeepsItsLookAfterLeavingVertical() throws {
        let view = try makeView("state vertical = true\nZStack { Slider(value: $v, vertical: vertical).frame(width: 30, height: 22) }")
        let layer = try XCTUnwrap(try slider(view).renderObject as? BarLayer)
        view.runtime.set("vertical", .bool(false))
        view.updateNow()
        XCTAssertEqual(layer.track.frame.height, 4)
        XCTAssertEqual(layer.knob.borderWidth, 0)
        XCTAssertEqual(layer.knob.shadowOpacity, 0.25)
        XCTAssertEqual(layer.knob.shadowRadius, 2)
        XCTAssertEqual(layer.knob.frame.width, 22)
    }

    func testClickDragAndWheelMoveTheValueAsLegacy() throws {
        let view = try makeView(Self.volume)
        let e = try slider(view)
        XCTAssertEqual(value(view), 0.8)

        view.mouseDown(with: mouse(.leftMouseDown, view, e, CGPoint(x: 3, y: 62)))
        XCTAssertEqual(value(view), 0.8, "a click lands on mouse-up, as the legacy Control's .Click")
        view.mouseDragged(with: mouse(.leftMouseDragged, view, e, CGPoint(x: 3, y: 30)))
        XCTAssertEqual(value(view), 0.8, "a press off the knob doesn't drag")
        view.mouseUp(with: mouse(.leftMouseUp, view, e, CGPoint(x: 3, y: 62)))
        view.updateNow()
        XCTAssertEqual(value(view), 0.3, accuracy: 0.0001, "1 - round(42 / 60 * 10) / 10")

        let knob = try XCTUnwrap(e.renderObject as? BarLayer).knob.frame
        let center = CGPoint(x: knob.midX, y: knob.midY)
        view.mouseDown(with: mouse(.leftMouseDown, view, e, center))
        view.mouseDragged(with: mouse(.leftMouseDragged, view, e, CGPoint(x: center.x, y: center.y - 10)))
        view.mouseDragged(with: mouse(.leftMouseDragged, view, e, CGPoint(x: center.x + 4, y: center.y - 19)))
        view.mouseUp(with: mouse(.leftMouseUp, view, e, CGPoint(x: center.x + 4, y: center.y - 19)))
        view.updateNow()
        XCTAssertEqual(value(view), 0.3 + 19.0 / 60.0, accuracy: 0.0001, "the knob follows the pointer by 1/track per point, unsnapped")

        let after = value(view)
        view.mouseDown(with: mouse(.leftMouseDown, view, e, CGPoint(x: 15, y: 90)))
        view.mouseUp(with: mouse(.leftMouseUp, view, e, CGPoint(x: 40, y: 90)))
        view.updateNow()
        XCTAssertEqual(value(view), after, "a release outside the slider is no click")

        try wheel(view, e, 200)
        XCTAssertEqual(value(view), 1)
        try wheel(view, e, -200)
        XCTAssertEqual(value(view), 0)
    }

    func testDragAccumulatesBetweenFlushesAndClampsEveryEvent() throws {
        let view = try makeView(Self.volume, value: 0.5)
        let e = try slider(view)
        let knob = try XCTUnwrap(e.renderObject as? BarLayer).knob.frame
        let center = CGPoint(x: knob.midX, y: knob.midY)
        view.mouseDown(with: mouse(.leftMouseDown, view, e, center))
        view.mouseDragged(with: mouse(.leftMouseDragged, view, e, CGPoint(x: center.x, y: center.y - 6)))
        view.mouseDragged(with: mouse(.leftMouseDragged, view, e, CGPoint(x: center.x, y: center.y - 12)))
        XCTAssertEqual(value(view), 0.7, accuracy: 0.0001)
        view.mouseDragged(with: mouse(.leftMouseDragged, view, e, CGPoint(x: center.x, y: center.y - 200)))
        XCTAssertEqual(value(view), 1)
        view.mouseDragged(with: mouse(.leftMouseDragged, view, e, CGPoint(x: center.x, y: center.y - 194)))
        XCTAssertEqual(value(view), 0.9, accuracy: 0.0001, "moving back from past the end moves the knob at once, as legacy's per-event delta")
        view.mouseUp(with: mouse(.leftMouseUp, view, e, CGPoint(x: center.x, y: center.y - 194)))
    }

    func testAWheelEventThroughTheWindowMovesTheSlider() throws {
        let view = try makeView(Self.volume, value: 0.5)
        let window = try XCTUnwrap(view.window)
        window.setFrameOrigin(.zero)
        let e = try slider(view)
        let r = view.rect(of: e)
        let inWindow = view.convert(NSPoint(x: r.midX, y: r.midY), to: nil)
        XCTAssertTrue(window.contentView?.hitTest(inWindow) === view)
        let onScreen = window.convertPoint(toScreen: inWindow)
        let cg = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: 6, wheel2: 0, wheel3: 0))
        cg.location = CGPoint(x: onScreen.x, y: (NSScreen.screens.first?.frame.height ?? 0) - onScreen.y)
        let event = try XCTUnwrap(NSEvent(cgEvent: cg))
        view.scrollWheel(with: event)
        view.updateNow()
        XCTAssertEqual(value(view), 0.6, accuracy: 0.0001)
    }

    func testOnChangeGetsEveryWheelStep() throws {
        let view = try makeView("ZStack(alignment: .topLeading) { Slider(v, vertical: true).padding(h: 6, v: 11).frame(width: 30, height: 100).onChange { emit(\"volume\", newValue) } }.frame(width: 60, height: 140)", value: 0.5)
        var got: [Double] = []
        view.onEmit = { _, args in got.append(args.first?.asDouble ?? -1) }
        let e = try slider(view)
        try wheel(view, e, 6)
        try wheel(view, e, 200)
        XCTAssertEqual(got.count, 2)
        XCTAssertEqual(got[0], 0.6, accuracy: 0.0001)
        XCTAssertEqual(got[1], 1)
    }

    func testAPressLeavesTheFirstResponderWhenTheViewTakesNoFocus() throws {
        let view = try makeView(Self.volume)
        view.acceptsFocus = false
        let window = try XCTUnwrap(view.window)
        window.makeFirstResponder(nil)
        let before = window.firstResponder
        let e = try slider(view)
        let knob = try XCTUnwrap(e.renderObject as? BarLayer).knob.frame
        view.mouseDown(with: mouse(.leftMouseDown, view, e, CGPoint(x: knob.midX, y: knob.midY)))
        view.mouseUp(with: mouse(.leftMouseUp, view, e, CGPoint(x: knob.midX, y: knob.midY)))
        view.mouseDown(with: mouse(.leftMouseDown, view, e, CGPoint(x: 3, y: 62)))
        view.mouseUp(with: mouse(.leftMouseUp, view, e, CGPoint(x: 3, y: 62)))
        XCTAssertTrue(window.firstResponder === before)
        XCTAssertFalse(window.firstResponder === view)
    }

    func testAPushedValueMovesTheKnobAndReEmitsEveryTime() throws {
        let view = try makeView("on volume(x) { v = x\n emit(\"volume\", x) }\n" + Self.volume)
        var got: [Double] = []
        view.onEmit = { _, args in got.append(args.first?.asDouble ?? -1) }
        let layer = try XCTUnwrap(try slider(view).renderObject as? BarLayer)
        for x in [0.0, 0.0, 1.0] {
            XCTAssertTrue(view.handle("volume", [.double(x)]))
            view.updateNow()
            XCTAssertEqual(layer.knob.frame.minY, x == 0 ? 71 : 11)
        }
        XCTAssertEqual(got, [0, 0, 1], "as legacy popover.value, an unchanged value is reported again")
    }

    func testHorizontalSlidersLeaveTheWheelToTheScroll() throws {
        let view = try makeView("ZStack(alignment: .topLeading) { Slider(value: $v).frame(width: 30, height: 22) }.frame(width: 60, height: 140)", value: 0.5)
        let e = try slider(view)
        try wheel(view, e, 200)
        XCTAssertEqual(value(view), 0.5)
        XCTAssertFalse(view.renderer.hasVerticalSlider)
    }
}
