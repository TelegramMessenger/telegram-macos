import AppKit
import XCTest
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

extension WindowTestCase {
    func sliderPaint(_ view: any LoomPageView) throws -> (track: CALayer, fill: [CALayer], knob: CALayer) {
        let parts = view.attachmentLayers(id: "slider")
        return try (XCTUnwrap(parts.first), Array(parts.dropFirst().dropLast()), XCTUnwrap(parts.dropFirst().last))
    }
}

final class VerticalSliderTests: WindowTestCase {
    private static let volume = "ZStack(alignment: .topLeading) { Slider(value: $v, step: 0.1, vertical: true).id(\"slider\").tint(\"#0000ff\").background(\"#00ff00\").foreground(\"#ffffff\").borderColor(\"#ff0000\").offTint(\"#888888\").padding(h: 6, v: 11).frame(width: 30, height: 100) }.frame(width: 60, height: 140)"

    private func makeView(_ source: String, value: Double = 0.8) throws -> any LoomPageView {
        try mountTitled(testView("state v = \(value)\n" + source, 60, 140))
    }

    private func value(_ view: any LoomPageView) -> Double { view.value(of: "v")?.asDouble ?? -1 }

    private func mouse(_ type: NSEvent.EventType, _ view: any LoomPageView, _ e: Element, _ local: CGPoint) -> NSEvent {
        let r = view.rect(of: e)
        let p = view.convert(NSPoint(x: r.minX + local.x, y: r.minY + local.y), to: nil)
        return NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: 0, windowNumber: view.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    private func wheel(_ view: any LoomPageView, _ e: Element, _ delta: Int32) throws {
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: delta, wheel2: 0, wheel3: 0))
        let r = view.rect(of: e)
        event.location = view.convert(CGPoint(x: r.midX, y: r.midY), to: nil)
        view.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: event)))
        view.updateNow()
    }

    func testLaysOutLikeHorizontalSliderControl() throws {
        let view = try makeView(Self.volume)
        let layer = try sliderPaint(view)
        XCTAssertEqual(view.rect(of: try firstElement(view, .slider)).size, CGSize(width: 30, height: 100))
        XCTAssertEqual(layer.track.frame, CGRect(x: 13, y: 20, width: 4, height: 60))
        XCTAssertEqual(layer.track.cornerRadius, 2)
        XCTAssertEqual(layer.knob.frame, CGRect(x: 6, y: 23, width: 18, height: 18))
        let fill = try XCTUnwrap(layer.fill.first)
        XCTAssertEqual(fill.frame, CGRect(x: 13, y: 32, width: 4, height: 48))
        XCTAssertEqual(layer.knob.cornerRadius, 9)
        XCTAssertEqual(layer.knob.borderWidth, 2)
        XCTAssertEqual(layer.knob.borderColor, LoomTheme.rgb(0xff0000))
        XCTAssertEqual(layer.knob.backgroundColor, LoomTheme.rgb(0xffffff))
        XCTAssertEqual(fill.backgroundColor, LoomTheme.rgb(0x0000ff))
        XCTAssertEqual(layer.track.backgroundColor, LoomTheme.rgb(0x00ff00))
        XCTAssertEqual(layer.knob.shadowRadius, 5)
        XCTAssertEqual(layer.knob.shadowOffset, CGSize(width: 0, height: 2))
        XCTAssertEqual(layer.knob.shadowOpacity, 1)
        XCTAssertNil(layer.knob.contents)

        view.setAndUpdate("v", .double(0))
        let empty = try sliderPaint(view)
        XCTAssertEqual(empty.knob.frame.minY, 71)
        XCTAssertEqual(empty.fill.reduce(CGFloat.zero) { $0 + $1.frame.height }, 0)
        XCTAssertEqual(empty.knob.borderColor, LoomTheme.rgb(0x888888), "the ring takes offTint at the minimum, as legacy's grayIcon border at 0")

        view.setAndUpdate("v", .double(1))
        let full = try sliderPaint(view)
        XCTAssertEqual(full.knob.frame.minY, 11)
        XCTAssertEqual(try XCTUnwrap(full.fill.first).frame, CGRect(x: 13, y: 20, width: 4, height: 60))
    }

    func testHorizontalSliderKeepsItsLookAfterLeavingVertical() throws {
        let view = try makeView("state vertical = true\nZStack { Slider(value: $v, vertical: vertical).id(\"slider\").frame(width: 30, height: 22) }")
        XCTAssertEqual(try XCTUnwrap(view.attachmentLayers(id: "slider").last).borderWidth, 2)
        view.setAndUpdate("vertical", .bool(false))
        let layer = try sliderPaint(view)
        XCTAssertEqual(layer.track.frame.height, 4)
        XCTAssertEqual(layer.knob.borderWidth, 0)
        XCTAssertEqual(layer.knob.shadowOpacity, 0.25)
        XCTAssertEqual(layer.knob.shadowRadius, 2)
        XCTAssertEqual(layer.knob.frame.width, 22)
    }

    func testClickDragAndWheelMoveTheValueAsLegacy() throws {
        let view = try makeView(Self.volume)
        let e = try firstElement(view, .slider)
        XCTAssertEqual(value(view), 0.8)

        view.mouseDown(with: mouse(.leftMouseDown, view, e, CGPoint(x: 3, y: 62)))
        XCTAssertEqual(value(view), 0.8, "a click lands on mouse-up, as the legacy Control's .Click")
        view.mouseDragged(with: mouse(.leftMouseDragged, view, e, CGPoint(x: 3, y: 30)))
        XCTAssertEqual(value(view), 0.8, "a press off the knob doesn't drag")
        view.mouseUp(with: mouse(.leftMouseUp, view, e, CGPoint(x: 3, y: 62)))
        view.updateNow()
        XCTAssertEqual(value(view), 0.3, accuracy: 0.0001, "1 - round(42 / 60 * 10) / 10")

        let thumb = try sliderPaint(view).knob
        let knob = thumb.convert(thumb.bounds, to: view.layer)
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
        let e = try firstElement(view, .slider)
        let thumb = try sliderPaint(view).knob
        let knob = thumb.convert(thumb.bounds, to: view.layer)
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
        let e = try firstElement(view, .slider)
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
        let view = try makeView("ZStack(alignment: .topLeading) { Slider(v, vertical: true).padding(h: 6, v: 11).frame(width: 30, height: 100).id(\"target\").onChange { emit(\"volume\", newValue) } }.frame(width: 60, height: 140)", value: 0.5)
        var got: [Double] = []
        view.onEmit = { _, args in got.append(args.first?.asDouble ?? -1) }
        let e = try XCTUnwrap(view.element(withId: "target"))
        try wheel(view, e, 6)
        try wheel(view, e, 200)
        XCTAssertEqual(got.count, 2)
        XCTAssertEqual(try XCTUnwrap(got.first), 0.6, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(got.dropFirst(1).first), 1)
    }

    func testAPressLeavesTheFirstResponderWhenTheViewTakesNoFocus() throws {
        let view = try makeView(Self.volume)
        view.acceptsFocus = false
        let window = try XCTUnwrap(view.window)
        window.makeFirstResponder(nil)
        let before = window.firstResponder
        let e = try firstElement(view, .slider)
        let thumb = try sliderPaint(view).knob
        let knob = thumb.convert(thumb.bounds, to: view.layer)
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
        _ = try sliderPaint(view)
        for x in [0.0, 0.0, 1.0] {
            XCTAssertTrue(view.handle("volume", [.double(x)]))
            view.updateNow()
            XCTAssertEqual(try sliderPaint(view).knob.frame.minY, x == 0 ? 71 : 11)
        }
        XCTAssertEqual(got, [0, 0, 1], "as legacy popover.value, an unchanged value is reported again")
    }

    func testHorizontalSlidersLeaveTheWheelToTheScroll() throws {
        let view = try makeView("ZStack(alignment: .topLeading) { Slider(value: $v).frame(width: 30, height: 22) }.frame(width: 60, height: 140)", value: 0.5)
        let e = try firstElement(view, .slider)
        try wheel(view, e, 200)
        XCTAssertEqual(value(view), 0.5)
        XCTAssertFalse(e.style.vertical)
    }
}
