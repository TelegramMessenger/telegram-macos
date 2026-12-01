import XCTest
@testable import HarnessCore

final class MacMCPTests: XCTestCase {
    static let server = #"""
import json, os, sys
for line in sys.stdin:
    message = json.loads(line)
    if "id" not in message:
        continue
    method = message["method"]
    if method == "initialize":
        result = {"protocolVersion": "2024-11-05", "capabilities": {"tools": {}}, "serverInfo": {"name": "test", "version": "1"}}
    elif method == "tools/list":
        result = {"tools": [{"name": "add", "description": "Add two numbers", "inputSchema": {"type": "object", "properties": {"a": {"type": "number"}, "b": {"type": "number"}}}},
                            {"name": "secret", "description": "Echo the token", "inputSchema": {"type": "object"}},
                            {"name": "wipe", "description": "Dangerous", "inputSchema": {"type": "object"}}]}
    elif method == "tools/call":
        name = message["params"]["name"]
        args = message["params"].get("arguments", {})
        if name == "add":
            result = {"content": [{"type": "text", "text": str(args["a"] + args["b"])}]}
        elif name == "secret":
            result = {"content": [{"type": "text", "text": os.environ.get("TEST_TOKEN", "missing")}]}
        else:
            result = {"content": [{"type": "text", "text": "boom"}], "isError": True}
    else:
        print(json.dumps({"jsonrpc": "2.0", "id": message["id"], "error": {"code": -32601, "message": "nope"}}), flush=True)
        continue
    print(json.dumps({"jsonrpc": "2.0", "id": message["id"], "result": result}), flush=True)
"""#

    func testStartsListsCallsAndEnforcesRules() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mcp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let script = folder.appendingPathComponent("server.py")
        try MacMCPTests.server.write(to: script, atomically: true, encoding: .utf8)
        let store = MacMCPServers(url: folder.appendingPathComponent("mcp.json"), journal: Journal(url: nil))
        store.secrets = { ["TEST_TOKEN": "s3cret"] }
        var confirmations: [MacConfirmation] = []
        var approve = true
        store.confirm = { confirmation in
            confirmations.append(confirmation)
            return approve
        }
        XCTAssertThrowsError(try store.save(MacMCPServer(id: "Bad Id", name: "x", command: "python3", args: [])).get())
        _ = try store.save(MacMCPServer(id: "test", name: "Test", command: "python3", args: [script.path], secrets: ["TEST_TOKEN"], rules: ["add": "allow", "wipe": "deny"])).get()

        let tools = try store.tools("test").get()
        XCTAssertEqual(tools.map(\.name), ["add", "secret", "wipe"])
        XCTAssertEqual(try store.call(server: "test", tool: "add", arguments: ["a": 2, "b": 3]).get(), "5")
        XCTAssertTrue(confirmations.isEmpty)
        XCTAssertEqual(try store.call(server: "test", tool: "secret", arguments: [:]).get(), "s3cret")
        XCTAssertEqual(confirmations.first?.title, "Test: secret")
        approve = false
        XCTAssertThrowsError(try store.call(server: "Test", tool: "secret", arguments: [:]).get())
        XCTAssertThrowsError(try store.call(server: "test", tool: "wipe", arguments: [:]).get())
        XCTAssertEqual(confirmations.count, 2)

        let catalog = store.catalog()
        let listed = (catalog.first?["tools"] as? [[String: Any]])?.compactMap { $0["name"] as? String }
        XCTAssertEqual(listed, ["add", "secret"])

        XCTAssertEqual(MacMCPServers(url: folder.appendingPathComponent("mcp.json"), journal: Journal(url: nil)).find("test")?.rule(for: "wipe"), "deny")
        XCTAssertTrue(store.remove("test"))
        XCTAssertThrowsError(try store.call(server: "test", tool: "add", arguments: [:]).get())
    }

    func testMissingCommandReportsAnError() {
        let store = MacMCPServers(url: nil, journal: Journal(url: nil))
        _ = store.save(MacMCPServer(id: "ghost", name: "Ghost", command: "definitely-not-a-command-xyz", args: []))
        guard case let .failure(error) = store.tools("ghost") else {
            return XCTFail("expected failure")
        }
        XCTAssertFalse(error.message.isEmpty)
    }

    func testBridgeKnowsTheMacMCPService() {
        XCTAssertEqual(GuestFiles.tools(for: "macmcp")?.compactMap { $0["name"] as? String }, ["list_mac_tools", "call_mac_tool", "get_mac_file", "render_on_mac", "mac_render_status", "claude_code", "claude_code_status", "claude_code_stop"])
        XCTAssertEqual(MacMCPServers.expand(["~/Documents"]).first, FileManager.default.homeDirectoryForCurrentUser.path + "/Documents")
    }
}
