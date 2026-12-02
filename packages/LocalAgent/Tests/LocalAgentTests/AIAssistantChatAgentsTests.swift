import XCTest
@testable import LocalAgent

final class AIAssistantChatAgentsTests: LocalAgentTestCase {
    private let team = [AIAssistantChatAgents.Named(id: 1, name: "Олег"), AIAssistantChatAgents.Named(id: 2, name: "Настя"), AIAssistantChatAgents.Named(id: 3, name: "Max Power")]

    private func hook(_ id: Int, agent: Int?, chats: [Int64]?, paused: Bool = false) -> LocalAgentHook {
        return LocalAgentHook(id: id, event: "message_received", title: "Hook \(id)", instructions: "", chats: chats, paused: paused, runs: 0, agent: agent)
    }

    func testAgentsTiedToAChatAreUnpausedHooksWithAnAgentListingIt() {
        let hooks = [
            hook(1, agent: 2, chats: [10, 20]),
            hook(2, agent: nil, chats: [10]),
            hook(3, agent: 1, chats: [10]),
            hook(4, agent: 2, chats: [10]),
            hook(5, agent: 3, chats: [10], paused: true),
            hook(6, agent: 4, chats: nil),
            hook(7, agent: 5, chats: [30])
        ]
        XCTAssertEqual(AIAssistantChatAgents.agents(in: 10, hooks: hooks), [2, 1])
        XCTAssertEqual(AIAssistantChatAgents.agents(in: 20, hooks: hooks), [2])
        XCTAssertEqual(AIAssistantChatAgents.agents(in: 99, hooks: hooks), [])
    }

    func testRemovingAnAgentDropsTheChatOrTheWholeHook() {
        let hooks = [hook(1, agent: 2, chats: [10, 20]), hook(4, agent: 2, chats: [10]), hook(5, agent: 2, chats: [10], paused: true), hook(6, agent: 1, chats: [10])]
        XCTAssertEqual(AIAssistantChatAgents.removal(of: 2, from: 10, hooks: hooks), [.update(hook: 1, chats: [20]), .remove(hook: 4), .remove(hook: 5)])
        XCTAssertEqual(AIAssistantChatAgents.removal(of: 2, from: 99, hooks: hooks), [])
    }

    func testAMessageAddressedToATiedAgentGoesToIt() {
        XCTAssertEqual(AIAssistantChatAgents.addressed("Олег, что нового?", agents: team)?.agent, 1)
        XCTAssertEqual(AIAssistantChatAgents.addressed("Олег, что нового?", agents: team)?.text, "что нового?")
        XCTAssertEqual(AIAssistantChatAgents.addressed("олег что нового", agents: team)?.agent, 1)
        XCTAssertEqual(AIAssistantChatAgents.addressed("@Настя посмотри", agents: team)?.agent, 2)
        XCTAssertEqual(AIAssistantChatAgents.addressed("а ты что думаешь, @Настя?", agents: team)?.agent, 2)
        XCTAssertEqual(AIAssistantChatAgents.addressed("max power: summarize", agents: team)?.agent, 3)
        XCTAssertEqual(AIAssistantChatAgents.addressed("@MaxPower summarize", agents: team)?.agent, 3)
        XCTAssertEqual(AIAssistantChatAgents.addressed("Олег", agents: team)?.text, "Олег")
        XCTAssertNil(AIAssistantChatAgents.addressed("Олеги тут были?", agents: team))
        XCTAssertNil(AIAssistantChatAgents.addressed("what did Oleg say", agents: team))
        XCTAssertNil(AIAssistantChatAgents.addressed("Hello", agents: []))
    }

    func testKickCommandsNameTheAgent() {
        XCTAssertEqual(AIAssistantChatAgents.kickTarget("/kick Олег"), "Олег")
        XCTAssertEqual(AIAssistantChatAgents.kickTarget("kick @Настя"), "Настя")
        XCTAssertEqual(AIAssistantChatAgents.kickTarget("Remove Max Power from this chat"), "Max Power")
        XCTAssertEqual(AIAssistantChatAgents.kickTarget("выгони Олега из чата"), "Олега")
        XCTAssertEqual(AIAssistantChatAgents.kickTarget("убери Настю"), "Настю")
        XCTAssertEqual(AIAssistantChatAgents.kickTarget("удали Олега из этого чата"), "Олега")
        XCTAssertNil(AIAssistantChatAgents.kickTarget("kick"))
        XCTAssertNil(AIAssistantChatAgents.kickTarget("please kick Oleg"))
        XCTAssertNil(AIAssistantChatAgents.kickTarget("Олег, убери это"))
    }

    func testKickNamesMatchIncludingRussianCases() {
        XCTAssertEqual(AIAssistantChatAgents.match("Олега", agents: team), 1)
        XCTAssertEqual(AIAssistantChatAgents.match("олег", agents: team), 1)
        XCTAssertEqual(AIAssistantChatAgents.match("Настю", agents: team), 2)
        XCTAssertEqual(AIAssistantChatAgents.match("Насте", agents: team), 2)
        XCTAssertEqual(AIAssistantChatAgents.match("max power", agents: team), 3)
        XCTAssertNil(AIAssistantChatAgents.match("Ольга", agents: team))
        XCTAssertNil(AIAssistantChatAgents.match("Ma", agents: team))
        XCTAssertNil(AIAssistantChatAgents.match("Ann", agents: [AIAssistantChatAgents.Named(id: 1, name: "Anna"), AIAssistantChatAgents.Named(id: 2, name: "Anne")]))
    }
}
