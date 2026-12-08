import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class AiStylePreviewFlowTests: XCTestCase {
    private final class Calls {
        var updateStatus: ((Value) -> Void)?
        var updateExample: ((Value) -> Void)?
        var requests: [Int] = []
        var cancelled: [Int] = []
        var actions: [String] = []
        var authorArguments: [[Value]] = []

        func status(limit: Int?, customSlugs: [String] = []) {
            updateStatus?(.record(["limit": limit.map(Value.int) ?? .null, "customSlugs": .list(customSlugs.map(Value.string))]))
        }

        func example(at index: Int, before: String? = nil, after: String? = nil) {
            let example: Value
            if let before, let after {
                example = .record(["before": .string(before), "after": .string(after)])
            } else {
                example = .null
            }
            updateExample?(.record(["index": .int(index), "example": example]))
        }
    }

    private func screen(_ calls: Calls, author: String = "@telegram", emoji: Value = .null) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("TranslateUI/Sources/TranslateUI/Loom/translate.ai_style_preview.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("aiStylePreview.status") { _, _, update in
            calls.updateStatus = update
            return { calls.updateStatus = nil }
        }
        libraries.implementSource("aiStylePreview.example") { args, _, update in
            guard let index = args.first?.asInt, index >= 0 else { return {} }
            calls.requests.append(index)
            calls.updateExample = update
            return {
                calls.cancelled.append(index)
                calls.updateExample = nil
            }
        }
        libraries.implementAction("aiStylePreview.openAuthor") { args, _ in calls.authorArguments.append(args) }
        libraries.implementAction("ui.alert") { args, _ in calls.actions.append("alert " + args[0].text) }
        libraries.implementAction("ui.done") { args, _ in calls.actions.append(args.isEmpty ? "done" : "done with result") }

        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["width"], .int(360))
        XCTAssertEqual(document.meta["analytics"], .string("chat.ai_editor.style_preview"))
        let runtime = LoomRuntime(document: document, initialState: ["slug": .string("concise"), "styleTitle": .string("Concise"), "author": .string(author), "emojiFileIds": .list([emoji])], libraries: libraries, trust: .app)
        runtime.activateSources()
        return runtime
    }

    private func find(_ element: Element, where matches: (Element) -> Bool) -> Element? {
        if matches(element) { return element }
        for child in element.children {
            if let match = find(child, where: matches) { return match }
        }
        return nil
    }

    private func tapRefresh(_ runtime: LoomRuntime) throws {
        let button = try XCTUnwrap(find(runtime.root) { $0.style.id == "anotherExample" })
        runtime.perform(action: try XCTUnwrap(button.style.onTap), on: button)
        _ = runtime.flush()
    }

    func testRefreshKeepsTheCurrentExampleWhileLoadingAndStopsAtTheLimit() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        XCTAssertTrue(calls.requests.isEmpty)
        calls.status(limit: nil)
        _ = runtime.flush()
        calls.status(limit: nil, customSlugs: ["concise"])
        _ = runtime.flush()
        XCTAssertEqual(calls.requests, [0])
        XCTAssertNil(find(runtime.root) { $0.style.id == "anotherExample" })

        calls.example(at: 0, before: "Before", after: "After")
        _ = runtime.flush()
        try tapRefresh(runtime)
        try tapRefresh(runtime)
        XCTAssertEqual(calls.requests, [0, 1])
        XCTAssertEqual(runtime.value(of: "refreshing"), .bool(true))
        XCTAssertNotNil(find(runtime.root) { $0.kind == .text && $0.style.text == "After" })

        calls.example(at: 1, before: "Before", after: "After")
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "refreshing"), .bool(false))
        try tapRefresh(runtime)
        XCTAssertEqual(calls.requests, [0, 1, 2])
        calls.example(at: 2, before: "Final before", after: "Final after")
        _ = runtime.flush()
        XCTAssertNil(find(runtime.root) { $0.style.id == "anotherExample" })
        XCTAssertEqual(runtime.value(of: "example"), .record(["before": .string("Final before"), "after": .string("Final after")]))

        runtime.stopSources()
        XCTAssertEqual(calls.cancelled, [0, 1, 2])
        XCTAssertNil(calls.updateStatus)
    }

    func testUnavailableExamplePreservesThePreviousOneAndHidesRefresh() throws {
        let calls = Calls()
        let runtime = try screen(calls, author: "")
        calls.status(limit: 3)
        _ = runtime.flush()
        calls.example(at: 0, before: "Long message", after: "Short message")
        _ = runtime.flush()
        try tapRefresh(runtime)
        calls.example(at: 1)
        _ = runtime.flush()
        XCTAssertEqual(calls.requests, [0, 1])
        XCTAssertEqual(runtime.value(of: "refreshing"), .bool(false))
        XCTAssertNil(find(runtime.root) { $0.style.id == "anotherExample" })
        XCTAssertNotNil(find(runtime.root) { $0.kind == .text && $0.style.text == "Short message" })
        XCTAssertNotNil(find(runtime.root) { $0.style.text == "AiStylePreview.AddNoAuthor" })
    }

    func testPrimaryShowsTheLegacyNoticeOnlyForAnUninstalledStyle() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        calls.status(limit: 0)
        _ = runtime.flush()
        XCTAssertTrue(calls.requests.isEmpty)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.actions, ["alert AiStylePreview.OpenLinkOnTelegram", "done"])

        calls.status(limit: 0, customSlugs: ["other", "concise"])
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "button"), .record(["title": .string("Modal.OK")]))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.actions, ["alert AiStylePreview.OpenLinkOnTelegram", "done", "done"])
    }

    func testAuthorFooterNormalizesTheHandleAndUsesTheInAppAction() throws {
        for author in ["telegram", "@telegram"] {
            let calls = Calls()
            let runtime = try screen(calls, author: author, emoji: .int(7743210123456789123))
            calls.status(limit: 1)
            _ = runtime.flush()
            calls.example(at: 0, before: "Before", after: "After")
            _ = runtime.flush()
            let emoji = try XCTUnwrap(find(runtime.root) { $0.style.id == "emoji" })
            XCTAssertEqual(emoji.style.image, "emoji:7743210123456789123")
            XCTAssertEqual(emoji.style.height, 80)
            XCTAssertNotNil(find(runtime.root) { $0.style.text == "AiStylePreview.DefaultDescription" })
            let footer = try XCTUnwrap(find(runtime.root) { $0.style.text.contains("AiStylePreview.AddByAuthor") })
            runtime.perform(action: try XCTUnwrap(footer.style.onLink), on: footer, arguments: [.string("@telegram")])
            XCTAssertEqual(calls.authorArguments, [[.string("@telegram"), .string("telegram")]])
            XCTAssertNil(find(runtime.root) { $0.style.id == "anotherExample" })
        }
    }
}
