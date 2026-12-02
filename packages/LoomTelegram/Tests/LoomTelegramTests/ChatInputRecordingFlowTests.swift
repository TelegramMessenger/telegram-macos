import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class ChatInputRecordingFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "ChatInputRecordingView: a 14 pt accent dot (layer cornerRadius 7) 20 pt from the bar's leading edge, centred on the 40 pt bar",
        "The dot blinks: opacity 1 to 0.3 over 1.5 s, linear, repeating (startBlinking); pausing, dismissing or freezing removes the animation",
        "RecordingTimerView: digits font, 10 pt after the dot, centred on the bar; the text updates on every display-link tick",
        "The description is 13 pt text, up to 2 lines, middle truncation, centred lines, measured 110 pt narrower than the bar and centred in the space after the timer",
        "A change of the description mode fades the description in over 0.2 s; the first text does not fade",
    ]

    private func runtime() throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.input.recording.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: chatInputLoomModules)
        return LoomRuntime(document: try Document(data: document.encoded()), libraries: libraries, trust: .app)
    }

    private func element(_ id: String, in root: Element) -> Element? {
        if root.style.id == id { return root }
        return root.children.lazy.compactMap { self.element(id, in: $0) }.first
    }

    private func frameInRoot(_ element: Element) -> CGRect {
        guard let parent = element.parent else { return element.frame }
        if element.kind.isTransparent { return frameInRoot(parent) }
        let origin = frameInRoot(parent).origin
        return element.frame.offsetBy(dx: origin.x, dy: origin.y)
    }

    private func record(fade: Int = 0) -> Value {
        .record(LoomRecord([
            "w": .double(460), "dot": .string("#3390ecff"), "fg": .string("#000000ff"), "timerX": .double(44), "timerY": .double(12),
            "desc": .string("Release outside of circle to cancel"), "descX": .double(150), "descY": .double(12), "descW": .double(350),
            "fadeFrom": .double(fade > 0 ? 0 : 1), "fade": .int(fade),
        ]))
    }

    private func layout(_ runtime: LoomRuntime) {
        _ = runtime.flush()
        let engine = LayoutEngine(measurer: FixedMeasurer())
        engine.scale = 2
        runtime.root.invalidateSubtreeLayout()
        engine.layout(runtime.root, in: CGSize(width: 460, height: 40))
    }

    func testGeometry() throws {
        let runtime = try runtime()
        XCTAssertTrue(runtime.handle("update", [record()]))
        XCTAssertTrue(runtime.handle("timer", [.string("0:03,47")]))
        layout(runtime)
        let dot = try XCTUnwrap(element("dot", in: runtime.root))
        XCTAssertEqual(frameInRoot(dot), CGRect(x: 20, y: 13, width: 14, height: 14), legacyBehaviors[0])
        XCTAssertEqual(dot.style.cornerRadius, 7, legacyBehaviors[0])
        let timer = try XCTUnwrap(element("timer", in: runtime.root))
        XCTAssertEqual(frameInRoot(timer).origin, CGPoint(x: 44, y: 12), legacyBehaviors[2])
        XCTAssertEqual(timer.style.text, "0:03,47", legacyBehaviors[2])
        let desc = try XCTUnwrap(element("desc", in: runtime.root))
        XCTAssertEqual(frameInRoot(desc).origin, CGPoint(x: 150, y: 12), legacyBehaviors[3])
        XCTAssertEqual(desc.style.lineLimit, 2, legacyBehaviors[3])
    }

    func testBlinkStartsStopsAndRestarts() throws {
        let runtime = try runtime()
        XCTAssertTrue(runtime.handle("update", [record()]))
        layout(runtime)
        let dot = try XCTUnwrap(element("dot", in: runtime.root))
        let blinking = try XCTUnwrap(dot.style.keyframes)
        XCTAssertEqual(blinking.values["opacity"], [1, 0.3], legacyBehaviors[1])
        XCTAssertEqual(blinking.duration, 1.5, accuracy: 0.001, legacyBehaviors[1])
        XCTAssertEqual(blinking.curve, "linear", legacyBehaviors[1])
        XCTAssertGreaterThan(blinking.repeatCount, 1000, legacyBehaviors[1])
        XCTAssertTrue(runtime.handle("blink", [.int(-1)]))
        layout(runtime)
        XCTAssertEqual(dot.style.keyframes?.values["opacity"], [1, 1], legacyBehaviors[1])
        XCTAssertTrue(runtime.handle("blink", [.int(2)]))
        layout(runtime)
        XCTAssertEqual(dot.style.keyframes?.values["opacity"], [1, 0.3], legacyBehaviors[1])
        XCTAssertEqual(dot.style.keyframes?.restart, .int(2), legacyBehaviors[1])
    }

    func testModeChangeFadesTheDescription() throws {
        let runtime = try runtime()
        XCTAssertTrue(runtime.handle("update", [record()]))
        layout(runtime)
        let desc = try XCTUnwrap(element("desc", in: runtime.root))
        XCTAssertEqual(desc.style.keyframes?.values["opacity"], [1, 1], legacyBehaviors[4])
        XCTAssertTrue(runtime.handle("update", [record(fade: 1)]))
        layout(runtime)
        XCTAssertEqual(desc.style.keyframes?.values["opacity"], [0, 1], legacyBehaviors[4])
        XCTAssertEqual(desc.style.keyframes?.duration ?? 0, 0.2, accuracy: 0.001, legacyBehaviors[4])
        XCTAssertEqual(desc.style.keyframes?.restart, .int(1), legacyBehaviors[4])
    }
}
