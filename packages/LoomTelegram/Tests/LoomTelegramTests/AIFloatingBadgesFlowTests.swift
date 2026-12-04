import AppKit
import XCTest
@testable import LoomUI
import LoomCore
import LoomCompiler
import LoomTelegram

/*
 Legacy behaviour of the AIFloatingBubbleView (AIFloatingBubbleView.swift), each covered below or by the host:
 1. A red 18 pt unread capsule with the count in medium 11 white ("99+" above 99), centred on the bubble's top-right diagonal; hidden at 0.
 2. An accent glass 22 pt selection capsule with the picked count ("99+" above 99) 4 pt outside the bubble's top-left corner; hidden at 0.
 3. Both follow AIFloatingAssistant.setUnread / the selection observer (host: AIFloatingBubbleView.setUnread / setSelected update the unread and selected fields of the aiFloating.bubble record).
 4. The busy ring is mounted while the record's ring field is on and leaves with a 0.25 s linear exit fade, and takes the red colour while its live field is on (host: setBusy / setLive).
 5. The face field picks the sparkles, avatar or reply face; the busy and frost natives stay mounted, and snap makes a face change instant.
 6. The badges never take clicks: the bubble keeps press, drag and right click (host: AIFloatingBubbleView.hitTest).
*/
final class AIFloatingBadgesFlowTests: XCTestCase {
    private final class Bubble {
        let runtime: LoomRuntime
        private var record: [String: Value] = [
            "duck": .bool(false),
            "deform": .bool(false),
            "face": .int(0),
            "eager": .bool(false),
            "ring": .bool(false),
            "live": .bool(false),
            "unread": .int(0),
            "selected": .int(0),
            "snap": .bool(false),
            "busyHold": .bool(false),
        ]
        private var push: ((Value) -> Void)?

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

    func testRingMountsWithTheRingFieldAndLeavesThroughAnExitOnlyFade() throws {
        let (bubble, _) = try screen()
        XCTAssertEqual(element("busy", in: bubble)?.style.image, "bubble.busy")
        XCTAssertEqual(element("frost", in: bubble)?.style.image, "bubble.frost")
        XCTAssertNil(element("ring", in: bubble))

        bubble.set("ring", .bool(true))
        let ring = try XCTUnwrap(element("ring", in: bubble))
        XCTAssertEqual(ring.style.opacity, 1)
        XCTAssertEqual(ring.style.transition, "|fade/0.25/linear")
        bubble.set("live", .bool(true))
        bubble.set("ring", .bool(false))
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
        var record: [String: Value] = [
            "duck": .bool(false), "deform": .bool(false), "face": .int(0), "eager": .bool(false),
            "ring": .bool(true), "live": .bool(false), "unread": .int(0), "selected": .int(0),
            "snap": .bool(false), "busyHold": .bool(false),
        ]
        push(.record(record))
        view.updateNow()
        let layer = try XCTUnwrap(view.element(id: "ring")?.renderObject as? LoomLayer)
        XCTAssertNotNil(layer.animation(forKey: "loom.kf.rotation"))

        record["ring"] = .bool(false)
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
        bubble.set("ring", .bool(true))
        bubble.set("ring", .bool(false))
        bubble.set("ring", .bool(true))
        _ = bubble.runtime.flush()
        var rings = 0
        bubble.runtime.root.forEachDescendant { if $0.style.id == "ring" { rings += 1 } }
        XCTAssertEqual(rings, 1)
        XCTAssertEqual(element("ring", in: bubble)?.style.opacity, 1)
    }

    func testBusyFaceFadesInPlaceAndScalesOnlyAgainstTheReplyFace() throws {
        let (bubble, _) = try screen()
        XCTAssertEqual(try XCTUnwrap(element("busyFace", in: bubble)).style.opacity, 0)
        bubble.set("face", .int(3))
        let shown = try XCTUnwrap(element("busyFace", in: bubble))
        XCTAssertEqual(shown.style.opacity, 1)
        XCTAssertEqual(shown.children.first?.style.scale, 1)
        bubble.set("face", .int(1))
        let faded = try XCTUnwrap(element("busyFace", in: bubble))
        XCTAssertEqual(faded.style.opacity, 0)
        XCTAssertEqual(faded.children.first?.style.scale, 1)
        bubble.set("face", .int(2))
        XCTAssertEqual(element("busyFace", in: bubble)?.children.first?.style.scale, 0.6)
        XCTAssertEqual(element("busy", in: bubble)?.style.image, "bubble.busy")
    }

    func testBusyHoldKeepsTheIndicatorShownAfterTheFaceLeaves() throws {
        let (bubble, _) = try screen()
        bubble.set("face", .int(3))
        bubble.set("busyHold", .bool(true))
        bubble.set("face", .int(1))
        XCTAssertEqual(element("busyFace", in: bubble)?.style.opacity, 1)
        bubble.set("busyHold", .bool(false))
        XCTAssertEqual(element("busyFace", in: bubble)?.style.opacity, 0)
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
        bubble.set("ring", .bool(true))
        XCTAssertEqual(element("ring", in: bubble)?.style.accessibilityRole, "none")
        bubble.set("ring", .bool(false))
        bubble.set("unread", .int(3))
        XCTAssertFalse(element("bubbleAX", in: bubble)?.style.accessibilityValue.asString?.isEmpty ?? true)
        var overlay: Element?
        bubble.runtime.root.forEachDescendant { if $0.style.id == "duck" { overlay = $0.parent } }
        XCTAssertEqual(overlay?.style.accessibilityRole, "none")
    }
}
