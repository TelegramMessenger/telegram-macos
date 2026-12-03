import XCTest
@testable import LocalAgent

final class AIAssistantActivityRunsTests: LocalAgentTestCase {
    private func item(_ id: Int32, _ mergeable: Bool, invisible: Bool = false) -> AIAssistantActivityRuns.Item {
        return AIAssistantActivityRuns.Item(id: id, mergeable: mergeable, invisible: invisible)
    }

    private func json(_ data: String?) -> [String: Any] {
        return (try? JSONSerialization.jsonObject(with: Data((data ?? "{}").utf8))) as? [String: Any] ?? [:]
    }

    func testAdjacentCardsMergeAndMessagesSeparateThem() {
        let groups = AIAssistantActivityRuns.groups([item(1, false), item(2, true), item(3, true), item(4, false), item(5, true), item(6, true), item(7, true), item(8, false), item(9, true)])
        XCTAssertEqual(groups, [2: [2, 3], 5: [5, 6, 7]])
        XCTAssertEqual(AIAssistantActivityRuns.anchors(groups), [2: 2, 3: 2, 5: 5, 6: 5, 7: 5])
    }

    func testInvisibleRecordsDoNotSplitARun() {
        let groups = AIAssistantActivityRuns.groups([item(1, true), item(2, false, invisible: true), item(3, true)])
        XCTAssertEqual(groups, [1: [1, 3]])
    }

    func testAppendingACardKeepsTheAnchor() {
        let before = AIAssistantActivityRuns.groups([item(10, false), item(11, true), item(12, true)])
        let after = AIAssistantActivityRuns.groups([item(10, false), item(11, true), item(12, true), item(13, true)])
        XCTAssertEqual(before.keys.sorted(), [11])
        XCTAssertEqual(after[11], [11, 12, 13])
    }

    func testRunningMemberWinsAndStepsKeepTheirOrder() {
        let first = #"{"v":1,"state":"done","start":100,"end":133,"total":2,"done":2,"steps":[{"e":"💬","t":"Read chat","s":1,"a":100,"b":110},{"e":"✍️","t":"Draft","s":1,"a":110,"b":133}]}"#
        let second = #"{"v":1,"state":"running","start":140,"total":8,"done":5,"ti":"Crossroad: fix","task":7,"note":"Building","steps":[{"e":"🖥","t":"Claude Code","s":0,"a":150,"p":"Editing Bar.swift"}]}"#
        let merged = json(AIAssistantActivityRuns.merge([first, second]))
        XCTAssertEqual(merged["state"] as? String, "running")
        XCTAssertEqual(merged["start"] as? Int, 100)
        XCTAssertNil(merged["end"])
        XCTAssertEqual(merged["total"] as? Int, 10)
        XCTAssertEqual(merged["done"] as? Int, 7)
        XCTAssertEqual(merged["ti"] as? String, "Crossroad: fix")
        XCTAssertEqual(merged["task"] as? Int, 7)
        XCTAssertEqual(merged["note"] as? String, "Building")
        let steps = merged["steps"] as? [[String: Any]] ?? []
        XCTAssertEqual(steps.map { $0["t"] as? String }, ["Read chat", "Draft", "Claude Code"])
        XCTAssertEqual(steps[0][AIAssistantActivityRuns.groupKey] as? String, "Done")
        XCTAssertNil(steps[1][AIAssistantActivityRuns.groupKey])
        XCTAssertEqual(steps[2][AIAssistantActivityRuns.groupKey] as? String, "Crossroad: fix")
    }

    func testFinishedRunTakesTheLatestStateAndTheWholeSpan() {
        let first = #"{"v":1,"state":"done","start":100,"end":133,"total":2,"steps":[{"t":"A","s":1,"a":100}]}"#
        let second = #"{"v":1,"state":"stopped","start":140,"end":166,"total":1,"continue":42,"steps":[{"t":"B","s":1,"a":140}]}"#
        let merged = json(AIAssistantActivityRuns.merge([first, second]))
        XCTAssertEqual(merged["state"] as? String, "stopped")
        XCTAssertEqual(merged["start"] as? Int, 100)
        XCTAssertEqual(merged["end"] as? Int, 166)
        XCTAssertEqual(merged["total"] as? Int, 3)
        XCTAssertEqual(merged["continue"] as? Int, 42)
    }

    func testLiveAndTaskMembers() {
        let done = #"{"state":"done","task":3}"#
        let running = #"{"state":"running"}"#
        let later = #"{"state":"done"}"#
        XCTAssertEqual(AIAssistantActivityRuns.liveMember([(1, done), (2, running), (3, later)]), 2)
        XCTAssertEqual(AIAssistantActivityRuns.liveMember([(1, done), (3, later)]), 3)
        XCTAssertEqual(AIAssistantActivityRuns.taskMember([(1, done), (2, running), (3, later)]), 1)
    }

    func testASingleCardPassesThrough() {
        let only = #"{"state":"done","steps":[]}"#
        XCTAssertEqual(AIAssistantActivityRuns.merge([only]), only)
        XCTAssertNil(AIAssistantActivityRuns.merge([]))
    }
}
