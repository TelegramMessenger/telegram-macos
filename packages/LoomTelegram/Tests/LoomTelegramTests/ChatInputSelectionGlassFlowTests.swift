import Foundation
import LoomCompiler
@testable import LoomCore
import LoomTelegram
import XCTest

final class ChatInputSelectionGlassFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "MessageActionsPanelView: delete, count and forward sit on 20 pt LiquidGlassView pills (shadow, border) tinted with the surface or chat background at 0.4",
        "Delete and forward are ImageButtons with setGlassEffect and the count container is interactive glass: a press stretches the pill and its content together through GlassTouchEffect instead of the 1.03 press scale",
        "The pills dim with their button: a disallowed delete or forward pill is drawn at 0.3",
        "While the input glass morphs into or out of the panel the panel's own glass is hidden (setMorphGlassHidden) and the content stays",
        "Without the root glass switch the panel keeps its native ghosts and the Loom buttons press at 1.03",
    ]

    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { CGSize(width: 141, height: 17) }
        func imageSize(_ element: Element) -> CGSize { .zero }
    }

    private func compile() throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.input.selection.loom")
        let source = try String(contentsOf: file, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: chatInputLoomModules)
        return LoomRuntime(document: try Document(data: document.encoded()), libraries: libraries, trust: .app)
    }

    private func button(x: Double, alpha: Double, enabled: Bool, label: String) -> Value {
        .record(LoomRecord([
            "x": .double(x), "y": .double(0), "w": .double(40), "h": .double(40),
            "icon": .string("chatSelection:\(label):1"), "iconX": .double(9.5), "iconY": .double(8), "iconW": .double(21), "iconH": .double(24),
            "alpha": .double(alpha), "enabled": .bool(enabled), "label": .string(label),
        ]))
    }

    private func record(canDelete: Bool = true) -> Value {
        .record(LoomRecord([
            "w": .double(400), "h": .double(52),
            "motion": .record(LoomRecord(["duration": .double(0)])),
            "delete": button(x: 12, alpha: canDelete ? 1 : 0.3, enabled: canDelete, label: "delete"),
            "forward": button(x: 348, alpha: 1, enabled: true, label: "forward"),
            "count": .record(LoomRecord([
                "x": .double(119.5), "y": .double(0), "w": .double(161), "h": .double(40),
                "text": .string("2 messages selected"), "color": .string("#000000ff"),
                "textX": .double(10), "textY": .double(12), "textW": .double(141), "textH": .double(17),
            ])),
        ]))
    }

    private func glass(on: Bool, hidden: Bool) -> Value {
        .record(LoomRecord([
            "on": .bool(on), "hidden": .bool(hidden),
            "tint": .list([.double(1), .double(1), .double(1), .double(0.4)]),
            "appearance": .string(""),
        ]))
    }

    private func layout(_ runtime: LoomRuntime) -> [String: Element] {
        _ = runtime.flush()
        runtime.root.invalidateSubtreeLayout()
        LayoutEngine(measurer: Measurer()).layout(runtime.root, in: CGSize(width: 400, height: 52))
        var result: [String: Element] = [:]
        func visit(_ element: Element) {
            if !element.style.id.isEmpty { result[element.style.id] = element }
            element.children.forEach(visit)
        }
        visit(runtime.root)
        return result
    }

    private func field(_ value: Value, _ key: String) -> Value? {
        guard case let .record(record) = value else { return nil }
        return record[key]
    }

    func testGlassPillsAreInteractiveLoomGlass() throws {
        let runtime = try compile()
        XCTAssertTrue(runtime.handle("update", [record()]))
        XCTAssertTrue(runtime.handle("glass", [glass(on: true, hidden: false)]))
        let laid = layout(runtime)
        for id in ["delete", "forward", "count"] {
            let element = try XCTUnwrap(laid[id], id)
            XCTAssertEqual(field(element.style.backdrop, "material")?.asString, "glass", "\(id): \(legacyBehaviors[0])")
            XCTAssertEqual(field(element.style.backdrop, "radius")?.asDouble, 20, "\(id): \(legacyBehaviors[0])")
            XCTAssertEqual(field(element.style.backdrop, "interactive")?.isTruthy, true, "\(id): \(legacyBehaviors[1])")
            XCTAssertEqual(field(element.style.backdrop, "tint"), .list([.double(1), .double(1), .double(1), .double(0.4)]), "\(id): \(legacyBehaviors[0])")
            XCTAssertEqual(element.style.pressScale, 1, "\(id): \(legacyBehaviors[1])")
        }
        XCTAssertNotNil(laid["count"]?.style.onTap, legacyBehaviors[1])
    }

    func testDisallowedPillDimsWithItsGlass() throws {
        let runtime = try compile()
        XCTAssertTrue(runtime.handle("update", [record(canDelete: false)]))
        XCTAssertTrue(runtime.handle("glass", [glass(on: true, hidden: false)]))
        let delete = try XCTUnwrap(layout(runtime)["delete"])
        XCTAssertEqual(delete.style.opacity, 0.3, accuracy: 0.0001, legacyBehaviors[2])
        XCTAssertEqual(field(delete.style.backdrop, "material")?.asString, "glass", legacyBehaviors[2])
    }

    func testMorphHidesOnlyTheGlass() throws {
        let runtime = try compile()
        XCTAssertTrue(runtime.handle("update", [record()]))
        XCTAssertTrue(runtime.handle("glass", [glass(on: true, hidden: true)]))
        let hidden = layout(runtime)
        for id in ["delete", "forward", "count"] {
            let element = try XCTUnwrap(hidden[id], id)
            XCTAssertNil(field(element.style.backdrop, "material"), "\(id): \(legacyBehaviors[3])")
        }
        XCTAssertNotNil(hidden["countText"], legacyBehaviors[3])
        XCTAssertTrue(runtime.handle("glass", [glass(on: true, hidden: false)]))
        XCTAssertEqual(field(try XCTUnwrap(layout(runtime)["delete"]).style.backdrop, "material")?.asString, "glass", legacyBehaviors[3])
    }

    func testWithoutTheSwitchButtonsKeepThePressScale() throws {
        let runtime = try compile()
        XCTAssertTrue(runtime.handle("update", [record()]))
        let laid = layout(runtime)
        for id in ["delete", "forward"] {
            let element = try XCTUnwrap(laid[id], id)
            XCTAssertNil(field(element.style.backdrop, "material"), "\(id): \(legacyBehaviors[4])")
            XCTAssertEqual(element.style.pressScale, 1.03, accuracy: 0.0001, "\(id): \(legacyBehaviors[4])")
        }
    }
}
