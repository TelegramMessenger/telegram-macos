import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class SelectionControlsTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private func makeView(_ source: String) throws -> LoomView {
        let doc = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.borderless], backing: .buffered, defer: true)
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

    private func mouse(_ type: NSEvent.EventType, at e: Element, in view: LoomView) -> NSEvent {
        let r = view.rect(of: e)
        let p = view.convert(NSPoint(x: r.midX, y: r.midY), to: nil)
        return NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: 0, windowNumber: view.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    func testSwitchMatchesSwitchViewGeometry() throws {
        let view = try makeView("state on = false\nVStack { Switch(on: on).id(\"s\") }")
        let toggle = try XCTUnwrap(element(view) { $0.kind == .toggle })
        let layer = try XCTUnwrap(toggle.renderObject as? ToggleLayer)
        XCTAssertEqual(layer.bounds.size, CGSize(width: 44, height: 24))
        XCTAssertEqual(layer.track.frame, CGRect(x: 0, y: 2, width: 44, height: 20))
        XCTAssertEqual(layer.track.cornerRadius, 10)
        XCTAssertEqual(layer.knob.frame, CGRect(x: 2, y: 4, width: 26, height: 16))
        XCTAssertEqual(layer.slider.position.x, 22)
        view.runtime.set("on", .bool(true))
        view.updateNow()
        XCTAssertEqual(layer.slider.position.x, 36)
    }

    func testSwitchSettlesWithSwitchMotionSpring() throws {
        let view = try makeView("state on = false\nVStack { Switch(on: on) }")
        let layer = try XCTUnwrap(element(view) { $0.kind == .toggle }?.renderObject as? ToggleLayer)
        XCTAssertNil(layer.slider.animation(forKey: "switchPosition"))
        view.runtime.set("on", .bool(true))
        view.updateNow()
        let move = try XCTUnwrap(layer.slider.animation(forKey: "switchPosition") as? CASpringAnimation)
        let frequency = 2 * Double.pi / 0.47
        XCTAssertEqual(Double(move.stiffness), frequency * frequency, accuracy: 1e-6)
        XCTAssertEqual(Double(move.damping), 2 * 0.7 * frequency, accuracy: 1e-6)
        XCTAssertEqual(move.mass, 1)
        XCTAssertEqual(move.duration, 0.9879858824571184, accuracy: 1e-9)
        XCTAssertEqual((move.fromValue as? NSValue)?.pointValue.x, 22)
        XCTAssertEqual((move.toValue as? NSValue)?.pointValue.x, 36)
        let tint = try XCTUnwrap(layer.track.animation(forKey: "switchTrack") as? CASpringAnimation)
        XCTAssertEqual(tint.duration, 0.9879858824571184, accuracy: 1e-9)
    }

    func testPressLiftsTheThumbAndReleaseSettles() throws {
        let view = try makeView("state on = false\nVStack { Switch(on: on).onTap { on = !on } }")
        let toggle = try XCTUnwrap(element(view) { $0.kind == .toggle })
        let layer = try XCTUnwrap(toggle.renderObject as? ToggleLayer)
        view.mouseDown(with: mouse(.leftMouseDown, at: toggle, in: view))
        XCTAssertTrue(layer.lifted)
        XCTAssertEqual(layer.knob.bounds.size, CGSize(width: 40, height: 24))
        XCTAssertEqual(layer.knob.cornerRadius, 12)
        let lift = try XCTUnwrap(layer.knob.animation(forKey: "switchThumb") as? CAAnimationGroup)
        XCTAssertEqual(lift.duration, 0.2, accuracy: 1e-9)
        XCTAssertEqual(lift.animations?.count, 4)
        XCTAssertEqual((lift.animations?.first as? CABasicAnimation)?.timingFunction, CAMediaTimingFunction(name: .easeInEaseOut))
        view.mouseUp(with: mouse(.leftMouseUp, at: toggle, in: view))
        XCTAssertFalse(layer.lifted)
        XCTAssertEqual(layer.knob.bounds.size, CGSize(width: 26, height: 16))
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "on"), .bool(true))
        XCTAssertNotNil(layer.slider.animation(forKey: "switchPosition"))
    }

    private func mouse(_ type: NSEvent.EventType, at e: Element, dx: CGFloat, in view: LoomView) -> NSEvent {
        let r = view.rect(of: e)
        let p = view.convert(NSPoint(x: r.midX + dx, y: r.midY), to: nil)
        return NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: 0, windowNumber: view.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    func testDragMovesTheThumbAndSnapsAtTheMiddle() throws {
        let view = try makeView("state on = false\nstate taps = 0\nVStack { Switch(on: on).onTap { on = !on; taps = taps + 1 } }")
        let toggle = try XCTUnwrap(element(view) { $0.kind == .toggle })
        let layer = try XCTUnwrap(toggle.renderObject as? ToggleLayer)
        view.mouseDown(with: mouse(.leftMouseDown, at: toggle, in: view))
        view.mouseDragged(with: mouse(.leftMouseDragged, at: toggle, dx: 2, in: view))
        XCTAssertFalse(layer.isOn)
        XCTAssertEqual(layer.dragOffset, 0)
        view.mouseDragged(with: mouse(.leftMouseDragged, at: toggle, dx: 6, in: view))
        XCTAssertFalse(layer.isOn)
        XCTAssertEqual(layer.dragOffset, 6 / (6 + 3) * 3, accuracy: 1e-9)
        XCTAssertEqual(layer.knob.transform.m41, layer.dragOffset, accuracy: 1e-9)
        view.mouseDragged(with: mouse(.leftMouseDragged, at: toggle, dx: 8, in: view))
        XCTAssertTrue(layer.isOn)
        XCTAssertEqual(layer.dragOffset, -6 / (6 + 3) * 3, accuracy: 1e-9)
        XCTAssertNotNil(layer.slider.animation(forKey: "switchPosition"))
        XCTAssertEqual(view.runtime.value(of: "on"), .bool(false))
        view.mouseUp(with: mouse(.leftMouseUp, at: toggle, dx: 30, in: view))
        XCTAssertFalse(layer.lifted)
        XCTAssertEqual(layer.dragOffset, 0)
        XCTAssertEqual(view.runtime.value(of: "on"), .bool(true))
        XCTAssertEqual(view.runtime.value(of: "taps"), .int(1))
        XCTAssertTrue(layer.isOn)
        view.mouseDown(with: mouse(.leftMouseDown, at: toggle, in: view))
        view.mouseDragged(with: mouse(.leftMouseDragged, at: toggle, dx: -10, in: view))
        XCTAssertFalse(layer.isOn)
        view.mouseDragged(with: mouse(.leftMouseDragged, at: toggle, dx: -2, in: view))
        XCTAssertTrue(layer.isOn)
        view.mouseUp(with: mouse(.leftMouseUp, at: toggle, dx: -2, in: view))
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "on"), .bool(true))
        XCTAssertEqual(view.runtime.value(of: "taps"), .int(1))
    }

    func testDraggedSwitchStaysForALaterAnswerAndReturnsWhenControlled() throws {
        for controlled in [false, true] {
            let view = try makeView("state on = false\nVStack { Toggle(value: on).controlled(\(controlled)).onTap { } }")
            let toggle = try XCTUnwrap(element(view) { $0.kind == .toggle })
            let layer = try XCTUnwrap(toggle.renderObject as? ToggleLayer)
            view.mouseDown(with: mouse(.leftMouseDown, at: toggle, in: view))
            view.mouseDragged(with: mouse(.leftMouseDragged, at: toggle, dx: 12, in: view))
            XCTAssertTrue(layer.isOn)
            view.mouseUp(with: mouse(.leftMouseUp, at: toggle, dx: 12, in: view))
            XCTAssertEqual(view.runtime.value(of: "on"), .bool(false))
            XCTAssertEqual(layer.isOn, !controlled, "controlled \(controlled)")
        }
    }

    func testEscapeCancelsAPress() throws {
        let view = try makeView("state on = false\nVStack { Switch(on: on).onTap { on = !on } }")
        let toggle = try XCTUnwrap(element(view) { $0.kind == .toggle })
        let layer = try XCTUnwrap(toggle.renderObject as? ToggleLayer)
        view.mouseDown(with: mouse(.leftMouseDown, at: toggle, in: view))
        view.mouseDragged(with: mouse(.leftMouseDragged, at: toggle, dx: 12, in: view))
        XCTAssertTrue(layer.isOn)
        XCTAssertTrue(view.cancelToggleDrag())
        XCTAssertFalse(layer.isOn)
        XCTAssertFalse(layer.lifted)
        XCTAssertEqual(layer.dragOffset, 0)
        XCTAssertNil(layer.slider.animation(forKey: "switchPosition"))
        XCTAssertNil(layer.knob.animation(forKey: "switchThumb"))
        view.mouseUp(with: mouse(.leftMouseUp, at: toggle, in: view))
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "on"), .bool(false))
        XCTAssertFalse(view.cancelToggleDrag())
        view.mouseDown(with: mouse(.leftMouseDown, at: toggle, in: view))
        XCTAssertTrue(view.cancelToggleDrag())
        view.mouseUp(with: mouse(.leftMouseUp, at: toggle, in: view))
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "on"), .bool(false))
    }

    func testSwitchOffAndDisabledTracksFollowTheirTints() throws {
        let view = try makeView("state on = false\nstate enabled = true\nVStack { Toggle(value: on).tint(\"#0000ff\").offTint(\"#ff0000\").disabledTint(\"#00ff00\").disabled(!enabled) }")
        let toggle = try XCTUnwrap(element(view) { $0.kind == .toggle })
        let layer = try XCTUnwrap(toggle.renderObject as? ToggleLayer)
        func rgb(_ c: CGColor?) -> [Int] { (c?.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil)?.components ?? []).prefix(3).map { Int(($0 * 255).rounded()) } }
        XCTAssertEqual(rgb(layer.track.backgroundColor), [255, 0, 0])
        view.runtime.set("enabled", .bool(false))
        view.updateNow()
        XCTAssertEqual(rgb(layer.track.backgroundColor), [0, 255, 0])
        view.runtime.set("on", .bool(true))
        view.updateNow()
        XCTAssertEqual(rgb(layer.track.backgroundColor), [0, 255, 0])
    }

    func testSwitchWithoutTintsKeepsTheThemeTracks() throws {
        let view = try makeView("VStack { Toggle(value: false) }")
        let toggle = try XCTUnwrap(element(view) { $0.kind == .toggle })
        XCTAssertNil(toggle.style.offTint)
        XCTAssertNil(toggle.style.disabledTint)
    }

    func testSwitchIsUncontrolledByDefaultAndControlledOnRequest() throws {
        let view = try makeView("state on = false\nVStack { Toggle(value: on).id(\"plain\"); Toggle(value: on).controlled().id(\"held\"); Toggle(value: on).controlled(false).id(\"off\"); RowSwitch(on: on, controlled: true).id(\"row\"); RowSwitch(on: on).id(\"rowPlain\"); SwitchRow(title: \"t\", on: on, id: \"sr\", controlled: true) }")
        var toggles: [Element] = []
        view.runtime.root.forEachDescendant { if $0.kind == .toggle { toggles.append($0) } }
        XCTAssertEqual(toggles.count, 6)
        XCTAssertEqual(toggles.map { $0.style.controlled }, [false, true, false, true, false, true])
    }

    func testDisabledSwitchDoesNotLift() throws {
        let view = try makeView("VStack { Switch(on: true, enabled: false).onTap { } }")
        let toggle = try XCTUnwrap(element(view) { $0.kind == .toggle })
        let layer = try XCTUnwrap(toggle.renderObject as? ToggleLayer)
        view.mouseDown(with: mouse(.leftMouseDown, at: toggle, in: view))
        XCTAssertFalse(layer.lifted)
        XCTAssertEqual(layer.knob.backgroundColor?.alpha ?? 0, 0.6, accuracy: 0.001)
        view.mouseUp(with: mouse(.leftMouseUp, at: toggle, in: view))
    }

    func testCheckboxRunsTheSelectionCircleMotion() throws {
        let view = try makeView("state on = false\nVStack { Checkbox(selected: on, selectedImage: \"a\", unselectedImage: \"b\").id(\"c\") }")
        var images: [Element] = []
        view.runtime.root.forEachDescendant { if $0.kind == .image { images.append($0) } }
        XCTAssertEqual(images.count, 1)
        let box = images[0]
        XCTAssertEqual(box.style.image, "b")
        XCTAssertEqual(box.style.checkmark, "a")
        let layer = try XCTUnwrap(box.renderObject as? CheckboxLayer)
        XCTAssertEqual(layer.mark.opacity, 0)
        XCTAssertEqual(layer.mark.transform.m11, 0.2, accuracy: 1e-9)
        XCTAssertNil(layer.mark.animation(forKey: "transform"))
        view.runtime.set("on", .bool(true))
        view.updateNow()
        XCTAssertTrue(box.renderObject === layer)
        XCTAssertEqual(layer.mark.opacity, 1)
        XCTAssertTrue(CATransform3DIsIdentity(layer.mark.transform))
        let spring = try XCTUnwrap(layer.mark.animation(forKey: "transform") as? CASpringAnimation)
        XCTAssertEqual(spring.keyPath, "transform")
        XCTAssertEqual(spring.mass, 5)
        XCTAssertEqual(spring.stiffness, 900)
        XCTAssertEqual(spring.damping, 88)
        XCTAssertEqual(spring.duration / Double(spring.speed), 0.3, accuracy: 1e-6)
        let from = try XCTUnwrap((spring.fromValue as? NSValue)?.caTransform3DValue)
        XCTAssertEqual(from.m11, 0.2, accuracy: 1e-9)
        XCTAssertEqual(from.m41, 0, accuracy: 0.5, "the mark grows from its center")
        XCTAssertEqual(from.m42, 0, accuracy: 0.5)
        let fade = try XCTUnwrap(layer.mark.animation(forKey: "opacity") as? CABasicAnimation)
        XCTAssertEqual(fade.duration, 0.2, accuracy: 1e-9)
        XCTAssertEqual(fade.timingFunction, CAMediaTimingFunction(name: .easeOut))
        view.runtime.set("on", .bool(false))
        view.updateNow()
        XCTAssertEqual(layer.mark.opacity, 0)
        XCTAssertEqual(layer.mark.transform.m11, 0.2, accuracy: 1e-9)
        let back = try XCTUnwrap(layer.mark.animation(forKey: "transform") as? CASpringAnimation)
        XCTAssertEqual((back.toValue as? NSValue)?.caTransform3DValue.m11 ?? 0, 0.2, accuracy: 1e-9)
        let info = view.accessibilityInfo(for: box, prefix: "")
        XCTAssertEqual(info.role, .checkBox)
        XCTAssertEqual(info.value as? NSNumber, 0)
        layer.reset()
        XCTAssertNil(layer.mark.animationKeys())
        XCTAssertEqual(layer.mark.opacity, 0)
    }

    func testCheckboxIsOneLayerAndSkipsFullPaint() throws {
        let view = try makeView("state on = false\nVStack { Checkbox(selected: on, selectedImage: \"a\", unselectedImage: \"b\").padding(top: 2).frame(width: 22, height: 24).opacity(0.7) }")
        var box: Element?
        view.runtime.root.forEachDescendant { if $0.kind == .image { box = $0 } }
        let e = try XCTUnwrap(box)
        let layer = try XCTUnwrap(e.renderObject as? CheckboxLayer)
        XCTAssertEqual(layer.bounds.size, CGSize(width: 22, height: 22))
        XCTAssertEqual(layer.opacity, 0.7, accuracy: 1e-6)
        XCTAssertFalse(Flattener.isFlattenable(e))
        view.runtime.set("on", .bool(true))
        view.updateNow()
        XCTAssertTrue(layer.selected)
        XCTAssertEqual(view.accessibilityInfo(for: e, prefix: "").value as? NSNumber, 1)
    }

    func testRadioHasRadioRole() throws {
        let doc = try LoomCompiler.compile("VStack { Radio(selected: true); Checkbox(selected: false) }", prelude: LoomPrelude.telegram)
        let roles = doc.nodes.flatMap { $0.props.filter { $0.key == .accessibilityRole } }
        XCTAssertEqual(roles.count, 2)
    }
}
