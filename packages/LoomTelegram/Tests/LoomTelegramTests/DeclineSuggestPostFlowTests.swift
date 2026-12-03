import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class DeclineSuggestPostFlowTests: XCTestCase {
    private func runtime(results: @escaping (Value) -> Void, shakes: @escaping (String) -> Void = { _ in }) throws -> (LoomRuntime, Element) {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.declinesuggestpost.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("ui.done") { args, _ in results(args.first ?? .null) }
        libraries.implementAction("ui.shake") { args, _ in shakes(args[0].text) }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["button"], .string("DeclineSuggestPost.Action.Reject"))
        XCTAssertEqual(document.meta["closeButton"], .bool(true))
        XCTAssertEqual(document.meta["width"], .int(340))
        XCTAssertEqual(document.meta["height"], .int(300))
        XCTAssertEqual(document.meta["analytics"], .string("chat.suggested_post.rejection"))

        let runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
        func textField(in element: Element) -> Element? {
            if element.kind == .textField { return element }
            return element.children.lazy.compactMap { textField(in: $0) }.first
        }
        return (runtime, try XCTUnwrap(textField(in: runtime.root)))
    }

    func testReturnAndRejectEachHandTheCommentBackOnce() throws {
        let comment = "  Please try again 🙂  "
        for returnFirst in [true, false] {
            var results: [Value] = []
            let (runtime, field) = try runtime(results: { results.append($0) })
            let submit = try XCTUnwrap(field.style.onTap)
            runtime.set("comment", .string(comment))

            if returnFirst {
                runtime.perform(action: submit, on: field)
            } else {
                XCTAssertTrue(runtime.handle("primary"))
            }
            XCTAssertEqual(results, [.string(comment)])

            runtime.perform(action: submit, on: field)
            XCTAssertTrue(runtime.handle("primary"))
            XCTAssertEqual(results, [.string(comment)])
        }
    }

    func testEmptyCommentIsAValidResult() throws {
        var results: [Value] = []
        let (runtime, _) = try runtime(results: { results.append($0) })
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(results, [.string("")])
    }

    func testOverTheUTF16LimitShakesAndAllowsRetry() throws {
        var results: [Value] = []
        var shakes: [String] = []
        let (runtime, field) = try runtime(results: { results.append($0) }, shakes: { shakes.append($0) })
        let submit = try XCTUnwrap(field.style.onTap)
        let atLimit = String(repeating: "🙂", count: 127) + "!"
        runtime.set("comment", .string(atLimit + "!"))
        runtime.perform(action: submit, on: field)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(shakes, ["comment", "comment"])
        XCTAssertEqual(results, [])

        runtime.set("comment", .string(atLimit))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(results, [.string(atLimit)])
    }
}
