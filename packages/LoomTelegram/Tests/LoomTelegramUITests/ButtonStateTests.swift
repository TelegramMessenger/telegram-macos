import AppKit
import XCTest
@testable import LoomCore
@testable import LoomUI
import LoomCompiler
import LoomTelegram

final class ButtonStateTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        LoomView.longPressDelay = 0.35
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

    private func button(_ view: LoomView) throws -> Element {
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

    func testNewPropertiesSurviveTheBinaryRoundTrip() throws {
        let doc = try LoomCompiler.compile("Button { Text(\"A\") }.hoverColor(.track).pressOpacity(1).onLongPress { emit(\"long\") }")
        let decoded = try Document(data: doc.encoded())
        for key in [PropKey.hoverColor, .pressOpacity, .onLongPress] {
            XCTAssertTrue(decoded.nodes.contains { $0.props.contains { $0.key == key } }, "\(key)")
        }
    }

    func testHoverPressAndReleaseFollowTGUIKitStates() throws {
        let view = try makeView("VStack { TextButton(title: \"Send\", width: 200, height: 40, background: \"card\", hover: \"track\", highlight: \"surface\").onTap { emit(\"tap\") } }")
        let b = try button(view)
        let theme = view.theme
        XCTAssertEqual(background(b), theme.colors["card"])
        view.mouseMoved(with: mouse(.mouseMoved, at: b, in: view))
        XCTAssertEqual(background(b), theme.colors["track"])
        view.mouseDown(with: mouse(.leftMouseDown, at: b, in: view))
        XCTAssertEqual(background(b), theme.colors["surface"])
        XCTAssertEqual((b.renderObject as? CALayer)?.opacity, 1)
        view.mouseUp(with: mouse(.leftMouseUp, at: b, in: view))
        XCTAssertEqual(background(b), theme.colors["track"])
        view.mouseExited(with: mouse(.mouseMoved, at: b, in: view, dx: 500))
        XCTAssertEqual(background(b), theme.colors["card"])
    }

    func testPressColorAndPressScaleApplyTogether() throws {
        let view = try makeView("VStack { TextButton(title: \"Send\", width: 200, height: 40, highlight: \"surface\", scale: 1.03).onTap { emit(\"tap\") } }")
        let b = try button(view)
        view.mouseDown(with: mouse(.leftMouseDown, at: b, in: view))
        XCTAssertEqual(background(b), view.theme.colors["surface"])
        XCTAssertNotNil((b.renderObject as? CALayer)?.animation(forKey: LoomView.pressScaleKey))
        view.mouseUp(with: mouse(.leftMouseUp, at: b, in: view))
    }

    func testDisabledButtonIgnoresHoverPressAndTap() throws {
        let view = try makeView("state taps = 0\nVStack { TextButton(title: \"Send\", width: 200, height: 40, background: \"card\", hover: \"track\", highlight: \"surface\", enabled: false).onTap { taps += 1 } }")
        let b = try button(view)
        view.mouseMoved(with: mouse(.mouseMoved, at: b, in: view))
        XCTAssertEqual(background(b), view.theme.colors["card"])
        view.mouseDown(with: mouse(.leftMouseDown, at: b, in: view))
        XCTAssertEqual(background(b), view.theme.colors["card"])
        view.mouseUp(with: mouse(.leftMouseUp, at: b, in: view))
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "taps"), .int(0))
    }

    func testSelectedShowsTheHighlightBackground() throws {
        let view = try makeView("VStack { ImageButton(image: \"x\", width: 40, height: 40, background: \"card\", highlight: \"surface\", selected: true) }")
        XCTAssertEqual(background(try button(view)), view.theme.colors["surface"])
    }

    func testLongPressRunsOnceAndSkipsTheTap() throws {
        let savedSchedule = LoomView.scheduleLongPressWork
        var pendingLongPress: DispatchWorkItem?
        LoomView.scheduleLongPressWork = { _, item in pendingLongPress = item }
        defer { LoomView.scheduleLongPressWork = savedSchedule }
        let view = try makeView("state taps = 0\nstate longs = 0\nVStack { TextButton(title: \"Send\", width: 200, height: 40).onTap { taps += 1 }.onLongPress { longs += 1 } }")
        let b = try button(view)
        view.mouseDown(with: mouse(.leftMouseDown, at: b, in: view))
        if let item = pendingLongPress, !item.isCancelled { item.perform() }
        view.mouseUp(with: mouse(.leftMouseUp, at: b, in: view))
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "longs"), .int(1))
        XCTAssertEqual(view.runtime.value(of: "taps"), .int(0))
        pendingLongPress = nil
        view.mouseDown(with: mouse(.leftMouseDown, at: b, in: view))
        view.mouseUp(with: mouse(.leftMouseUp, at: b, in: view))
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "taps"), .int(1))
        XCTAssertEqual(view.runtime.value(of: "longs"), .int(1))
    }

    func testLongPressCancelsWhenThePointerMoves() throws {
        let savedSchedule = LoomView.scheduleLongPressWork
        var pendingLongPress: DispatchWorkItem?
        LoomView.scheduleLongPressWork = { _, item in pendingLongPress = item }
        defer { LoomView.scheduleLongPressWork = savedSchedule }
        let view = try makeView("state taps = 0\nstate longs = 0\nVStack { TextButton(title: \"Send\", width: 200, height: 40).onTap { taps += 1 }.onLongPress { longs += 1 } }")
        let b = try button(view)
        view.mouseDown(with: mouse(.leftMouseDown, at: b, in: view))
        view.mouseDragged(with: mouse(.leftMouseDragged, at: b, in: view, dx: 10))
        if let item = pendingLongPress, !item.isCancelled { item.perform() }
        view.mouseUp(with: mouse(.leftMouseUp, at: b, in: view, dx: 10))
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "longs"), .int(0))
        XCTAssertEqual(view.runtime.value(of: "taps"), .int(1))
    }

    func testButtonViewIsReleased() throws {
        weak var weakView: LoomView?
        autoreleasepool {
            let view = try? makeView("VStack { TextButton(title: \"Send\", width: 200, height: 40, hover: \"track\").onTap { emit(\"tap\") }.onLongPress { emit(\"long\") } }")
            if let view = view, let b = try? button(view) { view.mouseMoved(with: mouse(.mouseMoved, at: b, in: view)); view.mouseDown(with: mouse(.leftMouseDown, at: b, in: view)) }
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
