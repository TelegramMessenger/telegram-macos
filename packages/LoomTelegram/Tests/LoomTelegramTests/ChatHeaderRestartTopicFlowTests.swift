import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI
import XCTest

final class ChatHeaderRestartTopicFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "One line \"Reopen Topic\" at 13 pt in the text colour, centred, 20 pt side insets",
        "A click anywhere on the panel reopens the topic (chatInteraction.restartTopic)",
        "The title dims to 0.8 while pressed",
        "Accessibility label is the title",
    ]

    private func element(_ id: String, in root: Element) -> Element? {
        if root.style.id == id { return root }
        return root.children.lazy.compactMap { self.element(id, in: $0) }.first
    }

    func testTapReopensTopic() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.header.restarttopic.loom")
        let source = try String(contentsOf: file, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        var calls = 0
        libraries.implementAction("chatHeader.restartTopic") { _, _ in calls += 1 }
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: LoomModules.fileResolver(root: root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom")))
        let runtime = LoomRuntime(document: try Document(data: document.encoded()), libraries: libraries, trust: .app)
        _ = runtime.flush()
        let engine = LayoutEngine(measurer: FixedMeasurer())
        engine.layout(runtime.root, in: CGSize(width: 380, height: 36))
        let panel = try XCTUnwrap(element("restart-topic", in: runtime.root))
        let title = try XCTUnwrap(element("title", in: runtime.root))
        XCTAssertEqual(title.style.lineLimit, 1, legacyBehaviors[0])
        XCTAssertEqual(panel.frame.size, CGSize(width: 380, height: 36), legacyBehaviors[1])
        runtime.perform(action: try XCTUnwrap(panel.style.onTap), on: panel)
        _ = runtime.flush()
        XCTAssertEqual(calls, 1, legacyBehaviors[1])
    }
}
