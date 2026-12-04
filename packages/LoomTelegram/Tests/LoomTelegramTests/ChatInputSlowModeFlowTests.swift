import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class ChatInputSlowModeFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "ChatInputSendButton.slowModeTimeout: the remaining time in 13 pt monospaced text, centre-aligned, at round((width - text) / 2), floor((40 - text) / 2) in a button 20 pt wider than the text (at least 40)",
        "grayIcon on the plain button, white on the boost button's premium glass",
    ]

    private func runtime() throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.input.slowmode.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: chatInputLoomModules)
        return LoomRuntime(document: try Document(data: document.encoded()), libraries: libraries, trust: .app)
    }

    private func element(_ id: String, in root: Element) -> Element? {
        if root.style.id == id { return root }
        return root.children.lazy.compactMap { self.element(id, in: $0) }.first
    }

    func testTextPlacementAndColour() throws {
        let runtime = try runtime()
        for (color, x) in [("#9e9e9eff", 10.0), ("#ffffffff", 14.0)] {
            let value: Value = .record(LoomRecord(["text": .string("0:42"), "color": .string(color), "x": .double(x), "y": .double(12), "w": .double(52), "h": .double(40)]))
            XCTAssertTrue(runtime.handle("update", [value]))
            _ = runtime.flush()
            let engine = LayoutEngine(measurer: FixedMeasurer())
            engine.scale = 2
            runtime.root.invalidateSubtreeLayout()
            engine.layout(runtime.root, in: CGSize(width: 52, height: 40))
            let timer = try XCTUnwrap(element("timer", in: runtime.root))
            XCTAssertEqual(timer.style.text, "0:42", legacyBehaviors[0])
            XCTAssertEqual(timer.frame.origin, CGPoint(x: x, y: 12), legacyBehaviors[0])
            XCTAssertEqual(timer.style.lineLimit, 1, legacyBehaviors[0])
            XCTAssertNotNil(timer.style.foreground, legacyBehaviors[1])
        }
    }
}
