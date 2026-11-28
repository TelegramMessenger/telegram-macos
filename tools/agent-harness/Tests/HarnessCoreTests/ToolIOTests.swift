@testable import HarnessCore
import XCTest

final class ToolIOTests: XCTestCase {
    private func body(_ messages: [[String: Any]]) -> Data {
        return try! JSONSerialization.data(withJSONObject: ["model": "m", "messages": messages])
    }

    private let round: [[String: Any]] = [
        ["role": "user", "content": "hi"],
        ["role": "assistant", "content": "", "tool_calls": [
            ["id": "call_1", "type": "function", "function": ["name": "web_search", "arguments": "{\"query\":\"swift actors\"}"]],
            ["id": "call_2", "type": "function", "function": ["name": "terminal", "arguments": "{\"command\":\"echo sk-SECRET-VALUE-123\"}"]]
        ]],
        ["role": "tool", "tool_call_id": "call_1", "content": "1. Swift actors explained"],
        ["role": "tool", "tool_call_id": "call_2", "content": [["type": "text", "text": "sk-SECRET-VALUE-123\n"]]]
    ]

    func testExtractsTheLatestRoundWithPrettyInputAndRedaction() {
        let items = ToolIO.latest(body(round)) { $0.replacingOccurrences(of: "sk-SECRET-VALUE-123", with: "[secret KEY]") }
        XCTAssertEqual(items.map(\.id), ["call_1", "call_2"])
        XCTAssertEqual(items[0].input, "{\n  \"query\" : \"swift actors\"\n}")
        XCTAssertEqual(items[0].output, "1. Swift actors explained")
        XCTAssertFalse(items[1].input.contains("SECRET"))
        XCTAssertEqual(items[1].output, "[secret KEY]")
    }

    func testIgnoresRequestsThatDontEndWithToolResults() {
        XCTAssertEqual(ToolIO.latest(body(round + [["role": "assistant", "content": "done"], ["role": "user", "content": "next"]])), [])
        XCTAssertEqual(ToolIO.latest(Data("not json".utf8)), [])
    }

    func testClipsHugeOutputs() {
        var messages = round
        messages[2]["content"] = String(repeating: "x", count: 10000)
        let item = ToolIO.latest(body(messages))[0]
        XCTAssertLessThan(item.output.count, ToolIO.outputLimit + 5)
        XCTAssertTrue(item.output.hasSuffix("…"))
    }

    func testRoutesByIdThenByNameAndOnlyOnce() {
        let router = ToolIORouter()
        var received: [[String: Any]] = []
        let route = router.route()
        router.track(["type": "tool", "id": "call_1", "tool": "web_search", "status": "running"], route: route) { received.append($0) }
        router.track(["type": "tool", "id": "h7", "tool": "terminal", "status": "running"], route: route) { received.append($0) }
        let items = ToolIO.latest(body(round))
        XCTAssertEqual(router.deliver(items), 2)
        XCTAssertEqual(received.map { $0["id"] as? String }, ["call_1", "h7"])
        XCTAssertEqual(received.first?["type"] as? String, "tool_io")
        XCTAssertEqual(router.deliver(items), 0)
    }

    func testAmbiguousNameMatchesAcrossChatsAreSkipped() {
        let router = ToolIORouter()
        var count = 0
        router.track(["type": "tool", "id": "a", "tool": "terminal"], route: router.route()) { _ in count += 1 }
        router.track(["type": "tool", "id": "b", "tool": "terminal"], route: router.route()) { _ in count += 1 }
        XCTAssertEqual(router.deliver([ToolIO(id: "call_9", name: "terminal", input: "", output: "")]), 0)
        XCTAssertEqual(count, 0)
    }

    func testEndedRoutesAreForgotten() {
        let router = ToolIORouter()
        let route = router.route()
        router.track(["type": "tool", "id": "call_1", "tool": "web_search"], route: route) { _ in XCTFail("route ended") }
        router.end(route: route)
        XCTAssertEqual(router.deliver(ToolIO.latest(body(round))), 0)
    }

    func testMemoryCallsAreCappedPerHour() {
        let window = RateWindow(limit: 2, window: 3600)
        let start = Date()
        XCTAssertTrue(window.allow(now: start))
        XCTAssertTrue(window.allow(now: start))
        XCTAssertFalse(window.allow(now: start.addingTimeInterval(10)))
        XCTAssertTrue(window.shouldReport(now: start))
        XCTAssertFalse(window.shouldReport(now: start.addingTimeInterval(60)))
        XCTAssertTrue(window.allow(now: start.addingTimeInterval(3601)))
        let memoryCall = try! JSONSerialization.data(withJSONObject: ["model": AgentLane.fast.route, "messages": []])
        let agentFast = try! JSONSerialization.data(withJSONObject: ["model": AgentLane.fast.route, "messages": [], "tools": []])
        let agent = try! JSONSerialization.data(withJSONObject: ["model": "hermes-agent", "messages": []])
        XCTAssertTrue(ProxyServer.isBackgroundMemoryCall(memoryCall))
        XCTAssertFalse(ProxyServer.isBackgroundMemoryCall(agentFast))
        XCTAssertFalse(ProxyServer.isBackgroundMemoryCall(agent))
    }

    func testOnlyTheFastLaneWithoutToolsCountsAsABackgroundMemoryCall() throws {
        let fast = AgentLane.fast.route
        XCTAssertTrue(ProxyServer.isBackgroundMemoryCall(try JSONSerialization.data(withJSONObject: ["model": fast, "messages": []])))
        XCTAssertFalse(ProxyServer.isBackgroundMemoryCall(try JSONSerialization.data(withJSONObject: ["model": fast, "tools": [], "messages": []])))
        XCTAssertFalse(ProxyServer.isBackgroundMemoryCall(try JSONSerialization.data(withJSONObject: ["model": "gpt-6.1-sol", "messages": [["role": "user", "content": "x"]]])), "a body without the fast route is ruled out without parsing it")
        XCTAssertFalse(ProxyServer.isBackgroundMemoryCall(Data("not json \(fast)".utf8)))
    }
}
