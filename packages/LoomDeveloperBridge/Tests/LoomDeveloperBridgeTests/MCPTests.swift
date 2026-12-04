import Darwin
import XCTest
import LoomDeveloperBridge
import LoomDeveloperClient

final class MCPTests: XCTestCase {
    func testMalformedRequestsDoNotReachTools() throws {
        let mcp = DeveloperMCP()
        func code(_ json: String) -> Int? {
            (mcp.respond(Data(json.utf8))?["error"] as? [String: Any])?["code"] as? Int
        }
        XCTAssertEqual(code("{"), -32700)
        XCTAssertEqual(code("[]"), -32600)
        for id in ["null", "false", "{}"] {
            XCTAssertEqual(code(#"{"jsonrpc":"2.0","id":\#(id),"method":"ping"}"#), -32600)
        }
        XCTAssertEqual(code(#"{"jsonrpc":"2.0","id":0,"method":"tools/list"}"#), -32601)
        let initialize = #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25"}}"#
        XCTAssertNil(code(initialize))
        XCTAssertEqual(code(initialize), -32602)
        for (name, arguments) in [("loom_pair", "{}"), ("loom_logs", #"{"project":"p","since":true}"#), ("loom_read_file", #"{"path":1}"#)] {
            XCTAssertEqual(code(#"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"\#(name)","arguments":\#(arguments)}}"#), -32602)
        }
    }

    func testMCPRequiresExplicitPairAfterDenialOrTimeout() throws {
        for code in ["denied", "timeout", "cooldown"] {
            let root = URL(fileURLWithPath: "/private/tmp").appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let url = root.appendingPathComponent("bridge/s")
            var calls = 0
            let bridge = try DeveloperListener(url: url) { _, reply in
                calls += 1
                reply(DeveloperWire.failure(id: nil, DeveloperBridgeError(code, "Pairing refused.")))
            }
            defer { bridge.stop() }
            let mcp = DeveloperMCP(client: DeveloperClient(directory: root.appendingPathComponent("cli"), endpoints: [url]))
            _ = mcp.respond(Data(#"{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"2025-11-25"}}"#.utf8))
            let done = expectation(description: code)
            DispatchQueue.global().async {
                for _ in 0..<2 {
                    let reply = mcp.respond(Data(#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"loom_list_projects"}}"#.utf8))
                    let content = (reply?["result"] as? [String: Any])?["content"] as? [[String: String]]
                    XCTAssertTrue(content?.first?["text"]?.contains("loom dev pair") == true)
                }
                done.fulfill()
            }
            wait(for: [done], timeout: 5)
            XCTAssertEqual(calls, 1)
        }
    }

    func testStdioToolListPairAndCallThroughSocket() throws {
        let root = URL(fileURLWithPath: "/private/tmp").appendingPathComponent("loom-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("bridge/s")
        let tokens = root.appendingPathComponent("client")
        let pairs = try DeveloperPairings(folder: DeveloperDirectory.privateFolder(url.deletingLastPathComponent()))
        var calls: [String] = []
        let bridge = try DeveloperListener(url: url) { bytes, reply in
            do {
                let request = try JSONDecoder().decode(DeveloperRequest.self, from: bytes)
                calls.append(request.method)
                let method = try pairs.authorize(request)
                let result: Any
                switch method {
                case .pair: result = ["token": try pairs.allow(request.params["name"]!)]
                case .list_projects: result = [["project": "example"]]
                default: throw DeveloperBridgeError("unexpected", "Unexpected method.")
                }
                reply(DeveloperWire.response(id: request.id, result: result))
            } catch { reply(DeveloperWire.failure(id: nil, error)) }
        }
        defer { bridge.stop() }
        let input = Pipe()
        let output = Pipe()
        let done = expectation(description: "stdio")
        let server = DeveloperMCP(client: DeveloperClient(directory: tokens, endpoints: [url]))
        DispatchQueue.global().async {
            server.serve(input: input.fileHandleForReading, output: output.fileHandleForWriting)
            output.fileHandleForWriting.closeFile()
            done.fulfill()
        }
        let replies = expectation(description: "responses")
        DispatchQueue.global().async {
            let bytes = output.fileHandleForReading.readDataToEndOfFile()
            let rows = bytes.split(separator: 10).compactMap { (try? JSONSerialization.jsonObject(with: Data($0))) as? [String: Any] }
            XCTAssertEqual(rows.compactMap { $0["id"] as? Int }, [1, 2, 3])
            let listing = rows.dropFirst().first?["result"] as? [String: Any]
            let tools = listing?["tools"] as? [[String: Any]] ?? []
            XCTAssertEqual(tools.count, 14)
            XCTAssertTrue(tools.allSatisfy { $0["inputSchema"] is [String: Any] })
            XCTAssertTrue(tools.contains { $0["name"] as? String == "loom_docs" })
            let content = (rows.last?["result"] as? [String: Any])?["content"] as? [[String: String]]
            XCTAssertEqual(content?.first?["text"], "[{\"project\":\"example\"}]")
            replies.fulfill()
        }
        let requests = """
        {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","clientInfo":{"name":"Test MCP","version":"1"}}}
        {"jsonrpc":"2.0","method":"notifications/initialized"}
        {"jsonrpc":"2.0","id":2,"method":"tools/list"}
        {"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"loom_list_projects","arguments":{}}}
        """
        input.fileHandleForWriting.write(Data((requests + "\n").utf8))
        input.fileHandleForWriting.closeFile()
        wait(for: [done, replies], timeout: 5)
        XCTAssertEqual(calls, ["pair", "list_projects"])
        XCTAssertEqual(pairs.tools.first?.name, "Test MCP")
        var attributes = stat()
        XCTAssertEqual(lstat(tokens.appendingPathComponent("token").path, &attributes), 0)
        XCTAssertEqual(attributes.st_mode & 0o777, 0o600)
    }
}
