import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class PressScaleTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private func makeView(_ source: String) throws -> LoomView {
        let doc = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(x: 0, y: 0, width: 200, height: 200))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 200), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    private func element(_ view: LoomView, _ match: (Element) -> Bool) -> Element? {
        var found: Element?
        view.runtime.root.forEachDescendant { if found == nil, match($0) { found = $0 } }
        return found
    }

    private func mouse(_ type: NSEvent.EventType, at e: Element, in view: LoomView, dx: CGFloat = 0) -> NSEvent {
        let r = view.rect(of: e)
        let p = view.convert(NSPoint(x: r.midX + dx, y: r.midY), to: nil)
        return NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: 0, windowNumber: view.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    func testPressScaleCompilesAndGivesTheViewItsOwnLayer() throws {
        let doc = try LoomCompiler.compile("ZStack { Circle().fill(.accent).frame(width: 30, height: 30) }.frame(width: 36, height: 36).pressScale(1.03).onTap { emit(\"a\") }")
        XCTAssertTrue(doc.nodes.contains { $0.props.contains { $0.key == .pressScale } })
        let decoded = try Document(data: doc.encoded())
        XCTAssertTrue(decoded.nodes.contains { $0.props.contains { $0.key == .pressScale } })
        let view = try makeView("VStack { ZStack { Circle().fill(.accent).frame(width: 30, height: 30) }.frame(width: 36, height: 36).pressScale(1.03).onTap { emit(\"a\") } }")
        let cell = try XCTUnwrap(element(view) { $0.style.pressScale != 1 })
        XCTAssertEqual(cell.style.pressScale, 1.03, accuracy: 0.0001)
        XCTAssertNotNil(cell.renderObject as? CALayer)
        XCTAssertFalse(Flattener.isFlattenable(cell))
    }

    func testPressSpringsToTheScaleWithoutDimmingAndBackOnRelease() throws {
        let view = try makeView("VStack { ZStack { Circle().fill(.accent).frame(width: 30, height: 30) }.frame(width: 36, height: 36).pressScale(1.03).onTap { emit(\"tap\") } }")
        var events: [String] = []
        view.onEmit = { name, _ in events.append(name) }
        let cell = try XCTUnwrap(element(view) { $0.style.pressScale != 1 })
        let layer = try XCTUnwrap(cell.renderObject as? CALayer)
        let opacity = layer.opacity

        view.mouseDown(with: mouse(.leftMouseDown, at: cell, in: view))
        let down = try XCTUnwrap(layer.animation(forKey: LoomView.pressScaleKey) as? CASpringAnimation)
        XCTAssertEqual(down.keyPath, "transform.scale")
        XCTAssertEqual((down.fromValue as? CGFloat) ?? 0, 1, accuracy: 0.0001)
        XCTAssertEqual((down.toValue as? CGFloat) ?? 0, 1.03, accuracy: 0.0001)
        XCTAssertFalse(down.isRemovedOnCompletion)
        XCTAssertEqual(down.mass, 5)
        XCTAssertEqual(down.stiffness, 900)
        XCTAssertEqual(down.damping, 88)
        XCTAssertEqual(Double(down.duration) / Double(down.speed), 0.3, accuracy: 0.0001)
        XCTAssertEqual(layer.opacity, opacity)
        XCTAssertEqual(layer.edgeAntialiasingMask, [], "hard edges, as a scaled NSView backing layer")

        view.mouseDragged(with: mouse(.leftMouseDragged, at: cell, in: view, dx: 1))
        XCTAssertTrue(layer.animation(forKey: LoomView.pressScaleKey) === down || (layer.animation(forKey: LoomView.pressScaleKey).map { !$0.isRemovedOnCompletion } ?? false))

        view.mouseUp(with: mouse(.leftMouseUp, at: cell, in: view))
        let up = try XCTUnwrap(layer.animation(forKey: LoomView.pressScaleKey) as? CASpringAnimation)
        XCTAssertEqual((up.fromValue as? CGFloat) ?? 0, 1.03, accuracy: 0.0001)
        XCTAssertEqual((up.toValue as? CGFloat) ?? 0, 1, accuracy: 0.0001)
        XCTAssertTrue(up.isRemovedOnCompletion)
        XCTAssertEqual(layer.opacity, opacity)
        XCTAssertEqual(events, ["tap"])
    }

    func testReleaseWithoutPressDoesNothing() {
        let layer = CALayer()
        LoomView.pressScale(layer, 1.03, false)
        XCTAssertNil(layer.animation(forKey: LoomView.pressScaleKey))
        LoomView.pressScale(layer, 0.97, true)
        LoomView.pressScale(layer, 0.97, true)
        XCTAssertEqual((layer.animation(forKey: LoomView.pressScaleKey) as? CABasicAnimation)?.toValue as? CGFloat, 0.97)
    }

    func testHostPressesAnElementWithoutATapThroughItsPressScale() throws {
        let view = try makeView("VStack {\n Text(\"chip\").pressScale(1.03).id(\"chip\")\n Text(\"plain\").id(\"plain\")\n}")
        let chip = try XCTUnwrap(view.element(id: "chip"))
        let layer = try XCTUnwrap(chip.renderObject as? CALayer)
        view.mouseDown(with: mouse(.leftMouseDown, at: chip, in: view))
        XCTAssertNil(layer.animation(forKey: LoomView.pressScaleKey))
        view.mouseUp(with: mouse(.leftMouseUp, at: chip, in: view))
        XCTAssertTrue(view.pressScale(chip, on: true))
        let down = try XCTUnwrap(layer.animation(forKey: LoomView.pressScaleKey) as? CASpringAnimation)
        XCTAssertEqual(down.toValue as? CGFloat, 1.03)
        XCTAssertFalse(down.isRemovedOnCompletion)
        XCTAssertTrue(view.pressScale(chip, on: false))
        XCTAssertEqual((layer.animation(forKey: LoomView.pressScaleKey) as? CASpringAnimation)?.toValue as? CGFloat, 1)
        XCTAssertFalse(view.pressScale(try XCTUnwrap(view.element(id: "plain")), on: true))
    }

    func testViewsWithoutPressScaleStillDim() throws {
        let view = try makeView("VStack { ZStack { Circle().fill(.accent).frame(width: 30, height: 30) }.frame(width: 36, height: 36).background(.card).onTap { emit(\"tap\") } }")
        let cell = try XCTUnwrap(element(view) { $0.style.onTap != nil })
        let layer = try XCTUnwrap(cell.renderObject as? CALayer)
        view.mouseDown(with: mouse(.leftMouseDown, at: cell, in: view))
        XCTAssertNil(layer.animation(forKey: LoomView.pressScaleKey))
        XCTAssertLessThan(layer.opacity, 1)
        view.mouseUp(with: mouse(.leftMouseUp, at: cell, in: view))
    }
}
