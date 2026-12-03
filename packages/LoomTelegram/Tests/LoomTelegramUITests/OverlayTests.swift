import AppKit
import XCTest
@testable import LoomCore
@testable import LoomUI
import LoomCompiler
import LoomTelegram

final class OverlayTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private func makeView(_ source: String) throws -> LoomView {
        let doc = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(x: 0, y: 0, width: 240, height: 120))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 240, height: 120), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    private func overlay(_ view: LoomView) throws -> Element {
        var found: Element?
        view.runtime.root.forEachDescendant { if found == nil, $0.kind == .button { found = $0 } }
        return try XCTUnwrap(found)
    }

    private func mouse(_ type: NSEvent.EventType, at e: Element, in view: LoomView, dx: CGFloat = 0) -> NSEvent {
        let r = view.rect(of: e)
        let p = view.convert(NSPoint(x: r.midX + dx, y: r.midY), to: nil)
        return NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: 0, windowNumber: view.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    private func background(_ e: Element) -> CGColor? { (e.renderObject as? CALayer)?.backgroundColor }

    private let row = "ZStack(alignment: .topLeading) { Text(\"English\") Overlay(hover: \"track\", highlight: \"surface\", enabled: on).onTap { taps += 1 }.onHover { inside = hovering; changes += 1 } }.frame(width: 200, height: 40)"

    func testOnHoverSurvivesTheBinaryRoundTrip() throws {
        let doc = try LoomCompiler.compile("Rect().onHover { emit(\"h\", hovering) }")
        let decoded = try Document(data: doc.encoded())
        XCTAssertTrue(decoded.nodes.contains { $0.props.contains { $0.key == .onHover } })
    }

    func testOnHoverRunsOnceOnEnterAndOnceOnLeave() throws {
        let view = try makeView("state on = true\nstate taps = 0\nstate inside = false\nstate changes = 0\nVStack { \(row) }")
        XCTAssertTrue(view.runtime.hoverHandlers)
        let o = try overlay(view)
        view.mouseMoved(with: mouse(.mouseMoved, at: o, in: view))
        view.mouseMoved(with: mouse(.mouseMoved, at: o, in: view, dx: 10))
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "inside"), .bool(true))
        XCTAssertEqual(view.runtime.value(of: "changes"), .int(1))
        view.mouseExited(with: mouse(.mouseMoved, at: o, in: view, dx: 500))
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "inside"), .bool(false))
        XCTAssertEqual(view.runtime.value(of: "changes"), .int(2))
    }

    func testOverlayHoversPressesWithoutDimmingAndTaps() throws {
        let view = try makeView("state on = true\nstate taps = 0\nstate inside = false\nstate changes = 0\nVStack { \(row) }")
        let o = try overlay(view)
        let theme = view.theme
        XCTAssertNil(background(o))
        view.mouseMoved(with: mouse(.mouseMoved, at: o, in: view))
        XCTAssertEqual(background(o), theme.colors["track"])
        view.mouseDown(with: mouse(.leftMouseDown, at: o, in: view))
        XCTAssertEqual(background(o), theme.colors["surface"])
        XCTAssertEqual((o.renderObject as? CALayer)?.opacity, 1)
        view.mouseUp(with: mouse(.leftMouseUp, at: o, in: view))
        view.updateNow()
        XCTAssertEqual(background(o), theme.colors["track"])
        XCTAssertEqual(view.runtime.value(of: "taps"), .int(1))
    }

    func testDisabledOverlayIgnoresHoverPressAndTap() throws {
        let view = try makeView("state on = false\nstate taps = 0\nstate inside = false\nstate changes = 0\nVStack { \(row) }")
        let o = try overlay(view)
        view.mouseMoved(with: mouse(.mouseMoved, at: o, in: view))
        view.mouseDown(with: mouse(.leftMouseDown, at: o, in: view))
        XCTAssertNil(background(o))
        view.mouseUp(with: mouse(.leftMouseUp, at: o, in: view))
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "taps"), .int(0))
        XCTAssertEqual(view.runtime.value(of: "changes"), .int(0))
    }

    func testOverlayFillsAContentSizedStack() throws {
        let view = try makeView("VStack(alignment: .leading) { ZStack(alignment: .topLeading) { VStack(spacing: 0) { Text(\"English\") }.padding(leading: 20, top: 12, bottom: 12, trailing: 20) Overlay(highlight: \"surface\").onTap { emit(\"tap\") } } }")
        let o = try overlay(view)
        let stack = try XCTUnwrap(o.layoutParent)
        XCTAssertGreaterThan(stack.frame.height, 24)
        XCTAssertEqual(o.frame.size, stack.frame.size)
        XCTAssertEqual(o.frame.origin, .zero)
    }

    func testDocumentsWithoutOnHoverDoNotLookForIt() throws {
        let view = try makeView("VStack { ZStack { Text(\"English\") Overlay(highlight: \"surface\").onTap { emit(\"tap\") } }.frame(width: 200, height: 40) }")
        XCTAssertFalse(view.runtime.hoverHandlers)
    }

    func testHoveredOverlayViewIsReleased() throws {
        weak var weakView: LoomView?
        autoreleasepool {
            let view = try? makeView("state on = true\nstate taps = 0\nstate inside = false\nstate changes = 0\nVStack { \(row) }")
            if let view = view, let o = try? overlay(view) { view.mouseMoved(with: mouse(.mouseMoved, at: o, in: view)); view.mouseDown(with: mouse(.leftMouseDown, at: o, in: view)) }
            weakView = view
            windows.forEach { $0.contentView = nil; $0.close() }
            windows = []
        }
        let deadline = Date().addingTimeInterval(5)
        while weakView != nil && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        XCTAssertNil(weakView)
    }
}
