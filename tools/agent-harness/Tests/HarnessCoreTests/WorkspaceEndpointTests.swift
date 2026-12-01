import XCTest
@testable import HarnessCore

final class WorkspaceEndpointTests: XCTestCase {
    func testTelegramCanListInspectStopAndRemoveTasksAndAutomations() throws {
        let hermes = FakeHermes()
        hermes.hang = true
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let tasks = BackgroundTasks(journal: Journal(url: nil), link: { link }, isAppConnected: { true }) { _ in true }
        let automations = Automations(url: nil, journal: Journal(url: nil), readMessages: { _, _ in .success(("Chat", [])) }, run: { _, _ in .success("") }, deliver: { _ in true })
        let server = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), hooks: ClientHooks(link: { link }), journal: Journal(url: nil), tasks: tasks, automations: automations)
        guard case let .success(task) = tasks.start(title: "Deploy", prompt: "deploy it", chat: "42") else {
            return XCTFail("the task should start")
        }
        let listed = groupsRequest(server, "GET", "/v1/tasks")
        XCTAssertEqual((listed.json["tasks"] as? [[String: Any]])?.first?["chat"] as? String, "42")
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/tasks/detail", ["id": task.id]).status, 200)
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/tasks/detail", ["id": 999]).status, 404)
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/tasks/detail", ["nope": 1]).status, 400)
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/tasks/remove", ["id": task.id]).status, 404, "a running task can't be removed")
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/tasks/stop", ["id": task.id]).status, 200)
        let deadline = Date().addingTimeInterval(5)
        while tasks.task(id: task.id)?.status == .running, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/tasks/remove", ["id": task.id]).status, 200)

        let job = try automations.schedule(title: "Digest", prompt: "summarize", at: nil, inMinutes: 60, everyMinutes: 1440, reportTo: "42").get()
        XCTAssertEqual((groupsRequest(server, "GET", "/v1/automations").json["automations"] as? [[String: Any]])?.count, 1)
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/automations/pause", ["id": job.id, "paused": true]).status, 200)
        XCTAssertEqual(automations.all.first?.paused, true)
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/automations/remove", ["id": job.id]).status, 200)
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/automations/remove", ["id": job.id]).status, 404)
        XCTAssertTrue(automations.all.isEmpty)
    }

    func testTelegramCanReadAndForgetMemoriesAndShareUsage() throws {
        let memory = UserMemory(url: nil, journal: Journal(url: nil))
        let usage = UsageLog(url: nil, journal: Journal(url: nil))
        let server = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), hooks: ClientHooks(link: { nil }), journal: Journal(url: nil), memory: memory, appUsage: usage)
        let saved = try memory.remember("Prefers answers in Russian", source: "chat").get()
        let listed = groupsRequest(server, "GET", "/v1/memory")
        XCTAssertEqual((listed.json["memories"] as? [[String: Any]])?.count, 1)
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/memory/settings", ["learnUsage": true]).json["learnUsage"] as? Bool, true)
        XCTAssertTrue(usage.isEnabled)
        let recorded = groupsRequest(server, "POST", "/v1/usage", ["events": [["kind": "chat", "name": "Team", "type": "group", "at": Date().timeIntervalSince1970], ["kind": "bogus", "name": "x", "at": 1]]])
        XCTAssertEqual(recorded.status, 200)
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/usage", ["nope": 1]).status, 400)
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/memory/settings", ["learnUsage": false]).json["learnUsage"] as? Bool, false)
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/memory/forget", ["id": saved.id]).status, 200)
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/memory/forget", ["id": saved.id]).status, 404)
        XCTAssertTrue(memory.all.isEmpty)
    }
}

final class GoalEndpointTests: XCTestCase {
    func testTelegramCanReadClearAndResumeAChatsGoal() {
        let goals = ChatGoals(url: nil, journal: Journal(url: nil))
        let server = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), hooks: ClientHooks(link: { nil }), journal: Journal(url: nil))
        XCTAssertEqual(groupsRequest(server, "GET", "/v1/goals?chat=42").status, 404, "no goals in this mode")
        server.goals = goals
        XCTAssertTrue((groupsRequest(server, "GET", "/v1/goals?chat=42").json["text"] as? String ?? "").hasPrefix("No goal is set"))
        _ = goals.set(chat: "42", key: "42", agent: nil, condition: "all tests pass", turns: 10, seconds: 3600)
        XCTAssertEqual((groupsRequest(server, "GET", "/v1/goals").json["goals"] as? [[String: Any]])?.count, 1)
        let status = groupsRequest(server, "GET", "/v1/goals?chat=42").json
        XCTAssertEqual((status["goal"] as? [String: Any])?["condition"] as? String, "all tests pass")
        let resumed = groupsRequest(server, "POST", "/v1/goals", ["chat": "42", "action": "resume"]).json["reply"] as? String
        XCTAssertEqual(resumed, "The goal is already running.")
        let cleared = groupsRequest(server, "POST", "/v1/goals", ["chat": "42", "action": "clear"]).json["reply"] as? String
        XCTAssertEqual(cleared, "Goal cleared: all tests pass")
        XCTAssertNil(goals.goal(chat: "42"))
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/goals", ["chat": "42", "action": "fly"]).status, 400)
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/goals", ["action": "clear"]).status, 400)
        XCTAssertEqual(server.goalReply(.resume, chat: "42"), "No goal set.")
        XCTAssertEqual(server.goalReply(.set(condition: "x", turns: 1, seconds: 60), chat: "42"), "Goals need the agent to be running.")
        XCTAssertEqual(server.goalReply(.invalid("Write the time like --time 90m."), chat: "42"), "Write the time like --time 90m.")
        let tools = ChatGoalTools()
        tools.note(["type": "tool", "tool": "terminal", "label": "npm test"])
        tools.note(["type": "tool", "tool": "terminal", "label": "npm test"])
        tools.note(["type": "delta"])
        XCTAssertEqual(tools.names, ["terminal (npm test)"], "repeats and non-tool events don't count")
    }
}
