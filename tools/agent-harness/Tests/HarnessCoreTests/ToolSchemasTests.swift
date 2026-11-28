import XCTest
@testable import HarnessCore

final class ToolSchemasTests: XCTestCase {
    func testServedSchemasHaveNoHardBoundsButSayThem() throws {
        let tool = ToolCatalog.tool("search", "Search.", ["limit": ["type": "integer", "minimum": 1, "maximum": 50, "description": "How many."], "ids": ["type": "array", "maxItems": 3, "items": ["type": "object", "properties": ["n": ["type": "integer", "maximum": 9]]]]], required: [])
        let relaxed = ToolSchemas.relaxed(tool)
        let properties = try XCTUnwrap((relaxed["inputSchema"] as? [String: Any])?["properties"] as? [String: [String: Any]])
        XCTAssertNil(properties["limit"]?["maximum"])
        XCTAssertNil(properties["limit"]?["minimum"])
        XCTAssertEqual(properties["limit"]?["description"] as? String, "How many. (1 to 50)")
        XCTAssertNil(properties["ids"]?["maxItems"])
        XCTAssertEqual(properties["ids"]?["description"] as? String, "At most 3.")
        XCTAssertNil(((properties["ids"]?["items"] as? [String: Any])?["properties"] as? [String: [String: Any]])?["n"]?["maximum"])
        let served = try XCTUnwrap(ToolCatalog.service("telegram")?.json["tools"] as? [[String: Any]])
        let text = String(data: try JSONSerialization.data(withJSONObject: served), encoding: .utf8) ?? ""
        XCTAssertFalse(text.contains("\"maximum\""))
    }

    func testUnreadChatsTakesTrueForMessagesAndBatchTakesTheUsualAliases() throws {
        let served = try XCTUnwrap(ToolCatalog.service("telegram")?.json["tools"] as? [[String: Any]])
        let unread = try XCTUnwrap(served.first { $0["name"] as? String == "unread_chats" })
        let messages = try XCTUnwrap(((unread["inputSchema"] as? [String: Any])?["properties"] as? [String: [String: Any]])?["messages"])
        XCTAssertEqual(messages["type"] as? [String], ["integer", "boolean"], "Hermes rejects messages: true before the call otherwise, and the model has to try again")
        let batch = try XCTUnwrap(served.first { $0["name"] as? String == "batch" })
        let items = try XCTUnwrap((((batch["inputSchema"] as? [String: Any])?["properties"] as? [String: [String: Any]])?["calls"])?["items"] as? [String: Any])
        XCTAssertNil(items["required"])
        let service = try XCTUnwrap(ToolCatalog.service("telegram"))
        let fit = { (tool: String, body: [String: Any]) throws -> [String: Any] in
            try XCTUnwrap(JSONSerialization.jsonObject(with: ToolSchemas.fit(try JSONSerialization.data(withJSONObject: body), tool: tool, in: service)) as? [String: Any])
        }
        XCTAssertNil(try fit("unread_chats", ["messages": true, "limit": 5])["messages"], "true means the default number of messages")
        XCTAssertEqual(try fit("unread_chats", ["messages": 3])["messages"] as? Int, 3)
        let calls = try XCTUnwrap(try fit("batch", ["calls": [
            ["tool": "chat_info", "args": ["chat": "@a"]],
            ["name": "mcp__telegram__unread_chats", "arguments": ["messages": true]],
            ["tool": "topic_action", "action": "mark_read", "arguments": ["chat": "@b", "topic": 5]],
            ["action": "mark_read", "arguments": ["chat": "@c"]],
            ["tool": "read_messages", "tool_name": "chat_info", "arguments": ["chat": "@d"]]
        ]])["calls"] as? [[String: Any]])
        XCTAssertEqual(calls[0]["name"] as? String, "chat_info")
        XCTAssertEqual((calls[0]["arguments"] as? [String: Any])?["chat"] as? String, "@a")
        XCTAssertNil(calls[0]["tool"])
        XCTAssertNil((calls[1]["arguments"] as? [String: Any])?["messages"], "a prefixed name is the same action")
        XCTAssertEqual(calls[2]["name"] as? String, "topic_action", "action is an argument of eleven Telegram actions, never a name")
        XCTAssertEqual(calls[2]["action"] as? String, "mark_read")
        XCTAssertNil(calls[3]["name"], "a call that names no action still fails in Telegram instead of running its action argument")
        XCTAssertNil(calls[4]["name"], "two different names are left for Telegram to refuse")
    }

    func testCallsAreClampedToTheRealBounds() throws {
        let service = ToolService(id: "t", instructions: "", unavailable: "", tools: [ToolCatalog.tool("search", "Search.", ["limit": ["type": "integer", "minimum": 1, "maximum": 50], "flag": ["type": "boolean"], "ids": ["type": "array", "maxItems": 2, "items": ["type": "integer", "maximum": 9]]])])
        let body = try JSONSerialization.data(withJSONObject: ["limit": 70, "flag": true, "ids": [1, 20, 3], "q": "x"])
        let fitted = try XCTUnwrap(JSONSerialization.jsonObject(with: ToolSchemas.fit(body, tool: "search", in: service)) as? [String: Any])
        XCTAssertEqual(fitted["limit"] as? Int, 50)
        XCTAssertEqual(fitted["flag"] as? Bool, true)
        XCTAssertEqual(fitted["ids"] as? [Int], [1, 9])
        XCTAssertEqual(fitted["q"] as? String, "x")
        let low = try JSONSerialization.data(withJSONObject: ["limit": 0])
        XCTAssertEqual((try JSONSerialization.jsonObject(with: ToolSchemas.fit(low, tool: "search", in: service)) as? [String: Any])?["limit"] as? Int, 1)
        let fine = try JSONSerialization.data(withJSONObject: ["limit": 5])
        XCTAssertEqual(ToolSchemas.fit(fine, tool: "search", in: service), fine)
    }
}
