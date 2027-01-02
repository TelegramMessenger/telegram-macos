import AppKit
import XCTest
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class SelectionControlsTests: WindowTestCase {
    private struct SwitchPaint {
        let track: CALayer, knob: CALayer
        var lifted: Bool { knob.bounds.height > track.bounds.height }
        var isOn: Bool { knob.frame.midX > track.frame.midX }
        var dragOffset: CGFloat { knob.frame.minX - knob.position.x }
    }

    private func switchPaint(_ view: any LoomPageView) throws -> SwitchPaint {
        let layers = view.attachmentLayers(id: "s")
        return try SwitchPaint(track: XCTUnwrap(layers.first), knob: XCTUnwrap(layers.dropFirst().last))
    }

    private func send(_ type: NSEvent.EventType, _ view: any LoomPageView, _ toggle: Element, dx: CGFloat = 0) {
        sendMouse(type, view, toggle, x: view.rect(of: toggle).width / 2 + dx)
        view.updateNow()
    }

    func testSwitchMatchesSwitchViewGeometry() throws {
        let view = try makeButtonTestView("state on = false\nVStack { Switch(on: on).id(\"s\") }", size: CGSize(width: 300, height: 200))
        let toggle = try firstElement(view, .toggle)
        let layer = try switchPaint(view)
        let bounds = view.rect(of: toggle)
        XCTAssertEqual(bounds.size, CGSize(width: 44, height: 24))
        XCTAssertEqual(layer.track.frame.offsetBy(dx: -bounds.minX, dy: -bounds.minY), CGRect(x: 0, y: 2, width: 44, height: 20))
        XCTAssertEqual(layer.track.cornerRadius, 10)
        XCTAssertEqual(layer.knob.frame.offsetBy(dx: -bounds.minX, dy: -bounds.minY), CGRect(x: 2, y: 4, width: 26, height: 16))
        XCTAssertEqual(layer.knob.position.x - layer.track.position.x, 2)
        view.setAndUpdate("on", .bool(true))
        XCTAssertEqual(layer.knob.position.x - layer.track.position.x, 16)
    }

    func testSwitchSettlesWithSwitchMotionSpring() throws {
        let view = try makeButtonTestView("state on = false\nVStack { Switch(on: on).id(\"s\") }", size: CGSize(width: 300, height: 200))
        let layer = try switchPaint(view)
        XCTAssertNil(layer.knob.animation(forKey: "switchPosition"))
        view.setAndUpdate("on", .bool(true))
        let move = try XCTUnwrap(layer.knob.animation(forKey: "switchPosition") as? CASpringAnimation)
        let frequency = 2 * Double.pi / 0.47
        XCTAssertEqual(Double(move.stiffness), frequency * frequency, accuracy: 1e-6)
        XCTAssertEqual(Double(move.damping), 2 * 0.7 * frequency, accuracy: 1e-6)
        XCTAssertEqual(move.mass, 1)
        XCTAssertEqual(move.duration, 0.9879858824571184, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(move.fromValue as? NSValue).pointValue.x - layer.track.position.x, 2)
        XCTAssertEqual(try XCTUnwrap(move.toValue as? NSValue).pointValue.x - layer.track.position.x, 16)
        let tint = try XCTUnwrap(layer.track.animation(forKey: "switchTrack") as? CASpringAnimation)
        XCTAssertEqual(tint.duration, 0.9879858824571184, accuracy: 1e-9)
    }

    func testPressLiftsTheThumbAndReleaseSettles() throws {
        let view = try makeButtonTestView("state on = false\nVStack { Switch(on: on).id(\"s\").onTap { on = !on } }", size: CGSize(width: 300, height: 200))
        let toggle = try firstElement(view, .toggle)
        let layer = try switchPaint(view)
        defer { view.cancelPress() }
        send(.leftMouseDown, view, toggle)
        XCTAssertTrue(layer.lifted)
        XCTAssertEqual(layer.knob.bounds.size, CGSize(width: 40, height: 24))
        XCTAssertEqual(layer.knob.cornerRadius, 12)
        let lift = try XCTUnwrap(layer.knob.animation(forKey: "switchThumb") as? CAAnimationGroup)
        XCTAssertEqual(lift.duration, 0.2, accuracy: 1e-9)
        XCTAssertEqual(lift.animations?.count, 4)
        XCTAssertEqual((lift.animations?.first as? CABasicAnimation)?.timingFunction, CAMediaTimingFunction(name: .easeInEaseOut))
        send(.leftMouseUp, view, toggle)
        XCTAssertFalse(layer.lifted)
        XCTAssertEqual(layer.knob.bounds.size, CGSize(width: 26, height: 16))
        XCTAssertEqual(view.runtime.value(of: "on"), .bool(true))
        XCTAssertNotNil(layer.knob.animation(forKey: "switchPosition"))
    }

    func testDragMovesTheThumbAndSnapsAtTheMiddle() throws {
        let view = try makeButtonTestView("state on = false\nstate taps = 0\nVStack { Switch(on: on).id(\"s\").onTap { on = !on; taps = taps + 1 } }", size: CGSize(width: 300, height: 200))
        let toggle = try firstElement(view, .toggle)
        let layer = try switchPaint(view)
        send(.leftMouseDown, view, toggle)
        send(.leftMouseDragged, view, toggle, dx: 2)
        XCTAssertFalse(layer.isOn)
        XCTAssertEqual(layer.dragOffset, 0)
        send(.leftMouseDragged, view, toggle, dx: 6)
        XCTAssertFalse(layer.isOn)
        XCTAssertEqual(layer.dragOffset, 6 / (6 + 3) * 3, accuracy: 1e-9)
        XCTAssertEqual(layer.knob.transform.m41, layer.dragOffset, accuracy: 1e-9)
        send(.leftMouseDragged, view, toggle, dx: 8)
        XCTAssertTrue(layer.isOn)
        XCTAssertEqual(layer.dragOffset, -6 / (6 + 3) * 3, accuracy: 1e-9)
        XCTAssertNotNil(layer.knob.animation(forKey: "switchPosition"))
        XCTAssertEqual(view.runtime.value(of: "on"), .bool(false))
        send(.leftMouseUp, view, toggle, dx: 30)
        XCTAssertFalse(layer.lifted)
        XCTAssertEqual(layer.dragOffset, 0)
        XCTAssertEqual(view.runtime.value(of: "on"), .bool(true))
        XCTAssertEqual(view.runtime.value(of: "taps"), .int(1))
        XCTAssertTrue(layer.isOn)
        send(.leftMouseDown, view, toggle)
        send(.leftMouseDragged, view, toggle, dx: -10)
        XCTAssertFalse(layer.isOn)
        send(.leftMouseDragged, view, toggle, dx: -2)
        XCTAssertTrue(layer.isOn)
        send(.leftMouseUp, view, toggle, dx: -2)
        XCTAssertEqual(view.runtime.value(of: "on"), .bool(true))
        XCTAssertEqual(view.runtime.value(of: "taps"), .int(1))
    }

    func testDraggedSwitchStaysForALaterAnswerAndReturnsWhenControlled() throws {
        for controlled in [false, true] {
            let view = try makeButtonTestView("state on = false\nVStack { Toggle(value: on).id(\"s\").controlled(\(controlled)).onTap { } }", size: CGSize(width: 300, height: 200))
            let toggle = try firstElement(view, .toggle)
            let layer = try switchPaint(view)
            send(.leftMouseDown, view, toggle)
            send(.leftMouseDragged, view, toggle, dx: 12)
            XCTAssertTrue(layer.isOn)
            send(.leftMouseUp, view, toggle, dx: 12)
            XCTAssertEqual(view.runtime.value(of: "on"), .bool(false))
            XCTAssertEqual(layer.isOn, !controlled, "controlled \(controlled)")
        }
    }

    func testEscapeCancelsAPress() throws {
        let view = try makeButtonTestView("state on = false\nVStack { Switch(on: on).id(\"s\").onTap { on = !on } }", size: CGSize(width: 300, height: 200))
        let toggle = try firstElement(view, .toggle)
        let layer = try switchPaint(view)
        send(.leftMouseDown, view, toggle)
        send(.leftMouseDragged, view, toggle, dx: 12)
        XCTAssertTrue(layer.isOn)
        XCTAssertTrue(layer.lifted)
        view.cancelPress()
        view.updateNow()
        XCTAssertFalse(layer.isOn)
        XCTAssertFalse(layer.lifted)
        XCTAssertEqual(layer.dragOffset, 0)
        XCTAssertNil(layer.knob.animation(forKey: "switchPosition"))
        XCTAssertNil(layer.knob.animation(forKey: "switchThumb"))
        send(.leftMouseUp, view, toggle)
        XCTAssertEqual(view.runtime.value(of: "on"), .bool(false))
        XCTAssertFalse(layer.lifted)
        send(.leftMouseDown, view, toggle)
        XCTAssertTrue(layer.lifted)
        view.cancelPress()
        view.updateNow()
        send(.leftMouseUp, view, toggle)
        XCTAssertEqual(view.runtime.value(of: "on"), .bool(false))
    }

    func testSwitchOffAndDisabledTracksFollowTheirTints() throws {
        let view = try makeButtonTestView("state on = false\nstate enabled = true\nVStack { Toggle(value: on).id(\"switch\").tint(\"#0000ff\").offTint(\"#ff0000\").disabledTint(\"#00ff00\").disabled(!enabled) }", size: CGSize(width: 300, height: 200))
        let track = try XCTUnwrap(view.attachmentLayers(id: "switch").first)
        XCTAssertGreaterThan(view.attachmentLayers(id: "switch").count, 1)
        func rgb(_ c: CGColor?) -> [Int] { (c?.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil)?.components ?? []).prefix(3).map { Int(($0 * 255).rounded()) } }
        XCTAssertEqual(rgb(track.backgroundColor), [255, 0, 0])
        view.setAndUpdate("enabled", .bool(false))
        XCTAssertEqual(rgb(track.backgroundColor), [0, 255, 0])
        view.setAndUpdate("on", .bool(true))
        XCTAssertEqual(rgb(track.backgroundColor), [0, 255, 0])
    }

    func testDisabledSwitchDoesNotLift() throws {
        let view = try makeButtonTestView("VStack { Switch(on: true, enabled: false).id(\"switch\").onTap { } }", size: CGSize(width: 300, height: 200))
        let toggle = try firstElement(view, .toggle)
        let thumb = try XCTUnwrap(view.attachmentLayers(id: "switch").dropFirst().last)
        send(.leftMouseDown, view, toggle)
        XCTAssertEqual(thumb.bounds.size, CGSize(width: 26, height: 16))
        XCTAssertEqual(thumb.backgroundColor?.alpha ?? 0, 0.6, accuracy: 0.001)
        send(.leftMouseUp, view, toggle)
    }

    func testCheckboxRunsTheSelectionCircleMotion() throws {
        let view = try makeButtonTestView("state on = false\nstate show = true\nVStack { if show { Checkbox(selected: on, selectedImage: \"a\", unselectedImage: \"b\").id(\"c\") } }", size: CGSize(width: 300, height: 200))
        let images = view.elements(where: { $0.kind == .image })
        XCTAssertEqual(images.count, 1)
        let box = try XCTUnwrap(images.first)
        XCTAssertEqual(box.style.image, "b")
        XCTAssertEqual(box.style.checkmark, "a")
        let layer = try XCTUnwrap(view.attachmentLayer(id: "c"))
        let mark = try XCTUnwrap(layer.sublayers?.first)
        XCTAssertEqual(mark.opacity, 0)
        XCTAssertEqual(mark.transform.m11, 0.2, accuracy: 1e-9)
        XCTAssertNil(mark.animation(forKey: "transform"))
        view.setAndUpdate("on", .bool(true))
        XCTAssertTrue(view.attachmentLayer(id: "c") === layer)
        XCTAssertEqual(mark.opacity, 1)
        XCTAssertTrue(CATransform3DIsIdentity(mark.transform))
        let spring = try XCTUnwrap(mark.animation(forKey: "transform") as? CASpringAnimation)
        XCTAssertEqual(spring.keyPath, "transform")
        XCTAssertEqual(spring.mass, 5)
        XCTAssertEqual(spring.stiffness, 900)
        XCTAssertEqual(spring.damping, 88)
        XCTAssertEqual(spring.duration / Double(spring.speed), 0.3, accuracy: 1e-6)
        let from = try XCTUnwrap((spring.fromValue as? NSValue)?.caTransform3DValue)
        XCTAssertEqual(from.m11, 0.2, accuracy: 1e-9)
        XCTAssertEqual(from.m41, 0, accuracy: 0.5, "the mark grows from its center")
        XCTAssertEqual(from.m42, 0, accuracy: 0.5)
        let fade = try XCTUnwrap(mark.animation(forKey: "opacity") as? CABasicAnimation)
        XCTAssertEqual(fade.duration, 0.2, accuracy: 1e-9)
        XCTAssertEqual(fade.timingFunction, CAMediaTimingFunction(name: .easeOut))
        view.setAndUpdate("on", .bool(false))
        XCTAssertEqual(mark.opacity, 0)
        XCTAssertEqual(mark.transform.m11, 0.2, accuracy: 1e-9)
        let back = try XCTUnwrap(mark.animation(forKey: "transform") as? CASpringAnimation)
        XCTAssertEqual((back.toValue as? NSValue)?.caTransform3DValue.m11 ?? 0, 0.2, accuracy: 1e-9)
        let info = try XCTUnwrap(view.accessibilityChildrenThroughScrollAreas().compactMap { $0 as? NSAccessibilityElement }.first { $0.accessibilityRole() == .checkBox })
        XCTAssertEqual(info.accessibilityRole(), .checkBox)
        XCTAssertEqual(info.accessibilityValue() as? Bool, false)
        view.setAndUpdate("show", .bool(false))
        XCTAssertNil(mark.superlayer)
        XCTAssertNil(mark.animationKeys())
        XCTAssertEqual(mark.opacity, 0)
    }

    func testCheckboxIsOneLayerAndSkipsFullPaint() throws {
        let view = try makeButtonTestView("state on = false\nstate show = true\nVStack { if show { Checkbox(selected: on, selectedImage: \"a\", unselectedImage: \"b\").padding(top: 2).frame(width: 22, height: 24).opacity(0.7).id(\"c\") } }", size: CGSize(width: 300, height: 200))
        let e = try firstElement(view, .image)
        let layer = try XCTUnwrap(view.attachmentLayer(id: "c"))
        let mark = try XCTUnwrap(layer.sublayers?.first)
        XCTAssertEqual(layer.bounds.size, CGSize(width: 22, height: 22))
        XCTAssertEqual(layer.opacity, 0.7, accuracy: 1e-6)
        XCTAssertTrue(view.attachmentLayer(for: e) === layer)
        view.setAndUpdate("on", .bool(true))
        XCTAssertEqual(mark.opacity, 1)
        XCTAssertEqual(view.accessibilityChildrenThroughScrollAreas().compactMap { $0 as? NSAccessibilityElement }.first { $0.accessibilityRole() == .checkBox }?.accessibilityValue() as? NSNumber, 1)
    }
}
