import XCTest
@testable import HarnessCore

final class LockdownTests: XCTestCase {
    func testLockdownTurnsTheVMOfflineAndRestoresTheUsersSettings() {
        var config = HarnessConfig.default
        config.internet = true
        config.autoApprove = false
        XCTAssertTrue(config.applyLockdown(true))
        XCTAssertTrue(config.lockdown)
        XCTAssertFalse(config.internet)
        XCTAssertFalse(config.autoApprove)
        XCTAssertFalse(config.applyLockdown(true))
        XCTAssertTrue(config.applyLockdown(false))
        XCTAssertTrue(config.internet)
        XCTAssertFalse(config.autoApprove)
        XCTAssertNil(config.lockdownRestore)
    }

    func testLockdownSurvivesSaving() throws {
        var config = HarnessConfig.default
        _ = config.applyLockdown(true)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lockdown-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try config.save(to: url)
        let loaded = try HarnessConfig.load(from: url)
        XCTAssertTrue(loaded.lockdown)
        XCTAssertEqual(loaded.lockdownRestore, HarnessConfig.LockdownRestore(internet: true, autoApprove: true))
        XCTAssertFalse(loaded.internet)
    }

    func testHostToolsAndLooseningControlsAreRemovedFromTheModelsToolList() {
        for service in ["mac", "macmcp", "gmail", "phone", "web", "secrets", "plugins", "widgets"] {
            XCTAssertFalse(LockdownPolicy.allows(service: service, tool: "anything"), service)
        }
        XCTAssertTrue(LockdownPolicy.allows(service: "harness", tool: "status"))
        for tool in ["set_internet", "set_auto_approve", "set_full_access", "set_telegram_permission", "add_mac_server", "add_vm_server", "install_packages", "set_daily_limit", "set_mac_tool_rule"] {
            XCTAssertFalse(LockdownPolicy.allows(service: "harness", tool: tool), tool)
        }
        for tool in ["watch_chat", "schedule_task", "create_hook", "update_hook", "set_timer", "mission_create", "mission_contact", "update_automation"] {
            XCTAssertFalse(LockdownPolicy.allows(service: "tasks", tool: tool), tool)
        }
        XCTAssertTrue(LockdownPolicy.allows(service: "tasks", tool: "list_automations"))
        XCTAssertTrue(LockdownPolicy.allows(service: "memory", tool: "recall"))
        XCTAssertTrue(LockdownPolicy.allows(service: "media", tool: "transcribe_audio"))
    }

    func testTelegramToolsAreReadOnly() {
        let rules = ["read_messages": "allow", "send_message": "confirm", "delete_messages": "allow", "widget_click": "allow", "ui_press": "confirm", "ui_snapshot": "allow"]
        let rule = { (name: String) in rules[name] }
        XCTAssertTrue(LockdownPolicy.allows(service: "telegram", tool: "read_messages", telegramRule: rule))
        XCTAssertTrue(LockdownPolicy.allows(service: "telegram", tool: "ui_snapshot", telegramRule: rule))
        XCTAssertFalse(LockdownPolicy.allows(service: "telegram", tool: "send_message", telegramRule: rule))
        XCTAssertFalse(LockdownPolicy.allows(service: "telegram", tool: "ui_press", telegramRule: rule))
        XCTAssertFalse(LockdownPolicy.allows(service: "telegram", tool: "widget_click", telegramRule: rule))
        XCTAssertFalse(LockdownPolicy.allows(service: "telegram", tool: "unknown_action", telegramRule: rule))
    }

    func testServedToolListsAreFiltered() {
        let service = ToolService(id: "harness", instructions: "x", unavailable: "y", tools: [ToolCatalog.tool("status", "s", [:]), ToolCatalog.tool("set_internet", "i", [:])])
        let names = (LockdownPolicy.json(service)["tools"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
        XCTAssertEqual(names, ["status"])
        let off = ToolService(id: "gmail", instructions: "x", unavailable: "y", tools: [ToolCatalog.tool("read_mail", "r", [:])])
        XCTAssertEqual((LockdownPolicy.json(off)["tools"] as? [[String: Any]])?.count, 0)
    }

    func testRouterRefusesDisabledToolsWhileLockdownIsOn() {
        let router = ToolRouter()
        var on = true
        router.lockdown = { on }
        let reply = router.call(service: "gmail", tool: "search_mail", body: Data("{}".utf8))
        XCTAssertEqual(reply?.body["ok"] as? Bool, false)
        XCTAssertTrue((reply?.body["error"] as? String ?? "").contains("Lockdown Mode"))
        on = false
        let open = router.call(service: "gmail", tool: "search_mail", body: Data("{}".utf8))
        XCTAssertFalse((open?.body["error"] as? String ?? "").contains("Lockdown Mode"))
    }

    func testTelegramControlsLockdownOverTheSocket() {
        var state = false
        var hooks = ClientHooks(link: { nil })
        hooks.lockdown = { state }
        hooks.setLockdown = { enabled in
            let changed = enabled != state
            state = enabled
            return .success(changed)
        }
        let server = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), hooks: hooks, journal: Journal(url: nil))
        XCTAssertTrue(exchange("GET /v1/status HTTP/1.1\r\n\r\n", serve: server.serve).body.contains("\"lockdown\":false"))
        let body = "{\"enabled\":true}"
        let set = exchange("POST /v1/lockdown HTTP/1.1\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)", serve: server.serve)
        XCTAssertTrue(set.head.hasPrefix("HTTP/1.1 200"))
        XCTAssertTrue(set.body.contains("\"changed\":true"))
        XCTAssertTrue(state)
        XCTAssertTrue(exchange("GET /v1/status HTTP/1.1\r\n\r\n", serve: server.serve).body.contains("\"lockdown\":true"))
        let bad = exchange("POST /v1/lockdown HTTP/1.1\r\nContent-Length: 2\r\n\r\n{}", serve: server.serve)
        XCTAssertTrue(bad.head.hasPrefix("HTTP/1.1 400"))
    }

    func testHookEventsDontRunWhileLockdownIsOn() {
        var hooks = ClientHooks(link: { nil })
        hooks.lockdown = { true }
        let server = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), hooks: hooks, journal: Journal(url: nil))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hooks-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let appHooks = AppHooks(url: url, journal: Journal(url: nil))
        _ = appHooks.create(event: "message_received", instructions: "Tell me", title: nil, agent: nil, chats: nil, reportTo: "1")
        server.appHooks = appHooks
        let body = "{\"event\":\"message_received\",\"chat\":5,\"kind\":\"private\",\"title\":\"x\",\"message\":{\"id\":1,\"from\":\"a\",\"text\":\"hi\"}}"
        let event = exchange("POST /v1/hooks/event HTTP/1.1\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)", serve: server.serve)
        XCTAssertTrue(event.head.hasPrefix("HTTP/1.1 409"))
        XCTAssertTrue(exchange("GET /v1/hooks HTTP/1.1\r\n\r\n", serve: server.serve).body.contains("\"hooks\":[]"))
        XCTAssertTrue(exchange("GET /v1/status HTTP/1.1\r\n\r\n", serve: server.serve).body.contains("\"hooks\":0"))
    }
}
