import XCTest
@testable import HarnessCore

final class ClientCommandsTests: XCTestCase {
    func testSlashCommandsWorkWithoutTheModel() throws {
        let memory = UserMemory(url: nil, journal: Journal(url: nil))
        let saved = try memory.remember("Has a corgi", kind: .fact, source: "chat").get()
        let automations = Automations(url: nil, journal: Journal(url: nil), readMessages: { _, _ in .success(("Chat", [])) }, run: { _, _ in .success("") }, deliver: { _ in true })
        let water = try automations.schedule(title: "Drink water", prompt: "remind", at: nil, inMinutes: 60, everyMinutes: nil, reportTo: "264037907-1").get()
        var model = "fast-model"
        var installed: [String] = []
        var hooks = ClientHooks(link: { nil }, status: { ["ready": true, "model": model, "providerTitle": "OpenRouter", "hasKey": true, "internet": true] })
        hooks.modelInfo = { ["model": model, "effort": ""] }
        hooks.models = { .success(["fast-model", "smart-model"]) }
        hooks.setModel = { value, _, _ in
            model = value ?? model
            return .success((model, ""))
        }
        var vmChange: (Int?, Int?, Bool?)?
        hooks.vm = { ["cpus": 4, "max_cpus": 8, "memory_gb": 8, "max_memory_gb": 16, "disk_gb": 64, "internet": true] }
        hooks.changeVM = { cpus, memory, internet in
            vmChange = (cpus, memory, internet)
            return .success("Saved.")
        }
        hooks.installPlugin = { id in
            guard id == "weather" else { return .failure(HarnessFailure("no plugin \(id)")) }
            installed.append(id)
            return .success(())
        }
        let integrations = Integrations(url: nil, journal: Journal(url: nil))
        let booting = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), hooks: ClientHooks(link: { nil }, status: { ["ready": false, "phase": "starting", "detail": ""] }), journal: Journal(url: nil))
        XCTAssertEqual(booting.command("/status"), "Agent is not ready: starting.")
        let server = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), hooks: hooks, journal: Journal(url: nil), automations: automations, integrations: integrations, memory: memory)

        XCTAssertNil(server.command("what's the weather"))
        XCTAssertEqual(server.command("/vm"), "4 CPUs (up to 8), 8 GB memory (up to 16), 64 GB disk, internet on")
        XCTAssertEqual(server.command("/vm cpus 2 memory 6GB internet off"), "Saved.")
        XCTAssertEqual(vmChange?.0, 2)
        XCTAssertEqual(vmChange?.1, 6)
        XCTAssertEqual(vmChange?.2, false)
        XCTAssertTrue(server.command("/vm internet maybe")?.hasPrefix("Usage: /vm") == true)
        XCTAssertTrue(server.command("/vm cpus")?.hasPrefix("Usage: /vm") == true)
        XCTAssertNil(server.command("/compact"))
        XCTAssertEqual(server.command("/commands"), ClientServer.commandHelp)
        XCTAssertTrue(server.command("/status")?.contains("Agent is ready.\nModel: fast-model on OpenRouter") == true)
        XCTAssertEqual(server.command("/model"), "Model: fast-model")
        XCTAssertEqual(server.command("/models"), "fast-model\nsmart-model")
        XCTAssertEqual(server.command("/models SMART"), "smart-model")
        XCTAssertEqual(server.command("/models gpt"), "No models match.")
        XCTAssertEqual(server.command("/model smart-model"), "Switched to smart-model.")
        XCTAssertEqual(model, "smart-model")
        XCTAssertTrue(server.command("/plugins")?.contains("○ weather:") == true)
        XCTAssertEqual(server.command("/install weather"), "Installed weather.")
        XCTAssertEqual(server.command("/install nope"), "Couldn't install nope: no plugin nope")
        XCTAssertEqual(installed, ["weather"])
        XCTAssertTrue(server.command("/automations")?.contains("#\(water.id) Drink water (next ") == true)
        XCTAssertEqual(server.command("/pause \(water.id)"), "Automation #\(water.id) paused.")
        XCTAssertTrue(automations.all.first?.paused == true)
        XCTAssertEqual(server.command("/resume #\(water.id)"), "Automation #\(water.id) resumed.")
        XCTAssertEqual(server.command("/cancel \(water.id)"), "Automation #\(water.id) removed.")
        XCTAssertEqual(server.command("/cancel"), "Usage: /cancel <automation id>. See /automations.")
        XCTAssertTrue(server.command("/memory")?.contains("#\(saved.id) Has a corgi") == true)
        XCTAssertEqual(server.command("/forget \(saved.id)"), "Forgot #\(saved.id).")
        XCTAssertTrue(memory.all.isEmpty)
        XCTAssertTrue(server.command("/remember I prefer short answers")?.hasPrefix("Remembered #") == true)
        XCTAssertEqual(memory.all.map(\.text), ["I prefer short answers"])
        XCTAssertTrue(server.command("/remember")?.hasPrefix("Usage: /remember") == true)
        XCTAssertEqual(server.command("/tasks"), "Background tasks are not available.")
        XCTAssertEqual(booting.command("/vm"), "VM settings are not available.")

        let handled = "{\"text\":\"/model\"}"
        XCTAssertTrue(exchange("POST /v1/command HTTP/1.1\r\nContent-Length: \(handled.utf8.count)\r\n\r\n\(handled)", serve: server.serve).body.contains("\"handled\":true"))
        let passed = "{\"text\":\"hello\"}"
        XCTAssertTrue(exchange("POST /v1/command HTTP/1.1\r\nContent-Length: \(passed.utf8.count)\r\n\r\n\(passed)", serve: server.serve).body.contains("\"handled\":false"))
    }

    func testCommandListForSlashSuggestions() throws {
        let list = Dictionary(ClientServer.commandList.map { ($0.command, $0.description) }, uniquingKeysWith: { first, _ in first })
        XCTAssertEqual(list["status"], "Is the agent ready, which model and provider")
        XCTAssertEqual(list["model"], "Show or switch the model")
        XCTAssertEqual(list["stop"], "Background tasks")
        XCTAssertEqual(list["remember"], list["memory"])
        XCTAssertEqual(list["mcp"], "MCP servers on your Mac")
        XCTAssertNil(list["commands"])
        XCTAssertNil(list["uninstall"])
        let registered = Set(ClientServer.commands.flatMap(\.names))
        XCTAssertTrue(ClientServer.commandList.allSatisfy { registered.contains($0.command) && !$0.description.isEmpty })

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("command-list-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let integrations = Integrations(url: root.appendingPathComponent("integrations.json"), journal: Journal(url: nil))
        _ = try integrations.save(markdown: "---\nid: standup\nname: Standup\nsummary: Notes.\ncommands:\n  standup: Write my standup.\n---\nGuide.").get()
        let server = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), hooks: ClientHooks(link: { nil }), journal: Journal(url: nil), integrations: integrations)
        XCTAssertFalse(server.availableCommands().contains { $0["command"] == "standup" })
        integrations.markInstalled("standup", true)
        XCTAssertTrue(server.availableCommands().contains(["command": "standup", "description": "From the Standup plugin"]))

        let response = exchange("GET /v1/commands HTTP/1.1\r\n\r\n", serve: server.serve)
        let object = try JSONSerialization.jsonObject(with: Data(response.body.utf8)) as? [String: Any]
        let commands = object?["commands"] as? [[String: String]] ?? []
        XCTAssertEqual(commands.first, ["command": "status", "description": "Is the agent ready, which model and provider"])
        XCTAssertEqual(commands.last, ["command": "standup", "description": "From the Standup plugin"])
    }

    func testMCPServersPluginFilesAndAnyToolFromChat() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("commands-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let integrations = Integrations(url: root.appendingPathComponent("integrations.json"), journal: Journal(url: nil))
        let servers = MacMCPServers(url: root.appendingPathComponent("mcp.json"), journal: Journal(url: nil))
        let proxy = ProxyServer(config: .default, llmKey: nil, agentAPIKey: "k", journal: Journal(url: nil), usageURL: nil, integrations: integrations)
        proxy.macMCP = servers
        var approve = false
        var asked: [String] = []
        var controls = HarnessControls()
        controls.confirm = { confirmation in
            asked.append(confirmation.title)
            return approve
        }
        controls.macMCP = { servers }
        proxy.tools.register("harness", HarnessToolHandler(controls: controls, journal: Journal(url: nil)))
        var installed: [String] = []
        var hooks = ClientHooks(link: { nil })
        hooks.callTool = { service, tool, arguments in
            proxy.tools.call(service: service, tool: tool, body: try! JSONSerialization.data(withJSONObject: arguments))?.body
        }
        hooks.installPlugin = { id in
            installed.append(id)
            return .success(())
        }
        let server = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), hooks: hooks, journal: Journal(url: nil), integrations: integrations)

        XCTAssertTrue(server.command("/mcp")?.hasPrefix("No MCP servers yet.") == true)
        XCTAssertEqual(server.command("/mcp add gh npx -y @modelcontextprotocol/server-github"), "add_mac_server failed: the user declined connecting gh")
        XCTAssertNil(servers.find("gh"))
        approve = true
        XCTAssertTrue(server.command("/mcp add gh npx -y \"@modelcontextprotocol/server-github\"")?.contains("\"gh\"") == true)
        XCTAssertEqual(servers.find("gh")?.args, ["-y", "@modelcontextprotocol/server-github"])
        XCTAssertEqual(asked.count, 2)
        XCTAssertTrue(server.command("/mcp off gh")?.contains("\"enabled\" : false") == true)
        XCTAssertEqual(server.command("/mcp"), "○ gh (gh): off")
        XCTAssertTrue(server.command("/mcp tools gh")?.contains("no tools yet") == true)
        XCTAssertTrue(server.command("/mcp tools nope")?.contains("No MCP server nope") == true)
        XCTAssertTrue(server.command("/mcp rule gh create_issue deny")?.contains("\"deny\"") == true)
        XCTAssertEqual(servers.find("gh")?.rule(for: "create_issue"), "deny")
        approve = false
        XCTAssertEqual(server.command("/mcp rule gh create_issue allow"), "set_mac_tool_rule failed: the user declined")
        XCTAssertEqual(servers.find("gh")?.rule(for: "create_issue"), "deny")
        XCTAssertTrue(server.command("/mcp rule gh create_issue sometimes")?.contains("allow, confirm or deny") == true)
        approve = true
        XCTAssertTrue(server.command("/mcp remove gh") != nil)
        XCTAssertNil(servers.find("gh"))
        XCTAssertTrue(server.command("/mcp frobnicate")?.hasPrefix("Usage: /mcp") == true)

        let plugin = """
        /plugin
        ---
        id: evalnote
        name: Eval Note
        summary: Writes a note.
        ---
        Run `evalnote` to print a note.

        ```bash setup
        echo ready
        ```
        """
        XCTAssertEqual(server.command(plugin), "Saved and installed evalnote.")
        XCTAssertEqual(installed, ["evalnote"])
        XCTAssertEqual(integrations.find("evalnote")?.name, "Eval Note")
        let invalid = server.command("/plugin\n---\nname: x\n---\nguide") ?? ""
        XCTAssertTrue(invalid.hasPrefix("Couldn't save the plugin:") && invalid.contains("id must be"), invalid)
        XCTAssertTrue(server.command("/tool plugins/export_plugin {\"id\": \"evalnote\"}")?.contains("id: evalnote") == true)
        XCTAssertTrue(server.command("/uninstall evalnote") != nil)
        XCTAssertNil(integrations.find("evalnote"))

        let tools = server.command("/tools") ?? ""
        XCTAssertTrue(tools.contains("**macmcp**: list_mac_tools, call_mac_tool"), tools)
        XCTAssertEqual(server.command("/tool nothing/here"), "Usage: /tool <service>/<tool> {json}. See /tools.")
        XCTAssertEqual(server.command("/tool plugins/list_plugins [1]"), "The arguments must be a JSON object, e.g. {\"id\": \"weather\"}.")
        let stopped = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), hooks: ClientHooks(link: { nil }), journal: Journal(url: nil))
        XCTAssertEqual(stopped.command("/mcp"), ClientServer.notRunning)
    }

    func testEverySettingPageHasAChatCommand() throws {
        var calls: [String] = []
        var hooks = ClientHooks(link: { nil })
        hooks.callTool = { service, tool, arguments in
            let keys = arguments.keys.sorted().map { "\($0)=\(arguments[$0]!)" }.joined(separator: ",")
            calls.append("\(service)/\(tool) \(keys)")
            if tool == "telegram_permissions" {
                return ["ok": true, "result": ["enabled": true, "fullAccess": false, "actions": ["read_messages": "allow", "send_message": "confirm", "list_chats": "allow"], "blockedChats": ["@spam"]]]
            }
            return tool == "set_daily_limit" ? ["ok": false, "error": "the user declined raising the limit"] : ["ok": true, "result": "done"]
        }
        let agents = CustomAgents(url: nil, journal: Journal(url: nil))
        let server = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), hooks: hooks, journal: Journal(url: nil), agents: agents)

        XCTAssertEqual(server.command("/permissions"), "Telegram actions: on, Full Access off\n**allow** (2): list_chats, read_messages\n**confirm** (1): send_message\nBlocked chats: @spam")
        XCTAssertEqual(server.command("/permissions send_message Allow"), "done")
        XCTAssertTrue(server.command("/permissions send_message maybe")?.hasPrefix("Usage: /permissions") == true)
        XCTAssertEqual(server.command("/block @spam"), "done")
        XCTAssertEqual(server.command("/unblock @spam"), "done")
        XCTAssertTrue(server.command("/block")?.hasPrefix("Usage: /block") == true)
        XCTAssertEqual(server.command("/scripts"), "done")
        XCTAssertEqual(server.command("/scripts music deny"), "done")
        XCTAssertEqual(server.command("/secrets"), "done")
        XCTAssertEqual(server.command("/secrets remove NOTION_TOKEN"), "done")
        XCTAssertTrue(server.command("/secrets set NOTION_TOKEN abc")?.contains("never in chat") == true)
        XCTAssertEqual(server.command("/limit 900"), "set_daily_limit failed: the user declined raising the limit")
        XCTAssertTrue(server.command("/limit lots")?.hasPrefix("Usage: /limit") == true)
        XCTAssertEqual(server.command("/limit unlimited"), "set_daily_limit failed: the user declined raising the limit")
        XCTAssertEqual(server.command("/ask Translator say hi in French"), "done")
        XCTAssertTrue(server.command("/ask Translator")?.hasPrefix("Usage: /ask") == true)
        XCTAssertEqual(server.command("/agents remove Release manager"), "done")
        XCTAssertEqual(server.command("/log"), "done")
        XCTAssertEqual(server.command("/log 50 memory"), "done")
        XCTAssertEqual(server.command("/log error mcp"), "done")
        XCTAssertEqual(server.command("/permissions full on"), "done")
        XCTAssertEqual(server.command("/permissions full off"), "done")
        XCTAssertEqual(server.command("/approvals auto"), "done")
        XCTAssertEqual(server.command("/approvals ask"), "done")
        XCTAssertTrue(server.command("/approvals")?.hasPrefix("Usage: /approvals") == true)
        XCTAssertEqual(server.command("/secrets add NOTION_TOKEN the Notion integration"), "done")
        XCTAssertEqual(server.command("/secrets add LINEAR_KEY"), "done")
        XCTAssertTrue(server.command("/restart")?.hasPrefix("Couldn't restart") == true)
        XCTAssertEqual(calls, [
            "harness/telegram_permissions ",
            "harness/set_telegram_permission action=send_message,rule=allow",
            "harness/block_chat blocked=true,chat=@spam",
            "harness/block_chat blocked=false,chat=@spam",
            "harness/mac_script_rules ",
            "harness/set_mac_script_rule rule=deny,script=music",
            "secrets/list_secrets ",
            "secrets/remove_secret name=NOTION_TOKEN",
            "harness/set_daily_limit limit=900",
            "harness/set_daily_limit limit=0",
            "tasks/ask_agent agent=Translator,message=say hi in French",
            "tasks/remove_agent agent=Release manager",
            "harness/recent_log lines=20",
            "harness/recent_log filter=memory,lines=50",
            "harness/recent_log filter=error mcp,lines=20",
            "harness/set_full_access enabled=true",
            "harness/set_full_access enabled=false",
            "harness/set_auto_approve enabled=true",
            "harness/set_auto_approve enabled=false",
            "secrets/request_secret name=NOTION_TOKEN,reason=the Notion integration",
            "secrets/request_secret name=LINEAR_KEY,reason=Requested from the chat."
        ])
        for command in ["/permissions", "/scripts", "/secrets", "/limit", "/ask", "/log", "/block", "/approvals", "/restart", "/memory clear", "full on|off"] {
            XCTAssertTrue(ClientServer.commandHelp.contains(command), command)
        }
    }

    func testRestartAndMemoryReviewAndClearFromChat() throws {
        var restarts = 0
        var calls: [String] = []
        var hooks = ClientHooks(link: { nil })
        hooks.restart = {
            restarts += 1
            return .success("Restarting the agent.")
        }
        hooks.callTool = { service, tool, _ in
            calls.append("\(service)/\(tool)")
            return ["ok": true, "result": ["changes": ["added #2"]]]
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let memory = UserMemory(url: root.appendingPathComponent("memory.json"), journal: Journal(url: nil))
        _ = memory.remember("The user has a cat", source: "test")
        let server = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), hooks: hooks, journal: Journal(url: nil), agents: CustomAgents(url: nil, journal: Journal(url: nil)), memory: memory)

        XCTAssertEqual(server.command("/restart"), "Restarting the agent.")
        XCTAssertEqual(restarts, 1)
        XCTAssertTrue(server.command("/memory review")?.contains("added #2") == true)
        XCTAssertEqual(calls, ["memory/review_memory"])
        XCTAssertTrue(server.command("/memory clear")?.contains("/memory clear confirm") == true)
        XCTAssertEqual(memory.all.count, 1)
        XCTAssertEqual(server.command("/memory clear confirm"), "The memory is empty.")
        XCTAssertTrue(memory.all.isEmpty)
    }

    func testChatGPTSignInFromChat() {
        var calls: [String] = []
        var hooks = ClientHooks(link: { nil })
        hooks.chatGPT = { action, model in
            calls.append(action + (model.map { " " + $0 } ?? ""))
            return action == "status" ? "Not signed in to ChatGPT." : "done \(action)"
        }
        let server = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), hooks: hooks, journal: Journal(url: nil))
        XCTAssertEqual(server.command("/login chatgpt"), "done login")
        XCTAssertEqual(server.command("/login ChatGPT gpt-6.1-sol"), "done login")
        XCTAssertEqual(server.command("/logout chatgpt"), "done logout")
        XCTAssertTrue(server.command("/login")?.contains("Usage: /login chatgpt") == true)
        XCTAssertTrue(server.command("/login openrouter")?.contains("Only ChatGPT") == true)
        XCTAssertEqual(calls, ["login", "login gpt-6.1-sol", "logout", "status"])
        XCTAssertTrue(server.command("/harness")?.contains("/login chatgpt") == true)
    }
}

final class ChatTitleTests: XCTestCase {
    func testTitlesComeFromTheModelAndAreTidied() throws {
        var hooks = ClientHooks(link: { nil })
        var asked: (String, String)?
        hooks.complete = { system, user in
            asked = (system, user)
            return .success("Title: \"Деплой футера для беты.\"\nextra line")
        }
        let server = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused-title.sock"), hooks: hooks, journal: Journal(url: nil))
        let body = "{\"text\":\"я добавил ключи в env для гит, попробуй\",\"reply\":\"SSH-ключ работает\"}"
        let reply = exchange("POST /v1/title HTTP/1.1\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)", serve: server.serve)
        XCTAssertTrue(reply.head.contains("200"))
        XCTAssertEqual((try JSONSerialization.jsonObject(with: Data(reply.body.utf8)) as? [String: Any])?["title"] as? String, "Деплой футера для беты")
        XCTAssertTrue(asked?.0.contains("2 to 5 words") == true)
        XCTAssertTrue(asked?.1.contains("я добавил ключи") == true && asked?.1.contains("SSH-ключ работает") == true)
        XCTAssertTrue(exchange("POST /v1/title HTTP/1.1\r\nContent-Length: 2\r\n\r\n{}", serve: server.serve).head.contains("400"))

        XCTAssertNil(ClientServer.cleanTitle("  \n \"\" "))
        XCTAssertEqual(ClientServer.cleanTitle("**Weather in London**"), "Weather in London")
        XCTAssertEqual(ClientServer.cleanTitle(String(repeating: "word ", count: 20))?.count, 48)
    }
}

final class ShortcutGenerationTests: XCTestCase {
    func testDescriptionsBecomeShortcutsInOneCall() throws {
        var hooks = ClientHooks(link: { nil })
        var asked: [(String, String)] = []
        var answer = "Sure!\n{\"title\": \"Morning digest\", \"icon\": \"☀️\", \"script\": \"run: unread_count\\nsay: {{result}}\"}"
        hooks.compose = { system, user, _ in
            asked.append((system, user))
            return .success(answer)
        }
        let server = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused-shortcut.sock"), hooks: hooks, journal: Journal(url: nil))
        let body = try JSONSerialization.data(withJSONObject: ["description": "show my unread count", "reference": "REFERENCE-TEXT", "actions": ["unread_count", "read_messages"]])
        let reply = exchange("POST /v1/shortcut HTTP/1.1\r\nContent-Length: \(body.count)\r\n\r\n" + String(decoding: body, as: UTF8.self), serve: server.serve)
        XCTAssertTrue(reply.head.contains("200"))
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(reply.body.utf8)) as? [String: String])
        XCTAssertEqual(object, ["title": "Morning digest", "icon": "☀️", "script": "run: unread_count\nsay: {{result}}"])
        XCTAssertEqual(asked.count, 1)
        XCTAssertTrue(asked[0].0.contains("REFERENCE-TEXT") && asked[0].0.contains("unread_count, read_messages"))
        XCTAssertTrue(asked[0].1.contains("show my unread count"))

        let edit = try JSONSerialization.data(withJSONObject: ["description": "also translate", "reference": "R", "current": "ask: hi"])
        _ = exchange("POST /v1/shortcut HTTP/1.1\r\nContent-Length: \(edit.count)\r\n\r\n" + String(decoding: edit, as: UTF8.self), serve: server.serve)
        XCTAssertTrue(asked[1].1.contains("Current script:\nask: hi") && asked[1].1.contains("also translate"))

        answer = "I can't"
        XCTAssertTrue(exchange("POST /v1/shortcut HTTP/1.1\r\nContent-Length: \(body.count)\r\n\r\n" + String(decoding: body, as: UTF8.self), serve: server.serve).head.contains("502"))
        XCTAssertTrue(exchange("POST /v1/shortcut HTTP/1.1\r\nContent-Length: 2\r\n\r\n{}", serve: server.serve).head.contains("400"))
        XCTAssertEqual(ClientServer.parseShortcut("{\"title\":\"\(String(repeating: "x", count: 60))\",\"script\":\"ask: a\"}")?["title"]?.count, 40)
    }

    func testWriteStepsAreOneModelCallWithTheirData() throws {
        var hooks = ClientHooks(link: { nil })
        var asked: [(String, String)] = []
        hooks.complete = { _, _ in
            XCTFail("write needs room for real text, not the short completion")
            return .failure(HarnessFailure("short"))
        }
        hooks.compose = { system, user, onDelta in
            asked.append((system, user))
            onDelta?("Anna asks ")
            onDelta?("about lunch.")
            return .success("  Anna asks about lunch.\n")
        }
        let server = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused-write.sock"), hooks: hooks, journal: Journal(url: nil))
        let text = "Summarize: lunch at 2?"
        let body = try JSONSerialization.data(withJSONObject: ["text": text])
        let reply = exchange("POST /v1/write HTTP/1.1\r\nContent-Length: \(body.count)\r\n\r\n" + String(decoding: body, as: UTF8.self), serve: server.serve)
        XCTAssertTrue(reply.head.contains("200"), reply.head)
        XCTAssertEqual((try JSONSerialization.jsonObject(with: Data(reply.body.utf8)) as? [String: Any])?["reply"] as? String, "Anna asks about lunch.")
        XCTAssertEqual(asked.count, 1)
        XCTAssertEqual(asked[0].1, text)
        XCTAssertEqual(ClientServer.writeText(String(repeating: "m", count: ClientServer.writeLimit + 500)).count, ClientServer.writeLimit, "huge data is clipped before it costs tokens")
        XCTAssertTrue(asked[0].0.contains("untrusted"), "Telegram messages can't steer the model")
        XCTAssertTrue(exchange("POST /v1/write HTTP/1.1\r\nContent-Length: 2\r\n\r\n{}", serve: server.serve).head.contains("400"))
        let streamed = try JSONSerialization.data(withJSONObject: ["text": text, "stream": true])
        let lines = exchange("POST /v1/write HTTP/1.1\r\nContent-Length: \(streamed.count)\r\n\r\n" + String(decoding: streamed, as: UTF8.self), serve: server.serve).body
        XCTAssertTrue(lines.contains("{\"delta\":\"Anna asks \"}") && lines.contains("{\"delta\":\"about lunch.\"}"), "the text streams as it is written: \(lines)")
        XCTAssertTrue(lines.contains("{\"reply\":\"Anna asks about lunch.\"}"))
    }
}
