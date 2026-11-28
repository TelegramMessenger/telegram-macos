import XCTest
@testable import HarnessCore

final class CustomAgentsTests: XCTestCase {
    func testCreateFindUpdateRemoveAndPersist() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("agents-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let agents = CustomAgents(url: url, journal: Journal(url: nil))
        let translator = try agents.create(name: " Translator\n", instructions: "Translate everything into German.").get()
        XCTAssertEqual(translator.name, "Translator")
        XCTAssertEqual(translator.id, 1)
        XCTAssertThrowsError(try agents.create(name: "translator", instructions: "dup").get())
        XCTAssertThrowsError(try agents.create(name: "Empty", instructions: " ").get())
        let reviewer = try agents.create(name: "Code reviewer", instructions: "Review diffs.").get()

        XCTAssertEqual(agents.find("translator")?.id, translator.id)
        XCTAssertEqual(agents.find("#2")?.id, reviewer.id)
        XCTAssertEqual(agents.find(NSNumber(value: 2))?.id, reviewer.id)
        XCTAssertEqual(agents.find("review")?.id, reviewer.id)
        XCTAssertNil(agents.find("nobody"))

        XCTAssertThrowsError(try agents.update(id: 2, name: "Translator", instructions: nil).get())
        XCTAssertEqual(try agents.update(id: 2, name: nil, instructions: "Review Swift diffs.").get().instructions, "Review Swift diffs.")

        let reloaded = CustomAgents(url: url, journal: Journal(url: nil))
        XCTAssertEqual(reloaded.all.map(\.name), ["Translator", "Code reviewer"])
        XCTAssertTrue(reloaded.remove(id: 1))
        XCTAssertFalse(reloaded.remove(id: 1))
        XCTAssertEqual(CustomAgents(url: url, journal: Journal(url: nil)).all.map(\.id), [2])
    }

    func testAskUsesTheAgentsOwnSessionAndRole() throws {
        let agents = CustomAgents(url: nil, journal: Journal(url: nil))
        let agent = try agents.create(name: "Poet", instructions: "Answer in a haiku.").get()
        XCTAssertThrowsError(try agents.ask(agent, message: "hi", from: nil).get())
        var calls: [(String, String)] = []
        agents.run = { key, prompt in
            calls.append((key, prompt))
            return .success("an old silent pond")
        }
        XCTAssertEqual(try agents.ask(agent, message: "Describe autumn", from: "The user's main assistant").get(), "an old silent pond")
        XCTAssertEqual(calls.first?.0, agent.sessionKey)
        XCTAssertTrue(agent.sessionKey.hasPrefix("custom-agent-\(agent.id)-"))
        XCTAssertTrue(calls.first?.1.contains("Answer in a haiku.") == true)
        XCTAssertTrue(calls.first?.1.contains("The user's main assistant asks you") == true)
        XCTAssertTrue(calls.first?.1.hasSuffix("Describe autumn") == true)
        XCTAssertThrowsError(try agents.ask(agent, message: "  ", from: nil).get())
        var chats: [String] = []
        agents.converse = { chat, _, _, _ in
            chats.append(chat)
            return .success("shared")
        }
        XCTAssertEqual(try agents.ask(agent, message: "What did the user tell you?", from: nil).get(), "shared")
        XCTAssertEqual(chats, [agent.chatKey])
        XCTAssertEqual(calls.count, 1)
    }

    func testAutomationRunsAsItsAgent() throws {
        var prompts: [(String, String)] = []
        let automations = Automations(url: nil, journal: Journal(url: nil), readMessages: { _, _ in .success(("Chat", [])) }, run: { key, prompt in
            prompts.append((key, prompt))
            return .success("Good morning")
        }, deliver: { _ in true })
        automations.dispatch = { $0() }
        let agents = CustomAgents(url: nil, journal: Journal(url: nil))
        let agent = try agents.create(name: "Butler", instructions: "Be formal.").get()
        automations.agents = agents
        let job = try automations.schedule(title: "Greeting", prompt: "Greet the user", at: nil, inMinutes: 0, everyMinutes: nil, reportTo: "42", agent: agent.id).get()
        XCTAssertEqual(job.json["agent"] as? Int, agent.id)
        automations.tick()
        XCTAssertEqual(prompts.count, 1)
        XCTAssertTrue(prompts[0].0.hasPrefix("\(agent.sessionKey)-automation-"))
        XCTAssertTrue(prompts[0].1.contains("Be formal."))

        agents.remove(id: agent.id)
        _ = try automations.schedule(title: "Again", prompt: "Greet", at: nil, inMinutes: 0, everyMinutes: nil, reportTo: "42", agent: agent.id).get()
        automations.tick()
        XCTAssertEqual(prompts.count, 1, "a removed agent's job fails instead of running as the main agent")
    }
}

final class ChatHistorySeedTests: XCTestCase {
    func testSeedKeepsTheNewestTurnsWithinTheLimit() throws {
        XCTAssertNil(AgentLink.seed([]))
        XCTAssertNil(AgentLink.seed([ChatTurn(role: "user", text: "  ")]))
        let seed = try XCTUnwrap(AgentLink.seed([ChatTurn(role: "user", text: "Weather in London?"), ChatTurn(role: "assistant", text: "[widget: weather] 10°"), ChatTurn(role: "user", text: "And Moscow?")]))
        XCTAssertTrue(seed.contains("User: Weather in London?\nYou: [widget: weather] 10°\nUser: And Moscow?"), seed)
        let long = (0 ..< 40).map { ChatTurn(role: $0 % 2 == 0 ? "user" : "assistant", text: "turn \($0) " + String(repeating: "x", count: 1500)) }
        let trimmed = try XCTUnwrap(AgentLink.seed(long))
        XCTAssertLessThan(trimmed.count, AgentLink.historyLimit + 400)
        XCTAssertTrue(trimmed.contains("turn 39"))
        XCTAssertFalse(trimmed.contains("turn 0 "))
        XCTAssertEqual(ChatTurn.list([["role": "user", "text": "a"], ["role": "bot", "text": "b"], ["text": "c"], ["role": "summary", "text": "s"]]), [ChatTurn(role: "user", text: "a"), ChatTurn(role: "assistant", text: "b"), ChatTurn(role: "summary", text: "s")])
    }

    func testSummaryLeadsTheSeedAndSurvivesTrimming() throws {
        let long = [ChatTurn(role: "summary", text: "Goal: ship the weather bot.")] + (0 ..< 40).map { ChatTurn(role: $0 % 2 == 0 ? "user" : "assistant", text: "turn \($0) " + String(repeating: "x", count: 1500)) }
        let seed = try XCTUnwrap(AgentLink.seed(long))
        XCTAssertTrue(seed.contains("Summary of the earlier conversation:\nGoal: ship the weather bot.\nUser: turn") || seed.contains("Summary of the earlier conversation:\nGoal: ship the weather bot.\nYou: turn"), String(seed.prefix(300)))
        XCTAssertTrue(seed.contains("turn 39"))
        XCTAssertNotNil(AgentLink.seed([ChatTurn(role: "summary", text: "only")]))
    }
}
