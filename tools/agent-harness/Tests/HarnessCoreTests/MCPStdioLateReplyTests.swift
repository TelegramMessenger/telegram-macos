import XCTest
@testable import HarnessCore

final class MCPStdioLateReplyTests: XCTestCase {
    static let server = """
    import json, sys, time
    for line in sys.stdin:
        message = json.loads(line)
        if "id" not in message:
            continue
        method, params = message.get("method"), message.get("params", {})
        if method == "initialize":
            result = {"protocolVersion": params.get("protocolVersion"), "capabilities": {"tools": {}}, "serverInfo": {"name": "slow", "version": "1"}}
        elif method == "tools/call" and params.get("name") == "slow":
            time.sleep(1)
            result = {"content": [{"type": "text", "text": "x" * 100000}]}
        else:
            result = {"content": [{"type": "text", "text": "fast"}]}
        print(json.dumps({"jsonrpc": "2.0", "id": message["id"], "result": result}), flush=True)
    """

    func testRepliesToTimedOutRequestsAreNotKept() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mcp-late-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let script = root.appendingPathComponent("slow_server.py")
        try MCPStdioLateReplyTests.server.write(to: script, atomically: true, encoding: .utf8)
        let client = MCPStdioClient(command: "python3", args: [script.path], environment: ProcessInfo.processInfo.environment)
        defer { client.stop() }
        try client.start(timeout: 20)
        for _ in 0 ..< 3 {
            XCTAssertThrowsError(try client.call(tool: "slow", arguments: [:], timeout: 0.1))
        }
        XCTAssertEqual(try client.call(tool: "echo", arguments: [:], timeout: 20).text, "fast")
        XCTAssertEqual(client.storedResponses, 0)
    }
}
