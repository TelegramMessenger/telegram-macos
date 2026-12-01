import XCTest
@testable import HarnessCore

final class ToolProgressTests: XCTestCase {
    func testAnUpdateKeepsOneShortLineAndDerivesItsFraction() {
        let update = ToolProgressUpdate(text: "first line\n\nEditing Bar.swift  \n", done: 3, total: 4)
        XCTAssertEqual(update.text, "Editing Bar.swift")
        XCTAssertEqual(update.fraction, 0.75)
        XCTAssertEqual(ToolProgressUpdate(text: String(repeating: "a", count: 500)).text.count, ToolProgressUpdate.textLimit)
        XCTAssertEqual(ToolProgressUpdate(text: "x", fraction: 7).fraction, 1)
        XCTAssertNil(ToolProgressUpdate(text: "x", fraction: .nan).fraction)
    }

    func testTheThrottleDropsRepeatsAndBurstsButNotTheLastStep() {
        var throttle = ToolProgressThrottle()
        let a = ToolProgressUpdate(text: "Reading Foo.swift")
        XCTAssertTrue(throttle.allows("t1", a, now: 0))
        XCTAssertFalse(throttle.allows("t1", a, now: 5), "an unchanged line is never sent again")
        XCTAssertTrue(throttle.allows("t1", ToolProgressUpdate(text: "Editing Foo.swift"), now: 5.1))
        XCTAssertFalse(throttle.allows("t1", ToolProgressUpdate(text: "Running swift test"), now: 5.2), "within 0.25 s of the last send")
        XCTAssertTrue(throttle.allows("t1", ToolProgressUpdate(text: "Running swift test"), now: 5.4))
        XCTAssertTrue(throttle.allows("t1", ToolProgressUpdate(text: "Done", fraction: 1), now: 5.45), "a finished bar always goes out")
        XCTAssertTrue(throttle.allows("t2", a, now: 5.45), "steps throttle separately")
        throttle.forget(keeping: ["t2"])
        XCTAssertTrue(throttle.allows("t1", ToolProgressUpdate(text: "Done", fraction: 1), now: 5.46))
    }

    func testProgressGoesToTheRunningCallOfThatToolOnly() {
        let router = ToolIORouter()
        var sent: [[String: Any]] = []
        let route = router.route()
        router.track(["type": "tool", "id": "call-1", "tool": "mcp_macmcp_claude_code", "status": "started"], route: route) { sent.append($0) }
        XCTAssertFalse(router.progress(["render_on_mac"], ToolProgressUpdate(text: "Frame 1"), now: 0), "no render is running")
        XCTAssertTrue(router.progress(ClaudeCodeRunner.progressTools, ToolProgressUpdate(text: "Edited Bar.swift", title: "Claude Code", done: 2), now: 0))
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(sent.first?["type"] as? String, "tool_progress")
        XCTAssertEqual(sent.first?["id"] as? String, "call-1")
        XCTAssertEqual(sent.first?["text"] as? String, "Edited Bar.swift")
        XCTAssertEqual(sent.first?["title"] as? String, "Claude Code")
        XCTAssertEqual((sent.first?["done"] as? NSNumber)?.intValue, 2)
        let other = router.route()
        router.track(["type": "tool", "id": "call-2", "tool": "mcp_macmcp_claude_code", "status": "started"], route: other) { sent.append($0) }
        XCTAssertFalse(router.progress(ClaudeCodeRunner.progressTools, ToolProgressUpdate(text: "Ran swift test"), now: 1), "two turns run the same tool, so nobody gets a guess")
        router.end(route: other)
        XCTAssertTrue(router.progress(ClaudeCodeRunner.progressTools, ToolProgressUpdate(text: "Ran swift test"), now: 1))
        XCTAssertEqual(sent.count, 2)
    }

    func testMCPProgressNotificationsAndLogMessagesBecomeUpdates() {
        let parsed = MCPProgress.parse(["jsonrpc": "2.0", "method": "notifications/progress", "params": ["progressToken": "tok", "progress": 30, "total": 120, "message": "Exporting scene"]])
        XCTAssertEqual(parsed?.token, "tok")
        XCTAssertEqual(parsed?.update.text, "Exporting scene")
        XCTAssertEqual(parsed?.update.fraction, 0.25)
        let bare = MCPProgress.parse(["method": "notifications/progress", "params": ["progressToken": 7, "progress": 3]])
        XCTAssertEqual(bare?.token, "7")
        XCTAssertEqual(bare?.update.text, "3")
        XCTAssertNil(bare?.update.fraction)
        XCTAssertNil(MCPProgress.parse(["method": "notifications/message", "params": ["data": "x"]]))
        XCTAssertEqual(MCPProgress.logText(["method": "notifications/message", "params": ["level": "info", "data": "Opening Blender"]]), "Opening Blender")
        XCTAssertEqual(MCPProgress.logText(["method": "notifications/message", "params": ["level": "info", "data": ["message": "Saving"]]]), "Saving")
        XCTAssertNil(MCPProgress.logText(["method": "notifications/message", "params": ["level": "debug", "data": "noise"]]))
        XCTAssertEqual(MCPProgress.humanize("export_scene"), "Export scene")
    }

    func testProgressScopeIsPerThreadAndRestored() {
        XCTAssertNil(MCPProgress.current)
        var seen: [String] = []
        MCPProgress.with({ seen.append($0.text) }) {
            MCPProgress.current?(ToolProgressUpdate(text: "inside"))
        }
        XCTAssertNil(MCPProgress.current)
        XCTAssertEqual(seen, ["inside"])
    }

    func testClaudeCodeSnippetsAndBlenderLogs() {
        XCTAssertEqual(ClaudeCodeRunner.snippet([["type": "text", "text": "Let me look at\nthe failing test."]]), "Let me look at the failing test.")
        XCTAssertNil(ClaudeCodeRunner.snippet([["type": "tool_use", "name": "Read"]]))
        let cycles = "Fra:12 Mem:120.5M (Peak 130M) | Time:00:01.23 | Remaining:00:05.67 | Scene, ViewLayer | Sample 34/128\n"
        let update = MacRenderer.progress(fromLog: "Blender 4.2\n" + cycles)
        XCTAssertEqual(update?.text, "Frame 12 · sample 34 of 128")
        XCTAssertEqual(update?.done, 34)
        XCTAssertEqual(update?.total, 128)
        XCTAssertEqual(MacRenderer.progress(fromLog: "Rendering 8 / 64 samples")?.fraction, 0.125)
        XCTAssertNil(MacRenderer.progress(fromLog: "Read blend: scene.blend"))
    }

    func testRepeatedProgressOfOneStepIsStoredOnce() {
        let turns = LiveTurns()
        let turn = turns.begin(chat: "42", key: "42", clientTurn: nil, stream: nil)
        turn.emit(["progress": ["type": "tool", "id": "t1", "tool": "mcp_macmcp_claude_code", "status": "started"]])
        for index in 0 ..< 50 {
            turn.emit(["progress": ["type": "tool_progress", "id": "t1", "text": "step \(index)"]])
        }
        turn.emit(["progress": ["type": "tool_progress", "id": "t2", "text": "other"]])
        turn.emit(["progress": ["type": "tool_progress", "id": "t1", "text": "last"]])
        XCTAssertEqual(turn.storedEvents.count, 4)
        XCTAssertEqual((turn.storedEvents[1]["progress"] as? [String: Any])?["text"] as? String, "step 49")
    }
}
