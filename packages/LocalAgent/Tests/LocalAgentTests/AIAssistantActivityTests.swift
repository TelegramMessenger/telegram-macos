import XCTest
@testable import LocalAgent

final class AIAssistantActivityTests: LocalAgentTestCase {
    private func decode(_ activity: AIAssistantActivity) throws -> [String: Any] {
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(activity.data.utf8)) as? [String: Any])
    }

    func testStepsFollowToolProgress() throws {
        let activity = AIAssistantActivity(started: 100)
        XCTAssertTrue(activity.isEmpty)
        XCTAssertFalse(activity.apply(["type": "status", "text": "thinking"], now: 101))
        XCTAssertTrue(activity.apply(["type": "tool", "id": "a", "tool": "web_search", "label": "RTX 5090 price history", "status": "running"], now: 102))
        XCTAssertTrue(activity.apply(["type": "tool", "id": "b", "tool": "mcp_telegram_search_posts", "status": "running"], now: 103))
        XCTAssertTrue(activity.apply(["type": "tool", "id": "a", "status": "completed"], now: 110))
        XCTAssertFalse(activity.apply(["type": "tool", "id": "a", "status": "completed"], now: 111))
        var object = try decode(activity)
        XCTAssertEqual(object["state"] as? String, "running")
        XCTAssertEqual(object["total"] as? Int, 2)
        XCTAssertEqual(object["done"] as? Int, 1)
        let steps = try XCTUnwrap(object["steps"] as? [[String: Any]])
        XCTAssertEqual(steps.map { $0["t"] as? String }, ["Web search", "Telegram · Search posts"])
        XCTAssertEqual(steps[0]["d"] as? String, "RTX 5090 price history")
        XCTAssertEqual(steps[0]["b"] as? Int, 110)
        XCTAssertNil(steps[1]["b"])
        activity.finish(.done, now: 120)
        object = try decode(activity)
        XCTAssertEqual(object["state"] as? String, "done")
        XCTAssertEqual(object["end"] as? Int, 120)
        XCTAssertEqual(object["done"] as? Int, 2)
    }

    func testAToolCallShowsItsLatestProgress() throws {
        let activity = AIAssistantActivity(started: 100)
        activity.apply(["type": "tool", "id": "c", "tool": "mcp_macmcp_claude_code", "label": "Macmcp claude code", "status": "running"], now: 101)
        XCTAssertEqual(activity.headline, "Claude Code…")
        XCTAssertTrue(activity.apply(["type": "tool_progress", "id": "c", "text": "Read Foo.swift", "title": "Claude Code"], now: 102))
        XCTAssertTrue(activity.apply(["type": "tool_progress", "id": "c", "text": "Edited Bar.swift", "fraction": 0.4], now: 103))
        XCTAssertFalse(activity.apply(["type": "tool_progress", "id": "c", "text": "Edited Bar.swift", "fraction": 0.4], now: 104), "nothing changed")
        XCTAssertFalse(activity.apply(["type": "tool_progress", "id": "missing", "text": "x"], now: 104))
        XCTAssertEqual(activity.headline, "Claude Code · Edited Bar.swift")
        var steps = try XCTUnwrap(try decode(activity)["steps"] as? [[String: Any]])
        XCTAssertEqual(steps[0]["t"] as? String, "Claude Code")
        XCTAssertNil(steps[0]["d"], "the tool's own name isn't repeated as its detail")
        XCTAssertEqual(steps[0]["p"] as? String, "Edited Bar.swift")
        XCTAssertEqual(steps[0]["f"] as? Double, 0.4)
        activity.apply(["type": "tool", "id": "c", "status": "completed"], now: 110)
        XCTAssertFalse(activity.apply(["type": "tool_progress", "id": "c", "text": "late"], now: 111), "a finished step keeps its last state")
        steps = try XCTUnwrap(try decode(activity)["steps"] as? [[String: Any]])
        XCTAssertNil(steps[0]["p"], "a finished step shows no progress line")
        XCTAssertNil(steps[0]["f"])
    }

    func testMacToolsHaveReadableTitles() {
        XCTAssertEqual(AIAssistantActivity.describe(tool: "mcp_macmcp_claude_code").1, "Claude Code")
        XCTAssertEqual(AIAssistantActivity.describe(tool: "mcp__macmcp__claude_code_status").1, "Claude Code")
        XCTAssertEqual(AIAssistantActivity.describe(tool: "mcp_macmcp_render_on_mac").1, "Render on Mac")
        XCTAssertEqual(AIAssistantActivity.describe(tool: "mcp_macmcp_call_mac_tool").1, "Mac app")
        XCTAssertEqual(AIAssistantActivity.describe(tool: "mcp_macmcp_something_new").1, "Mac · Something new")
        XCTAssertEqual(AIAssistantActivity.describe(tool: "mcp_harness_add_mac_server").1, "Dictator · Add mac server")
    }

    func testDataStaysUnderTheChatDataLimit() {
        let activity = AIAssistantActivity(started: 0)
        for index in 0 ..< 40 {
            activity.apply(["type": "tool", "id": "\(index)", "tool": "terminal", "label": String(repeating: "curl -s https://example.com/very/long/path ", count: 4), "status": "running"], now: TimeInterval(index))
        }
        XCTAssertLessThanOrEqual(activity.data.utf8.count, AIAssistantActivity.maxDataBytes)
        XCTAssertTrue(activity.data.contains("\"total\":40"))
    }

    func testToolNamesAreReadable() {
        XCTAssertEqual(AIAssistantActivity.describe(tool: "terminal").1, "Terminal")
        XCTAssertEqual(AIAssistantActivity.describe(tool: "mcp_widgets_send_widget").1, "Sending widget")
        XCTAssertEqual(AIAssistantActivity.describe(tool: "mcp__mac__create_reminder").1, "Mac · Create reminder")
        XCTAssertEqual(AIAssistantActivity.describe(tool: "mcp__phone__call").0, "📞")
        XCTAssertEqual(AIAssistantActivity.describe(tool: "mcp__phone__call").1, "Calling")
        XCTAssertEqual(AIAssistantActivity.describe(tool: "mcp__phone__transcript").1, "Phone · Transcript")
        XCTAssertEqual(AIAssistantActivity.describe(tool: "browser_navigate").1, "Browser · Navigate")
        XCTAssertEqual(AIAssistantActivity.describe(tool: "some_new_tool").1, "Some new tool")
    }

    func testBackgroundTaskCardCarriesItsTitleAndTask() throws {
        let activity = AIAssistantActivity(started: 100, title: "Красивый студийный рендер мухи", task: 7)
        activity.apply(["type": "tool", "id": "a", "tool": "terminal", "status": "running"], now: 101)
        activity.finish(.stopped, now: 130)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(activity.data.utf8)) as? [String: Any])
        XCTAssertEqual(object["ti"] as? String, "Красивый студийный рендер мухи")
        XCTAssertEqual(object["task"] as? Int, 7)
        XCTAssertEqual(object["state"] as? String, "stopped")
        XCTAssertEqual(object["end"] as? Int, 130)
    }
}

final class LocalAgentTaskDetailTests: LocalAgentTestCase {
    func testDetailDecodesTheTranscriptWithReadableSteps() throws {
        let object: [String: Any] = [
            "id": 4, "title": "3D capybara", "status": "finished", "seconds": 192, "chat": "42", "result": "Sent capybara.usdz.",
            "started": "2026-10-28T12:00:00Z", "ended": 1_793_102_592, "attempts": 2, "prompt": "make a 3D capybara",
            "transcript": [
                ["kind": "text", "text": " I'll model it in Blender. ", "started": 1_793_102_400, "ended": 1_793_102_401],
                ["kind": "tool", "tool": "terminal", "text": "blender -b capybara.py", "started": 1_793_102_402, "ended": 1_793_102_460],
                ["kind": "tool", "tool": "mcp__telegram__send_file", "emoji": "📎", "text": "send_file", "started": 1_793_102_470],
                ["kind": "status", "text": "Compressing context", "started": 1_793_102_480, "ended": 1_793_102_480],
                ["kind": "bogus", "started": 1],
            ],
        ]
        let detail = try XCTUnwrap(LocalAgentTaskDetail(object))
        XCTAssertEqual(detail.task.id, 4)
        XCTAssertEqual(detail.task.result, "Sent capybara.usdz.")
        XCTAssertEqual(detail.prompt, "make a 3D capybara")
        XCTAssertEqual(detail.attempts, 2)
        XCTAssertEqual(detail.ended?.timeIntervalSince1970, 1_793_102_592)
        XCTAssertEqual(detail.transcript.map(\.kind), [.text, .tool, .tool, .status])
        XCTAssertEqual(detail.steps, 2)
        XCTAssertEqual(detail.transcript[0].text, "I'll model it in Blender.")
        XCTAssertEqual(detail.transcript[1].title, "Terminal")
        XCTAssertEqual(detail.transcript[1].emoji, "⌨️")
        XCTAssertEqual(detail.transcript[1].seconds, 58)
        XCTAssertEqual(detail.transcript[2].title, "Telegram · Send file")
        XCTAssertEqual(detail.transcript[2].emoji, "📎")
        XCTAssertEqual(detail.transcript[2].text, "send_file")
        XCTAssertNil(detail.transcript[2].seconds)
        XCTAssertEqual(detail.transcript[3].title, "Compressing context")
        XCTAssertNil(LocalAgentTaskDetail(["id": 1]))
    }
}

final class AIAssistantToolIOTests: LocalAgentTestCase {
    func testToolInputAndOutputAttachToTheirStepByKey() throws {
        let activity = AIAssistantActivity(started: 1000)
        activity.apply(["type": "tool", "id": "call_1", "tool": "terminal", "status": "running"], now: 1001)
        activity.apply(["type": "tool", "id": "call_1", "status": "completed"], now: 1003)
        let io = try XCTUnwrap(activity.details(["type": "tool_io", "id": "call_1", "input": "{\n  \"command\" : \"uname -sr\"\n}", "output": "Linux 6.12"]))
        XCTAssertEqual(io.key, AIAssistantActivity.key(started: 1001, title: "Terminal"))
        XCTAssertEqual(io.input, "{\n  \"command\" : \"uname -sr\"\n}")
        XCTAssertEqual(io.output, "Linux 6.12")
        XCTAssertNil(activity.details(["type": "tool_io", "id": "unknown", "input": "x"]), "IO for a step we never saw is dropped")
        XCTAssertNil(activity.details(["type": "tool", "id": "call_1"]))
        let data = try XCTUnwrap(activity.data.data(using: .utf8))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let step = try XCTUnwrap((object["steps"] as? [[String: Any]])?.first)
        XCTAssertEqual(AIAssistantActivity.key(started: TimeInterval(step["a"] as? Int ?? 0), title: step["t"] as? String ?? ""), io.key, "the widget rebuilds the same key from its compact data")
        XCTAssertLessThanOrEqual(activity.data.utf8.count, AIAssistantActivity.maxDataBytes, "IO never bloats the widget payload")
    }

    func testToolInputAndOutputAreSavedWithTheWidgetAndSurviveARestart() throws {
        let activity = AIAssistantActivity(started: 1000)
        activity.apply(["type": "tool", "id": "call_1", "tool": "terminal", "status": "running"], now: 1001)
        activity.apply(["type": "tool", "id": "call_1", "status": "completed"], now: 1003)
        let io = try XCTUnwrap(activity.details(["type": "tool_io", "id": "call_1", "input": "{\n  \"command\" : \"uname -sr\"\n}", "output": String(repeating: "x", count: 9000)]))
        activity.finish(.done, now: 1004)
        var widget = AIAssistantRecord.Widget(html: "activity", width: 0, height: 0, data: activity.data)
        widget.io = AIAssistantActivity.storedIO(activity.data, existing: nil, details: [io.key: (io.input, io.output), "999|Gone": ("a", "b")])
        XCTAssertLessThanOrEqual(activity.data.utf8.count, AIAssistantActivity.maxDataBytes, "IO stays out of the widget payload")

        let restored = try JSONDecoder().decode(AIAssistantRecord.Widget.self, from: JSONEncoder().encode(widget))
        let details = AIAssistantActivity.details(stored: restored.io)
        XCTAssertEqual(details.count, 1, "IO for steps the widget no longer shows is dropped")
        XCTAssertEqual(details[io.key]?.input, "{\n  \"command\" : \"uname -sr\"\n}")
        XCTAssertEqual(details[io.key]?.output.count, AIAssistantActivity.storedOutputLimit + 2, "long output is clipped with an ellipsis")
        XCTAssertTrue(details[io.key]?.output.hasSuffix("\n…") == true)

        let kept = AIAssistantActivity.storedIO(activity.data, existing: restored.io, details: [:])
        XCTAssertEqual(kept, restored.io, "later updates without new IO keep what was saved")

        let old = try JSONDecoder().decode(AIAssistantRecord.Widget.self, from: Data(#"{"html":"activity","width":0,"height":0,"data":"{}"}"#.utf8))
        XCTAssertNil(old.io, "widgets saved before this change still load")
        XCTAssertTrue(AIAssistantActivity.details(stored: old.io).isEmpty)
    }
}
