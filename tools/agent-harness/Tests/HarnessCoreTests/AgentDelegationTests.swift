import XCTest
@testable import HarnessCore

final class AgentDelegationTests: XCTestCase {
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

    private final class Box<Value> {
        private let lock = NSLock()
        private var stored: Value

        init(_ value: Value) {
            stored = value
        }

        var value: Value {
            get {
                lock.lock()
                defer { lock.unlock() }
                return stored
            }
            set {
                lock.lock()
                stored = newValue
                lock.unlock()
            }
        }

        func update(_ change: (inout Value) -> Void) {
            lock.lock()
            change(&stored)
            lock.unlock()
        }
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
        tasks.deliveryPause = 0.02
        return (link, tasks, inbox)
    }

    func testAJobHandedOnByADelegatedJobReportsToTheChatThatStartedTheFirst() throws {
        let hermes = FakeHermes()
        hermes.hangs = { $0.header("X-Hermes-Session-Key")?.hasPrefix("background-task-1-") == true }
        let (link, tasks, inbox) = try running(hermes)
        let (_, researcher, writer) = try team()
        _ = try link.message(chat: "42", text: "hi")
        let first = try tasks.start(title: "Lisbon hotels", prompt: "find 3 hotels in Lisbon", chat: "42", delegation: .init(agent: researcher, caller: BackgroundTasks.mainAssistant, wake: true)).get()
        let firstRun = BackgroundTasks.runKey(first)
        XCTAssertTrue(waitFor { link.isRunning(chat: firstRun) })

        let second = try tasks.start(title: "Word it", prompt: "write the hotel list as a friendly message", chat: firstRun, delegation: .init(agent: writer, caller: "Your fellow agent \"Researcher\"", wake: true)).get()
        XCTAssertEqual(second.chat, "42", "its report has a chat Telegram can show")
        XCTAssertEqual(second.callerSession, "42")
        XCTAssertEqual(second.relay, "Researcher")
        XCTAssertEqual(second.depth, 1)
        XCTAssertEqual(second.delegatedBy, "Your fellow agent \"Researcher\"")

        XCTAssertTrue(waitFor { !inbox.messages.isEmpty })
        XCTAssertEqual(inbox.messages.first?.0, "42")
        XCTAssertTrue(inbox.messages.first?.1.hasPrefix("echo: [Writer finished job #\(second.id) \"Word it\", which Researcher passed on while working on the job you delegated. Its report:") == true, inbox.messages.first?.1 ?? "")
        XCTAssertFalse(hermes.requests.contains { $0.header("X-Hermes-Session-Key")?.hasPrefix("background-task-1-") == true && content($0).hasPrefix("[Writer") }, "the first job's own session is never woken with the result")
        _ = tasks.stop(id: first.id)
    }

    func testAJobFromACallerThatCannotBeToldApartIsNotStarted() throws {
        let hermes = FakeHermes()
        let (link, tasks, _) = try running(hermes)
        let (agents, _, _) = try team()
        _ = try link.message(chat: "42", text: "hi")
        let handler = TaskToolHandler(tasks: tasks, automations: nil, agents: agents, account: { _ in nil }, calling: { _ in ActiveCaller(ambiguous: true) })
        let reply = handler.call("delegate_to_agent", body: try JSONSerialization.data(withJSONObject: ["agent": "Researcher", "task": "find 3 hotels in Lisbon"]))
        XCTAssertEqual(reply.body["error"] as? String, BackgroundTasks.ambiguousCaller, "it would have been started for the chat that spoke last, whoever asked")
        XCTAssertTrue(tasks.all.isEmpty)
    }

    func testAJobThatEndedCannotStartNewOnes() throws {
        let hermes = FakeHermes()
        hermes.hang = true
        let (link, tasks, _) = try running(hermes)
        let (_, researcher, writer) = try team()
        let first = try tasks.start(title: "Hotels", prompt: "find hotels", chat: "42", delegation: .init(agent: researcher, caller: BackgroundTasks.mainAssistant, wake: true)).get()
        let firstRun = BackgroundTasks.runKey(first)
        XCTAssertTrue(waitFor { link.isRunning(chat: firstRun) })
        _ = tasks.stop(id: first.id)
        guard case let .failure(ended) = tasks.start(title: "Word it", prompt: "x", chat: firstRun, delegation: .init(agent: writer, caller: "x", wake: true)) else {
            return XCTFail("a stopped job starts nothing")
        }
        XCTAssertEqual(ended.message, BackgroundTasks.endedParent)
        guard case let .failure(unknown) = tasks.start(title: "Word it", prompt: "x", chat: "background-task-99-1700000000", delegation: .init(agent: writer, caller: "x", wake: true)) else {
            return XCTFail("a run nobody knows starts nothing")
        }
        XCTAssertEqual(unknown.message, BackgroundTasks.endedParent)
        guard case let .failure(plain) = tasks.start(title: "More", prompt: "x", chat: firstRun) else {
            return XCTFail("a stopped job starts no plain task either")
        }
        XCTAssertEqual(plain.message, BackgroundTasks.endedParent)
        XCTAssertEqual(tasks.all.count, 1)
    }

    func testACallFromAJobThatEndedDoesNotStartATaskForAnotherChat() throws {
        let hermes = FakeHermes()
        hermes.hang = true
        let (link, tasks, _) = try running(hermes)
        let ended = "background-task-99-1700000000"
        Thread.detachNewThread { _ = try? link.message(chat: ended, text: "a job nobody runs any more", remember: false) }
        XCTAssertTrue(waitFor { link.isRunning(chat: ended) })
        Thread.detachNewThread { _ = try? link.message(chat: "42", text: "hi") }
        XCTAssertTrue(waitFor { link.isRunning(chat: "42") })
        addTeardownBlock {
            _ = link.cancel(chat: ended)
            _ = link.cancel(chat: "42")
        }
        link.noteProgress(["type": "tool", "id": "a", "tool": "mcp_tasks_start_background_task", "status": "running"], key: ended)
        var result: Result<BackgroundTask, HarnessFailure>?
        ToolCallScope.run {
            result = tasks.start(title: "More", prompt: "keep going")
        }
        guard case let .failure(failure)? = result else {
            return XCTFail("the call of an ended job started a task for the chat that happened to be talking")
        }
        XCTAssertEqual(failure.message, BackgroundTasks.endedParent)
        XCTAssertEqual(tasks.all.count, 0)
        link.noteProgress(["type": "tool", "id": "a", "status": "completed"], key: ended)
        link.noteProgress(["type": "tool", "id": "b", "tool": "mcp_tasks_start_background_task", "status": "running"], key: "42")
        var own: Result<BackgroundTask, HarnessFailure>?
        ToolCallScope.run {
            own = tasks.start(title: "Mine", prompt: "a task of the chat's own")
        }
        XCTAssertEqual(try own?.get().chat, "42")
        _ = (try? own?.get()).map { tasks.stop(id: $0.id) }
    }

    func testAChatWithAJobOfItsOwnCanStartAnotherWhenNoStepSaysWhoCalled() throws {
        let hermes = FakeHermes()
        hermes.hang = true
        let (link, tasks, _) = try running(hermes)
        let first = try tasks.start(title: "One", prompt: "the first job", chat: "42").get()
        XCTAssertTrue(waitFor { link.isRunning(chat: BackgroundTasks.runKey(first)) })
        Thread.detachNewThread { _ = try? link.message(chat: "42", text: "hi") }
        XCTAssertTrue(waitFor { link.isRunning(chat: "42") })
        addTeardownBlock {
            _ = link.cancel(chat: "42")
            _ = tasks.stop(id: first.id)
        }
        var second: Result<BackgroundTask, HarnessFailure>?
        ToolCallScope.run {
            second = tasks.start(title: "Two", prompt: "the second job")
        }
        XCTAssertEqual(try second?.get().chat, "42", "the chat and its own job are one caller, with or without a step")
        _ = (try? second?.get()).map { tasks.stop(id: $0.id) }
    }

    func testTheAgentWaitingForAJobIsNotHandedWorkBack() throws {
        let hermes = FakeHermes()
        hermes.hang = true
        let (link, tasks, _) = try running(hermes)
        let (_, researcher, writer) = try team()
        let first = try tasks.start(title: "Word it", prompt: "x", chat: researcher.chatKey, delegation: .init(agent: writer, caller: "Your fellow agent \"Researcher\"", wake: true)).get()
        let firstRun = BackgroundTasks.runKey(first)
        XCTAssertTrue(waitFor { link.isRunning(chat: firstRun) })
        guard case let .failure(refusal) = tasks.start(title: "Check it", prompt: "x", chat: firstRun, delegation: .init(agent: researcher, caller: "Your fellow agent \"Writer\"", wake: true)) else {
            return XCTFail("work is not handed back to the agent waiting for it")
        }
        XCTAssertEqual(refusal.message, "Researcher is the one waiting for this job's result; finish and report instead of handing work back to it")
        _ = tasks.stop(id: first.id)
    }

    func testRetryingADelegatedJobKeepsItsAgentAndHowItReports() throws {
        let hermes = FakeHermes()
        hermes.answer = { text, _ in text.hasPrefix("[") ? "NO_REPLY" : "Hotel A, Hotel B" }
        let (link, tasks, inbox) = try running(hermes)
        let (agents, researcher, _) = try team()
        tasks.agent = { agents.find($0) }
        _ = try link.message(chat: "42", text: "hi")
        let first = try tasks.start(title: "Hotels", prompt: "find hotels", chat: "42", delegation: .init(agent: researcher, caller: BackgroundTasks.mainAssistant, wake: false)).get()
        XCTAssertTrue(waitFor { tasks.task(id: first.id)?.status == .finished })
        XCTAssertTrue(waitFor { inbox.messages.count == 1 })

        let again = try tasks.retry(id: first.id).get()
        XCTAssertEqual(again.agent, researcher.id)
        XCTAssertEqual(again.agentName, "Researcher")
        XCTAssertEqual(again.wake, false)
        XCTAssertEqual(again.delegatedBy, BackgroundTasks.mainAssistant)
        XCTAssertEqual(again.agentSession, researcher.chatKey)
        XCTAssertTrue(waitFor { tasks.task(id: again.id)?.status == .finished })
        let rerun = try XCTUnwrap(hermes.requests.last { $0.header("X-Hermes-Session-Key")?.hasPrefix("background-task-\(again.id)-") == true })
        XCTAssertTrue(content(rerun).contains("You are \"Researcher\""), "the retry runs in the agent's role, not as a plain task")
        XCTAssertTrue(content(rerun).contains("This retries background task #\(first.id)"))
        XCTAssertTrue(waitFor { inbox.messages.count == 2 })
        XCTAssertTrue(inbox.messages.last?.1.hasPrefix("**Researcher finished:** Hotels") == true, inbox.messages.last?.1 ?? "")

        XCTAssertTrue(agents.remove(id: researcher.id))
        guard case let .failure(gone) = tasks.retry(id: first.id) else {
            return XCTFail("a job can't be retried in the role of an agent that was removed")
        }
        XCTAssertEqual(gone.message, "Researcher this job was delegated to no longer exists; start it again with another agent")
    }

    func testAPlainTaskRetriesAsBefore() throws {
        let hermes = FakeHermes()
        let (_, tasks, _) = try running(hermes)
        let first = try tasks.start(title: "Deploy", prompt: "deploy it", chat: "42").get()
        XCTAssertTrue(waitFor { tasks.task(id: first.id)?.status == .finished })
        let again = try tasks.retry(id: first.id).get()
        XCTAssertNil(again.agent)
        XCTAssertNil(again.delegatedBy)
        XCTAssertEqual(again.chat, "42")
        XCTAssertTrue(waitFor { tasks.task(id: again.id)?.status == .finished })
    }

    func testAWakeThatEndsDoesNotResetTheDepthOfOneStillRunning() throws {
        let hermes = FakeHermes()
        let (link, tasks, _) = try running(hermes)
        let (_, researcher, writer) = try team()
        let wakes = Box(0)
        let depth = Box<Int?>(nil)
        hermes.answer = { text, _ in
            guard text.hasPrefix("[Researcher finished") || text.hasPrefix("[Writer finished") else {
                return "report"
            }
            var number = 0
            wakes.update {
                $0 += 1
                number = $0
            }
            if number == 1 {
                Thread.sleep(forTimeInterval: 0.6)
            } else if number == 2 {
                depth.value = (try? tasks.start(title: "Follow-up", prompt: "x", chat: "42", delegation: .init(agent: writer, caller: BackgroundTasks.mainAssistant, wake: false)).get())?.depth
            }
            return "NO_REPLY"
        }
        _ = try link.message(chat: "42", text: "hi")
        _ = try tasks.start(title: "Hotels", prompt: "find hotels", chat: "42", delegation: .init(agent: researcher, caller: BackgroundTasks.mainAssistant, wake: true)).get()
        _ = try tasks.start(title: "Word it", prompt: "write it", chat: "42", delegation: .init(agent: writer, caller: BackgroundTasks.mainAssistant, wake: true)).get()
        XCTAssertTrue(waitFor { wakes.value >= 2 && depth.value != nil })
        XCTAssertEqual(depth.value, 1, "a job started from the second wake is one level down, also when the first wake ended meanwhile")
        XCTAssertTrue(waitFor { tasks.all.allSatisfy { $0.status != .running } })
    }

    func testANoteAboutAJobSaysWhoPassedItOn() {
        var task = BackgroundTask(id: 8, title: "Word it", prompt: "x", chat: "42", startedAt: Date())
        XCTAssertNil(BackgroundTasks.delegatedNote(task, "finished"))
        task.agentName = "Writer"
        XCTAssertEqual(BackgroundTasks.delegatedNote(task, "finished"), "Writer finished the job you delegated, #8 \"Word it\"")
        task.relay = "Researcher"
        XCTAssertEqual(BackgroundTasks.delegatedNote(task, "couldn't finish"), "Writer couldn't finish job #8 \"Word it\", which Researcher passed on while working on the job you delegated")
        task.relay = "Writer"
        XCTAssertEqual(BackgroundTasks.delegatedNote(task, "finished"), "Writer finished the job you delegated, #8 \"Word it\"")
    }

    func testATaskSavedBeforeJobsCouldBePassedOnStillLoads() throws {
        let old = #"{"id": 3, "title": "Hotels", "prompt": "find hotels", "chat": "42", "startedAt": 700000000, "status": "finished", "attempts": 1, "agent": 2, "agentName": "Researcher", "wake": true, "depth": 0}"#
        let task = try JSONDecoder().decode(BackgroundTask.self, from: Data(old.utf8))
        XCTAssertNil(task.relay)
        XCTAssertNil(task.delegatedBy)
        XCTAssertEqual(task.agentName, "Researcher")
    }
}
