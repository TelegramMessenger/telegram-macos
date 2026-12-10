import AppKit
import XCTest
@testable import LoomUI
import LoomCore
import LoomCompiler
import LoomTelegram

final class AIFloatingBadgesFlowTests: XCTestCase {
    private final class Bubble {
        let runtime: LoomRuntime
        private var record = Bubble.defaultRecord
        private var push: ((Value) -> Void)?

        static let defaultRecord: [String: Value] = [
            "duck": .bool(false),
            "deform": .bool(false),
            "faceInputs": faceInputs(),
            "eagerness": .int(0),
            "ringInputs": ringInputs(),
            "live": .bool(false),
            "unread": .int(0),
            "selected": .int(0),
            "busyHold": .bool(false),
        ]

        static func faceInputs(duck: Bool = false, eagerness: Int = 0, hasAvatar: Bool = false, busy: Bool = false, finishing: Bool = false, hasBusyIndicator: Bool = false, animated: Bool = true) -> Value {
            return .record([
                "duck": .bool(duck), "eagerness": .int(eagerness), "hasAvatar": .bool(hasAvatar),
                "busy": .bool(busy), "finishing": .bool(finishing), "hasBusyIndicator": .bool(hasBusyIndicator), "animated": .bool(animated),
            ])
        }

        static func ringInputs(duck: Bool = false, busy: Bool = false, hasBusyIndicator: Bool = false, live: Bool = false) -> Value {
            return .record(["duck": .bool(duck), "busy": .bool(busy), "hasBusyIndicator": .bool(hasBusyIndicator), "live": .bool(live)])
        }

        init(runtime: LoomRuntime) {
            self.runtime = runtime
        }

        func connect(_ push: @escaping (Value) -> Void) {
            self.push = push
            push(.record(record))
        }

        func set(_ name: String, _ value: Value) {
            record[name] = value
            push?(.record(record))
        }
    }

    private final class Events: LoomRuntimeDelegate {
        var names: [String] = []
        var arguments: [[Value]] = []

        func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) {
            names.append(name)
            arguments.append(args)
        }

        func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}
        func loomRuntimeWillScheduleActions(_ runtime: LoomRuntime) {}
    }

    private func screen() throws -> (Bubble, Document) {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("AIAssistantUI/Sources/AIAssistantUI/Loom/ai.floating.bubble.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        var pending: ((Value) -> Void)?
        libraries.implementSource("aiFloating.bubble") { _, _, push in
            pending = push
            return {}
        }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: document, environment: DefaultEnvironment(strings: [:]), initialState: [:], libraries: libraries, trust: .app)
        let made = Bubble(runtime: runtime)
        runtime.activateSources()
        made.connect(try XCTUnwrap(pending))
        _ = runtime.flush()
        return (made, document)
    }

    private func element(_ id: String, in bubble: Bubble) -> Element? {
        _ = bubble.runtime.flush()
        var result: Element?
        bubble.runtime.root.forEachDescendant { if $0.style.id == id { result = $0 } }
        return result
    }

    func testHiddenAtZero() throws {
        let (bubble, document) = try screen()
        XCTAssertEqual(document.meta["analytics"], .string("ai.floating_bubble"))
        XCTAssertNil(element("unread", in: bubble))
        XCTAssertNil(element("selected", in: bubble))
        XCTAssertNil(element("ring", in: bubble))
        XCTAssertNotNil(element("glass", in: bubble))
        XCTAssertNotNil(element("disc", in: bubble))
        XCTAssertNotNil(element("icon", in: bubble))
        XCTAssertNotNil(element("avatar", in: bubble))
        XCTAssertNotNil(element("reply", in: bubble))
        XCTAssertNotNil(element("duck", in: bubble))
    }

    func testUnreadAndSelection() throws {
        let (bubble, _) = try screen()
        bubble.set("unread", .int(7))
        XCTAssertEqual(element("unreadText", in: bubble)?.style.text, "7")
        XCTAssertNil(element("selected", in: bubble))

        bubble.set("unread", .int(0))
        bubble.set("selected", .int(3))
        XCTAssertNil(element("unread", in: bubble))
        XCTAssertEqual(element("selectedText", in: bubble)?.style.text, "3")

        bubble.set("unread", .int(250))
        bubble.set("selected", .int(100))
        XCTAssertEqual(element("unreadText", in: bubble)?.style.text, "99+")
        XCTAssertEqual(element("selectedText", in: bubble)?.style.text, "99+")

        bubble.set("unread", .int(0))
        bubble.set("selected", .int(0))
        XCTAssertNil(element("unread", in: bubble))
        XCTAssertNil(element("selected", in: bubble))
    }

    func testRingMountsForBusyActivityAndLeavesThroughAnExitOnlyFade() throws {
        let (bubble, _) = try screen()
        XCTAssertEqual(element("busy", in: bubble)?.style.image, "bubble.busy")
        XCTAssertEqual(element("frost", in: bubble)?.style.image, "bubble.frost")
        XCTAssertNil(element("ring", in: bubble))

        bubble.set("ringInputs", Bubble.ringInputs(busy: true))
        let ring = try XCTUnwrap(element("ring", in: bubble))
        XCTAssertEqual(ring.style.opacity, 1)
        XCTAssertEqual(ring.style.transition, "|fade/0.25/linear")
        bubble.set("live", .bool(true))
        bubble.set("ringInputs", Bubble.ringInputs(live: true))
        XCTAssertNil(element("ring", in: bubble))
    }

    func testRingLayerKeepsSpinningWhileItFadesOut() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("AIAssistantUI/Sources/AIAssistantUI/Loom/ai.floating.bubble.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        var pending: ((Value) -> Void)?
        libraries.implementSource("aiFloating.bubble") { _, _, push in
            pending = push
            return {}
        }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = libraries
        let view = LoomView(document: document, context: context, frame: CGRect(x: -33, y: -33, width: 122, height: 122), trust: .app)
        view.updateNow()
        let push = try XCTUnwrap(pending)
        var record = Bubble.defaultRecord
        record["ringInputs"] = Bubble.ringInputs(busy: true)
        push(.record(record))
        view.updateNow()
        let layer = try XCTUnwrap(view.element(id: "ring")?.renderObject as? LoomLayer)
        XCTAssertNotNil(layer.animation(forKey: "loom.kf.rotation"))

        record["ringInputs"] = Bubble.ringInputs()
        push(.record(record))
        view.updateNow()
        XCTAssertNil(view.element(id: "ring"))
        XCTAssertNotNil(layer.superlayer)
        let fade = try XCTUnwrap(layer.animation(forKey: "retire") as? CABasicAnimation)
        XCTAssertEqual(fade.duration, 0.25)
        XCTAssertEqual(fade.timingFunction, CAMediaTimingFunction(name: .linear))
        XCTAssertEqual(fade.toValue as? Float, 0)
        XCTAssertNotNil(layer.animation(forKey: "loom.kf.rotation"))
    }

    func testRingShownAgainKeepsASingleRing() throws {
        let (bubble, _) = try screen()
        bubble.set("ringInputs", Bubble.ringInputs(busy: true))
        bubble.set("ringInputs", Bubble.ringInputs())
        bubble.set("ringInputs", Bubble.ringInputs(busy: true))
        _ = bubble.runtime.flush()
        var rings = 0
        bubble.runtime.root.forEachDescendant { if $0.style.id == "ring" { rings += 1 } }
        XCTAssertEqual(rings, 1)
        XCTAssertEqual(element("ring", in: bubble)?.style.opacity, 1)
    }

    func testBusyFaceFadesInPlaceAndScalesOnlyAgainstTheReplyFace() throws {
        let (bubble, _) = try screen()
        XCTAssertEqual(try XCTUnwrap(element("busyFace", in: bubble)).style.opacity, 0)
        bubble.set("faceInputs", Bubble.faceInputs(busy: true, hasBusyIndicator: true))
        let shown = try XCTUnwrap(element("busyFace", in: bubble))
        XCTAssertEqual(shown.style.opacity, 1)
        XCTAssertEqual(shown.children.first?.style.scale, 1)
        bubble.set("faceInputs", Bubble.faceInputs(hasAvatar: true))
        let faded = try XCTUnwrap(element("busyFace", in: bubble))
        XCTAssertEqual(faded.style.opacity, 0)
        XCTAssertEqual(faded.children.first?.style.scale, 1)
        bubble.set("faceInputs", Bubble.faceInputs(eagerness: 2))
        XCTAssertEqual(element("busyFace", in: bubble)?.children.first?.style.scale, 0.6)
        XCTAssertEqual(element("busy", in: bubble)?.style.image, "bubble.busy")
    }

    func testBusyHoldKeepsTheIndicatorShownAfterTheFaceLeaves() throws {
        let (bubble, _) = try screen()
        bubble.set("faceInputs", Bubble.faceInputs(finishing: true, hasBusyIndicator: true))
        bubble.set("busyHold", .bool(true))
        bubble.set("faceInputs", Bubble.faceInputs(hasAvatar: true))
        XCTAssertEqual(element("busyFace", in: bubble)?.style.opacity, 1)
        bubble.set("busyHold", .bool(false))
        XCTAssertEqual(element("busyFace", in: bubble)?.style.opacity, 0)
    }

    func testFaceAnimationKeepsItsTimingUntilTheFaceChanges() throws {
        let (bubble, _) = try screen()
        XCTAssertEqual(element("icon", in: bubble)?.style.animation, 0.22)
        bubble.set("faceInputs", Bubble.faceInputs(hasAvatar: true, animated: false))
        XCTAssertEqual(element("avatar", in: bubble)?.style.opacity, 1)
        XCTAssertEqual(element("avatar", in: bubble)?.style.animation, 0)
        bubble.set("faceInputs", Bubble.faceInputs(eagerness: 1, hasAvatar: true))
        XCTAssertEqual(element("avatar", in: bubble)?.style.animation, 0)
        bubble.set("faceInputs", Bubble.faceInputs(eagerness: 2, hasAvatar: true))
        XCTAssertEqual(element("reply", in: bubble)?.style.opacity, 1)
        XCTAssertEqual(element("reply", in: bubble)?.style.animation, 0.22)
        bubble.set("eagerness", .int(2))
        XCTAssertEqual(element("reply", in: bubble)?.children.first?.children.first?.style.keyframes?.values["scale"], [1, 1.12, 1])
        bubble.set("eagerness", .int(7))
        XCTAssertTrue(element("reply", in: bubble)?.children.first?.children.first?.style.keyframes?.values["scale"]?.isEmpty ?? true)
        bubble.set("faceInputs", Bubble.faceInputs(duck: true, eagerness: 2, hasAvatar: true))
        XCTAssertEqual(element("reply", in: bubble)?.style.opacity, 0)
        XCTAssertEqual(element("reply", in: bubble)?.style.animation, 0)
        bubble.set("faceInputs", Bubble.faceInputs(hasAvatar: true, animated: false))
        XCTAssertEqual(element("avatar", in: bubble)?.style.opacity, 1)
        XCTAssertEqual(element("avatar", in: bubble)?.style.animation, 0)
    }

    func testOnlyTheCentredBubbleElementIsExposedToAccessibility() throws {
        let (bubble, _) = try screen()
        XCTAssertEqual(bubble.runtime.root.style.accessibilityRole, "")
        let button = try XCTUnwrap(element("bubbleAX", in: bubble))
        XCTAssertEqual(button.style.accessibilityRole, "button")
        XCTAssertEqual(button.style.accessibilityValue.asString, "")
        XCTAssertNotNil(button.style.onAccessibilityPress)
        XCTAssertEqual(button.style.width, 56)
        XCTAssertEqual(button.style.height, 56)
        XCTAssertEqual(element("frost", in: bubble)?.style.accessibilityRole, "none")
        XCTAssertNil(element("ring", in: bubble))
        bubble.set("ringInputs", Bubble.ringInputs(busy: true))
        XCTAssertEqual(element("ring", in: bubble)?.style.accessibilityRole, "none")
        bubble.set("ringInputs", Bubble.ringInputs())
        bubble.set("unread", .int(3))
        XCTAssertFalse(element("bubbleAX", in: bubble)?.style.accessibilityValue.asString?.isEmpty ?? true)
        var overlay: Element?
        bubble.runtime.root.forEachDescendant { if $0.style.id == "duck" { overlay = $0.parent } }
        XCTAssertEqual(overlay?.style.accessibilityRole, "none")
    }

    func testAccessibilityPressAndMenuEmitTheirOriginalEventsWithoutArguments() throws {
        let (bubble, _) = try screen()
        let button = try XCTUnwrap(element("bubbleAX", in: bubble))
        let events = Events()
        bubble.runtime.delegate = events
        bubble.runtime.perform(action: try XCTUnwrap(button.style.onAccessibilityPress), on: button)
        bubble.runtime.perform(action: try XCTUnwrap(button.style.onMenu), on: button, arguments: [.int(12), .int(16), .int(30), .int(34)])
        XCTAssertEqual(events.names, ["accessibilityPress", "accessibilityMenu"])
        XCTAssertEqual(events.arguments, [[], []])
    }
}
