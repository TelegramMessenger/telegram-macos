import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class AISettingsFlowTests: XCTestCase {
    private func settings(paired: Bool = true, connection: String = "connected", provider: String = "openrouter", hasKey: Bool = true) -> [String: Value] {
        let providers: Value = .list([
            .record(["id": .string("openrouter"), "title": .string("OpenRouter"), "keyPage": .string("https://openrouter.ai/keys"), "local": .bool(false), "signIn": .bool(false)]),
            .record(["id": .string("ollama"), "title": .string("Ollama"), "keyPage": .string(""), "local": .bool(true), "signIn": .bool(false)]),
            .record(["id": .string("chatgpt"), "title": .string("ChatGPT"), "keyPage": .string("https://chatgpt.com"), "local": .bool(false), "signIn": .bool(true)]),
        ])
        let status: Value = .record([
            "phase": .string("ready"), "detail": .string(""), "ready": .bool(paired), "paired": .bool(paired),
            "providerTitle": .string("OpenRouter"), "model": .string("m"), "voice": .bool(false),
            "appUpdate": .record(["version": .string("1.4"), "build": .int(42), "state": .string("available")]),
            "deepMemory": .bool(true), "learnUsage": .bool(false), "provider": .string(provider), "hasKey": .bool(hasKey),
        ])
        return ["connection": .string(connection), "status": status, "enabled": .bool(true),
                "finishSound": .bool(true), "lockWithMac": .bool(false), "providers": providers]
    }

    func testSettingsScreenRunsItsWholeFlowThroughLibraries() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("AIAssistantUI/Sources/AIAssistantUI/Loom/ai.settings.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        var calls: [String] = []
        var state = settings()
        var push: ((Value) -> Void)?
        var cancelled = 0
        var saveReply: [Value] = [.null]
        var pendingSave: (() -> Void)?
        var typedKey = ""
        for name in ["navigate.aiChat", "navigate.aiAgentAccess", "navigate.back", "ai.clearHistory", "ai.disconnect"] {
            libraries.implementAction(name) { _, _ in calls.append(name) }
        }
        libraries.implementAction("navigate.link") { args, _ in calls.append("link " + args[0].text) }
        libraries.implementAction("ai.openHarness") { args, _ in calls.append("harness \(args[0].isTruthy)") }
        libraries.implementAction("ui.toast") { args, _ in calls.append("toast " + args[0].text) }
        libraries.implementAction("ui.confirm") { args, call in
            calls.append("confirm " + args[1].text)
            call.send(args[0].text, [])
        }
        libraries.implementAction("ai.set") { args, call in
            calls.append("set \(args[0].text) \(args[1].isTruthy)" + (args.count > 2 ? " " + args[2].text : ""))
            if args[0].text == "deepMemory" {
                call.send(args[2].text, [.record(["kind": .string("agent"), "message": .string("refused")])])
            } else {
                let key = args[0].text == "learnUsage" ? "learnUsageOverride" : args[0].text
                state[key] = .bool(args[1].isTruthy)
                push?(.record(state))
            }
        }
        libraries.implementAction("ai.checkKey") { args, call in
            call.send(args[0].text, [.bool(typedKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)])
        }
        libraries.implementAction("ai.saveCredentials") { args, call in
            calls.append("save \(args[1].text) '\(typedKey.trimmingCharacters(in: .whitespacesAndNewlines))'")
            let reply = saveReply
            pendingSave = { call.send(args[0].text, reply) }
        }
        libraries.implementSource("ai.settings") { _, _, update in
            push = update
            update(.record(state))
            return { cancelled += 1 }
        }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertThrowsError(try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .user), "ai settings need app trust")
        XCTAssertEqual(doc.meta["done"], .string("Navigation.Done"))
        var runtime: LoomRuntime? = LoomRuntime(document: doc, libraries: libraries, trust: .app)
        runtime!.activateSources()
        func find(_ id: String) -> Element? {
            _ = runtime!.flush()
            var found: Element?
            func visit(_ e: Element) { if found == nil { if e.style.id == id { found = e } else { e.children.forEach(visit) } } }
            visit(runtime!.root)
            return found
        }
        func tap(_ id: String) throws {
            let row = try XCTUnwrap(find(id), id)
            runtime!.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        }
        func drain() { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        func reply() { pendingSave?(); pendingSave = nil; drain() }

        for id in ["openChat", "harness", "appUpdate", "access", "lockWithMac", "deepMemory", "learnUsage", "finishSound"] {
            try tap(id)
        }
        drain()
        XCTAssertEqual(calls, ["navigate.aiChat", "harness false", "harness false", "navigate.aiAgentAccess", "set lockWithMac true", "set deepMemory false memoryFailed", "set learnUsage true memoryFailed", "set finishSound false", "toast refused"])
        if case let .record(fields)? = runtime!.value(of: "assistant") { XCTAssertEqual(fields["lockWithMac"], .bool(true)) } else { XCTFail("assistant") }

        calls = []
        XCTAssertTrue(runtime!.handle("done"))
        drain()
        XCTAssertEqual(calls, ["navigate.back"], "nothing changed: Done only goes back")

        calls = []
        let field = try XCTUnwrap(find("key"))
        XCTAssertEqual(field.style.secretField, "ai.settings.key")
        XCTAssertNil(field.style.binding)
        XCTAssertFalse(runtime!.document.state.contains { $0.name == "key" })
        typedKey = "  sk-1 \n"
        runtime!.perform(action: try XCTUnwrap(field.style.onChange), on: field, arguments: [.record(["kind": .string("type"), "length": .int(8)])])
        XCTAssertEqual(runtime!.value(of: "busy"), .bool(false))
        saveReply = [.record(["kind": .string("agent"), "message": .string("Invalid key")])]
        try tap("save")
        XCTAssertEqual(runtime!.value(of: "busy"), .bool(true))
        XCTAssertTrue(runtime!.handle("done"))
        try tap("provider.ollama")
        XCTAssertEqual(runtime!.value(of: "provider"), .string("openrouter"), "provider rows do nothing while saving")
        reply()
        XCTAssertEqual(runtime!.value(of: "busy"), .bool(false))
        XCTAssertEqual(runtime!.value(of: "error"), .string("Invalid key"))
        XCTAssertEqual(calls, ["save openrouter 'sk-1'"], "Done does nothing while a save runs")

        calls = []
        try tap("provider.ollama")
        typedKey = ""
        XCTAssertEqual(runtime!.value(of: "error"), .string(""))
        XCTAssertEqual(runtime!.value(of: "providerEdited"), .bool(true))
        XCTAssertNil(find("key"), "local providers have no key field")
        saveReply = [.null]
        try tap("save")
        reply()
        XCTAssertEqual(calls, ["save ollama ''", "toast AIAssistant.SettingsController.RestartingWithKey"])
        XCTAssertEqual(runtime!.value(of: "providerEdited"), .bool(false))

        calls = []
        try tap("provider.chatgpt")
        XCTAssertTrue(runtime!.handle("done"))
        drain()
        reply()
        XCTAssertEqual(calls, ["save chatgpt ''", "navigate.back"], "a changed provider saves on Done, then goes back")

        calls = []
        try tap("clear")
        drain()
        try tap("disconnect")
        drain()
        XCTAssertTrue(runtime!.handle("link", [.string("https://openrouter.ai/keys")]))
        drain()
        XCTAssertEqual(calls, ["confirm AIAssistant.SettingsController.ClearChatHistory", "ai.clearHistory", "confirm AIAssistant.SettingsController.DisconnectAIAssistant", "ai.disconnect", "link https://openrouter.ai/keys"])

        calls = []
        state = settings(paired: false)
        push?(.record(state))
        XCTAssertNil(find("save"), "credentials only show while paired")
        try tap("harness")
        XCTAssertTrue(runtime!.handle("done"))
        XCTAssertEqual(calls, ["harness true", "navigate.back"])

        runtime = nil
        XCTAssertEqual(cancelled, 1, "the settings source is cancelled with the screen")
    }

    func testInitialProviderFromTheHostSavesOnDone() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("AIAssistantUI/Sources/AIAssistantUI/Loom/ai.settings.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        var calls: [String] = []
        let state = settings(provider: "chatgpt")
        libraries.implementSource("ai.settings") { _, _, update in update(.record(state)); return {} }
        libraries.implementAction("ai.checkKey") { args, call in call.send(args[0].text, [.bool(true)]) }
        libraries.implementAction("ai.saveCredentials") { args, _ in calls.append("save \(args[1].text)") }
        libraries.implementAction("navigate.back") { _, _ in calls.append("back") }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: doc, initialState: ["provider": .string("chatgpt"), "providerEdited": .bool(true)], libraries: libraries, trust: .app)
        runtime.activateSources()
        XCTAssertTrue(runtime.handle("done"))
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(calls, ["save chatgpt"], "a provider picked by the caller is saved even when it matches, as legacy did (sign in again)")
    }
}
