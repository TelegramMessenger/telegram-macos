import XCTest
@testable import HarnessCore

final class GroupAttributionTests: XCTestCase {
    private struct Rig {
        let hermes: FakeHermes
        let link: AgentLink
        let agents: CustomAgents
        let tasks: BackgroundTasks
        let broker: ActionBroker
        let kai: CustomAgent
        let mia: CustomAgent
    }

    private func rig() throws -> Rig {
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let agents = CustomAgents(url: nil, journal: Journal(url: nil))
        let kai = try agents.create(name: "Kai", instructions: "Trips.").get()
        let mia = try agents.create(name: "Mia", instructions: "Food.").get()
        let tasks = BackgroundTasks(journal: Journal(url: nil), link: { link }, isAppConnected: { true }, deliver: { _ in true })
        tasks.conversation = { agents.conversation(forSession: $0) }
        let broker = ActionBroker(journal: Journal(url: nil))
        broker.caller = { tool in tasks.actionCaller(link, tool: tool, agents: agents) }
        hermes.hangs = { _ in true }
        return Rig(hermes: hermes, link: link, agents: agents, tasks: tasks, broker: broker, kai: kai, mia: mia)
    }

    private func start(_ rig: Rig, _ keys: [String], remember: Bool = false) {
        for key in keys {
            DispatchQueue.global().async {
                _ = try? rig.link.message(chat: key, text: "go", remember: remember, record: false, onDelta: { _ in }, onProgress: { _ in })
            }
        }
        XCTAssertTrue(GroupGates.until { keys.allSatisfy { rig.link.isRunning(chat: $0) } })
        XCTAssertTrue(GroupGates.until { keys.allSatisfy { key in rig.hermes.requests.contains { $0.header("X-Hermes-Session-Key") == "telegram-chat-\(key)" } } })
    }

    private func stop(_ rig: Rig) {
        rig.link.runningKeys.forEach { rig.link.cancel(chat: $0) }
        XCTAssertTrue(GroupGates.until { rig.link.runningCount == 0 })
    }

    private func sent(_ rig: Rig, _ action: String = "send_message") -> (outcome: ActionOutcome, params: [String: Any]) {
        let lock = NSLock()
        var seen: [String: Any] = [:]
        let app = FakeApp(broker: rig.broker) { request in
            lock.lock()
            seen = request.json["params"] as? [String: Any] ?? [:]
            lock.unlock()
            return .success(Data("{}".utf8))
        }
        defer { app.stop() }
        app.waitUntilConnected()
        let outcome = rig.broker.call(action: action, paramsJSON: Data(#"{"chat":"@bob","text":"hi","_account":"1","_agent":9}"#.utf8), fromAgent: true)
        lock.lock()
        defer { lock.unlock() }
        return (outcome, seen)
    }

    func testMembersOfOneGroupCollapseToTheGroupChatNotTheLastMainChat() throws {
        let rig = try rig()
        rig.hermes.hangs = nil
        _ = try rig.link.message(chat: "12345-1", text: "hi from the main chat")
        rig.hermes.hangs = { _ in true }
        let group = "12345-7"
        start(rig, [rig.kai.memberKey(in: group)])
        XCTAssertEqual(rig.tasks.callerChat(rig.link, tool: "send_message"), group)
        let alone = sent(rig)
        XCTAssertEqual(alone.params["_account"] as? String, group)
        XCTAssertEqual(alone.params["_agent"] as? Int, rig.kai.id, "one member running alone is named")
        start(rig, [rig.mia.memberKey(in: group)])
        XCTAssertEqual(rig.tasks.callerChat(rig.link, tool: "send_message"), group, "two members of one group are one chat")
        let both = sent(rig)
        guard case .success = both.outcome else {
            return XCTFail("\(both.outcome)")
        }
        XCTAssertEqual(both.params["_account"] as? String, group, "never the last main chat")
        XCTAssertNil(both.params["_agent"], "two members running can't be told apart")
        stop(rig)
    }

    func testAMemberAndAnotherChatThatCantBeToldApartFailTheAction() throws {
        let rig = try rig()
        start(rig, ["12345-1"], remember: true)
        start(rig, [rig.kai.memberKey(in: "12345-7")])
        XCTAssertNil(rig.tasks.callerChat(rig.link, tool: "send_message"))
        XCTAssertTrue(rig.tasks.caller(rig.link, tool: "send_message").ambiguous)
        XCTAssertTrue(rig.tasks.callingCaller(tool: "ask_agent").ambiguous, "the task tools are told as well, so a question isn't passed on as the main assistant's")
        XCTAssertNil(rig.tasks.callingSession(tool: "ask_agent"))
        let outcome = sent(rig).outcome
        XCTAssertEqual(outcome, .failure(BackgroundTasks.ambiguousCaller))
        guard case let .failure(widget) = rig.tasks.sendWidget(html: "<p>x</p>", width: 100, height: 100, caption: "") else {
            return XCTFail("a widget with no known chat is refused")
        }
        XCTAssertEqual(widget.message, BackgroundTasks.ambiguousCaller)
        stop(rig)
    }

    func testAMemberStoppedWhileAnotherMembersCallWaitsLeavesTheCallWithTheGroup() throws {
        let rig = try rig()
        let group = "12345-7"
        start(rig, [rig.kai.memberKey(in: group), rig.mia.memberKey(in: group)])
        rig.link.cancel(chat: rig.kai.memberKey(in: group))
        XCTAssertTrue(GroupGates.until { !rig.link.isRunning(chat: rig.kai.memberKey(in: group)) })
        let found = rig.tasks.caller(rig.link, tool: "send_message")
        XCTAssertFalse(found.ambiguous, "both members answer in one chat, so whose call it was changes nothing about where it goes")
        XCTAssertEqual(found.chat, group)
        var started: Result<BackgroundTask, HarnessFailure>?
        ToolCallScope.run {
            started = rig.tasks.start(title: "Dig", prompt: "wait")
        }
        guard case let .success(task)? = started else {
            return XCTFail("a member's job starts although a fellow member was just stopped: \(String(describing: started))")
        }
        XCTAssertEqual(task.chat, group)
        XCTAssertEqual(rig.tasks.kin("12345-1"), "12345-1")
        XCTAssertEqual(rig.tasks.kin(rig.mia.memberKey(in: group)), group)
        XCTAssertEqual(rig.tasks.kin("hook-3-1700000000"), "capped " + rig.tasks.deliveryChat(forSession: "hook-3-1700000000"), "a run whose writes are capped is never one caller with the chat it reports to")
        _ = rig.tasks.stop(id: task.id)
        stop(rig)
    }

    func testAHookRunAndTheChatItReportsToAreNeverOneCaller() throws {
        let usual = AgentLink.abruptEndGrace
        AgentLink.abruptEndGrace = 6
        addTeardownBlock {
            AgentLink.abruptEndGrace = usual
        }
        let rig = try rig()
        let hook = "hook-3-1700000000"
        rig.tasks.conversation = { $0 == hook ? "12345-1" : rig.agents.conversation(forSession: $0) }
        start(rig, ["12345-1", hook])
        XCTAssertTrue(rig.tasks.callingCaller(tool: "ask_agent").ambiguous, "both report to one chat, but a question from the hook run must not go out as the user's main assistant")
        let action = rig.tasks.actionCaller(rig.link, tool: "send_message", agents: rig.agents)
        XCTAssertEqual(action.account, "12345-1")
        XCTAssertTrue(action.hook, "an action is carried out for that chat with its writes capped, as before")
        rig.link.cancel(chat: hook)
        XCTAssertTrue(GroupGates.until { !rig.link.isRunning(chat: hook) })
        XCTAssertTrue(rig.tasks.caller(rig.link, tool: "send_message").ambiguous, "a write the stopped hook run had made must not go out as the chat's own")
        XCTAssertTrue(rig.tasks.callingCaller(tool: "ask_agent").ambiguous, "nor a question of it")
        stop(rig)
    }

    func testAnActionWhileAnotherChatsStoppedJobWindsDownDoesNotRun() throws {
        let hermes = FakeHermes()
        hermes.hangs = { _ in true }
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        var reachable: AgentLink? = link
        let tasks = BackgroundTasks(journal: Journal(url: nil), link: { reachable }, isAppConnected: { true }, deliver: { _ in true })
        addTeardownBlock {
            link.runningKeys.forEach { link.cancel(chat: $0) }
        }
        func stopLeavingTheRunBehind(_ task: BackgroundTask) {
            reachable = nil
            guard case .success = tasks.stop(id: task.id) else {
                return XCTFail("a running job can be stopped")
            }
            reachable = link
            XCTAssertTrue(link.isRunning(chat: BackgroundTasks.runKey(task)), "the job's agent is still winding down")
        }
        func answering(_ chat: String) {
            DispatchQueue.global().async {
                _ = try? link.message(chat: chat, text: "go", remember: false, record: false, onDelta: { _ in }, onProgress: { _ in })
            }
            XCTAssertTrue(GroupGates.until { link.isRunning(chat: chat) })
        }

        let other = try tasks.start(title: "Dig", prompt: "wait", chat: "12345-1").get()
        XCTAssertTrue(GroupGates.until { link.isRunning(chat: BackgroundTasks.runKey(other)) })
        answering("12345-2")
        stopLeavingTheRunBehind(other)
        XCTAssertEqual(tasks.actionCaller(link, tool: "send_message", agents: nil), ActionCaller(failure: BackgroundTasks.ambiguousCaller), "the stopped job of another chat may be the one sending, and a write of it must not go out as this chat's")
        guard case let .failure(refused) = tasks.start(title: "More", prompt: "wait") else {
            return XCTFail("a job nobody can be named for is not started")
        }
        XCTAssertEqual(refused.message, BackgroundTasks.ambiguousCaller)

        let own = try tasks.start(title: "Sort", prompt: "wait", chat: "12345-2").get()
        XCTAssertTrue(GroupGates.until { link.isRunning(chat: BackgroundTasks.runKey(own)) })
        let usual = AgentLink.abruptEndGrace
        AgentLink.abruptEndGrace = 1.5
        addTeardownBlock {
            AgentLink.abruptEndGrace = usual
        }
        _ = link.cancel(chat: BackgroundTasks.runKey(other))
        XCTAssertTrue(GroupGates.until { !link.isRunning(chat: BackgroundTasks.runKey(other)) })
        XCTAssertEqual(tasks.actionCaller(link, tool: "send_message", agents: nil), ActionCaller(failure: BackgroundTasks.ambiguousCaller), "what the other chat's job sent before it was stopped can still arrive")
        Thread.sleep(forTimeInterval: 1.6)
        stopLeavingTheRunBehind(own)
        XCTAssertEqual(tasks.actionCaller(link, tool: "send_message", agents: nil).account, "12345-2", "a stopped job of the chat itself changes nothing about whose call it is")
    }

    func testTheMemberInTheToolCallIsTheCallerAndOwnsItsRoutine() throws {
        let rig = try rig()
        let group = "12345-7"
        rig.hermes.hangTool = { request in (request.header("X-Hermes-Session-Key") ?? "").contains(rig.kai.chatKey) ? "mcp__tasks__schedule_task" : "terminal" }
        start(rig, [rig.kai.memberKey(in: group), rig.mia.memberKey(in: group)])
        XCTAssertEqual(rig.tasks.callingSession(tool: "schedule_task"), rig.kai.memberKey(in: group))
        XCTAssertNil(rig.tasks.callingSession(tool: "send_message"), "no member is in that call")
        let automations = Automations(url: nil, journal: Journal(url: nil), readMessages: { _, _ in .success(("Chat", [])) }, run: { _, _ in .success("") }, deliver: { _ in true })
        let handler = TaskToolHandler(tasks: rig.tasks, automations: automations, agents: rig.agents, account: { tool in rig.tasks.callerChat(rig.link, tool: tool) })
        let reply = handler.call("schedule_task", body: try JSONSerialization.data(withJSONObject: ["title": "Digest", "prompt": "digest", "in_minutes": 5])).body
        XCTAssertEqual(reply["ok"] as? Bool, true, "\(reply)")
        XCTAssertEqual(automations.all.first?.reportTo, group)
        XCTAssertEqual(automations.all.first?.agent, rig.kai.id)
        stop(rig)
    }
}
