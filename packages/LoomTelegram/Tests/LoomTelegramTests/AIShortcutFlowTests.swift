import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class AIShortcutFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "editor: the title, the icon (custom emoji picker; typing a title drops the picked emoji) and the steps script",
        "Write steps (AI) fills the empty fields and reports a problem under the steps; rewriting keeps a named shortcut's title and icon",
        "Add step appends the example line",
        "Save shakes the steps on a problem and closes when saved",
        "Delete (existing shortcuts) asks first, then deletes and closes",
        "input: the shortcut's question asks for a non-empty answer before running",
    ]

    private final class Recorder {
        var calls: [String] = []
        var menus: [Value] = []
        var results: [Value] = []
        var replies: [String: LoomCall] = [:]
    }

    private final class Harness {
        let runtime: LoomRuntime
        private let r = Recorder()
        var calls: [String] { r.calls }
        var menus: [Value] { r.menus }
        var results: [Value] { r.results }

        init(_ file: String, state: [String: Value]) throws {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let source = try String(contentsOf: root.appendingPathComponent("AIAssistantUI/Sources/AIAssistantUI/Loom/\(file).loom"), encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            let r = self.r
            libraries.implementAction("ui.shake") { args, _ in r.calls.append("shake " + args[0].text) }
            libraries.implementAction("ui.done") { args, _ in r.results.append(args.first ?? .null) }
            libraries.implementAction("ui.menu") { args, call in r.menus.append(args[1]); r.replies[args[0].text] = call }
            libraries.implementAction("ui.confirm") { args, call in r.calls.append("confirm " + args[1].text + " | " + args[2].text + " | " + args[3].text); r.replies[args[0].text] = call }
            libraries.implementAction("ai.writeShortcut") { args, call in r.calls.append("write \(args[1].text) | \(args[2].text)"); r.replies[args[0].text] = call }
            libraries.implementAction("ai.saveShortcut") { args, call in r.calls.append("save " + args.dropFirst().map { $0 == .null ? "nil" : $0.text }.joined(separator: " | ")); r.replies[args[0].text] = call }
            libraries.implementAction("ai.deleteShortcut") { args, _ in r.calls.append("delete " + args[0].text) }
            libraries.implementAction("ai.pickEmoji") { args, call in r.calls.append("pickEmoji " + args[1].text); r.replies[args[0].text] = call }
            libraries.implement("ai.appendShortcutStep") { args in .string(args[0].text.isEmpty ? args[1].text : args[0].text + "\n" + args[1].text) }
            let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: aiAssistantLoomModules).encoded())
            let english = DefaultEnvironment(strings: [
                "AIShortcut.EditorController.WriteSteps": "Write Steps", "AIShortcut.EditorController.RewriteSteps": "Rewrite Steps",
                "AIShortcut.EditorController.WritingSteps": "Writing steps…", "AIShortcut.EditorController.AskTheAgent": "Ask the agent",
                "AIShortcut.EditorController.RunATelegramAction": "Run a Telegram action", "AIShortcut.EditorController.InputStepExample": "input: topic | What about?",
                "AIShortcut.EditorController.DescribeShortcutPlaceholder": "Describe new", "AIShortcut.EditorController.DescribeChangePlaceholder": "Describe change",
                "AIShortcut.ChipMenu.RemovedFromLibrary": "It's removed from the library.",
                "AIShortcut.ChipMenu.RemovedFromAllChats": "It's removed from the library and from every chat.",
                "AIShortcut.Line_other": "Line %1$d: %2$@",
                "AIAssistant.Shortcuts.DeleteShortcut": "Delete %1$@?", "AIAssistant.Shortcuts.Delete": "Delete",
            ])
            runtime = LoomRuntime(document: doc, environment: english, initialState: state, libraries: libraries, trust: .app)
        }

        func refresh() {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }

        func find(_ id: String) -> Element? {
            _ = runtime.flush()
            var found: Element?
            func visit(_ e: Element) { if found == nil { if e.style.id == id { found = e } else { e.children.forEach(visit) } } }
            visit(runtime.root)
            return found
        }

        func texts(_ id: String) -> [String] {
            var out: [String] = []
            func visit(_ e: Element) { if !e.style.text.isEmpty { out.append(e.style.text) }; e.children.forEach(visit) }
            if let e = find(id) { visit(e) }
            return out
        }

        func tap(_ id: String) throws {
            let row = try XCTUnwrap(find(id), id)
            runtime.perform(action: try XCTUnwrap(row.style.onTap, id), on: row)
            refresh()
        }

        func type(_ id: String, _ slot: String, _ text: String) {
            runtime.set(slot, .string(text))
            _ = runtime.handle("input", [.string(id), .string(text)])
            refresh()
        }

        func reply(_ event: String, _ args: [Value]) {
            r.replies[event]?.send(event, args)
            refresh()
        }
    }

    private func editing(pinned: Bool = false) -> [String: Value] {
        [
            "original": .record(["id": .string("s1"), "title": .string("Digest"), "json": .string("{\"id\":\"s1\"}"), "pinned": .bool(pinned)]),
            "name": .string("Digest"), "icon": .string("📝"), "pickedIcon": .string("📝"), "iconFileId": .int(77), "script": .string("ask: sum up\n"),
            "showInChat": .bool(pinned), "canDelete": .bool(true), "canPickEmoji": .bool(true),
        ]
    }

    func testWritingStepsFillsTheEmptyFieldsAndReportsAProblem() throws {
        let h = try Harness("ai.shortcut.edit", state: [:])
        XCTAssertNil(h.find("delete"), "a new shortcut has nothing to delete")
        XCTAssertNil(h.find("emojiPicker"), "no picker without the app's emoji picker")
        XCTAssertEqual(h.texts("generate"), ["Write Steps"])
        try h.tap("generate")
        XCTAssertTrue(h.calls.isEmpty, "nothing to write from an empty description")

        h.type("describe", "describe", "summarize unread")
        try h.tap("generate")
        XCTAssertEqual(h.calls, ["write summarize unread | "])
        XCTAssertEqual(h.texts("generate"), ["Writing steps…"])
        try h.tap("generate")
        XCTAssertEqual(h.calls.count, 1, "one request at a time")

        h.reply("written", [.string(""), .record(["title": .string("Unread"), "icon": .string("📬"), "script": .string("run: unread_count"), "problem": .record(["line": .int(1), "message": .string("unknown")])])])
        XCTAssertEqual(h.runtime.value(of: "name"), .string("Unread"))
        XCTAssertEqual(h.runtime.value(of: "icon"), .string("📬"))
        XCTAssertEqual(h.runtime.value(of: "script"), .string("run: unread_count"))
        XCTAssertEqual(h.runtime.value(of: "describe"), .string(""))
        XCTAssertEqual(h.runtime.value(of: "error"), .string("Line 1: unknown"))
        XCTAssertEqual(h.texts("generate"), ["Rewrite Steps"])

        h.type("script", "script", "run: unread_count -> n")
        XCTAssertEqual(h.runtime.value(of: "error"), .string(""), "editing the steps clears the error")

        h.type("describe", "describe", "also translate")
        try h.tap("generate")
        XCTAssertEqual(h.calls.last, "write also translate | run: unread_count -> n")
        h.reply("written", [.string("The assistant is offline"), .null])
        XCTAssertEqual(h.runtime.value(of: "error"), .string("The assistant is offline"))
        XCTAssertEqual(h.runtime.value(of: "generating"), .bool(false))
        XCTAssertEqual(h.runtime.value(of: "script"), .string("run: unread_count -> n"))
    }

    func testRewriteKeepsANamedShortcutsTitleAndIcon() throws {
        let h = try Harness("ai.shortcut.edit", state: editing())
        h.type("describe", "describe", "shorter")
        try h.tap("generate")
        h.reply("written", [.string(""), .record(["title": .string("Other"), "icon": .string("🔥"), "script": .string("ask: short"), "problem": .string("")])])
        XCTAssertEqual(h.runtime.value(of: "name"), .string("Digest"))
        XCTAssertEqual(h.runtime.value(of: "icon"), .string("📝"))
        XCTAssertEqual(h.runtime.value(of: "script"), .string("ask: short"))
    }

    func testAddStepAppendsTheExampleLine() throws {
        let h = try Harness("ai.shortcut.edit", state: editing())
        try h.tap("steps")
        let items = try XCTUnwrap(h.menus.first?.asList)
        XCTAssertEqual(items.count, 6)
        XCTAssertEqual(items[1], .record(["title": .string("Run a Telegram action"), "id": .string("run: read_messages {\"chat\": \"{{chat_id}}\", \"limit\": 30} -> messages")]))
        if case let .record(fields) = items[2] { XCTAssertEqual(fields["id"], .string("input: topic | What about?")) } else { XCTFail("records") }
        h.runtime.set("error", .string("bad"))
        h.reply("step", [.string("say: {{result}}")])
        XCTAssertEqual(h.runtime.value(of: "script"), .string("ask: sum up\n\nsay: {{result}}"))
        XCTAssertEqual(h.runtime.value(of: "error"), .string(""))
    }

    func testSaveShakesTheStepsOnAProblemAndClosesWhenSaved() throws {
        let h = try Harness("ai.shortcut.edit", state: editing())
        XCTAssertTrue(h.runtime.handle("primary", []))
        h.refresh()
        XCTAssertEqual(h.calls, ["save {\"id\":\"s1\"} | Digest | 📝 | 77 | ask: sum up\n | false"])
        h.reply("saved", [.record(["line": .int(1), "message": .string("empty ask")])])
        XCTAssertEqual(h.calls.last, "shake script")
        XCTAssertEqual(h.runtime.value(of: "error"), .string("Line 1: empty ask"))
        XCTAssertTrue(h.results.isEmpty)

        try h.tap("chat")
        XCTAssertEqual(h.runtime.value(of: "showInChat"), .bool(true))
        XCTAssertTrue(h.runtime.handle("submit", [.string("title")]))
        h.refresh()
        XCTAssertEqual(h.calls.last, "save {\"id\":\"s1\"} | Digest | 📝 | 77 | ask: sum up\n | true")
        h.reply("saved", [.string("")])
        XCTAssertEqual(h.results, [.null])
    }

    func testEmojiPickerSetsTheCustomEmojiAndTypingDropsIt() throws {
        let h = try Harness("ai.shortcut.edit", state: editing())
        try h.tap("emojiPicker")
        XCTAssertEqual(h.calls, ["pickEmoji emojiPicker"])
        h.reply("emoji", [.string("🦆"), .int(99)])
        XCTAssertEqual(h.runtime.value(of: "icon"), .string("🦆"))
        XCTAssertEqual(h.runtime.value(of: "iconFileId"), .int(99))
        h.type("icon", "icon", "🦆")
        XCTAssertEqual(h.runtime.value(of: "iconFileId"), .int(99), "the picked emoji echoed by the field keeps its file id")
        h.type("icon", "icon", "🐸")
        XCTAssertEqual(h.runtime.value(of: "iconFileId"), .null)
        XCTAssertTrue(h.runtime.handle("primary", []))
        h.refresh()
        XCTAssertEqual(h.calls.last, "save {\"id\":\"s1\"} | Digest | 🐸 | nil | ask: sum up\n | false")
    }

    func testDeleteAsksFirstThenDeletesAndCloses() throws {
        let h = try Harness("ai.shortcut.edit", state: editing())
        try h.tap("delete")
        XCTAssertEqual(h.calls, ["confirm Delete Digest? | It's removed from the library. | Delete"])
        XCTAssertTrue(h.results.isEmpty)
        h.reply("deleteConfirmed", [])
        XCTAssertEqual(h.calls.last, "delete s1")
        XCTAssertEqual(h.results, [.string("deleted")])
    }

    func testDeletionUsesTheSavedPinEvenAfterTogglingShowInChat() throws {
        let h = try Harness("ai.shortcut.edit", state: editing(pinned: true))
        try h.tap("chat")
        try h.tap("delete")
        XCTAssertEqual(h.calls, ["confirm Delete Digest? | It's removed from the library and from every chat. | Delete"])
    }

    func testInputAsksForANonEmptyAnswer() throws {
        let h = try Harness("ai.shortcut.input", state: ["prompt": .string("What about?")])
        XCTAssertEqual(h.texts("value"), [])
        h.runtime.set("value", .string("  \n"))
        XCTAssertTrue(h.runtime.handle("primary", []))
        h.refresh()
        XCTAssertEqual(h.calls, ["shake value"])
        h.runtime.set("value", .string(" cats \n"))
        XCTAssertTrue(h.runtime.handle("submit", [.string("value")]))
        h.refresh()
        XCTAssertEqual(h.results, [.string("cats")])
    }
}
