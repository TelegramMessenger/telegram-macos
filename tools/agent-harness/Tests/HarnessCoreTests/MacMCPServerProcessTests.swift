import XCTest
@testable import HarnessCore

final class MacMCPServerProcessTests: XCTestCase {
    static let server = """
    import json, os, sys
    TOOLS = [
        {"name": "echo", "description": "Echo text", "inputSchema": {"type": "object", "properties": {"text": {"type": "string"}}}},
        {"name": "token", "description": "Show the secret length", "inputSchema": {"type": "object"}},
        {"name": "broken", "description": "Always fails", "inputSchema": {"type": "object"}},
    ]
    for line in sys.stdin:
        message = json.loads(line)
        if "id" not in message:
            continue
        method, params = message.get("method"), message.get("params", {})
        if method == "initialize":
            result = {"protocolVersion": params.get("protocolVersion"), "capabilities": {"tools": {}}, "serverInfo": {"name": "echo", "version": "1"}}
        elif method == "tools/list":
            result = {"tools": TOOLS}
        elif method == "tools/call":
            name, arguments = params["name"], params.get("arguments", {})
            if name == "echo":
                result = {"content": [{"type": "text", "text": arguments.get("text", "")}]}
            elif name == "token":
                result = {"content": [{"type": "text", "text": "length %d" % len(os.environ.get("ECHO_TOKEN", ""))}]}
            else:
                result = {"content": [{"type": "text", "text": "broken on purpose"}], "isError": True}
        else:
            print(json.dumps({"jsonrpc": "2.0", "id": message["id"], "error": {"code": -32601, "message": "unknown method"}}), flush=True)
            continue
        print(json.dumps({"jsonrpc": "2.0", "id": message["id"], "result": result}), flush=True)
    """

    func testARealStdioServerIsListedCalledAndReachedFromChat() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mcp-process-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let script = root.appendingPathComponent("echo_server.py")
        try MacMCPServerProcessTests.server.write(to: script, atomically: true, encoding: .utf8)
        let servers = MacMCPServers(url: root.appendingPathComponent("mcp.json"), journal: Journal(url: nil))
        defer { servers.stopAll() }
        servers.secrets = { ["ECHO_TOKEN": "s3cret"] }
        var asked: [String] = []
        servers.confirm = { confirmation in
            asked.append(confirmation.title)
            return false
        }
        _ = try servers.save(MacMCPServer(id: "echo", name: "Echo", command: "python3", args: [script.path], secrets: ["ECHO_TOKEN"], rules: ["echo": "allow", "token": "allow", "broken": "allow"])).get()

        XCTAssertEqual(try servers.tools("echo").get().map(\.name), ["echo", "token", "broken"])
        XCTAssertEqual(try servers.call(server: "echo", tool: "echo", arguments: ["text": "hello mcp"]).get(), "hello mcp")
        XCTAssertEqual(try servers.call(server: "echo", tool: "token", arguments: [:]).get(), "length 6")
        XCTAssertThrowsError(try servers.call(server: "echo", tool: "broken", arguments: [:]).get()) { error in
            XCTAssertEqual((error as? HarnessFailure)?.message, "broken on purpose")
        }
        var server = try XCTUnwrap(servers.find("echo"))
        server.rules["echo"] = "confirm"
        _ = try servers.save(server).get()
        XCTAssertThrowsError(try servers.call(server: "echo", tool: "echo", arguments: ["text": "x"]).get())
        XCTAssertEqual(asked, ["Echo: echo"])

        _ = try servers.save(MacMCPServer(id: "missing", name: "Missing", command: "agent-harness-missing-mcp-server", args: [])).get()
        let started = Date()
        XCTAssertThrowsError(try servers.tools("missing").get()) { error in
            XCTAssertTrue((error as? HarnessFailure)?.message.hasPrefix("agent-harness-missing-mcp-server isn't installed on this Mac") == true, "\(error)")
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 10)

        let refusal = #"{"error":{"code":-32603,"message":"MCP_XCODE_PID is not set and no Xcode tool service could be reached: Xcode MCP access is disabled; turn it on in Xcode Settings > Intelligence > Model Context Protocol, or run `sudo xcrun mcp-server enable`, then retry."},"id":null,"jsonrpc":"2.0"}"#
        _ = try servers.save(MacMCPServer(id: "xcode-off", name: "Xcode", command: "/bin/sh", args: ["-c", "printf '%s\\n' '\(refusal)'; sleep 0.2"])).get()
        XCTAssertThrowsError(try servers.tools("xcode-off").get()) { error in
            let message = (error as? HarnessFailure)?.message ?? ""
            XCTAssertTrue(message.contains("Model Context Protocol") && message.contains("sudo xcrun mcp-server enable") && message.contains("press Connect"), message)
        }
        XCTAssertEqual(MCPStdioClient.explain("boom"), "the server stopped: boom")

        XCTAssertTrue(MCPStdioClient.installHint("npx").contains("nodejs.org"))
        XCTAssertEqual(MCPStdioClient.missingProgram("env: uvx: No such file or directory"), "uvx")
        XCTAssertNil(MCPStdioClient.missingProgram("Traceback: No such file or directory"))

        let proxy = ProxyServer(config: .default, llmKey: nil, agentAPIKey: "k", journal: Journal(url: nil), usageURL: nil)
        proxy.macMCP = servers
        var hooks = ClientHooks(link: { nil })
        hooks.callTool = { service, tool, arguments in
            proxy.tools.call(service: service, tool: tool, body: try! JSONSerialization.data(withJSONObject: arguments))?.body
        }
        let client = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), hooks: hooks, journal: Journal(url: nil))
        let listing = client.command("/mcp") ?? ""
        XCTAssertTrue(listing.contains("● echo (Echo): 3 tools"), listing)
        XCTAssertTrue(listing.contains("● missing (Missing): error:"), listing)
        server.rules["echo"] = "allow"
        _ = try servers.save(server).get()
        XCTAssertEqual(client.command("/tool macmcp/call_mac_tool {\"server\": \"echo\", \"tool\": \"echo\", \"arguments\": {\"text\": \"from chat\"}}"), "from chat")
    }
}
