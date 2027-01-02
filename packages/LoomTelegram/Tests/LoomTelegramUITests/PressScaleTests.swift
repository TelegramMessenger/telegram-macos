import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

func pressMotion(_ view: any LoomPageView, _ element: Element) -> [Double]? {
    guard var data = view.runtime.handle?.observe([.string("pressScale"), .int(Int(element.node)), .int(0)]) else { return nil }
    return (0..<7).compactMap { _ in data.double() }
}

final class PressScaleTests: WindowTestCase {
    private func sample(_ view: any LoomPageView, _ element: Element, at time: Double) throws -> CALayer {
        let page = try XCTUnwrap(view.rustPage)
        page.clock = { time }
        page.sync(.motion)
        return try XCTUnwrap(displayLayers(view, element).first)
    }

    private func makeView(_ source: String) throws -> any LoomPageView { try makeButtonTestView(source, size: NSSize(width: 200, height: 200)) }

    func testPressScaleCompilesAndGivesTheViewItsOwnLayer() throws {
        let doc = try LoomCompiler.compile("ZStack { Circle().fill(.accent).frame(width: 30, height: 30) }.frame(width: 36, height: 36).pressScale(1.03).onTap { emit(\"a\") }")
        XCTAssertTrue(doc.uses(.pressScale))
        let decoded = try Document(data: doc.encoded())
        XCTAssertTrue(decoded.uses(.pressScale))
        let view = try makeView("VStack { ZStack { Circle().fill(.accent).frame(width: 30, height: 30) }.frame(width: 36, height: 36).pressScale(1.03).onTap { emit(\"a\") } }")
        let cell = try XCTUnwrap(element(view) { $0.style.pressScale != 1 })
        XCTAssertEqual(cell.style.pressScale, 1.03, accuracy: 0.0001)
        XCTAssertNotNil(displayLayers(view, cell).first)
        XCTAssertNotNil(view.attachmentLayer(for: cell))
    }

    func testPressSpringsToTheScaleWithoutDimmingAndBackOnRelease() throws {
        let view = try makeView("VStack { ZStack { Circle().fill(.accent).frame(width: 30, height: 30) }.frame(width: 36, height: 36).pressScale(1.03).onTap { emit(\"tap\") } }")
        var events: [String] = []
        view.onEmit = { name, _ in events.append(name) }
        let cell = try XCTUnwrap(element(view) { $0.style.pressScale != 1 })
        let start = Date().timeIntervalSince1970, opacity = try sample(view, cell, at: start).opacity
        view.mouseDown(with: mouse(.leftMouseDown, at: cell, in: view))
        let down = try XCTUnwrap(pressMotion(view, cell))
        XCTAssertEqual(down, [1, 1.03, start, 0.3, 5, 900, 88])
        let layer = try sample(view, cell, at: start + 0.1)
        XCTAssertGreaterThan(layer.transform.m11, 1)
        XCTAssertEqual(layer.transform.m22, layer.transform.m11)
        XCTAssertEqual(layer.opacity, opacity)
        XCTAssertEqual(layer.edgeAntialiasingMask, [], "hard edges, as a scaled NSView backing layer")
        view.mouseDragged(with: mouse(.leftMouseDragged, at: cell, in: view, dx: 1))
        XCTAssertEqual(pressMotion(view, cell), down)
        let held = try sample(view, cell, at: start + 0.4)
        XCTAssertEqual(held.transform.m11, 1.03, accuracy: 0.0001)
        XCTAssertEqual(pressMotion(view, cell), down)
        view.mouseUp(with: mouse(.leftMouseUp, at: cell, in: view))
        XCTAssertEqual(pressMotion(view, cell), [1.03, 1, start + 0.4, 0.3, 5, 900, 88])
        let up = try sample(view, cell, at: start + 0.8)
        XCTAssertNil(pressMotion(view, cell))
        XCTAssertEqual(up.transform.m11, 1, accuracy: 0.0001)
        XCTAssertEqual(up.opacity, opacity)
        XCTAssertEqual(events, ["tap"])
    }

    func testReleaseWithoutPressDoesNothing() {
        let layer = CALayer()
        LoomPlatformView.pressScale(layer, 1.03, false)
        XCTAssertNil(layer.animation(forKey: LoomPlatformView.pressScaleKey))
        LoomPlatformView.pressScale(layer, 0.97, true)
        LoomPlatformView.pressScale(layer, 0.97, true)
        XCTAssertEqual((layer.animation(forKey: LoomPlatformView.pressScaleKey) as? CABasicAnimation)?.toValue as? CGFloat, 0.97)
    }

    func testHostPressesAnElementWithoutATapThroughItsPressScale() throws {
        let view = try makeView("VStack {\n Text(\"chip\").pressScale(1.03).id(\"chip\")\n Text(\"plain\").id(\"plain\")\n}")
        let chip = try XCTUnwrap(view.element(withId: "chip"))
        let layer = try XCTUnwrap(displayLayers(view, chip).first)
        view.mouseDown(with: mouse(.leftMouseDown, at: chip, in: view))
        XCTAssertNil(layer.animation(forKey: LoomPlatformView.pressScaleKey))
        view.mouseUp(with: mouse(.leftMouseUp, at: chip, in: view))
        XCTAssertTrue(view.pressScale(chip, on: true))
        let down = try XCTUnwrap(layer.animation(forKey: LoomPlatformView.pressScaleKey) as? CASpringAnimation)
        XCTAssertEqual((down.toValue as? NSValue)?.caTransform3DValue.m11, 1.03)
        XCTAssertFalse(down.isRemovedOnCompletion)
        XCTAssertTrue(view.pressScale(chip, on: false))
        let up = try XCTUnwrap(layer.animation(forKey: LoomPlatformView.pressScaleKey) as? CASpringAnimation)
        XCTAssertEqual((up.toValue as? NSValue)?.caTransform3DValue.m11, 1)
        XCTAssertFalse(view.pressScale(try XCTUnwrap(view.element(withId: "plain")), on: true))
    }

    func testViewsWithoutPressScaleStillDim() throws {
        let view = try makeView("VStack { ZStack { Circle().fill(.accent).frame(width: 30, height: 30) }.frame(width: 36, height: 36).background(.card).onTap { emit(\"tap\") } }")
        let cell = try XCTUnwrap(element(view) { $0.style.onTap != nil })
        let start = Date().timeIntervalSince1970
        _ = try sample(view, cell, at: start)
        view.mouseDown(with: mouse(.leftMouseDown, at: cell, in: view))
        view.updateNow()
        let layer = try sample(view, cell, at: start + 0.1)
        XCTAssertNil(pressMotion(view, cell))
        XCTAssertNil(layer.animation(forKey: LoomPlatformView.pressScaleKey))
        XCTAssertLessThan(layer.opacity, 1)
        view.mouseUp(with: mouse(.leftMouseUp, at: cell, in: view))
    }
}
