import XCTest
@testable import LocalAgent

final class AIAssistantThinkingRunsTests: LocalAgentTestCase {
    private func agent(_ id: Int32, _ agent: Int) -> AIAssistantRecord {
        return AIAssistantRecord(id: id, outgoing: false, text: "", date: 0, agent: agent, agentName: "Agent \(agent)")
    }

    func testConsecutiveThinkingAgentsCollapseIntoTheFirstRecord() {
        let records = [
            AIAssistantRecord(id: 1, outgoing: true, text: "Hi all", date: 0),
            agent(2, 10),
            agent(3, 11),
            agent(4, 12),
        ]
        let runs = AIAssistantHistory.thinkingRuns(records, thinking: { _ in true })
        XCTAssertEqual(runs, AIAssistantThinkingRuns(agents: [2: [10, 11, 12]], hidden: [3, 4]))
    }

    func testALoneThinkingAgentStaysItsOwnRow() {
        let records = [agent(2, 10), agent(3, 11)]
        let runs = AIAssistantHistory.thinkingRuns(records, thinking: { $0.id == 3 })
        XCTAssertEqual(runs, AIAssistantThinkingRuns())
    }

    func testAnAnswerSplitsTheRun() {
        let records = [agent(2, 10), agent(3, 11), agent(4, 12), agent(5, 13)]
        let runs = AIAssistantHistory.thinkingRuns(records, thinking: { $0.id != 4 })
        XCTAssertEqual(runs, AIAssistantThinkingRuns(agents: [2: [10, 11]], hidden: [3]))
    }

    func testTheRemainingAgentsKeepThinkingTogetherWhenTheFirstStartsAnswering() {
        let records = [agent(2, 10), agent(3, 11), agent(4, 12)]
        let runs = AIAssistantHistory.thinkingRuns(records, thinking: { $0.id != 2 })
        XCTAssertEqual(runs, AIAssistantThinkingRuns(agents: [3: [11, 12]], hidden: [4]))
    }

    func testRecordsWithoutAnAgentNeverJoin() {
        let records = [
            AIAssistantRecord(id: 2, outgoing: false, text: "", date: 0),
            agent(3, 10),
            AIAssistantRecord(id: 4, outgoing: false, text: "", date: 0),
            agent(5, 11),
        ]
        let runs = AIAssistantHistory.thinkingRuns(records, thinking: { _ in true })
        XCTAssertEqual(runs, AIAssistantThinkingRuns())
    }

    func testTheSameAgentTwiceIsNamedOnce() {
        let records = [agent(2, 10), agent(3, 10)]
        XCTAssertEqual(AIAssistantHistory.thinkingRuns(records, thinking: { _ in true }), AIAssistantThinkingRuns())
        let mixed = [agent(2, 10), agent(3, 11), agent(4, 10)]
        XCTAssertEqual(AIAssistantHistory.thinkingRuns(mixed, thinking: { _ in true }), AIAssistantThinkingRuns(agents: [2: [10, 11]], hidden: [3, 4]))
    }

    func testTitles() {
        XCTAssertEqual(AIAssistantHistory.thinkingTitle(["Олег"]), "Олег")
        XCTAssertEqual(AIAssistantHistory.thinkingTitle(["Олег", "Настя"]), "Олег and Настя")
        XCTAssertEqual(AIAssistantHistory.thinkingTitle(["A", "B", "C"]), "A, B and C")
        XCTAssertEqual(AIAssistantHistory.thinkingTitle(["A", "B", "C", "D", "E"]), "A, B and 3 more")
    }
}
