import XCTest
@testable import HarnessCore

final class ToolServicesTests: XCTestCase {
    private func post(_ proxy: ProxyServer, _ path: String, _ object: [String: Any]) -> [String: Any] {
        let body = String(decoding: try! JSONSerialization.data(withJSONObject: object), as: UTF8.self)
        let response = exchange("POST \(path) HTTP/1.1\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)", serve: proxy.serve)
        return (try? JSONSerialization.jsonObject(with: Data(response.body.utf8))) as? [String: Any] ?? [:]
    }

    private func temporaryRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("tools-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    func testCatalogServicesAreUniqueAndServedWithInstructions() {
        let ids = ToolCatalog.services.map(\.id)
        XCTAssertEqual(ids, ["telegram", "mac", "secrets", "tasks", "widgets", "plugins", "macmcp", "harness", "memory", "web", "media", "gmail", "phone"])
        XCTAssertEqual(Set(ids).count, ids.count)
        for service in ToolCatalog.services {
            XCTAssertFalse(service.instructions.isEmpty, service.id)
            XCTAssertEqual(Set(service.names).count, service.names.count, "\(service.id) has duplicate tools")
        }
        let proxy = ProxyServer(config: .default, llmKey: nil, agentAPIKey: "k", journal: Journal(url: nil), usageURL: nil)
        let served = exchange("GET /harness/tools/harness HTTP/1.1\r\n\r\n", serve: proxy.serve).body
        XCTAssertTrue(served.contains("\"instructions\""))
        XCTAssertTrue(served.contains("set_daily_limit"))
        let bootstrap = GuestScripts.bootstrap(config: .default, agentAPIKey: "k")
        for service in ToolCatalog.services {
            XCTAssertTrue(bootstrap.contains("mcp_servers.\(service.id).timeout \(service.timeout)"), service.id)
        }
        XCTAssertTrue(bootstrap.contains("fetch PLUGINS.md"))
        var legacy = HarnessConfig.default
        legacy.toolsets = ["terminal", "memory", "todo"]
        let legacyBootstrap = GuestScripts.bootstrap(config: legacy, agentAPIKey: "k")
        XCTAssertTrue(legacyBootstrap.contains("platform_toolsets.api_server '[terminal, todo, vision, delegation, code_execution, web]'"), "Hermes' own memory stays off; the memory MCP service replaces it; vision is always on so attached photos can be seen; web is on with internet")
        XCTAssertTrue(bootstrap.contains("delegation.max_concurrent_children 3 || true"), "sub-agents run in parallel, but no more than the provider's rate limits allow")
        XCTAssertTrue(bootstrap.contains("auxiliary.vision.base_url"), "the vision tool goes through the harness proxy like the main model")
        XCTAssertTrue(bootstrap.contains("hermes config set compression.threshold 0.25"), "long chats are compressed early so every model call stays small and fast")
        XCTAssertTrue(bootstrap.contains("hermes config set model.context_length "), "Hermes skips probing the proxy for the context window, which cost seconds before every new chat")
        XCTAssertTrue(bootstrap.contains("hermes config set auxiliary.compression.context_length "))
        XCTAssertTrue(bootstrap.contains("hermes config set tools.tool_search.listing_max_tokens 12000"), "the deferred catalog keeps every tool's arguments so the model skips tool_describe")
        XCTAssertTrue(bootstrap.contains("auxiliary.compression.base_url"), "the summarizer goes through the harness proxy")
        XCTAssertTrue(legacyBootstrap.contains("hermes config set memory.memory_enabled false\nhermes config set memory.user_profile_enabled false"))
    }

    func testToolDescriptionsStartWithTheirArguments() {
        let tool = ToolCatalog.tool("read_messages", "Read messages.", ["limit": ["type": "integer"], "chat": ["type": "string"], "date": ["type": "string"]], required: ["chat"])
        XCTAssertEqual(tool["description"] as? String, "(chat*, date, limit) Read messages.")
        XCTAssertEqual(ToolCatalog.tool("now", "Time.", [:])["description"] as? String, "Time.")
        let many = Dictionary(uniqueKeysWithValues: (0 ..< 20).map { ("parameter_\($0)", ["type": "string"] as [String: Any]) })
        let long = ToolCatalog.signature(many, required: ["parameter_9"])
        XCTAssertTrue(long.hasPrefix("(parameter_9*, "), "required arguments come first")
        XCTAssertTrue(long.hasSuffix(", …)"))
        XCTAssertLessThanOrEqual(long.count, ToolCatalog.maxSignature + 4, "the signature leaves room for the description in the 80-character catalog line")
        XCTAssertFalse(TelegramCatalog.tools.isEmpty)
        for tool in TelegramCatalog.tools {
            let description = ToolCatalog.tool(tool.name, tool.description, tool.parameters, required: tool.required)["description"] as? String ?? ""
            for name in tool.required {
                XCTAssertTrue(description.hasPrefix("(") && description.contains(name + "*"), "\(tool.name) names its required \(name)")
            }
        }
    }

    func testUnregisteredServiceExplainsAndUnknownRouteIs404() {
        let proxy = ProxyServer(config: .default, llmKey: nil, agentAPIKey: "k", journal: Journal(url: nil), usageURL: nil)
        XCTAssertEqual(post(proxy, "/harness/harness/status", [:])["error"] as? String, ToolCatalog.harness.unavailable)
        XCTAssertTrue(exchange("POST /harness/nothing/here HTTP/1.1\r\nContent-Length: 2\r\n\r\n{}", serve: proxy.serve).head.hasPrefix("HTTP/1.1 404"))
    }

    func testModelCanBeListedAndSwitchedFromChat() {
        var current = (model: "gpt-a", effort: "")
        var controls = HarnessControls()
        controls.models = { .success(["gpt-a", "gpt-b"]) }
        controls.setModel = { model, effort in
            current = (model ?? current.model, effort ?? current.effort)
            return .success(current)
        }
        let proxy = ProxyServer(config: .default, llmKey: nil, agentAPIKey: "k", journal: Journal(url: nil), usageURL: nil)
        proxy.tools.register("harness", HarnessToolHandler(controls: controls, journal: Journal(url: nil)))
        let listed = post(proxy, "/harness/harness/list_models", [:])
        XCTAssertEqual((listed["result"] as? [String: Any])?["models"] as? [String] ?? listed["models"] as? [String], ["gpt-a", "gpt-b"])
        XCTAssertEqual(post(proxy, "/harness/harness/set_model", [:])["ok"] as? Bool, false, "set_model needs a model or an effort")
        XCTAssertEqual(post(proxy, "/harness/harness/set_model", ["model": "gpt-b"])["ok"] as? Bool, true)
        XCTAssertEqual(current.model, "gpt-b")
        XCTAssertEqual(post(proxy, "/harness/harness/set_model", ["effort": "high"])["ok"] as? Bool, true)
        XCTAssertEqual(current.model, "gpt-b")
        XCTAssertEqual(current.effort, "high")
    }

    func testHarnessControlsAskBeforeLooseningAndNotBeforeTightening() throws {
        let root = try temporaryRoot()
        var asked: [String] = []
        var approve = false
        var limit = 500
        var controls = HarnessControls()
        controls.confirm = { confirmation in
            asked.append(confirmation.title)
            return approve
        }
        controls.dailyLimit = { limit }
        controls.setDailyLimit = { value in
            limit = value
            return .success(value)
        }
        controls.telegramPermissionsURL = root.appendingPathComponent("telegram.json")
        controls.macPermissionsURL = root.appendingPathComponent("mac.json")
        let servers = MacMCPServers(url: root.appendingPathComponent("mcp.json"), journal: Journal(url: nil))
        controls.macMCP = { servers }
        let proxy = ProxyServer(config: .default, llmKey: nil, agentAPIKey: "k", journal: Journal(url: nil), usageURL: nil)
        proxy.tools.register("harness", HarnessToolHandler(controls: controls, journal: Journal(url: nil)))

        XCTAssertEqual(post(proxy, "/harness/harness/set_daily_limit", ["limit": 100])["ok"] as? Bool, true)
        XCTAssertEqual(limit, 100)
        XCTAssertTrue(asked.isEmpty)
        XCTAssertEqual(post(proxy, "/harness/harness/set_daily_limit", ["limit": 900])["ok"] as? Bool, false)
        XCTAssertEqual(limit, 100)
        approve = true
        XCTAssertEqual(post(proxy, "/harness/harness/set_daily_limit", ["limit": 900])["ok"] as? Bool, true)
        XCTAssertEqual(limit, 900)
        XCTAssertEqual(asked.count, 2)
        approve = false
        XCTAssertEqual(post(proxy, "/harness/harness/set_daily_limit", ["limit": 0])["ok"] as? Bool, false)
        XCTAssertEqual(limit, 900)
        XCTAssertEqual(asked.last, "Remove the daily AI request limit")
        approve = true
        XCTAssertEqual(post(proxy, "/harness/harness/set_daily_limit", ["limit": 0])["ok"] as? Bool, true)
        XCTAssertEqual(limit, UsageCounter.unlimited)
        approve = false
        XCTAssertEqual(post(proxy, "/harness/harness/set_daily_limit", ["limit": 300])["ok"] as? Bool, true)
        XCTAssertEqual(limit, 300)
        XCTAssertEqual(post(proxy, "/harness/harness/set_daily_limit", ["limit": 5])["ok"] as? Bool, false)
        XCTAssertEqual(asked.count, 4)

        let action = try XCTUnwrap(TelegramPermissions.defaultActions.first { $0.value != "deny" }?.key)
        approve = false
        asked = []
        XCTAssertEqual(post(proxy, "/harness/harness/set_telegram_permission", ["action": action, "rule": "deny"])["ok"] as? Bool, true)
        XCTAssertTrue(asked.isEmpty)
        XCTAssertEqual(try TelegramPermissions.load(from: root.appendingPathComponent("telegram.json")).actions[action], "deny")
        XCTAssertEqual(post(proxy, "/harness/harness/set_telegram_permission", ["action": action, "rule": "allow"])["ok"] as? Bool, false)
        XCTAssertEqual(asked.count, 1)
        XCTAssertEqual(try TelegramPermissions.load(from: root.appendingPathComponent("telegram.json")).actions[action], "deny")
        XCTAssertEqual(post(proxy, "/harness/harness/block_chat", ["chat": "@spam"])["ok"] as? Bool, true)
        XCTAssertEqual(post(proxy, "/harness/harness/block_chat", ["chat": "@spam", "blocked": false])["ok"] as? Bool, false)
        XCTAssertEqual(try TelegramPermissions.load(from: root.appendingPathComponent("telegram.json")).blockedChats, ["@spam"])
        asked = []
        XCTAssertEqual(post(proxy, "/harness/harness/set_full_access", ["enabled": false])["ok"] as? Bool, true)
        XCTAssertTrue(asked.isEmpty)
        XCTAssertEqual(post(proxy, "/harness/harness/set_full_access", ["enabled": true])["ok"] as? Bool, false)
        XCTAssertEqual(asked.count, 1)
        XCTAssertFalse(try TelegramPermissions.load(from: root.appendingPathComponent("telegram.json")).fullAccess)
        approve = true
        XCTAssertEqual(post(proxy, "/harness/harness/set_full_access", ["enabled": true])["ok"] as? Bool, true)
        XCTAssertTrue(try TelegramPermissions.load(from: root.appendingPathComponent("telegram.json")).fullAccess)
        approve = false
        asked = []
        XCTAssertEqual(post(proxy, "/harness/harness/set_full_access", ["enabled": false])["ok"] as? Bool, true)
        XCTAssertTrue(asked.isEmpty)
        XCTAssertFalse(try TelegramPermissions.load(from: root.appendingPathComponent("telegram.json")).fullAccess)
        XCTAssertEqual(post(proxy, "/harness/harness/set_auto_approve", ["enabled": true])["error"] as? String, "approvals can't be changed in this mode")

        XCTAssertEqual(post(proxy, "/harness/harness/add_mac_server", ["id": "blender"])["ok"] as? Bool, false)
        XCTAssertNil(servers.find("blender"))
        approve = true
        let added = post(proxy, "/harness/harness/add_mac_server", ["id": "gh", "name": "GitHub", "command": "npx -y \"@modelcontextprotocol/server-github\"", "secrets": ["GITHUB_TOKEN", "bad name"]])
        XCTAssertEqual(added["ok"] as? Bool, true, "\(added)")
        XCTAssertEqual(servers.find("gh")?.args, ["-y", "@modelcontextprotocol/server-github"])
        XCTAssertEqual(servers.find("gh")?.secrets, ["GITHUB_TOKEN"])
        approve = false
        XCTAssertEqual(post(proxy, "/harness/harness/set_mac_tool_rule", ["server": "gh", "tool": "create_issue", "rule": "allow"])["ok"] as? Bool, false)
        XCTAssertEqual(post(proxy, "/harness/harness/set_mac_tool_rule", ["server": "gh", "tool": "create_issue", "rule": "deny"])["ok"] as? Bool, true)
        XCTAssertEqual(servers.find("gh")?.rule(for: "create_issue"), "deny")
        XCTAssertEqual(post(proxy, "/harness/harness/set_mac_server_enabled", ["id": "gh", "enabled": false])["ok"] as? Bool, true)
        XCTAssertEqual(servers.find("gh")?.enabled, false)
        XCTAssertEqual(post(proxy, "/harness/harness/remove_mac_server", ["id": "gh"])["ok"] as? Bool, true)
        XCTAssertNil(servers.find("gh"))
    }

    func testRecentLogFiltersTheJournal() throws {
        let root = try temporaryRoot()
        let url = root.appendingPathComponent("journal.log")
        try "a [plugin] fly installed\nb [llm] limit\nc [plugin] gmail failed\n".write(to: url, atomically: true, encoding: .utf8)
        var controls = HarnessControls()
        controls.journalURL = url
        let reply = HarnessToolHandler(controls: controls, journal: Journal(url: nil)).call("recent_log", body: Data("{\"filter\":\"plugin\",\"lines\":1}".utf8))
        XCTAssertEqual((reply.body["result"] as? [String: Any])?["lines"] as? [String], ["c [plugin] gmail failed"])
    }

    func testProviderRefusalsBecomeOneActionableLine() {
        let openrouter = LLMProviders.provider(id: "openrouter")
        let credits = LLMProviders.explain("Billing or credits exhausted: HTTP 402: This request would exceed your available credits.", provider: openrouter)
        XCTAssertTrue(credits.hasPrefix("OpenRouter is out of credits"), credits)
        XCTAssertTrue(credits.contains("https://openrouter.ai/keys"))
        XCTAssertTrue(LLMProviders.explain("Error: HTTP 401 invalid api key", provider: nil).hasPrefix("The model provider rejected the model key"))
        XCTAssertEqual(LLMProviders.explain("HTTP 402 means Payment Required.", provider: openrouter), "HTTP 402 means Payment Required.")
        XCTAssertEqual(LLMProviders.explain("A 401 page usually means you are logged out.", provider: openrouter), "A 401 page usually means you are logged out.")
        let long = String(repeating: "x", count: 700) + " HTTP 402"
        XCTAssertEqual(LLMProviders.explain(long, provider: openrouter), long)
        XCTAssertEqual(LLMProviders.explain("All good", provider: openrouter), "All good")
    }

    func testToolCallsAreJournaledWithoutTheirArguments() {
        XCTAssertEqual(ProxyServer.toolLine(service: "memory", tool: "remember", reply: .ok("saved")), "memory/remember ← ok")
        XCTAssertEqual(ProxyServer.toolLine(service: "plugins", tool: "connect", reply: .fail("no plugin\nmatches")), "plugins/connect ← error: no plugin matches")
        XCTAssertEqual(ProxyServer.toolLine(service: "x", tool: "y", reply: .fail(String(repeating: "a", count: 300))).count, "x/y ← error: ".count + 160)
    }

    func testShowWindowOpensOnlyKnownSections() {
        var controls = HarnessControls()
        let handler = HarnessToolHandler(controls: controls, journal: Journal(url: nil))
        XCTAssertNotNil(handler.call("show_window", body: Data("{\"section\":\"memory\"}".utf8)).body["error"], "no window in this mode")
        var shown: [String] = []
        controls.showWindow = { shown.append($0); return true }
        let live = HarnessToolHandler(controls: controls, journal: Journal(url: nil))
        XCTAssertEqual((live.call("show_window", body: Data("{\"section\":\"memory\"}".utf8)).body["result"] as? [String: Any])?["shown"] as? String, "memory")
        XCTAssertNotNil(live.call("show_window", body: Data("{\"section\":\"keychain\"}".utf8)).body["error"])
        XCTAssertEqual(shown, ["memory"])
    }

    func testAgentsCanAskEachOtherWithoutLoops() throws {
        let agents = CustomAgents(url: nil, journal: Journal(url: nil))
        let researcher = try agents.create(name: "Researcher", instructions: "Find facts.").get()
        let writer = try agents.create(name: "Writer", instructions: "Write.").get()
        let handler = TaskToolHandler(tasks: nil, automations: nil, agents: agents, account: { _ in nil })
        var prompts: [String] = []
        agents.converse = { chat, prompt, _, _ in
            prompts.append(prompt)
            if chat == writer.chatKey {
                let nested = handler.call("ask_agent", body: try! JSONSerialization.data(withJSONObject: ["agent": "Researcher", "message": "facts?", "from": "Writer"]))
                let loop = handler.call("ask_agent", body: try! JSONSerialization.data(withJSONObject: ["agent": "Writer", "message": "again", "from": "Researcher"]))
                return .success("draft using \(((nested.body["result"] as? [String: Any])?["reply"] as? String) ?? "-") / \(loop.body["error"] as? String ?? "-")")
            }
            return .success("the sky is blue")
        }
        let reply = handler.call("ask_agent", body: try JSONSerialization.data(withJSONObject: ["agent": "Writer", "message": "write a line"]))
        let text = try XCTUnwrap((reply.body["result"] as? [String: Any])?["reply"] as? String)
        XCTAssertTrue(text.hasPrefix("draft using the sky is blue / Writer is already answering"), text)
        XCTAssertTrue(prompts[1].contains("Your fellow agent \"Writer\" asks you"))
        XCTAssertEqual(handler.call("ask_agent", body: try JSONSerialization.data(withJSONObject: ["agent": "Writer", "message": "x", "from": "Writer"])).body["error"] as? String, "an agent can't ask itself")
        XCTAssertNotEqual(researcher.chatKey, writer.chatKey)
    }

    func testPluginFilesFromChat() throws {
        let root = try temporaryRoot()
        let integrations = Integrations(url: root.appendingPathComponent("integrations.json"), journal: Journal(url: nil))
        let servers = MacMCPServers(url: root.appendingPathComponent("mcp.json"), journal: Journal(url: nil))
        let proxy = ProxyServer(config: .default, llmKey: nil, agentAPIKey: "k", journal: Journal(url: nil), usageURL: nil, integrations: integrations)
        proxy.macMCP = servers
        let markdown = "---\nid: surf\nname: Surf\nsummary: Wave reports.\nsecrets:\n  SURF_KEY: From surf.example.\n---\n\nsurf SPOT\n\n```bash setup\necho ok\n```\n"
        let created = post(proxy, "/harness/plugins/create_plugin", ["markdown": markdown])
        XCTAssertEqual(created["ok"] as? Bool, true, "\(created)")
        XCTAssertEqual(integrations.find("surf")?.setup, "echo ok")
        let exported = post(proxy, "/harness/plugins/export_plugin", ["id": "surf"])
        XCTAssertEqual(((exported["result"] as? [String: Any])?["markdown"] as? String).flatMap { try? PluginManifest.parse($0).get() }, try PluginManifest.parse(markdown).get())
        XCTAssertEqual(post(proxy, "/harness/plugins/create_plugin", ["markdown": "no front matter"])["ok"] as? Bool, false)
        let mcp = post(proxy, "/harness/plugins/create_plugin", ["markdown": "---\nid: shop\nname: Shop\nkind: mcp\ncommand: shop-mcp --stdio\n---\nRun it."])
        XCTAssertEqual(mcp["ok"] as? Bool, true, "\(mcp)")
        XCTAssertEqual(servers.availablePresets.first { $0.id == "shop" }?.args, ["--stdio"])
        let listed = post(proxy, "/harness/plugins/list_plugins", [:])["result"] as? [String: Any]
        XCTAssertTrue((listed?["mac_servers"] as? [[String: Any]])?.contains { $0["id"] as? String == "shop" } == true)
        XCTAssertTrue((post(proxy, "/harness/plugins/install_plugin", ["id": "blender"])["error"] as? String)?.contains("add_mac_server") == true)
    }

    func testConnectFindsThePluginFromLooseWordsAndOpensTheKeyPage() throws {
        let root = try temporaryRoot()
        let integrations = Integrations(url: root.appendingPathComponent("integrations.json"), journal: Journal(url: nil))
        let servers = MacMCPServers(url: root.appendingPathComponent("mcp.json"), journal: Journal(url: nil))
        let proxy = ProxyServer(config: .default, llmKey: nil, agentAPIKey: "k", journal: Journal(url: nil), usageURL: nil, integrations: integrations)
        proxy.macMCP = servers
        var opened: [URL] = []
        proxy.openURL = { opened.append($0) }
        let candidates = integrations.all.map { (id: $0.id, name: $0.name, summary: $0.summary) }
        XCTAssertEqual(PluginToolHandler.resolve("I want to connect my Gmail", candidates: candidates), "gmail")
        XCTAssertEqual(PluginToolHandler.resolve("google mail", candidates: candidates), "gmail")
        XCTAssertEqual(PluginToolHandler.resolve("GitHub account", candidates: candidates), "github")
        XCTAssertNil(PluginToolHandler.resolve("please", candidates: candidates))
        XCTAssertEqual(PluginToolHandler.resolve("my google calendar", candidates: candidates), "calendar")
        XCTAssertEqual(PluginToolHandler.resolve("notion workspace", candidates: candidates), "notion")
        XCTAssertEqual(PluginToolHandler.resolve("my todo list", candidates: candidates), "todoist")
        XCTAssertEqual(PluginToolHandler.resolve("Linear", candidates: candidates), "linear")
        XCTAssertEqual(PluginToolHandler.links(in: "The secret iCal address of the calendar: calendar.google.com/calendar/r/settings → your calendar.").map(\.absoluteString), ["https://calendar.google.com/calendar/r/settings"])
        XCTAssertEqual(PluginToolHandler.links(in: "A Gmail app password: myaccount.google.com/apppasswords (needs 2-step verification).").map(\.absoluteString), ["https://myaccount.google.com/apppasswords"])
        XCTAssertEqual(PluginToolHandler.links(in: "Your Gmail address."), [])
        XCTAssertEqual(PluginToolHandler.links(in: "A Fly.io token: fly.io/dashboard → Account → Access Tokens.").map(\.absoluteString), ["https://fly.io/dashboard"])
        XCTAssertEqual(PluginToolHandler.links(in: "A Render API key: dashboard.render.com → Account Settings.").map(\.absoluteString), ["https://dashboard.render.com"])

        let gmail = post(proxy, "/harness/plugins/connect", ["service": "my gmail"])
        let result = try XCTUnwrap(gmail["result"] as? [String: Any], "\(gmail)")
        XCTAssertEqual(result["id"] as? String, "gmail")
        XCTAssertNotNil(result["setup"] as? String)
        XCTAssertEqual(result["waiting_for_keys"] as? [String], ["GMAIL_ADDRESS", "GMAIL_APP_PASSWORD"])
        XCTAssertEqual(opened.map(\.absoluteString), ["https://myaccount.google.com/apppasswords"])

        var googleSignIns = 0
        var googleSignedIn = false
        proxy.gmailConnector = GmailConnector(isConfigured: { true }, isSignedIn: { googleSignedIn }, signIn: { googleSignIns += 1 })
        let google = try XCTUnwrap(post(proxy, "/harness/plugins/connect", ["service": "my gmail"])["result"] as? [String: Any])
        XCTAssertEqual(google["kind"] as? String, "google")
        XCTAssertNil(google["setup"], "Sign in with Google replaces the app-password plugin")
        XCTAssertEqual(googleSignIns, 1)
        googleSignedIn = true
        let connected = try XCTUnwrap(post(proxy, "/harness/plugins/connect", ["service": "gmail"])["result"] as? [String: Any])
        XCTAssertEqual(connected["connected"] as? Bool, true)
        XCTAssertEqual(googleSignIns, 1)
        proxy.gmailConnector = nil

        let markdown = "---\nid: surf\nname: Surf\nsummary: Wave reports.\nsecrets:\n  SURF_KEY: From surf.example/keys.\n---\n\nsurf SPOT\n"
        XCTAssertEqual(post(proxy, "/harness/plugins/create_plugin", ["markdown": markdown])["ok"] as? Bool, true)
        let custom = try XCTUnwrap(post(proxy, "/harness/plugins/connect", ["service": "surf"])["result"] as? [String: Any])
        XCTAssertEqual(custom["key_links"] as? [String], ["https://surf.example/keys"])
        XCTAssertEqual(opened.count, 1, "links from custom plugins are never opened without the user")

        XCTAssertEqual((post(proxy, "/harness/plugins/connect", ["service": "blender"])["result"] as? [String: Any])?["kind"] as? String, "mcp")
        let unknown = post(proxy, "/harness/plugins/connect", ["service": "my zyxwq crm"])
        XCTAssertTrue((unknown["error"] as? String)?.contains("create_plugin") == true, "\(unknown)")
    }
}

final class HarnessRecoveryTests: XCTestCase {
    func testUncleanStopsKeepTheDiskUntilBootsKeepFailing() {
        XCTAssertEqual(Harness.recovery(marker: nil), .none)
        XCTAssertEqual(Harness.recovery(marker: ""), .keepDisk, "markers from older builds")
        XCTAssertEqual(Harness.recovery(marker: Harness.readyMarker), .keepDisk, "a watchdog restart after the agent was ready")
        XCTAssertEqual(Harness.recovery(marker: Harness.gatewayBlockedMarker), .keepDisk, "a gateway the integrity check keeps off is not a broken boot, so the disk isn't reset")
        let first = Harness.bootingMarker(failed: 0, keptDisk: true)
        XCTAssertEqual(Harness.recovery(marker: first), .keepDisk, "one slow boot is retried on the same disk")
        let second = Harness.bootingMarker(failed: Harness.failedBoots(first), keptDisk: true)
        XCTAssertEqual(Harness.recovery(marker: second), .cleanSnapshot)
        XCTAssertTrue(Harness.bootedKeptDisk(second))
        XCTAssertFalse(Harness.bootedKeptDisk(Harness.bootingMarker(failed: 1, keptDisk: false)), "a clean disk never replaces the backup")
        XCTAssertEqual(Harness.recovery(marker: "booting"), .cleanSnapshot)
    }
}
