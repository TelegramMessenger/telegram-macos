import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class ChatInputRootGlassFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "ChatInputContainerView adds five LiquidGlassView ghosts (radius 20, shadow, border) to one GlassContainerView(spacing: 5) in the order attach, text, voice, bot menu, keyboard; the root glass document keeps that document order in one .glassGroup(spacing: 5)",
        "Every ghost is tinted with the chat theme background at 0.4 alpha; the document takes the host-sampled sRGB components as the glass tint",
        "A hidden ghost (attach with chips or morph hold, voice outside the field with chips, no bot menu, keyboard of height 0 or during a panel morph) leaves the container at once; the document removes its member",
        "The ghost frames are the container's unflipped geometry; the host flips them into the canvas (top = canvas height - maxY) and the document places each member at that origin and size",
        "setGhostFrame animates with the layout transition (duration and curve); the field-merge spring is 0.5 s cubic-bezier(0.35, 1.35, 0.5, 1); the document passes each member's duration and curve to its animation",
        "Attach, voice/stop and bot menu buttons stretch their glass through GlassTouchEffect; the members are interactive so an external press (LoomView.pressGlass) reaches the group member",
        "Theme changes retint the ghosts without moving them; the glass handler replaces only the tint record",
    ]

    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { .zero }
        func imageSize(_ element: Element) -> CGSize { .zero }
    }

    private struct Slot {
        var on = true
        var frame: CGRect
        var duration: Double = 0
        var curve = "easeOut"

        func value(canvas: Double) -> Value {
            .record(LoomRecord([
                "on": .bool(on), "x": .double(frame.minX), "y": .double(canvas - frame.maxY),
                "w": .double(frame.width), "h": .double(frame.height),
                "d": .double(duration), "c": .string(curve),
            ]))
        }

        static let off = Slot(on: false, frame: .zero)
    }

    private static let ids = ["glass.attach", "glass.text", "glass.voice", "glass.botMenu", "glass.keyboard"]

    private func glassValue(width: Double, canvas: Double, tint: [Double] = [0.1, 0.2, 0.3, 0.4], appearance: String = "") -> Value {
        .record(LoomRecord(["w": .double(width), "h": .double(canvas), "tint": .list(tint.map { .double($0) }), "appearance": .string(appearance)]))
    }

    private func sourceURL() -> URL {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.input.glass.loom")
    }

    private func compile() throws -> Document {
        let source = try String(contentsOf: sourceURL(), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: chatInputLoomModules)
        return try Document(data: document.encoded())
    }

    private func layout(_ runtime: LoomRuntime, width: Double, canvas: Double) -> [String: (frame: CGRect, element: Element)] {
        _ = runtime.flush()
        let engine = LayoutEngine(measurer: Measurer())
        runtime.root.invalidateSubtreeLayout()
        engine.layout(runtime.root, in: CGSize(width: width, height: canvas))
        var result: [String: (CGRect, Element)] = [:]
        func collect(_ element: Element, origin: CGPoint) {
            let transparent = element.kind.isTransparent
            let frame = transparent ? CGRect(origin: origin, size: .zero) : element.frame.offsetBy(dx: origin.x, dy: origin.y)
            if !transparent, !element.style.id.isEmpty { result[element.style.id] = (frame, element) }
            for child in element.children { collect(child, origin: transparent ? origin : frame.origin) }
        }
        collect(runtime.root, origin: .zero)
        return result.mapValues { (frame: $0.0, element: $0.1) }
    }

    private func field(_ value: Value, _ key: String) -> Value? {
        guard case let .record(record) = value else { return nil }
        return record[key]
    }

    private func update(_ runtime: LoomRuntime, width: Double = 600, canvas: Double = 512, _ slots: [Slot], tint: [Double] = [0.1, 0.2, 0.3, 0.4]) -> Bool {
        runtime.handle("update", [glassValue(width: width, canvas: canvas, tint: tint)] + slots.map { $0.value(canvas: canvas) })
    }

    private var plain: [Slot] {
        [
            Slot(frame: CGRect(x: 12, y: 12, width: 40, height: 40)),
            Slot(frame: CGRect(x: 62, y: 12, width: 476, height: 40)),
            Slot(frame: CGRect(x: 548, y: 12, width: 40, height: 40)),
            .off,
            .off,
        ]
    }

    func testMembersShareOneBlendingGroupInLegacyOrder() throws {
        let runtime = LoomRuntime(document: try compile(), trust: .app)
        var slots = plain
        slots[3] = Slot(frame: CGRect(x: 12, y: 12, width: 96, height: 40))
        slots[4] = Slot(frame: CGRect(x: 13, y: 12, width: 574, height: 108))
        XCTAssertTrue(update(runtime, slots))
        let laid = layout(runtime, width: 600, canvas: 512)
        let group = try XCTUnwrap(laid["glass.group"], legacyBehaviors[0])
        XCTAssertEqual(group.element.style.glassGroup, 5, legacyBehaviors[0])
        var order: [String] = []
        func visit(_ element: Element) {
            if Self.ids.contains(element.style.id) { order.append(element.style.id) }
            element.children.forEach(visit)
        }
        visit(group.element)
        XCTAssertEqual(order, Self.ids, legacyBehaviors[0])
        for id in Self.ids {
            let backdrop = try XCTUnwrap(laid[id]?.element.style.backdrop, id)
            XCTAssertEqual(field(backdrop, "material")?.asString, "glass", "\(id): \(legacyBehaviors[0])")
            XCTAssertEqual(field(backdrop, "radius")?.asDouble, 20, "\(id): \(legacyBehaviors[0])")
            XCTAssertEqual(field(backdrop, "shadow")?.isTruthy, true, "\(id): \(legacyBehaviors[0])")
            XCTAssertEqual(field(backdrop, "border")?.isTruthy, true, "\(id): \(legacyBehaviors[0])")
            XCTAssertEqual(field(backdrop, "interactive")?.isTruthy, true, "\(id): \(legacyBehaviors[5])")
            XCTAssertEqual(field(backdrop, "tint"), .list([.double(0.1), .double(0.2), .double(0.3), .double(0.4)]), "\(id): \(legacyBehaviors[1])")
        }
    }

    func testFramesFlipIntoTheCanvas() throws {
        let runtime = LoomRuntime(document: try compile(), trust: .app)
        var slots = plain
        slots[4] = Slot(frame: CGRect(x: 13, y: -108, width: 574, height: 108))
        XCTAssertTrue(update(runtime, slots))
        let laid = layout(runtime, width: 600, canvas: 512)
        for (index, id) in Self.ids.enumerated() where slots[index].on {
            let frame = try XCTUnwrap(laid[id]?.frame, id)
            let legacy = slots[index].frame
            XCTAssertEqual(frame.minX, legacy.minX, accuracy: 0.0001, "\(id) x: \(legacyBehaviors[3])")
            XCTAssertEqual(frame.minY, 512 - legacy.maxY, accuracy: 0.0001, "\(id) y: \(legacyBehaviors[3])")
            XCTAssertEqual(frame.width, legacy.width, accuracy: 0.0001, "\(id) width: \(legacyBehaviors[3])")
            XCTAssertEqual(frame.height, legacy.height, accuracy: 0.0001, "\(id) height: \(legacyBehaviors[3])")
        }
    }

    func testHiddenGhostsLeaveTheGroup() throws {
        let runtime = LoomRuntime(document: try compile(), trust: .app)
        XCTAssertTrue(update(runtime, plain))
        XCTAssertNotNil(layout(runtime, width: 600, canvas: 512)["glass.attach"], legacyBehaviors[2])
        var chips = plain
        chips[0].on = false
        chips[2].on = false
        XCTAssertTrue(update(runtime, chips))
        let laid = layout(runtime, width: 600, canvas: 512)
        XCTAssertNil(laid["glass.attach"], legacyBehaviors[2])
        XCTAssertNil(laid["glass.voice"], legacyBehaviors[2])
        XCTAssertNil(laid["glass.botMenu"], legacyBehaviors[2])
        XCTAssertNil(laid["glass.keyboard"], legacyBehaviors[2])
        XCTAssertNotNil(laid["glass.text"], legacyBehaviors[2])
    }

    func testEachMemberCarriesItsOwnTransition() throws {
        let runtime = LoomRuntime(document: try compile(), trust: .app)
        XCTAssertTrue(update(runtime, plain))
        _ = layout(runtime, width: 600, canvas: 512)
        var moved = plain
        moved[0].frame.origin.x = 108
        moved[0].duration = 0.2
        moved[0].curve = "easeOut"
        moved[1].frame = CGRect(x: 158, y: 12, width: 386, height: 40)
        moved[1].duration = 0.5
        moved[1].curve = "cubic-bezier(0.35, 1.35, 0.5, 1)"
        XCTAssertTrue(update(runtime, moved))
        let laid = layout(runtime, width: 600, canvas: 512)
        let attach = try XCTUnwrap(laid["glass.attach"]?.element)
        let text = try XCTUnwrap(laid["glass.text"]?.element)
        let voice = try XCTUnwrap(laid["glass.voice"]?.element)
        XCTAssertEqual(attach.style.animation, 0.2, accuracy: 0.0001, legacyBehaviors[4])
        XCTAssertEqual(text.style.animation, 0.5, accuracy: 0.0001, legacyBehaviors[4])
        XCTAssertEqual(voice.style.animation, 0, accuracy: 0.0001, legacyBehaviors[4])
        XCTAssertEqual(laid["glass.text"]?.frame.minX ?? 0, 158, accuracy: 0.0001, legacyBehaviors[4])
    }

    func testThemeRetintKeepsGeometry() throws {
        let runtime = LoomRuntime(document: try compile(), trust: .app)
        XCTAssertTrue(update(runtime, plain))
        let before = layout(runtime, width: 600, canvas: 512)
        XCTAssertTrue(runtime.handle("glass", [glassValue(width: 600, canvas: 512, tint: [0.9, 0.9, 0.9, 0.4], appearance: "dark")]))
        let after = layout(runtime, width: 600, canvas: 512)
        for id in ["glass.attach", "glass.text", "glass.voice"] {
            XCTAssertEqual(before[id]?.frame, after[id]?.frame, "\(id): \(legacyBehaviors[6])")
            let backdrop = try XCTUnwrap(after[id]?.element.style.backdrop)
            XCTAssertEqual(field(backdrop, "tint"), .list([.double(0.9), .double(0.9), .double(0.9), .double(0.4)]), "\(id): \(legacyBehaviors[6])")
            XCTAssertEqual(field(backdrop, "appearance")?.asString, "dark", "\(id): \(legacyBehaviors[6])")
        }
    }

    func testBundledDocumentMatchesSource() throws {
        let bundledURL = sourceURL().deletingPathExtension().appendingPathExtension("loomb")
        let bundled = try Document(data: try LoomScreenBuild.binary(at: bundledURL, profile: .telegram))
        let compiled = try compile()
        XCTAssertEqual(Set(bundled.handlers.map(\.name)), Set(compiled.handlers.map(\.name)))
        XCTAssertEqual(Set(bundled.handlers.map(\.name)), ["update", "glass"])
        XCTAssertFalse(bundled.handlers.contains { $0.name == "appear" })
    }
}
