import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class ChatListHeaderTitleFlowTests: XCTestCase {
    func testHeaderCaptionPublishesHostedSpansAndStaysPassive() throws {
        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { packages.deleteLastPathComponent() }
        let source = try String(contentsOf: packages.appendingPathComponent("ChatListUI/Sources/ChatListUI/Loom/chatlist.header-title.loom"), encoding: .utf8)
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, trust: .app).encoded())
        let runtime = LoomRuntime(document: document, trust: .app)
        func caption() throws -> Element {
            _ = runtime.flush()
            var result: [Element] = []
            runtime.root.forEachDescendant { if $0.kind == .text { result.append($0) } }
            XCTAssertEqual(result.count, 1)
            let text = try XCTUnwrap(result.first)
            XCTAssertEqual(text.style.accessibilityRole, "none")
            XCTAssertNil(text.style.onTap)
            return text
        }
        runtime.set("title", "Archived Chats")
        XCTAssertEqual(try caption().style.text, "Archived Chats")
        let spans: Value = .list([.record(["text": "أخبار المختبر", "host": "title", "gen": 1])])
        runtime.set("content", spans)
        XCTAssertEqual(try caption().style.spans, spans)
        runtime.set("content", .list([]))
        runtime.set("title", "Saved Messages")
        XCTAssertEqual(try caption().style.text, "Saved Messages")
    }
}
