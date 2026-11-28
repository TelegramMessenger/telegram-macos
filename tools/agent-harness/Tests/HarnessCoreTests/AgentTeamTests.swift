import XCTest
@testable import HarnessCore

final class AgentTeamTests: XCTestCase {
    private final class Inbox {
        private let lock = NSLock()
        private var items: [(String, String)] = []

        func deliver(_ params: [String: Any]) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            items.append((params["chat"] as? String ?? "", params["text"] as? String ?? ""))
            return true
        }

        var messages: [(String, String)] {
            lock.lock()
            defer { lock.unlock() }
            return items
        }
    }

    private final class Recorder {
        private let lock = NSLock()
        private var items: [(chat: String, prompt: String)] = []

        func add(_ chat: String, _ prompt: String) {
            lock.lock()
            items.append((chat, prompt))
            lock.unlock()
        }

        var all: [(chat: String, prompt: String)] {
            lock.lock()
            defer { lock.unlock() }
            return items
        }
    }

    private struct StoredState: Codable {
        struct Delivery: Codable {
            let chat: String
            let text: String
        }

        var tasks: [BackgroundTask]
        var outbox: [Delivery]
        var nextId: Int
    }

    private func waitFor(_ timeout: TimeInterval = 15, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() {
                return true
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return condition()
    }

    private func content(_ request: HTTPRequest) -> String {
        return ((try? JSONSerialization.jsonObject(with: request.body) as? [String: Any])?["messages"] as? [[String: Any]])?.last?["content"] as? String ?? ""
    }

    private func call(_ handler: TaskToolHandler, _ tool: String, _ body: [String: Any]) -> ToolReply {
        return handler.call(tool, body: try! JSONSerialization.data(withJSONObject: body))
    }

    private func team() throws -> (agents: CustomAgents, researcher: CustomAgent, writer: CustomAgent) {
        let agents = CustomAgents(url: nil, journal: Journal(url: nil))
        let researcher = try agents.create(name: "Researcher", instructions: "Find facts about hotels and prices. Cite sources.").get()
        let writer = try agents.create(name: "Writer", instructions: "Write short, friendly messages.").get()
        return (agents, researcher, writer)
    }

    private func running(_ hermes: FakeHermes) throws -> (link: AgentLink, tasks: BackgroundTasks, inbox: Inbox) {
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let inbox = Inbox()
        let tasks = BackgroundTasks(journal: Journal(url: nil), link: { link }, isAppConnected: { true }, deliver: inbox.deliver)
        tasks.review = { _, _ in nil }
        return (link, tasks, inbox)
    }

    func testDelegatedJobRunsInTheAgentsRoleAndOnlyTheCallersFollowUpIsPosted() throws {
        let hermes = FakeHermes()
        let (link, tasks, inbox) = try running(hermes)
        let (_, researcher, _) = try team()
        _ = try link.message(chat: "42", text: "hi")
        guard case let .success(task) = tasks.start(title: "Lisbon hotels", prompt: "find 3 hotels in Lisbon under 150 EUR", chat: "42", delegation: .init(agent: researcher, caller: "The user's main assistant", wake: true)) else {
            return XCTFail("the delegation should start")
        }
        XCTAssertEqual(task.agentName, "Researcher")
        XCTAssertTrue(waitFor { !inbox.messages.isEmpty })
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertEqual(inbox.messages.count, 1, "\(inbox.messages)")
        XCTAssertEqual(inbox.messages.first?.0, "42")
        XCTAssertTrue(inbox.messages.first?.1.hasPrefix("echo: [Researcher finished the job you delegated") == true, inbox.messages.first?.1 ?? "")
        let job = try XCTUnwrap(hermes.requests.first { $0.header("X-Hermes-Session-Key")?.hasPrefix("background-task-1-") == true })
        XCTAssertTrue(content(job).contains("You are \"Researcher\""))
        XCTAssertTrue(content(job).contains("find 3 hotels in Lisbon"))
        XCTAssertTrue(waitFor { tasks.all.first?.unreported == nil })
    }

    func testSilentOrFailedWakePostsTheRawReportSoNothingIsLost() throws {
        let hermes = FakeHermes()
        hermes.answer = { text, _ in text.hasPrefix("[") ? "NO_REPLY" : "Hotel A, Hotel B" }
        let (link, tasks, inbox) = try running(hermes)
        let (_, researcher, _) = try team()
        _ = try link.message(chat: "42", text: "hi")
        guard case .success = tasks.start(title: "Hotels", prompt: "find hotels", chat: "42", delegation: .init(agent: researcher, caller: "The user's main assistant", wake: true)) else {
            return XCTFail("the delegation should start")
        }
        XCTAssertTrue(waitFor { !inbox.messages.isEmpty })
        XCTAssertTrue(inbox.messages.first?.1.hasPrefix("**Researcher finished:** Hotels") == true, inbox.messages.first?.1 ?? "")
        XCTAssertTrue(inbox.messages.first?.1.contains("Hotel A, Hotel B") == true)
    }

    func testWithoutWakeTheReportGoesStraightToTheChatAndTheCallerGetsANote() throws {
        let hermes = FakeHermes()
        let (link, tasks, inbox) = try running(hermes)
        let (_, researcher, _) = try team()
        _ = try link.message(chat: "42", text: "hi")
        guard case .success = tasks.start(title: "Hotels", prompt: "find hotels", chat: "42", delegation: .init(agent: researcher, caller: "The user's main assistant", wake: false)) else {
            return XCTFail("the delegation should start")
        }
        XCTAssertTrue(waitFor { !inbox.messages.isEmpty })
        XCTAssertTrue(inbox.messages.first?.1.hasPrefix("**Researcher finished:** Hotels") == true)
        XCTAssertFalse(hermes.requests.contains { content($0).hasPrefix("[Researcher finished") }, "no wake turn")
        _ = try link.message(chat: "42", text: "so?")
        XCTAssertTrue(content(hermes.requests.last!).contains("Researcher finished the job you delegated"))
    }

    func testAnAgentCantDelegateToItselfAndDelegationsAreCapped() throws {
        let hermes = FakeHermes()
        hermes.answer = { text, _ in
            Thread.sleep(forTimeInterval: 1.5)
            return "done"
        }
        let (_, tasks, _) = try running(hermes)
        let (_, researcher, writer) = try team()
        guard case let .failure(own) = tasks.start(title: "Self", prompt: "x", chat: researcher.chatKey, delegation: .init(agent: researcher, caller: "x", wake: false)) else {
            return XCTFail("self delegation is refused")
        }
        XCTAssertTrue(own.message.contains("itself"))
        for index in 1 ... BackgroundTasks.maxDelegations {
            guard case .success = tasks.start(title: "Job \(index)", prompt: "x", chat: "42", delegation: .init(agent: writer, caller: "x", wake: false)) else {
                return XCTFail("job \(index) should start")
            }
        }
        guard case let .failure(capped) = tasks.start(title: "One more", prompt: "x", chat: "42", delegation: .init(agent: writer, caller: "x", wake: false)) else {
            return XCTFail("delegations are capped")
        }
        XCTAssertTrue(capped.message.contains("already running"))
        guard case .success = tasks.start(title: "Plain task", prompt: "x", chat: "42") else {
            return XCTFail("plain background tasks have their own limit")
        }
        XCTAssertTrue(waitFor(20) { tasks.all.allSatisfy { $0.status != .running } })
    }

    func testUnreportedResultIsPostedAfterARestart() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tasks-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        var task = BackgroundTask(id: 1, title: "Hotels", prompt: "x", chat: "42", startedAt: Date())
        task.status = .finished
        task.wake = true
        task.unreported = "**Researcher finished:** Hotels\n\nHotel A"
        try JSONEncoder().encode(StoredState(tasks: [task], outbox: [], nextId: 2)).write(to: url)
        let inbox = Inbox()
        let tasks = BackgroundTasks(url: url, journal: Journal(url: nil), link: { nil }, isAppConnected: { true }, deliver: inbox.deliver)
        XCTAssertTrue(tasks.hasPendingDeliveries)
        XCTAssertNil(tasks.all.first?.unreported)
        tasks.post(chat: "42", text: "next")
        XCTAssertTrue(waitFor { inbox.messages.count == 2 })
        XCTAssertEqual(inbox.messages.map(\.1), ["**Researcher finished:** Hotels\n\nHotel A", "next"])
    }

    func testOutboxMapsAgentSessionsToTheirConversationAndNeverStalls() throws {
        let inbox = Inbox()
        let tasks = BackgroundTasks(journal: Journal(url: nil), link: { nil }, isAppConnected: { true }, deliver: inbox.deliver)
        tasks.conversation = { $0.hasPrefix("agent-1-") ? "42-7" : nil }
        tasks.post(chat: "agent-1-100", text: "from the agent chat")
        tasks.post(chat: "agent-9-100", text: "nowhere to show it")
        tasks.post(chat: "42", text: "main chat")
        XCTAssertTrue(waitFor { inbox.messages.count == 2 })
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertEqual(inbox.messages.map(\.0), ["42-7", "42"])
        XCTAssertFalse(tasks.hasPendingDeliveries)
        XCTAssertTrue(BackgroundTasks.isDeliverable("42-7"))
        XCTAssertFalse(BackgroundTasks.isDeliverable("agent-1-100"))
        XCTAssertFalse(BackgroundTasks.isDeliverable("background-task-1-5"))
    }

    func testCustomAgentChatsMapToTheirTelegramConversation() throws {
        let (agents, researcher, _) = try team()
        XCTAssertNil(agents.conversation(forSession: researcher.chatKey))
        agents.noteConversation("42-3", for: researcher.id)
        XCTAssertEqual(agents.conversation(forSession: researcher.chatKey), "42-3")
        XCTAssertEqual(agents.conversation(forSession: researcher.chatKey + "-side"), "42-3")
        XCTAssertEqual(agents.agent(forSession: researcher.chatKey + "-side")?.id, researcher.id)
        XCTAssertNil(agents.agent(forSession: "agent-\(researcher.id)-1"))
    }

    func testAskAgentsRunsInParallelAndKeepsTheOrder() throws {
        let (agents, _, _) = try team()
        let designer = try agents.create(name: "Designer", instructions: "Design.").get()
        agents.converse = { chat, _, _, _ in
            Thread.sleep(forTimeInterval: 0.6)
            return .success("answer from \(chat)")
        }
        let handler = TaskToolHandler(tasks: nil, automations: nil, agents: agents, account: { _ in nil }, callingSession: { _ in "42" })
        let started = Date()
        let reply = call(handler, "ask_agents", ["questions": [["agent": "Researcher", "message": "a"], ["agent": "Writer", "message": "b"], ["agent": "Designer", "message": "c"], ["agent": "Nobody", "message": "d"]]])
        let elapsed = Date().timeIntervalSince(started)
        XCTAssertLessThan(elapsed, 1.5, "three 0.6 s answers in parallel")
        let answers = try XCTUnwrap((reply.body["result"] as? [String: Any])?["answers"] as? [[String: Any]])
        XCTAssertEqual(answers.map { $0["agent"] as? String }, ["Researcher", "Writer", "Designer", "Nobody"])
        XCTAssertEqual(answers[2]["reply"] as? String, "answer from \(designer.chatKey)")
        XCTAssertNotNil(answers[3]["error"])
        let tooMany = call(handler, "ask_agents", ["questions": Array(repeating: ["agent": "Writer", "message": "x"], count: 6)])
        XCTAssertTrue((tooMany.body["error"] as? String)?.contains("at most") == true)
    }

    func testBusyAgentAnswersInASideSessionAndRemembersIt() throws {
        let (agents, _, writer) = try team()
        let recorder = Recorder()
        var notes: [(String, String)] = []
        agents.isBusy = { $0 == writer.chatKey }
        agents.note = { notes.append(($0, $1)) }
        agents.converse = { chat, prompt, _, _ in
            recorder.add(chat, prompt)
            return .success("a line")
        }
        let handler = TaskToolHandler(tasks: nil, automations: nil, agents: agents, account: { _ in nil }, callingSession: { _ in "42" })
        let reply = call(handler, "ask_agent", ["agent": "Writer", "message": "write a greeting"])
        XCTAssertEqual((reply.body["result"] as? [String: Any])?["reply"] as? String, "a line")
        XCTAssertEqual(recorder.all.first?.chat, writer.chatKey + "-side")
        XCTAssertEqual(notes.first?.0, writer.chatKey)
        XCTAssertTrue(notes.first?.1.contains("write a greeting") == true)
        XCTAssertTrue(notes.first?.1.contains("a line") == true)
    }

    func testLoopGuardsArePerChainSoUnrelatedChatsDontBlockEachOther() throws {
        let (agents, researcher, _) = try team()
        let recorder = Recorder()
        agents.converse = { chat, prompt, _, _ in
            recorder.add(chat, prompt)
            Thread.sleep(forTimeInterval: 0.5)
            return .success("fact")
        }
        let handler = TaskToolHandler(tasks: nil, automations: nil, agents: agents, account: { _ in nil }, callingSession: { _ in Thread.current.name })
        let group = DispatchGroup()
        let lock = NSLock()
        var replies: [String] = []
        for chat in ["42", "43"] {
            group.enter()
            let thread = Thread {
                let reply = self.call(handler, "ask_agent", ["agent": "Researcher", "message": "price?"])
                lock.lock()
                replies.append(((reply.body["result"] as? [String: Any])?["reply"] as? String) ?? (reply.body["error"] as? String ?? ""))
                lock.unlock()
                group.leave()
            }
            thread.name = chat
            thread.start()
        }
        XCTAssertEqual(group.wait(timeout: .now() + 5), .success)
        XCTAssertEqual(replies, ["fact", "fact"])
        XCTAssertEqual(Set(recorder.all.map(\.chat)).count, 2, "the second chain uses a side session instead of waiting")
        XCTAssertTrue(recorder.all.allSatisfy { researcher.owns(session: $0.chat) })
    }

    func testCallerIsKnownFromItsSessionAndCantAskItself() throws {
        let (agents, researcher, writer) = try team()
        let recorder = Recorder()
        agents.converse = { chat, prompt, _, _ in
            recorder.add(chat, prompt)
            return .success("ok")
        }
        let handler = TaskToolHandler(tasks: nil, automations: nil, agents: agents, account: { _ in nil }, callingSession: { _ in writer.chatKey })
        _ = call(handler, "ask_agent", ["agent": "Researcher", "message": "facts?", "from": "Someone else"])
        let prompt = try XCTUnwrap(recorder.all.first?.prompt)
        XCTAssertTrue(prompt.contains("Your fellow agent \"Writer\" asks you"), prompt)
        XCTAssertTrue(prompt.contains("Your teammates"))
        XCTAssertTrue(prompt.contains("Writer (Write short, friendly messages)"))
        XCTAssertFalse(prompt.contains("Researcher (Find facts"), "an agent isn't its own teammate")
        XCTAssertEqual(call(handler, "ask_agent", ["agent": "Writer", "message": "x"]).body["error"] as? String, "an agent can't ask itself")
        XCTAssertEqual(call(handler, "delegate_to_agent", ["agent": "Writer", "task": "x"]).body["error"] as? String, "background tasks are not available in this mode")
        XCTAssertNotEqual(researcher.id, writer.id)
    }

    func testDelegateToAgentToolStartsAJobForTheCallingChat() throws {
        let hermes = FakeHermes()
        let (link, tasks, inbox) = try running(hermes)
        let (agents, _, writer) = try team()
        _ = try link.message(chat: "42", text: "hi")
        let handler = TaskToolHandler(tasks: tasks, automations: nil, agents: agents, account: { _ in nil }, callingSession: { _ in "42" })
        let reply = call(handler, "delegate_to_agent", ["agent": "Writer", "task": "Draft a polite email to Hotel Lisboa asking for a quote\nfor 3 nights"])
        let result = try XCTUnwrap(reply.body["result"] as? [String: Any], "\(reply.body)")
        XCTAssertEqual(result["agent"] as? String, "Writer")
        XCTAssertEqual(tasks.all.first?.title, "Writer: Draft a polite email to Hotel Lisboa asking for a…")
        XCTAssertEqual(tasks.all.first?.agent, writer.id)
        XCTAssertTrue(waitFor { !inbox.messages.isEmpty })
        XCTAssertEqual(inbox.messages.first?.0, "42")
        XCTAssertTrue(ToolCatalog.tasks.tools.contains { ($0["name"] as? String) == "delegate_to_agent" })
        XCTAssertTrue(ToolCatalog.tasks.tools.contains { ($0["name"] as? String) == "ask_agents" })
    }
}

final class ScratchAgentTests: XCTestCase {
    func testEvaluationAgentsAreHiddenUnsavedAndReadOnly() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("agents-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let agents = CustomAgents(url: url, journal: Journal(url: nil))
        var changes = 0
        agents.onChange = { changes += 1 }
        let real = try agents.create(name: "Notes", instructions: "Take notes.").get()
        let chat = EvalChats.chat(run: 7, index: 1)
        let scratch = try agents.create(name: "Eval Guide", instructions: "Museums.", scratchFor: chat).get()
        XCTAssertTrue(scratch.isScratch)
        XCTAssertEqual(changes, 1, "the sidebar isn't told about evaluation agents")
        XCTAssertEqual(agents.visible.map(\.id), [real.id])
        XCTAssertEqual(agents.conversation(forSession: scratch.chatKey), chat, "its tools run as the read-only evaluation chat")
        XCTAssertTrue(agents.teammates(of: real).isEmpty, "real agents never see evaluation agents")
        let again = try agents.create(name: "eval guide", instructions: "Museums again.", scratchFor: chat).get()
        XCTAssertEqual(agents.all.filter(\.isScratch).map(\.id), [again.id], "a new evaluation run replaces the old one")
        XCTAssertEqual(CustomAgents(url: url, journal: Journal(url: nil)).all.map(\.name), ["Notes"])
        let handler = TaskToolHandler(tasks: nil, automations: nil, agents: agents, account: { _ in nil }, callingSession: { _ in "42" })
        let listed = (handler.call("list_agents", body: Data("{}".utf8)).body["result"] as? [String: Any])?["agents"] as? [[String: Any]]
        XCTAssertEqual(listed?.compactMap { $0["name"] as? String }, ["Notes"])
        let evaluation = TaskToolHandler(tasks: nil, automations: nil, agents: agents, account: { _ in nil }, callingSession: { _ in chat })
        let created = evaluation.call("create_agent", body: try JSONSerialization.data(withJSONObject: ["name": "Eval Pricer", "instructions": "Prices."]))
        XCTAssertEqual(created.body["ok"] as? Bool, true)
        XCTAssertTrue(agents.find("Eval Pricer")?.isScratch == true)
    }

    func testDelegatingToAnEvaluationAgentWorksInAnEvaluationChat() throws {
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let tasks = BackgroundTasks(journal: Journal(url: nil), link: { link }, isAppConnected: { true }, deliver: { _ in true })
        let agents = CustomAgents(url: nil, journal: Journal(url: nil))
        let chat = EvalChats.chat(run: 7, index: 2)
        let real = try agents.create(name: "Notes", instructions: "Notes.").get()
        let scratch = try agents.create(name: "Eval Guide", instructions: "Museums.", scratchFor: chat).get()
        guard case let .failure(refused) = tasks.start(title: "x", prompt: "y", chat: chat, delegation: .init(agent: real, caller: "x", wake: true)) else {
            return XCTFail("real agents can't be delegated to from evaluation chats")
        }
        XCTAssertEqual(refused.message, EvalChats.refusal)
        guard case .success = tasks.start(title: "x", prompt: "y", chat: chat, delegation: .init(agent: scratch, caller: "x", wake: true)) else {
            return XCTFail("evaluation agents can be delegated to")
        }
        guard case .failure = tasks.start(title: "x", prompt: "y", chat: chat) else {
            return XCTFail("plain background tasks stay off in evaluation chats")
        }
    }
}
