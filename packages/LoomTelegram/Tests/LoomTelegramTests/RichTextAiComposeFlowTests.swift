import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class RichTextAiComposeFlowTests: XCTestCase {
    private final class Calls {
        var requests: [Value] = []
        var updates: [Int: (Value) -> Void] = [:]
        var cancellations: [Int] = []
        var results: [Value] = []
        var alerts: [String] = []
        var sawEditedPrompt = false

        func succeed(_ id: Int) {
            updates[id]?(.record(["id": .int(id), "hasPage": .bool(true)]))
        }
    }

    private func screen(_ calls: Calls) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.rich_editor.ai_compose.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("richTextCompose.generation") { args, _, update in
            if args[1].isTruthy { calls.sawEditedPrompt = true }
            guard case let .record(request) = args[0], let id = request["id"]?.asInt, let prompt = request["prompt"] else { return {} }
            calls.requests.append(prompt)
            calls.updates[id] = update
            return { calls.cancellations.append(id) }
        }
        libraries.implementAction("ui.info") { args, _ in calls.alerts.append(args[0].text) }
        libraries.implementAction("ui.done") { args, _ in calls.results.append(.string("done")) }
        libraries.implementAction("richTextCompose.insert") { args, _ in calls.results.append(.record(["insert": args.first ?? .null])) }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["buttonState"], .string("button"))
        XCTAssertEqual(document.meta["returnKey"], .string("primary"))
        let runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func element(_ id: String, in runtime: LoomRuntime) -> Element? {
        _ = runtime.flush()
        func find(_ element: Element) -> Element? {
            if element.style.id == id { return element }
            return element.children.lazy.compactMap(find).first
        }
        return find(runtime.root)
    }

    private func input(_ text: String, in runtime: LoomRuntime) throws {
        runtime.writeBinding(try XCTUnwrap(element("prompt", in: runtime)), .string(text))
        _ = runtime.flush()
    }

    private func submit(_ runtime: LoomRuntime) throws {
        let field = try XCTUnwrap(element("prompt", in: runtime))
        runtime.perform(action: try XCTUnwrap(field.style.onTap), on: field)
        _ = runtime.flush()
    }

    private func primary(_ runtime: LoomRuntime) {
        XCTAssertTrue(runtime.handle("primary"))
        _ = runtime.flush()
    }

    private func button(_ runtime: LoomRuntime, title: String, enabled: Bool = true, loading: Bool = false, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(runtime.value(of: "button"), .record(["title": .string("RichTextAiCompose." + title), "enabled": .bool(enabled), "loading": .bool(loading)]), file: file, line: line)
    }

    private func inserted(_ id: Int) -> [Value] {
        [.string("done"), .record(["insert": .int(id)])]
    }

    func testEmptyAndWhitespacePromptsStayIdle() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        primary(runtime)
        try input(" \n\t ", in: runtime)
        try submit(runtime)
        XCTAssertEqual(calls.requests, [])
        XCTAssertEqual(calls.alerts, [])
        XCTAssertEqual(calls.results, [])
        XCTAssertEqual(runtime.value(of: "request"), .null)
        button(runtime, title: "Generate", enabled: true)
    }

    func testGeneratePreviewsAndAddToPageReturnsExactlyOnce() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        try input("  Draft a summary\n ", in: runtime)
        try submit(runtime)
        primary(runtime)
        XCTAssertEqual(calls.requests, [.string("Draft a summary")])
        XCTAssertTrue(calls.sawEditedPrompt)
        XCTAssertNil(element("result", in: runtime))
        button(runtime, title: "Generate", loading: true)

        calls.succeed(1)
        let preview = try XCTUnwrap(element("result", in: runtime))
        XCTAssertEqual(preview.kind, .media)
        XCTAssertEqual(preview.style.image, "richTextCompose.preview:1")
        XCTAssertEqual(calls.results, [])
        button(runtime, title: "AddToPage")
        primary(runtime)
        primary(runtime)
        XCTAssertEqual(calls.results, inserted(1))
        XCTAssertEqual(runtime.value(of: "finished"), .bool(true))
        button(runtime, title: "AddToPage", enabled: false)
    }

    func testOnlyRealTextEditsInvalidateThePreview() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        try input("First", in: runtime)
        primary(runtime)
        calls.succeed(1)
        try input("First", in: runtime)
        XCTAssertNotNil(element("result", in: runtime))
        try input("Second", in: runtime)
        XCTAssertNil(element("result", in: runtime))
        button(runtime, title: "Generate")
        primary(runtime)
        XCTAssertEqual(calls.requests, [.string("First"), .string("Second")])
    }

    func testEditCancelsGenerationAndOldResponseCannotReplaceNewRequest() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        try input("First", in: runtime)
        primary(runtime)
        try input("Second", in: runtime)
        XCTAssertEqual(calls.cancellations, [1])
        primary(runtime)
        calls.succeed(1)
        XCTAssertNil(element("result", in: runtime))
        button(runtime, title: "Generate", loading: true)
        calls.succeed(2)
        XCTAssertEqual(element("result", in: runtime)?.style.image, "richTextCompose.preview:2")
        primary(runtime)
        XCTAssertEqual(calls.results, inserted(2))
    }

    func testEveryServerErrorUsesItsLegacyMessageAndAllowsRetry() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        try input("Draft", in: runtime)
        let errors: [String?] = ["limitExceeded", "textIsEmpty", "textTooLong", "generic", nil]
        for (i, error) in errors.enumerated() {
            primary(runtime)
            let id = i + 1
            var response: [String: Value] = ["id": .int(id)]
            response["error"] = error.map(Value.string)
            calls.updates[id]?(.record(response))
            XCTAssertNil(element("result", in: runtime))
            button(runtime, title: "Generate")
        }
        XCTAssertEqual(calls.alerts, ["Login.FloodWait", "RichTextAiCompose.ErrorEmpty", "RichTextAiCompose.ErrorTooLong", "UnknownError", "UnknownError"])
        XCTAssertEqual(calls.requests, Array(repeating: .string("Draft"), count: errors.count))
        XCTAssertEqual(calls.results, [])
    }

    func testClosingStopsTheRequest() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        try input("Draft", in: runtime)
        primary(runtime)
        XCTAssertFalse(runtime.handle("close"))
        runtime.stopSources()
        XCTAssertEqual(calls.cancellations, [1])
        XCTAssertEqual(calls.results, [])
    }

    func testReturnInThePromptGeneratesOnce() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        try input("Draft", in: runtime)
        try submit(runtime)
        primary(runtime)
        XCTAssertEqual(calls.requests, [.string("Draft")])
        calls.succeed(1)
        try submit(runtime)
        XCTAssertEqual(calls.results, inserted(1))
    }
}
