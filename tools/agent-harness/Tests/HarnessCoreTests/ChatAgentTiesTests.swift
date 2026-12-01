import XCTest
@testable import HarnessCore

final class ChatAgentTiesTests: XCTestCase {
    private func call(_ handler: TaskToolHandler, _ tool: String, _ body: [String: Any]) -> [String: Any] {
        return handler.call(tool, body: try! JSONSerialization.data(withJSONObject: body)).body
    }

    private func result(_ reply: [String: Any]) -> [String: Any] {
        return reply["result"] as? [String: Any] ?? [:]
    }

    private func setUp(account: String = "777") throws -> (CustomAgents, AppHooks, TaskToolHandler, CustomAgent) {
        let agents = CustomAgents(url: nil, journal: Journal(url: nil))
        let oleg = try agents.create(name: "Oleg", instructions: "Release notes.").get()
        let hooks = AppHooks(url: nil, journal: Journal(url: nil))
        let handler = TaskToolHandler(tasks: nil, automations: nil, agents: agents, appHooks: hooks, account: { _ in account }, callingSession: { _ in account })
        return (agents, hooks, handler, oleg)
    }

    func testAnAgentInAChatReportsIntoThatChatsOwnConversation() {
        var tie = AppHook(id: 1, event: .mentionReceived, title: AppHooks.chatAgentTitle, instructions: AppHooks.chatAgentInstructions, agent: 11, chats: ["12568002889"], paused: false, runs: 0, lastRun: nil, created: Date())
        let params = AppHooks.reportParams(hook: tie, reportTo: "438078-19", text: "🔔 Test")
        XCTAssertEqual(params["chat"] as? String, "438078-19", "the conversation it was added from stays the fallback")
        XCTAssertEqual(params["about"] as? String, "12568002889", "Telegram delivers it into the group's own AI chat when there is one")
        tie.chats = ["1", "2"]
        XCTAssertNil(AppHooks.reportParams(hook: tie, reportTo: "438078-19", text: "x")["about"], "a tie covering several chats has no single home")
        let custom = AppHook(id: 3, event: .messageReceived, title: "Bugs", instructions: "Report bugs", agent: 11, chats: ["12568002889"], paused: false, runs: 0, lastRun: nil, created: Date())
        XCTAssertNil(AppHooks.reportParams(hook: custom, reportTo: "438078-5", text: "x")["about"], "a hook the user pointed somewhere keeps reporting there")
    }

    func testAddingAnAgentTiesItToTheChatWithAMentionHook() throws {
        let (_, hooks, handler, oleg) = try setUp()
        let reply = call(handler, "add_agent_to_chat", ["agent": "oleg", "chat": "-1001234"])
        XCTAssertEqual(reply["ok"] as? Bool, true)
        XCTAssertEqual(result(reply)["added"] as? Bool, true)
        let hook = try XCTUnwrap(hooks.all.first)
        XCTAssertEqual(hook.event, .mentionReceived, "a tie only runs on mentions and replies, not on every message")
        XCTAssertEqual(hook.agent, oleg.id)
        XCTAssertEqual(hook.chats, ["-1001234"])
        XCTAssertEqual(hook.reportTo, "777")
        XCTAssertTrue(hooks.isInChat(oleg.id, chat: "-1001234"))
        XCTAssertTrue((result(reply)["message"] as? String)?.contains("Oleg, …") == true)
    }

    func testAddingTwiceChangesNothingAndASecondChatJoinsTheSameHook() throws {
        let (_, hooks, handler, oleg) = try setUp()
        _ = call(handler, "add_agent_to_chat", ["agent": "Oleg", "chat": "42"])
        let again = call(handler, "add_agent_to_chat", ["agent": "Oleg", "chat": 42])
        XCTAssertEqual(again["ok"] as? Bool, true)
        XCTAssertEqual(result(again)["added"] as? Bool, false)
        XCTAssertEqual(hooks.all.count, 1)
        _ = call(handler, "add_agent_to_chat", ["agent": "\(oleg.id)", "chat": "43"])
        XCTAssertEqual(hooks.all.count, 1)
        XCTAssertEqual(hooks.all.first?.chats, ["42", "43"])
    }

    func testAChatAddedFromAnotherConversationReportsThereEvenAfterTheFirstChatIsRemoved() throws {
        let (_, hooks, _, oleg) = try setUp()
        _ = try hooks.addToChat(agent: oleg.id, chat: "42", reportTo: "777-19").get()
        _ = try hooks.addToChat(agent: oleg.id, chat: "43", reportTo: "777-21").get()
        XCTAssertEqual(hooks.all.count, 2)
        XCTAssertEqual(hooks.chatAgentHooks(oleg.id, in: "43").map(\.reportTo), ["777-21"])
        _ = try hooks.addToChat(agent: oleg.id, chat: "44", reportTo: "777-21").get()
        XCTAssertEqual(hooks.all.count, 2, "chats added from one conversation still share one hook")
        XCTAssertEqual(hooks.removeFromChat(agent: oleg.id, chat: "42", account: "777-19"), 1)
        hooks.coalesce = 0.05
        var delivered: [[String: Any]] = []
        let ran = expectation(description: "ran")
        hooks.run = { _, _ in
            ran.fulfill()
            return .success("Someone in 43 needs you.")
        }
        hooks.deliver = { params in
            delivered.append(params)
            return true
        }
        XCTAssertEqual(hooks.receive(.mentionReceived, chat: "43", kind: "group", title: "Test", message: ["id": 1, "from": "Ann", "text": "@me look"]), 1)
        wait(for: [ran], timeout: 2)
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertEqual(delivered.map { $0["chat"] as? String }, ["777-21"])
    }

    func testAddingAChatAgainFromItsOwnConversationMovesItsReportsThere() throws {
        let (_, hooks, _, oleg) = try setUp()
        _ = try hooks.addToChat(agent: oleg.id, chat: "42", reportTo: "777-19").get()
        let shared = try hooks.update(id: XCTUnwrap(hooks.all.first).id, chats: .some(["42", "43"])).get()
        XCTAssertEqual(shared.reportTo, "777-19")
        let moved = try hooks.addToChat(agent: oleg.id, chat: "43", reportTo: "777-21").get()
        XCTAssertTrue(moved.added)
        XCTAssertEqual(hooks.chatAgentHooks(oleg.id, in: "43").map(\.reportTo), ["777-21"])
        XCTAssertEqual(hooks.chatAgentHooks(oleg.id, in: "42").map(\.reportTo), ["777-19"])
        let again = try hooks.addToChat(agent: oleg.id, chat: "43", reportTo: "777-21").get()
        XCTAssertFalse(again.added)
        _ = try hooks.addToChat(agent: oleg.id, chat: "42", reportTo: "777-21").get()
        XCTAssertEqual(hooks.all.count, 1, "the hook left without chats is deleted")
        XCTAssertEqual(hooks.all.first?.chats, ["43", "42"])
        let unknown = try hooks.addToChat(agent: oleg.id, chat: "42", reportTo: nil).get()
        XCTAssertFalse(unknown.added)
        let other = try hooks.addToChat(agent: oleg.id, chat: "42", reportTo: "888-1").get()
        XCTAssertFalse(other.added, "another account's add doesn't take this account's chat")
    }

    func testTheUsersOwnHookWithTheAgentIsNeverMovedOrDeleted() throws {
        let (_, hooks, _, oleg) = try setUp()
        let summary = try hooks.create(event: "message_received", instructions: "Summarize the day", title: "Daily summary", agent: oleg.id, chats: ["42"], reportTo: "777-19").get()
        let again = try hooks.addToChat(agent: oleg.id, chat: "42", reportTo: "777-21").get()
        XCTAssertFalse(again.added)
        XCTAssertEqual(hooks.all.map(\.id), [summary.id])
        XCTAssertEqual(hooks.all.first?.chats, ["42"])
        XCTAssertEqual(hooks.all.first?.reportTo, "777-19")
    }

    func testAMoveThatCannotMakeANewHookKeepsTheOldTie() throws {
        let (_, hooks, _, oleg) = try setUp()
        _ = try hooks.addToChat(agent: oleg.id, chat: "42", reportTo: "777-19").get()
        _ = try hooks.addToChat(agent: oleg.id, chat: "43", reportTo: "777-19").get()
        while hooks.all.count < AppHooks.maximum {
            _ = try hooks.create(event: "message_received", instructions: "Filler \(hooks.all.count)", title: nil, agent: nil, chats: ["9\(hooks.all.count)"], reportTo: "777-1").get()
        }
        let moved = hooks.addToChat(agent: oleg.id, chat: "43", reportTo: "777-21")
        guard case .failure = moved else {
            return XCTFail("a full list of hooks can't take a new one")
        }
        XCTAssertEqual(hooks.chatAgentHooks(oleg.id, in: "43").map(\.reportTo), ["777-19"])
    }

    func testAMissingAgentIsNotCreatedAndABadChatFails() throws {
        let (agents, hooks, handler, _) = try setUp()
        let missing = call(handler, "add_agent_to_chat", ["agent": "Dictator", "chat": "42"])
        XCTAssertEqual(missing["ok"] as? Bool, false)
        XCTAssertTrue((missing["error"] as? String ?? "").contains("create_agent"))
        XCTAssertEqual(agents.all.count, 1)
        XCTAssertEqual(call(handler, "add_agent_to_chat", ["agent": "Oleg", "chat": "Design Team"])["ok"] as? Bool, false)
        XCTAssertEqual(call(handler, "add_agent_to_chat", ["agent": "Oleg"])["ok"] as? Bool, false)
        XCTAssertTrue(hooks.all.isEmpty)
    }

    func testRemovingDropsTheChatAndDeletesAHookLeftWithoutChats() throws {
        let (_, hooks, handler, oleg) = try setUp()
        _ = call(handler, "add_agent_to_chat", ["agent": "Oleg", "chat": "42"])
        _ = call(handler, "add_agent_to_chat", ["agent": "Oleg", "chat": "43"])
        XCTAssertEqual(call(handler, "remove_agent_from_chat", ["agent": "Oleg", "chat": "42"])["ok"] as? Bool, true)
        XCTAssertEqual(hooks.all.first?.chats, ["43"])
        XCTAssertFalse(hooks.isInChat(oleg.id, chat: "42"))
        XCTAssertEqual(call(handler, "remove_agent_from_chat", ["agent": "Oleg", "chat": "43"])["ok"] as? Bool, true)
        XCTAssertTrue(hooks.all.isEmpty)
        XCTAssertEqual(call(handler, "remove_agent_from_chat", ["agent": "Oleg", "chat": "43"])["ok"] as? Bool, false)
    }

    func testAnotherAccountsTiesAreNotTouched() throws {
        let (agents, hooks, _, oleg) = try setUp()
        _ = try hooks.addToChat(agent: oleg.id, chat: "42", reportTo: "555").get()
        let other = TaskToolHandler(tasks: nil, automations: nil, agents: agents, appHooks: hooks, account: { _ in "777" }, callingSession: { _ in "777" })
        XCTAssertEqual(call(other, "remove_agent_from_chat", ["agent": "Oleg", "chat": "42"])["ok"] as? Bool, false)
        XCTAssertEqual(hooks.all.count, 1)
    }

    func testAPausedTieDoesNotCountAndAddingMakesANewOne() throws {
        let (_, hooks, handler, oleg) = try setUp()
        let first = try hooks.addToChat(agent: oleg.id, chat: "42", reportTo: "777").get().hook
        _ = hooks.pause(id: first.id, paused: true)
        XCTAssertFalse(hooks.isInChat(oleg.id, chat: "42"))
        XCTAssertEqual(result(call(handler, "add_agent_to_chat", ["agent": "Oleg", "chat": "42"]))["added"] as? Bool, true)
        XCTAssertTrue(hooks.isInChat(oleg.id, chat: "42"))
        XCTAssertEqual(hooks.all.first(where: { $0.id == first.id })?.paused, true, "the user's paused hook stays paused")
    }

    func testRoutingNamesTheToolAndLockdownOnlyAllowsRemoval() {
        let names = ToolCatalog.tasks.tools.compactMap { $0["name"] as? String }
        XCTAssertTrue(names.contains("add_agent_to_chat"))
        XCTAssertTrue(names.contains("remove_agent_from_chat"))
        let createHook = ToolCatalog.tasks.tools.first { $0["name"] as? String == "create_hook" }?["description"] as? String
        XCTAssertTrue(createHook?.contains("add_agent_to_chat") == true)
        XCTAssertFalse(LockdownPolicy.allows(service: "tasks", tool: "add_agent_to_chat"))
        XCTAssertTrue(LockdownPolicy.allows(service: "tasks", tool: "remove_agent_from_chat"))
    }
}
