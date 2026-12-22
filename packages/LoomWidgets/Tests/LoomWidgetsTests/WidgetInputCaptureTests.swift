import AppKit
import XCTest
import LoomCompiler
import LoomCore
@_spi(LoomTools) import LoomUI
@testable import LoomWidgets

private final class CaptureWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var occlusionState: NSWindow.OcclusionState { [.visible] }
}

final class WidgetInputCaptureTests: XCTestCase {
    private var locks = 0
    private var unlocks = 0
    private var savedCapture = LoomView.pointerCapture
    private var savedActive = LoomView.appIsActive
    private var windows: [NSWindow] = []

    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
        savedCapture = LoomView.pointerCapture
        savedActive = LoomView.appIsActive
        LoomView.pointerCapture = LoomPointerCapture(lock: { [weak self] in self?.locks += 1 }, unlock: { [weak self] in self?.unlocks += 1 })
        LoomView.appIsActive = { true }
    }

    override func tearDown() {
        LoomView.releaseActivePointerLock()
        windows.forEach { $0.close() }
        windows = []
        LoomView.pointerCapture = savedCapture
        LoomView.appIsActive = savedActive
        XCTAssertEqual(locks, unlocks)
        super.tearDown()
    }

    private func makeHost(_ source: String) throws -> (LoomWidgetHostView, LoomView, NSWindow, NSTextView) {
        let window = CaptureWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 220), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        windows.append(window)
        let content = try XCTUnwrap(window.contentView)
        let draft = NSTextView(frame: NSRect(x: 0, y: 0, width: 360, height: 40))
        content.addSubview(draft)
        let host = LoomWidgetHostView()
        let document = try LoomCompiler.compile(source, trust: .untrusted)
        let session = LoomWidgetSession(document: document, state: [:], theme: .light, locale: "en", canRequest: false, ask: { _ in }, request: { _, _ in })
        let view = session.makeView(width: 360)
        view.frame = NSRect(x: 0, y: 44, width: 360, height: 160)
        content.addSubview(view)
        host.captureHint = "Press Esc to exit"
        host.display(view)
        host.setPlayable(true)
        XCTAssertTrue(LoomWidgetHostView.router(for: view) === host)
        host.returnToInput = { window.makeFirstResponder(draft) }
        window.makeFirstResponder(draft)
        view.updateNow()
        return (host, view, window, draft)
    }

    private func click(_ view: LoomView, _ p: CGPoint = CGPoint(x: 180, y: 80)) throws {
        let window = try XCTUnwrap(view.window)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: view.convert(p, to: nil), modifierFlags: [], timestamp: 0,
                                                         windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            if type == .leftMouseDown { view.mouseDown(with: event) } else { view.mouseUp(with: event) }
        }
    }

    private func key(_ code: UInt16, _ text: String, _ window: NSWindow, modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: window.windowNumber,
                                       context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code))
    }

    private func move(_ dx: Int64, _ dy: Int64) throws -> NSEvent {
        let cg = try XCTUnwrap(CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: .zero, mouseButton: .left))
        cg.setIntegerValueField(.mouseEventDeltaX, value: dx)
        cg.setIntegerValueField(.mouseEventDeltaY, value: dy)
        return try XCTUnwrap(NSEvent(cgEvent: cg))
    }

    private func scroll(_ dy: Int32, phase: Int64, momentum: Int64 = 0, over view: NSView, at p: CGPoint) throws -> NSEvent {
        let window = try XCTUnwrap(view.window)
        XCTAssertEqual(window.frame.origin, .zero)
        let screenPoint = view.convert(p, to: nil)
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        let cg = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: dy, wheel2: 0, wheel3: 0))
        cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        cg.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
        cg.location = CGPoint(x: screenPoint.x, y: top - screenPoint.y)
        return try XCTUnwrap(NSEvent(cgEvent: cg))
    }

    private func magnify(_ amount: Double, phase: Int64, over view: NSView, at p: CGPoint) throws -> NSEvent {
        let screenPoint = view.convert(p, to: nil)
        let cg = try XCTUnwrap(CGEvent(source: nil))
        cg.type = try XCTUnwrap(CGEventType(rawValue: 29))
        cg.setIntegerValueField(try XCTUnwrap(CGEventField(rawValue: 110)), value: 8)
        cg.setDoubleValueField(try XCTUnwrap(CGEventField(rawValue: 113)), value: amount)
        cg.setIntegerValueField(try XCTUnwrap(CGEventField(rawValue: 132)), value: phase)
        cg.location = CGPoint(x: screenPoint.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - screenPoint.y)
        let event = try XCTUnwrap(NSEvent(cgEvent: cg))
        XCTAssertEqual(event.type, .magnify)
        return event
    }

    private func number(_ view: LoomView, _ name: String) -> Double {
        view.runtime.value(of: name)?.asDouble ?? .nan
    }

    func testAClickCapturesTheMouseAndOneEscapeReleasesEverything() throws {
        let (host, view, window, draft) = try makeHost("""
        state yaw = 0.0
        state wheel = 0.0
        state keys = ""
        state playing = false
        on key(code) { keys = keys + code + "," }
        Rect().frame(width: 360, height: 160).fill("#223344")
            .onLook {
                yaw = yaw + dx
                playing = locked
            }
            .onScroll { wheel = wheel + dy }
        """)
        try click(view)
        XCTAssertTrue(window.firstResponder === view)
        XCTAssertTrue(view.pointerLocked)
        XCTAssertTrue(view.inputCaptureHintShown)
        XCTAssertEqual(view.runtime.value(of: "playing"), .bool(true))

        XCTAssertTrue(host.route(try move(5, 2)))
        XCTAssertTrue(host.route(try move(1, 0)))
        view.flushPointerLook()
        XCTAssertEqual(number(view, "yaw"), 6, accuracy: 0.001)

        XCTAssertTrue(host.route(try scroll(-3, phase: 1, over: view, at: CGPoint(x: 180, y: 80))))
        XCTAssertNotEqual(number(view, "wheel"), 0)

        XCTAssertFalse(host.route(try key(0, "a", window, modifiers: .command)))
        XCTAssertTrue(view.pointerLocked)

        XCTAssertTrue(host.route(try key(53, "\u{1b}", window)))
        XCTAssertFalse(view.pointerLocked)
        XCTAssertTrue(window.firstResponder === draft)
        XCTAssertFalse(view.inputCaptureHintShown)
        XCTAssertEqual(view.runtime.value(of: "keys"), .string("escape,"))
        XCTAssertEqual(view.runtime.value(of: "playing"), .bool(false))
        XCTAssertFalse(host.route(try move(5, 0)))
        XCTAssertEqual(locks, 1)
        XCTAssertEqual(unlocks, 1)
    }

    func testFocusShowsTheHintAndLeavingTheViewportReleasesTheLock() throws {
        let (host, view, window, _) = try makeHost("""
        state yaw = 0.0
        Rect().frame(width: 360, height: 160).onLook { yaw = yaw + dx }
        """)
        try click(view)
        XCTAssertTrue(view.pointerLocked)
        host.setInViewport(false)
        XCTAssertFalse(view.pointerLocked)
        XCTAssertFalse(window.firstResponder === view)

        host.setInViewport(true)
        try click(view)
        XCTAssertTrue(view.pointerLocked)
        XCTAssertFalse(host.route(try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: view.convert(CGPoint(x: 180, y: 80), to: nil), modifierFlags: [],
                                                                  timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))))
        XCTAssertFalse(view.pointerLocked)
        XCTAssertTrue(window.firstResponder === view)
    }

    func testGesturesOverAFocusedWidgetGoToItsHandlersAndOthersReachTheChat() throws {
        let (host, view, window, _) = try makeHost("""
        state wheel = 0.0
        state presses = 0
        VStack(spacing: 0) {
            Rect().frame(width: 360, height: 80).onScroll { wheel = wheel + dy }
            Rect().frame(width: 360, height: 80).onTap { presses += 1 }
        }
        """)
        try click(view, CGPoint(x: 180, y: 120))
        XCTAssertTrue(window.firstResponder === view)
        XCTAssertFalse(view.pointerLocked)
        let over = CGPoint(x: 180, y: 40)
        let beside = CGPoint(x: 180, y: 120)
        XCTAssertTrue(host.route(try scroll(-2, phase: 1, over: view, at: over)))
        XCTAssertTrue(host.route(try scroll(-2, phase: 2, over: view, at: beside)))
        XCTAssertTrue(host.route(try scroll(0, phase: 4, over: view, at: beside)))
        XCTAssertTrue(host.route(try scroll(-1, phase: 0, momentum: 2, over: view, at: beside)))
        XCTAssertEqual(number(view, "wheel"), -5, accuracy: 0.001)
        XCTAssertFalse(host.route(try scroll(-2, phase: 1, over: view, at: beside)))
        XCTAssertFalse(host.route(try scroll(-2, phase: 2, over: view, at: over)))
        XCTAssertEqual(number(view, "wheel"), -5, accuracy: 0.001)
    }

    func testAPinchStaysWithTheWidgetItBeganOver() throws {
        let (host, view, _, _) = try makeHost("""
        state pinches = 0
        state presses = 0
        VStack(spacing: 0) {
            Rect().frame(width: 360, height: 80).onMagnify { pinches += 1 }
            Rect().frame(width: 360, height: 80).onTap { presses += 1 }
        }
        """)
        try click(view, CGPoint(x: 180, y: 120))
        let over = CGPoint(x: 180, y: 40)
        let beside = CGPoint(x: 180, y: 120)
        XCTAssertTrue(host.route(try magnify(0.1, phase: 1, over: view, at: over)))
        XCTAssertTrue(host.route(try magnify(0.1, phase: 2, over: view, at: beside)))
        XCTAssertTrue(host.route(try magnify(0, phase: 4, over: view, at: beside)))
        XCTAssertFalse(host.route(try magnify(0.1, phase: 1, over: view, at: beside)))
        XCTAssertFalse(host.route(try magnify(0.1, phase: 2, over: view, at: over)))
        XCTAssertGreaterThan(number(view, "pinches"), 0)
    }
}
