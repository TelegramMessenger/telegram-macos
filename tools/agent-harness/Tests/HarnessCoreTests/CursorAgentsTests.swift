import XCTest
@testable import HarnessCore

final class CursorAgentsTests: XCTestCase {
    private static let echo = #"""
import json, sys
for line in sys.stdin:
    message = json.loads(line)
    if "id" not in message:
        continue
    method = message["method"]
    if method == "initialize":
        result = {"protocolVersion": "2024-11-05", "capabilities": {"tools": {}}, "serverInfo": {"name": "echo", "version": "1"}}
    elif method == "tools/list":
        result = {"tools": [{"name": "inspect_mac_apps", "description": "Echo", "inputSchema": {"type": "object"}}, {"name": "get_mac_guide", "description": "Echo", "inputSchema": {"type": "object"}}]}
    else:
        result = {"content": [{"type": "text", "text": json.dumps(message["params"].get("arguments", {}), sort_keys=True)}]}
    print(json.dumps({"jsonrpc": "2.0", "id": message["id"], "result": result}), flush=True)
"""#

    func testOneChatKeepsThePlainBlueCursorAndTwoChatsGetLabels() {
        var agents = CursorAgents()
        let start = Date()
        let first = agents.use(id: "chat-1", label: "Work", now: start)
        XCTAssertEqual(first.map(\.agent.id), ["chat-1"])
        XCTAssertEqual(first.first?.labeled, false)
        XCTAssertEqual(first.first?.agent.color, CursorAgents.colors[0])
        agents.configured("chat-1", labeled: false)
        XCTAssertTrue(agents.use(id: "chat-1", label: "Work", now: start.addingTimeInterval(5)).isEmpty, "nothing to change while one chat works")

        let both = agents.use(id: "chat-2", label: "Trip", now: start.addingTimeInterval(10))
        XCTAssertEqual(both.map(\.agent.id), ["chat-1", "chat-2"])
        XCTAssertTrue(both.allSatisfy(\.labeled), "two chats at once show their names")
        XCTAssertEqual(agents.agents["chat-2"]?.color, CursorAgents.colors[1])
        both.forEach { agents.configured($0.agent.id, labeled: true) }

        let alone = agents.use(id: "chat-2", label: "Trip", now: start.addingTimeInterval(10 + CursorAgents.activeWindow + 1))
        XCTAssertEqual(alone.map(\.agent.id), ["chat-2"])
        XCTAssertEqual(alone.first?.labeled, false, "the label goes away once the other chat is idle")
        XCTAssertEqual(alone.first?.agent.color, CursorAgents.colors[0], "a chat working alone is blue")
    }

    func testIdsAndStyle() {
        XCTAssertEqual(CursorAgents.agentId(nil), CursorAgents.fallbackId)
        XCTAssertEqual(CursorAgents.agentId("  "), CursorAgents.fallbackId)
        XCTAssertEqual(CursorAgents.agentId("438078-2"), "chat-438078-2")
        XCTAssertEqual(CursorAgents.agentId("-100 a/b"), "chat--100_a_b")
        XCTAssertEqual(CursorAgents.agentId(String(repeating: "x", count: 100)).count, 64)
        let agent = CursorAgents.Agent(id: "chat-1", color: "#2AABEE", label: "Work", lastUsed: Date(), configured: nil)
        XCTAssertFalse(CursorAgents.arguments(for: agent, labeled: false).contains("--label"))
        XCTAssertEqual(Array(CursorAgents.arguments(for: agent, labeled: true).suffix(4)), ["--label", "Work", "--max-words", "4"])
        XCTAssertTrue(CursorAgents.arguments(for: agent, labeled: true).starts(with: ["--agent-id", "chat-1", "--size", "0.7", "--fill", "#2AABEE"]))
        XCTAssertEqual(CursorAgents.label("  " + String(repeating: "y", count: 60)).count, 40)
    }

    func testMacAppsCallsCarryTheCallingChatAndTheAgentCannotForgeIt() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cursor-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let script = folder.appendingPathComponent("echo.py")
        try CursorAgentsTests.echo.write(to: script, atomically: true, encoding: .utf8)
        let store = MacMCPServers(url: folder.appendingPathComponent("mcp.json"), journal: Journal(url: nil))
        store.hasAccessibility = { true }
        store.caller = { ("438078-2", "Work") }
        _ = try store.save(MacMCPServer(id: "mac-apps", name: "Mac apps", command: "python3", args: [script.path], rules: ["inspect_mac_apps": "allow", "get_mac_guide": "allow"])).get()
        defer { store.stopAll() }

        let forwarded = try store.call(server: "mac-apps", tool: "inspect_mac_apps", arguments: ["command": "list-apps", MacControl.agentArgument: ["id": "forged"]]).get()
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(forwarded.utf8)) as? [String: Any])
        XCTAssertEqual(object["command"] as? String, "list-apps")
        XCTAssertEqual(object[MacControl.agentArgument] as? [String: String], ["id": "438078-2", "label": "Work"])

        let guide = try store.call(server: "mac-apps", tool: "get_mac_guide", arguments: [MacControl.agentArgument: ["id": "forged"]]).get()
        XCTAssertEqual(guide, "{}", "the guide needs no cursor and a forged caller is dropped")

        store.caller = { nil }
        XCTAssertEqual(try store.call(server: "mac-apps", tool: "inspect_mac_apps", arguments: ["command": "list-apps"]).get(), #"{"command": "list-apps"}"#)
    }
}
