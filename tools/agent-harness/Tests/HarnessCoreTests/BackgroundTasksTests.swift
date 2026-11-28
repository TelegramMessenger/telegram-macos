import XCTest
import ImageIO
import CoreGraphics
@testable import HarnessCore

final class BackgroundTasksTests: XCTestCase {
    private final class Inbox {
        private let lock = NSLock()
        private var items: [(String, String)] = []
        var connected = true
        var refuse = 0

        var widgets: [[String: Any]] = []
        var files: [[String: Any]] = []

        func deliver(_ params: [String: Any]) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if refuse > 0 {
                refuse -= 1
                return false
            }
            if let widget = params["widget"] as? [String: Any] {
                widgets.append(widget)
            }
            if let file = params["file"] as? [String: Any] {
                files.append(file)
            }
            items.append((params["chat"] as? String ?? "", params["text"] as? String ?? ""))
            return true
        }

        var messages: [(String, String)] {
            lock.lock()
            defer { lock.unlock() }
            return items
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

    func testACommandFromAGuestMentionIsListedEndsDoneOrFailedClearsAndStopsThroughTheChat() throws {
        let hermes = FakeHermes()
        hermes.hangs = { _ in true }
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let inbox = Inbox()
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("tasks-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let tasks = BackgroundTasks(url: url, journal: Journal(url: nil), link: { link }, isAppConnected: { inbox.connected }, deliver: inbox.deliver)
        let lock = NSLock()
        var stops: [Int] = []
        func stopper(_ id: Int) -> () -> Void {
            return {
                lock.lock()
                stops.append(id)
                lock.unlock()
            }
        }

        let done = tasks.track(title: "Fix this animation", prompt: "send claude code to fix this animation", chat: "-1001", source: "Team", session: "-268270000000000001", stop: stopper(1))
        XCTAssertEqual(tasks.all.last?.id, done.id)
        XCTAssertEqual(tasks.task(id: done.id)?.status, .running, "it shows while it runs")
        XCTAssertEqual(done.json["title"] as? String, "Fix this animation")
        XCTAssertEqual(done.json["source"] as? String, "Team", "the source is the chat it came from")
        XCTAssertEqual(tasks.task(id: done.id)?.detailJSON["chat"] as? String, "-1001")
        tasks.noteTracked(done.id, step: ["type": "status", "text": "Starting Claude Code"])
        XCTAssertEqual(tasks.task(id: done.id)?.transcript?.map(\.text), ["Starting Claude Code"], "its log shows in the task's detail")
        XCTAssertFalse(tasks.remove(id: done.id), "a running one isn't cleared")
        tasks.finishTracked(done.id, result: "Started a Claude Code task.", failed: false)
        let finished = try XCTUnwrap(tasks.task(id: done.id))
        XCTAssertEqual(finished.status, .finished)
        XCTAssertEqual(finished.result, "Started a Claude Code task.")
        XCTAssertNotNil(finished.json["seconds"], "with its duration")
        if case .success = tasks.retry(id: done.id) {
            XCTFail("a command from a chat isn't retried as a background task")
        }
        XCTAssertTrue(tasks.remove(id: done.id), "Clear removes it")
        XCTAssertNil(tasks.task(id: done.id))

        let failed = tasks.track(title: "Weather", prompt: "weather", chat: "-1001", source: "Team", session: "-268270000000000002", stop: stopper(2))
        tasks.finishTracked(failed.id, result: "⚠️ The model didn't answer", failed: true)
        XCTAssertEqual(tasks.task(id: failed.id)?.status, .failed)

        let stopped = tasks.track(title: "Long one", prompt: "long", chat: "-1001", source: "Team", session: "-268270000000000003", stop: stopper(3))
        guard case .success = tasks.stop(id: stopped.id) else {
            return XCTFail("stop works from the list")
        }
        XCTAssertEqual(tasks.task(id: stopped.id)?.status, .stopped)
        tasks.finishTracked(stopped.id, result: "late", failed: false)
        XCTAssertEqual(tasks.task(id: stopped.id)?.status, .stopped, "a late finish doesn't undo the stop")
        lock.lock()
        XCTAssertEqual(stops, [3], "only the stopped one hears it, once")
        lock.unlock()

        let interrupted = tasks.track(title: "Cut off", prompt: "x", chat: "-1001", source: "Team", session: "-268270000000000004", stop: stopper(4))
        let reloaded = BackgroundTasks(url: url, journal: Journal(url: nil), link: { link }, isAppConnected: { inbox.connected }, deliver: inbox.deliver)
        XCTAssertEqual(reloaded.task(id: interrupted.id)?.status, .failed, "a restart can't resume a chat command")
        XCTAssertEqual(reloaded.task(id: interrupted.id)?.result, BackgroundTasks.externalRestarted)
        XCTAssertFalse(reloaded.hasInterrupted)

        let handedOff = tasks.track(title: "Fix the build", prompt: "fix the build", chat: "-1001", source: "Team", session: "42", stop: stopper(5))
        guard case let .success(long) = tasks.start(title: "Fix the build in Xcode", prompt: "x", chat: "42") else {
            return XCTFail("the command hands off to a background task")
        }
        XCTAssertNil(tasks.task(id: handedOff.id), "one row: the background task takes the command's place")
        XCTAssertEqual(tasks.all.filter { $0.status == .running && $0.id != interrupted.id }.map(\.id), [long.id])
        _ = tasks.stop(id: long.id)
        lock.lock()
        XCTAssertFalse(stops.contains(5))
        lock.unlock()
    }

    func testOnlyTheNewestFinishedTasksAreKept() throws {
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let inbox = Inbox()
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("tasks-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let tasks = BackgroundTasks(url: url, journal: Journal(url: nil), link: { link }, isAppConnected: { inbox.connected }, deliver: inbox.deliver)
        let total = BackgroundTasks.maxKept + 3
        for index in 1 ... total {
            guard case .success = tasks.start(title: "Task \(index)", prompt: "x", chat: "42") else {
                return XCTFail("task \(index) should start")
            }
            XCTAssertTrue(waitFor { tasks.all.allSatisfy { $0.status != .running } })
        }
        XCTAssertEqual(tasks.all.count, BackgroundTasks.maxKept)
        XCTAssertEqual(tasks.all.map(\.id).min(), total - BackgroundTasks.maxKept + 1, "the oldest go first")
        let reloaded = BackgroundTasks(url: url, journal: Journal(url: nil), link: { link }, isAppConnected: { inbox.connected }, deliver: inbox.deliver)
        XCTAssertEqual(reloaded.all.count, BackgroundTasks.maxKept)
        guard case let .success(next) = reloaded.start(title: "Next", prompt: "x", chat: "42") else {
            return XCTFail("a new task starts after pruning")
        }
        XCTAssertEqual(next.id, total + 1, "ids keep counting up")
    }

    func testALongTaskIsNotDroppedFromTheListByNewerOnes() throws {
        let hermes = FakeHermes()
        hermes.hangs = { request in String(decoding: request.body, as: UTF8.self).contains("the long one") }
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let inbox = Inbox()
        let tasks = BackgroundTasks(url: nil, journal: Journal(url: nil), link: { link }, isAppConnected: { inbox.connected }, deliver: inbox.deliver)
        guard case let .success(long) = tasks.start(title: "Long", prompt: "the long one", chat: "42") else {
            return XCTFail("the long task should start")
        }
        XCTAssertTrue(waitFor { link.isRunning(chat: BackgroundTasks.runKey(long)) })
        for index in 1 ... BackgroundTasks.maxKept + 2 {
            guard case .success = tasks.start(title: "Short \(index)", prompt: "x", chat: "42") else {
                return XCTFail("task \(index) should start")
            }
            XCTAssertTrue(waitFor { tasks.all.filter { $0.id != long.id }.allSatisfy { $0.status != .running } })
        }
        XCTAssertEqual(tasks.task(id: long.id)?.status, .running, "a task still working keeps its place, so its report isn't thrown away")
        _ = tasks.stop(id: long.id)
    }

    func testTaskRunsInItsOwnSessionAndReportsToTheChat() throws {
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let inbox = Inbox()
        let tasks = BackgroundTasks(journal: Journal(url: nil), link: { link }, isAppConnected: { inbox.connected }, deliver: inbox.deliver)

        guard case .failure = tasks.start(title: "Early", prompt: "x") else {
            return XCTFail("a task needs a chat to report to")
        }
        _ = try link.message(chat: "42", text: "hi")
        guard case let .success(task) = tasks.start(title: "Weather bot", prompt: "deploy it") else {
            return XCTFail("the task should start")
        }
        XCTAssertEqual(task.chat, "42")
        XCTAssertTrue(waitFor { !inbox.messages.isEmpty })
        XCTAssertEqual(inbox.messages.first?.0, "42")
        XCTAssertTrue(inbox.messages.first?.1.hasPrefix("**Background task done:** Weather bot") == true)
        XCTAssertEqual(tasks.all.first?.status, .finished)

        let background = hermes.requests.filter { $0.header("X-Hermes-Session-Key")?.hasPrefix("background-task-1-") == true }
        XCTAssertEqual(background.count, 1)
        XCTAssertTrue(background.first?.startedFresh == true)
        XCTAssertNil(background.first?.header("X-Hermes-Session-Id"), "a background run lets Hermes name the session, so sub-agents answer in the same turn")
        let backgroundText = ((try? JSONSerialization.jsonObject(with: background.first?.body ?? Data())) as? [String: Any]).flatMap { ($0["messages"] as? [[String: Any]])?.last?["content"] as? String } ?? ""
        XCTAssertNotNil(link.chat(forAgentSession: AgentLink.derivedSessionId(backgroundText)), "the id Hermes derives is known to Dictator before the request goes out")

        _ = try link.message(chat: "42", text: "what happened?")
        let last = try XCTUnwrap(hermes.requests.last)
        let content = ((try JSONSerialization.jsonObject(with: last.body) as? [String: Any])?["messages"] as? [[String: Any]])?.last?["content"] as? String
        XCTAssertTrue(content?.contains("Background task #1 \"Weather bot\" finished") == true)
        XCTAssertTrue(content?.hasSuffix("what happened?") == true)
        _ = try link.message(chat: "42", text: "again")
        let again = ((try JSONSerialization.jsonObject(with: hermes.requests.last!.body) as? [String: Any])?["messages"] as? [[String: Any]])?.last?["content"] as? String
        XCTAssertEqual(again, "again")
    }

    func testRetryRunsTheTaskAgainInItsChatAndReusesItsWork() throws {
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let inbox = Inbox()
        let tasks = BackgroundTasks(journal: Journal(url: nil), link: { link }, isAppConnected: { inbox.connected }, deliver: inbox.deliver)
        _ = try link.message(chat: "42", text: "hi")
        guard case let .success(first) = tasks.start(title: "Capybara", prompt: "make a 3D capybara") else {
            return XCTFail("the task should start")
        }
        XCTAssertTrue(waitFor { tasks.all.first?.status == .finished })
        _ = try link.message(chat: "77", text: "elsewhere")
        guard case .failure = tasks.retry(id: 99) else {
            return XCTFail("unknown task")
        }
        guard case let .success(again) = tasks.retry(id: first.id) else {
            return XCTFail("a finished task can be retried")
        }
        XCTAssertEqual(again.chat, "42")
        XCTAssertEqual(again.title, "Capybara")
        XCTAssertTrue(again.prompt.contains("retries background task #\(first.id)"))
        XCTAssertTrue(again.prompt.hasSuffix("Original task:\nmake a 3D capybara"))
        XCTAssertTrue(waitFor { tasks.all.last?.status == .finished })
        guard case let .success(third) = tasks.retry(id: again.id) else {
            return XCTFail("a retry can be retried")
        }
        XCTAssertTrue(third.prompt.hasSuffix("Original task:\nmake a 3D capybara"))
        XCTAssertTrue(third.prompt.hasPrefix("This retries background task #\(again.id)."))
    }

    func testAStoppedJobThatIsStillWindingDownStartsNothingNew() throws {
        let usual = AgentLink.runIdWait
        AgentLink.runIdWait = 4
        addTeardownBlock {
            AgentLink.runIdWait = usual
        }
        let hermes = FakeHermes()
        hermes.hangs = { ($0.header("X-Hermes-Session-Key") ?? "").hasPrefix("background-task-") }
        hermes.namesRunAfter = 30
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let tasks = BackgroundTasks(journal: Journal(url: nil), link: { link }, isAppConnected: { true }, deliver: { _ in true })
        _ = try link.message(chat: "42", text: "hello", onDelta: { _ in })
        XCTAssertEqual(link.lastChat, "42")
        let task = try tasks.start(title: "Dig", prompt: "wait", chat: "42").get()
        let key = BackgroundTasks.runKey(task)
        addTeardownBlock {
            _ = link.cancel(chat: key)
        }
        XCTAssertTrue(waitFor { link.isRunning(chat: key) })
        guard case .success = tasks.stop(id: task.id) else {
            return XCTFail("a running job can be stopped")
        }
        XCTAssertTrue(link.isRunning(chat: key), "the stopped job's request is still open")
        guard case let .failure(refused) = tasks.start(title: "More", prompt: "wait") else {
            return XCTFail("nobody else is answering, so the call is the stopped job's, and it starts nothing as the chat it came from")
        }
        XCTAssertEqual(refused.message, BackgroundTasks.endedParent)
        XCTAssertEqual(tasks.all.filter { $0.status == .running }.count, 0)
        XCTAssertEqual(tasks.callingCaller(tool: "delegate_to_agent"), ActiveCaller(ambiguous: true), "nor is it the chat for the task tools, so it hands no job to an agent and asks none as the chat's assistant")
    }

    func testAJobStoppedBeforeItsRequestBeganDoesNotRun() throws {
        let hermes = FakeHermes()
        hermes.hang = true
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let gate = DispatchSemaphore(value: 0)
        let lock = NSLock()
        var held = false
        let tasks = BackgroundTasks(journal: Journal(url: nil), link: { link }, isAppConnected: { true }, report: { _ in
            guard !Thread.isMainThread else {
                return
            }
            lock.lock()
            let first = !held
            held = true
            lock.unlock()
            if first {
                _ = gate.wait(timeout: .now() + 10)
            }
        }, deliver: { _ in true })
        let task = try tasks.start(title: "Dig", prompt: "wait", chat: "42").get()
        let key = BackgroundTasks.runKey(task)
        addTeardownBlock {
            _ = link.cancel(chat: key)
        }
        XCTAssertTrue(waitFor {
            lock.lock()
            defer { lock.unlock() }
            return held
        }, "the job is about to send its request")
        XCTAssertFalse(link.isRunning(chat: key))
        guard case .success = tasks.stop(id: task.id) else {
            return XCTFail("a job that hasn't reached the agent yet can be stopped")
        }
        gate.signal()
        Thread.sleep(forTimeInterval: 0.6)
        XCTAssertFalse(link.isRunning(chat: key), "the stop came before the request, and the request must not go out after it")
        XCTAssertFalse(hermes.requests.contains { $0.header("X-Hermes-Session-Key") == key })
        XCTAssertEqual(tasks.task(id: task.id)?.status, .stopped)
    }

    func testTasksAndFilesGoToTheChatThatIsTalkingNotTheLastOneThatSpoke() throws {
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let inbox = Inbox()
        let tasks = BackgroundTasks(journal: Journal(url: nil), link: { link }, isAppConnected: { inbox.connected }, deliver: inbox.deliver)
        hermes.hangs = { $0.header("X-Hermes-Session-Key") != "telegram-chat-990001" }
        Thread.detachNewThread { _ = try? link.message(chat: "42", text: "start a background task", onDelta: { _ in }) }
        XCTAssertTrue(waitFor { link.isRunning(chat: "42") })
        _ = try link.message(chat: "990001", text: "a quick test", onDelta: { _ in })
        XCTAssertFalse(link.isRunning(chat: "990001"))
        XCTAssertEqual(link.lastChat, "990001")
        guard case let .success(task) = tasks.start(title: "Footer", prompt: "redo the footer") else {
            return XCTFail("the task should start")
        }
        XCTAssertEqual(task.chat, "42", "the chat still answering asked for the task")
        _ = link.cancel(chat: "42")
        XCTAssertTrue(waitFor { !link.isRunning(chat: "42") && link.runningCount == 1 })
        guard case .success = tasks.sendFile(name: "footer.png", data: Data([1, 2, 3]), caption: "") else {
            return XCTFail("the file should be sent")
        }
        XCTAssertEqual(inbox.messages.last?.0, "42", "a file from a background task goes to the task's chat")
        _ = tasks.stop(id: task.id)
    }

    func testWhenTwoChatsTalkAtOnceTheTaskGoesToTheOneThatCalledTheTool() throws {
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let inbox = Inbox()
        let tasks = BackgroundTasks(journal: Journal(url: nil), link: { link }, isAppConnected: { inbox.connected }, deliver: inbox.deliver)
        hermes.hang = true
        Thread.detachNewThread { _ = try? link.message(chat: "42", text: "make it a background task", onDelta: { _ in }) }
        XCTAssertTrue(waitFor { link.isRunning(chat: "42") })
        Thread.detachNewThread { _ = try? link.message(chat: "990006", text: "a quick test", onDelta: { _ in }) }
        XCTAssertTrue(waitFor { link.isRunning(chat: "990006") })
        XCTAssertEqual(link.lastChat, "990006")
        link.noteProgress(["type": "tool", "id": "a", "tool": "terminal", "status": "running"], key: "990006")
        link.noteProgress(["type": "tool", "id": "b", "tool": "mcp_tasks_start_background_task", "status": "running"], key: "42")
        guard case let .success(task) = tasks.start(title: "Market cap", prompt: "add the 24h change") else {
            return XCTFail("the task should start")
        }
        XCTAssertEqual(task.chat, "42", "the chat whose agent called start_background_task gets the task, not the one that spoke last")
        link.noteProgress(["type": "tool", "id": "b", "status": "completed"], key: "42")
        link.noteProgress(["type": "tool", "id": "c", "tool": "mcp_plugins_send_file", "status": "running"], key: "990006")
        guard case .success = tasks.sendFile(name: "test.txt", data: Data([1]), caption: "") else {
            return XCTFail("the file should be sent")
        }
        XCTAssertEqual(inbox.messages.last?.0, "990006")
        link.noteProgress(["type": "tool", "id": "d", "tool": "tool_call", "status": "running", "label": "start_background_task"], key: "990006")
        link.noteProgress(["type": "tool", "id": "e", "tool": "tool_call", "status": "running", "label": "send_widget"], key: "42")
        guard case let .success(second) = tasks.start(title: "Second", prompt: "another") else {
            return XCTFail("the second task should start")
        }
        XCTAssertEqual(second.chat, "990006", "Hermes calls MCP tools through tool_call; its label names the tool")
        _ = tasks.stop(id: second.id)
        _ = tasks.stop(id: task.id)
        _ = link.cancel(chat: "42")
        _ = link.cancel(chat: "990006")
    }

    func testTranscriptRecordsStepsAndTextAndDropsTheFinalReport() {
        var entries: [BackgroundTask.Entry] = []
        let start = Date(timeIntervalSince1970: 1000)
        BackgroundTask.record(text: "Let me look. ", into: &entries, now: start)
        BackgroundTask.record(text: "Searching.", into: &entries, now: start)
        BackgroundTask.record(["type": "tool", "id": "c1", "tool": "web_search", "emoji": "🔍", "status": "running", "label": "capybara model"], into: &entries, now: start.addingTimeInterval(1))
        BackgroundTask.record(["type": "status", "text": "Compressing context"], into: &entries, now: start.addingTimeInterval(2))
        BackgroundTask.record(["type": "status", "text": "Compressing context"], into: &entries, now: start.addingTimeInterval(2))
        BackgroundTask.record(["type": "tool", "id": "c1", "status": "completed"], into: &entries, now: start.addingTimeInterval(4))
        BackgroundTask.record(["type": "tool", "id": "c2", "tool": "terminal", "status": "running"], into: &entries, now: start.addingTimeInterval(5))
        BackgroundTask.record(text: "  Sent the file.  ", into: &entries, now: start.addingTimeInterval(9))
        XCTAssertEqual(entries.map(\.kind), [.text, .tool, .status, .tool, .text])
        XCTAssertEqual(entries[0].text, "Let me look. Searching.")
        XCTAssertEqual(entries[1].tool, "web_search")
        XCTAssertEqual(entries[1].text, "capybara model")
        XCTAssertEqual(entries[1].ended, start.addingTimeInterval(4))
        XCTAssertNil(entries[3].ended)

        BackgroundTask.settle(&entries, result: "Sent the file.", now: start.addingTimeInterval(10))
        XCTAssertEqual(entries.map(\.kind), [.text, .tool, .status, .tool], "the final text is the result, shown on its own")
        XCTAssertEqual(entries[3].ended, start.addingTimeInterval(10))
        XCTAssertEqual(entries[3].json["tool"] as? String, "terminal")

        for index in 0..<(BackgroundTask.maxEntries + 20) {
            BackgroundTask.record(["type": "tool", "id": "x\(index)", "tool": "terminal", "status": "completed"], into: &entries)
        }
        XCTAssertEqual(entries.count, BackgroundTask.maxEntries)
        XCTAssertEqual(entries.last?.call, "x\(BackgroundTask.maxEntries + 19)")
    }

    func testTaskDetailHasTheOriginalPromptTheTranscriptAndTheFullResult() throws {
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let inbox = Inbox()
        let tasks = BackgroundTasks(journal: Journal(url: nil), link: { link }, isAppConnected: { inbox.connected }, deliver: inbox.deliver)
        _ = try link.message(chat: "42", text: "hi")
        hermes.hang = true
        guard case let .success(task) = tasks.start(title: "Render", prompt: "render a capybara") else {
            return XCTFail("the task should start")
        }
        XCTAssertTrue(waitFor { tasks.task(id: task.id)?.transcript?.contains { $0.kind == .tool && $0.tool == "terminal" } == true })
        guard case .success = tasks.stop(id: task.id) else {
            return XCTFail("stop should work")
        }
        let stopped = try XCTUnwrap(tasks.task(id: task.id))
        XCTAssertNotNil(stopped.transcript?.first?.ended, "stopping settles the running steps")
        hermes.hang = false
        guard case let .success(again) = tasks.retry(id: task.id) else {
            return XCTFail("retry should start")
        }
        XCTAssertTrue(waitFor { tasks.task(id: again.id)?.status == .finished })
        let detail = try XCTUnwrap(tasks.task(id: again.id)).detailJSON
        XCTAssertEqual(detail["prompt"] as? String, "render a capybara")
        XCTAssertEqual(detail["chat"] as? String, "42")
        XCTAssertTrue((detail["result"] as? String)?.hasPrefix("echo:") == true)
        XCTAssertNotNil(detail["ended"])
        XCTAssertEqual((detail["transcript"] as? [[String: Any]])?.count, 0, "the streamed reply is the result, not a transcript line")
        XCTAssertNil(tasks.task(id: 99))
    }

    func testTaskProgressIsReportedAndStopEndsTheSession() throws {
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let inbox = Inbox()
        let lock = NSLock()
        var reports: [[String: Any]] = []
        let tasks = BackgroundTasks(journal: Journal(url: nil), link: { link }, isAppConnected: { inbox.connected }, report: { params in
            lock.lock()
            reports.append(params)
            lock.unlock()
        }, deliver: inbox.deliver)
        let snapshot: () -> [[String: Any]] = {
            lock.lock()
            defer { lock.unlock() }
            return reports
        }
        _ = try link.message(chat: "42", text: "hi")

        guard case .success = tasks.start(title: "Quick", prompt: "x") else {
            return XCTFail("the task should start")
        }
        XCTAssertTrue(waitFor { snapshot().contains { $0["state"] as? String == "done" } })
        XCTAssertEqual(snapshot().first?["state"] as? String, "running")
        XCTAssertEqual(snapshot().first?["chat"] as? String, "42")
        XCTAssertEqual(snapshot().first?["title"] as? String, "Quick")
        XCTAssertTrue(inbox.messages.first?.1.contains("echo:") == true, "the streamed reply is the report")

        hermes.hang = true
        guard case let .success(task) = tasks.start(title: "Long render", prompt: "render") else {
            return XCTFail("the task should start")
        }
        XCTAssertTrue(waitFor { snapshot().contains { $0["task"] as? Int == task.id && ($0["progress"] as? [String: Any])?["status"] as? String == "running" } })
        XCTAssertEqual(link.runningCount, 1, "a running background task counts as answering")
        guard case .success = tasks.stop(id: task.id) else {
            return XCTFail("stop should work")
        }
        XCTAssertTrue(waitFor { link.runningCount == 0 }, "stopping ends the Hermes turn")
        XCTAssertEqual(snapshot().last?["state"] as? String, "stopped")
        XCTAssertEqual(tasks.all.last?.status, .stopped)
    }

    func testTasksSurviveARestartAndResumeWhenTheAgentIsBack() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("tasks-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("tasks.json")
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        _ = try link.message(chat: "42", text: "hi")
        let task = BackgroundTask(id: 4, title: "Deploy", prompt: "ship it", chat: "42", startedAt: Date())
        let stored: [String: Any] = ["tasks": [try JSONSerialization.jsonObject(with: JSONEncoder().encode(task))], "outbox": [["chat": "42", "text": "an undelivered report"]], "nextId": 5]
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: stored).write(to: url)

        let inbox = Inbox()
        let tasks = BackgroundTasks(url: url, journal: Journal(url: nil), link: { link }, isAppConnected: { inbox.connected }, deliver: inbox.deliver)
        XCTAssertEqual(tasks.all.first?.status, .running)
        XCTAssertTrue(tasks.hasPendingDeliveries)
        tasks.resumeInterrupted()
        XCTAssertTrue(waitFor { inbox.messages.count == 2 })
        XCTAssertEqual(inbox.messages.first?.1, "an undelivered report")
        XCTAssertTrue(inbox.messages.last?.1.hasPrefix("**Background task done:** Deploy") == true)
        let resumed = try XCTUnwrap(hermes.requests.last { $0.header("X-Hermes-Session-Key")?.hasPrefix("background-task-4-") == true })
        XCTAssertTrue(resumed.header("X-Hermes-Session-Key")?.hasSuffix("-2") == true)
        XCTAssertTrue(String(decoding: resumed.body, as: UTF8.self).contains("interrupted by a restart"))

        let reloaded = BackgroundTasks(url: url, journal: Journal(url: nil), link: { link }, isAppConnected: { true }, deliver: { _ in true })
        XCTAssertEqual(reloaded.all.first?.status, .finished)
        XCTAssertEqual(reloaded.all.first?.attempts, 2)
        XCTAssertFalse(reloaded.hasPendingDeliveries)
        guard case let .success(next) = reloaded.start(title: "Next", prompt: "x") else {
            return XCTFail("a new task should start")
        }
        XCTAssertEqual(next.id, 5)
    }

    func testEmptyOutboxMessagesNeverBlockLaterDeliveries() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("tasks-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("tasks.json")
        let stored: [String: Any] = ["tasks": [], "outbox": [["chat": "42", "text": " \n"], ["chat": "42", "text": "a real report"]], "nextId": 1]
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: stored).write(to: url)

        let inbox = Inbox()
        let tasks = BackgroundTasks(url: url, journal: Journal(url: nil), link: { nil }, isAppConnected: { inbox.connected }, deliver: inbox.deliver)
        tasks.post(chat: "42", text: "")
        tasks.post(chat: "42", text: "after")
        XCTAssertTrue(waitFor { inbox.messages.count == 2 })
        XCTAssertEqual(inbox.messages.map(\.1), ["a real report", "after"])
    }

    func testAMessageTelegramKeepsRefusingIsDroppedSoLaterOnesStillArrive() {
        let lock = NSLock()
        var tries = 0
        var delivered: [String] = []
        let tasks = BackgroundTasks(journal: Journal(url: nil), link: { nil }, isAppConnected: { true }) { params in
            lock.lock()
            defer { lock.unlock() }
            if params["chat"] as? String == "13" {
                tries += 1
                return false
            }
            delivered.append(params["text"] as? String ?? "")
            return true
        }
        tasks.deliveryPause = 0.005
        tasks.post(chat: "13", text: "to a chat Telegram can't open")
        tasks.post(chat: "42", text: "next")
        XCTAssertTrue(waitFor { lock.lock(); defer { lock.unlock() }; return delivered == ["next"] })
        lock.lock()
        XCTAssertEqual(tries, BackgroundTasks.maxDeliveryAttempts)
        lock.unlock()
        XCTAssertFalse(tasks.hasPendingDeliveries)
    }

    func testAMessageWaitsForTelegramWithoutUsingUpItsTries() {
        let lock = NSLock()
        var connected = false
        var delivered: [String] = []
        let tasks = BackgroundTasks(journal: Journal(url: nil), link: { nil }, isAppConnected: { lock.lock(); defer { lock.unlock() }; return connected }) { params in
            lock.lock()
            defer { lock.unlock() }
            delivered.append(params["text"] as? String ?? "")
            return true
        }
        tasks.deliveryPause = 0.005
        tasks.post(chat: "42", text: "done")
        Thread.sleep(forTimeInterval: Double(BackgroundTasks.maxDeliveryAttempts) * 0.005 * 6 + 0.2)
        XCTAssertTrue(tasks.hasPendingDeliveries, "an app that isn't there doesn't count as refusing")
        lock.lock()
        connected = true
        lock.unlock()
        XCTAssertTrue(waitFor { lock.lock(); defer { lock.unlock() }; return delivered == ["done"] })
    }

    func testAMessageTelegramTookIsNeverSentTwiceButARefusalIsDropped() {
        let broker = ActionBroker(journal: Journal(url: nil))
        let lock = NSLock()
        var refuse = false
        let app = FakeApp(broker: broker) { request in
            guard request.action == BackgroundTasks.assistantEvent else {
                return .success(Data("{}".utf8))
            }
            lock.lock()
            defer { lock.unlock() }
            return refuse ? .failure("no handler for assistant_message") : nil
        }
        defer { app.stop() }
        app.waitUntilConnected()
        let tasks = BackgroundTasks(journal: Journal(url: nil), broker: broker) { nil }
        tasks.deliveryPause = 0.005
        tasks.deliveryAnswer?.timeout = 0.05
        tasks.post(chat: "42", text: "done")
        XCTAssertTrue(waitFor { !tasks.hasPendingDeliveries }, "Telegram took the message and queued its post; a late answer isn't a reason to post it again")
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertEqual(app.handled.filter { $0 == BackgroundTasks.assistantEvent }.count, 1, "one message, one post")
        lock.lock()
        refuse = true
        lock.unlock()
        tasks.post(chat: "42", text: "again")
        XCTAssertTrue(waitFor { !tasks.hasPendingDeliveries }, "a message Telegram refuses is still dropped in the end")
    }

    func testOnlyBrokerFailuresWithoutAnAnswerCountAsUnanswered() {
        XCTAssertTrue(BackgroundTasks.isUnanswered(ActionBrokerError.timedOut.description))
        XCTAssertTrue(BackgroundTasks.isUnanswered(ActionBrokerError.appNotConnected.description))
        XCTAssertTrue(BackgroundTasks.isUnanswered(ActionBrokerError.appStopped.description))
        XCTAssertFalse(BackgroundTasks.isUnanswered("chat not found"))
        XCTAssertFalse(BackgroundTasks.isUnanswered(ActionBrokerError.unconfirmed.description), "Telegram took it")
    }

    func testTaskInterruptedTooOftenFails() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("tasks-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("tasks.json")
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        var task = BackgroundTask(id: 1, title: "Loop", prompt: "x", chat: "42", startedAt: Date())
        task.attempts = BackgroundTasks.maxAttempts
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: ["tasks": [try JSONSerialization.jsonObject(with: JSONEncoder().encode(task))], "outbox": [], "nextId": 2]).write(to: url)
        let inbox = Inbox()
        let tasks = BackgroundTasks(url: url, journal: Journal(url: nil), link: { link }, isAppConnected: { true }, deliver: inbox.deliver)
        tasks.resumeInterrupted()
        XCTAssertTrue(waitFor { !inbox.messages.isEmpty })
        XCTAssertTrue(inbox.messages[0].1.hasPrefix("**Background task failed:** Loop"))
        XCTAssertEqual(tasks.all.first?.status, .failed)
    }

    func testReportsWaitForTelegramAndFailuresAreReported() throws {
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        _ = try link.message(chat: "7", text: "hi")
        let inbox = Inbox()
        inbox.refuse = 1
        let tasks = BackgroundTasks(journal: Journal(url: nil), link: { link }, isAppConnected: { inbox.connected }, deliver: inbox.deliver)
        hermes.status = 500
        guard case .success = tasks.start(title: "Broken", prompt: "fail") else {
            return XCTFail("the task should start")
        }
        XCTAssertTrue(waitFor { !inbox.messages.isEmpty })
        XCTAssertTrue(inbox.messages[0].1.hasPrefix("**Background task failed:** Broken"))
        XCTAssertEqual(tasks.all.first?.status, .failed)
        XCTAssertEqual(tasks.all.first?.json["status"] as? String, "failed")
    }

    func testRunningTasksAreLimited() throws {
        let hermes = FakeHermes()
        var silent: [Int32] = []
        var healthy = false
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil)) {
            guard healthy else {
                return try hermes.connect()
            }
            var fds: [Int32] = [0, 0]
            precondition(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0)
            silent.append(fds[1])
            return fds[0]
        }
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        _ = try link.message(chat: "7", text: "hi")
        healthy = true
        let tasks = BackgroundTasks(journal: Journal(url: nil), link: { link }, isAppConnected: { false }, deliver: { _ in false })
        guard case .failure = tasks.start(title: " ", prompt: "x") else {
            return XCTFail("a title is required")
        }
        for index in 1 ... BackgroundTasks.maxRunning {
            guard case .success = tasks.start(title: "Task \(index)", prompt: "wait") else {
                return XCTFail("task \(index) should start")
            }
        }
        guard case let .failure(error) = tasks.start(title: "One more", prompt: "wait") else {
            return XCTFail("only \(BackgroundTasks.maxRunning) tasks may run at once")
        }
        XCTAssertTrue(error.message.contains("already running"))
        XCTAssertEqual(tasks.all.map(\.status), Array(repeating: .running, count: BackgroundTasks.maxRunning))
        XCTAssertTrue(BackgroundTasks.instructions(tasks.all[0]).contains("Do not start other background tasks"))
        XCTAssertTrue(waitFor(5) { link.runningCount == BackgroundTasks.maxRunning }, "every task's run reached the agent, so a start made from outside any run isn't taken for the stopped one")
        XCTAssertFalse(tasks.remove(id: 1))
        guard case let .success(stopped) = tasks.stop(id: 1) else {
            return XCTFail("a running task can be stopped")
        }
        XCTAssertEqual(stopped.status, .stopped)
        guard case .failure = tasks.stop(id: 1) else {
            return XCTFail("a stopped task can't be stopped again")
        }
        let replacement = tasks.start(title: "Replacement", prompt: "wait")
        guard case .success = replacement else {
            return XCTFail("stopping frees a slot: \(replacement)")
        }
        Thread.sleep(forTimeInterval: 0.2)
        healthy = false
        silent.forEach { close($0) }
        XCTAssertTrue(waitFor { tasks.all.filter { $0.status == .running }.isEmpty }, "with the agent still answering /health, a dropped connection is a real failure")
        XCTAssertEqual(tasks.all.first?.status, .stopped)
        XCTAssertTrue(tasks.remove(id: 1))
        XCTAssertFalse(tasks.all.contains { $0.id == 1 })
    }

    func testSessionsStartOverWhenTheAgentChanges() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("sessions-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let first = AgentSessions(url: url, generation: "a")
        XCTAssertFalse(first.wasReset)
        first.set("s1", for: "42")
        XCTAssertEqual(AgentSessions(url: url, generation: "a").session(for: "42"), "s1")
        let changed = AgentSessions(url: url, generation: "b")
        XCTAssertTrue(changed.wasReset)
        XCTAssertNil(changed.session(for: "42"))
        XCTAssertNil(AgentSessions(url: url, generation: "b").session(for: "42"))
        XCTAssertNotEqual(GuestFiles.generation(config: .default), GuestFiles.generation(config: { var config = HarnessConfig.default; config.internet.toggle(); return config }()))
    }

    func testFilesAreDeliveredIntoTheConversation() throws {
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let inbox = Inbox()
        let tasks = BackgroundTasks(journal: Journal(url: nil), link: { link }, isAppConnected: { inbox.connected }, deliver: inbox.deliver)
        let handler = WidgetToolHandler(tasks: tasks, library: nil, journal: Journal(url: nil))
        let model = Data("#usda 1.0\n".utf8)
        let body = try JSONSerialization.data(withJSONObject: ["path": "/home/hermes/mac-files/dog.usda", "name": "dog.usda", "data": model.base64EncodedString(), "caption": " Your dog "])
        XCTAssertEqual(handler.call("send_file", body: body).body["ok"] as? Bool, false, "a file needs a chat")
        _ = try link.message(chat: "42", text: "make a dog")
        let reply = handler.call("send_file", body: body)
        XCTAssertEqual(reply.body["ok"] as? Bool, true)
        XCTAssertEqual(inbox.messages.last?.0, "42")
        XCTAssertEqual(inbox.messages.last?.1, "Your dog")
        XCTAssertEqual(inbox.files.last?["name"] as? String, "dog.usda")
        XCTAssertEqual((inbox.files.last?["data"] as? String).flatMap { Data(base64Encoded: $0) }, model)
        XCTAssertEqual(handler.call("send_file", body: Data("{\"path\":\"/x\"}".utf8)).body["ok"] as? Bool, false, "the guest must attach the file's bytes")
        XCTAssertTrue(ToolCatalog.widgets.tools.contains { $0["name"] as? String == "send_file" })
        XCTAssertTrue(GuestFiles.harnessMCP.contains(#"(SERVICE == "widgets" and action == "send_file")"#))
    }

    func testTableCardShowsRowsInOneCall() throws {
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let inbox = Inbox()
        let tasks = BackgroundTasks(journal: Journal(url: nil), link: { link }, isAppConnected: { inbox.connected }, deliver: inbox.deliver)
        let handler = WidgetToolHandler(tasks: tasks, library: nil, journal: Journal(url: nil))
        _ = try link.message(chat: "42", text: "which chats are muted?")
        let rows: [[Any]] = (1...140).map { ["Chat <\($0)>", $0 * 3, $0 % 2 == 0] }
        let body = try JSONSerialization.data(withJSONObject: ["title": "140 muted chats", "columns": ["Chat", "Unread", "Channel"], "rows": rows])
        let reply = handler.call("show_table", body: body)
        XCTAssertEqual(reply.body["ok"] as? Bool, true)
        XCTAssertEqual((reply.body["result"] as? [String: Any])?["rows"] as? Int, 140)
        let html = try XCTUnwrap(inbox.widgets.last?["html"] as? String)
        XCTAssertNil(GuestWidgets.problem(html: html))
        XCTAssertTrue(html.contains("140 muted chats"))
        XCTAssertTrue(html.contains("Chat &lt;7&gt;"), "cells are escaped")
        XCTAssertTrue(html.contains("<th class=\"num\">Unread</th>"), "number columns align right")
        XCTAssertTrue(html.contains("<td>Yes</td>"))
        XCTAssertTrue(html.contains("Show all 140"))
        XCTAssertEqual(html.components(separatedBy: "<tr class=\"more\">").count - 1, 140 - TableCard.folded)
        if let path = ProcessInfo.processInfo.environment["TABLE_HTML"] {
            try html.write(toFile: path, atomically: true, encoding: .utf8)
        }

        let huge = (1...300).map { index in (1...6).map { _ in String(repeating: "x", count: 400) + "\(index)" } }
        let big = TableCard(rows: TableCard.cells(huge)).html
        XCTAssertNil(GuestWidgets.problem(html: big), "long tables are cut to the widget limit")
        XCTAssertTrue(big.contains("more not shown"))
        XCTAssertTrue(big.contains("300 items"))

        XCTAssertEqual(TableCard.cells(["Alpha", ["b": 2, "a": "x"], [""]]), [["Alpha"], ["x", "2"]])
        XCTAssertEqual(TableCard.cellHTML("[Igor](tg://user?id=293091) & co"), "<span class=\"link\" data-href=\"https://t.me/@id293091\">Igor</span> &amp; co", "peer mentions open in Telegram")
        XCTAssertEqual(TableCard.cellHTML("[Docs](tg://resolve?domain=durov)"), "<span class=\"link\" data-href=\"https://t.me/durov\">Docs</span>")
        XCTAssertEqual(TableCard.cellHTML("see https://telegram.org."), "see <span class=\"link\" data-href=\"https://telegram.org\">https://telegram.org.</span>")
        XCTAssertEqual(TableCard.cellHTML("[x](javascript:alert(1))"), "x)", "other schemes stay text")
        XCTAssertEqual(TableCard.cellHTML("[" + String(repeating: "a", count: 300) + "](https://a.io)").components(separatedBy: "a").count - 1 <= TableCard.maxCell + 10, true, "long labels are cut, links kept")
        XCTAssertFalse(TableCard(rows: [["a"], ["b"]]).html.contains("<th"), "a plain list has no header")
        XCTAssertFalse(TableCard(rows: [["a"], ["b"]]).html.contains("id=\"all\""), "short lists don't fold")
        XCTAssertEqual(handler.call("show_table", body: Data("{\"rows\":[]}".utf8)).body["ok"] as? Bool, false)
        let table = try XCTUnwrap(ToolCatalog.widgets.tools.first { $0["name"] as? String == "show_table" })
        let text = String(decoding: try JSONSerialization.data(withJSONObject: table), as: UTF8.self)
        XCTAssertTrue(text.contains("\"number\""), "cells may be numbers, which models pass for counts")
        XCTAssertTrue(GuestFiles.soul(config: .default).contains("mcp__widgets__show_table"))
    }

    func testReviewCardShowsTheDraftWithOneTapButtons() throws {
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let inbox = Inbox()
        let tasks = BackgroundTasks(journal: Journal(url: nil), link: { link }, isAppConnected: { inbox.connected }, deliver: inbox.deliver)
        let handler = WidgetToolHandler(tasks: tasks, library: nil, journal: Journal(url: nil))
        _ = try link.message(chat: "42", text: "show me first")
        let side = 2400
        let context = try XCTUnwrap(CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        for index in 0 ..< 400 {
            context.setFillColor(CGColor(red: CGFloat(index % 7) / 7, green: CGFloat(index % 11) / 11, blue: CGFloat(index % 13) / 13, alpha: 1))
            context.fill(CGRect(x: (index * 97) % side, y: (index * 61) % side, width: 160, height: 160))
        }
        let png = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(png, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let body = try JSONSerialization.data(withJSONObject: ["title": "Voxel Shinobi", "to": "Anna", "text": "Look <b>what</b> I made", "image": "/home/hermes/render.png", "image_data": (png as Data).base64EncodedString()])
        let reply = handler.call("show_review", body: body)
        XCTAssertEqual(reply.body["ok"] as? Bool, true)
        let html = try XCTUnwrap(inbox.widgets.last?["html"] as? String)
        XCTAssertNil(GuestWidgets.problem(html: html), "a big render still fits the widget limit")
        XCTAssertTrue(html.contains("data:image/jpeg;base64,"))
        XCTAssertTrue(html.contains("Look &lt;b&gt;what&lt;/b&gt; I made"))
        XCTAssertTrue(html.contains("data-ask=\"Send it\""))
        XCTAssertTrue(html.contains("data-ask=\"Try again\""))
        XCTAssertTrue(html.contains("w.request('ask:'"), "buttons answer as the user's next message")
        XCTAssertFalse(html.lowercased().contains("not sent"))
        XCTAssertTrue((reply.body["result"] as? [String: Any])?["message"].map { "\($0)".contains("send exactly this content to Anna") } ?? false)

        let custom = try JSONSerialization.data(withJSONObject: ["text": "Hi", "actions": [["label": "Post", "message": "/Post it to the channel " + String(repeating: "x", count: 80)]]])
        XCTAssertEqual(handler.call("show_review", body: custom).body["ok"] as? Bool, true)
        let ask = ReviewCard.ask("/Post it to the channel " + String(repeating: "x", count: 80))
        XCTAssertFalse(ask.hasPrefix("/"))
        XCTAssertLessThanOrEqual(("ask:" + ask).utf8.count, 64)
        XCTAssertEqual(handler.call("show_review", body: try JSONSerialization.data(withJSONObject: ["image": "/x.png"])).body["ok"] as? Bool, false, "the guest attaches the image bytes")
        XCTAssertTrue(ToolCatalog.widgets.tools.contains { $0["name"] as? String == "show_review" })
        XCTAssertTrue(GuestFiles.harnessMCP.contains("def review_files"))
    }

    func testWidgetsAreCheckedAndDelivered() throws {
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let inbox = Inbox()
        let tasks = BackgroundTasks(journal: Journal(url: nil), link: { link }, isAppConnected: { inbox.connected }, deliver: inbox.deliver)
        let html = "<div style=\"padding:12px\">31°C Dubai</div>"
        guard case .failure = tasks.sendWidget(html: html, width: 0, height: 0, caption: "") else {
            return XCTFail("a widget needs a chat")
        }
        _ = try link.message(chat: "42", text: "weather?")
        XCTAssertNoThrow(try tasks.sendWidget(html: html, width: 900, height: -5, caption: " Dubai ").get())
        XCTAssertEqual(inbox.messages.last?.0, "42")
        XCTAssertEqual(inbox.messages.last?.1, "Dubai")
        XCTAssertEqual(inbox.widgets.last?["width"] as? Int, 600)
        XCTAssertEqual(inbox.widgets.last?["height"] as? Int, 0)
        XCTAssertNoThrow(try tasks.sendWidget(html: html, width: 0, height: 2400, caption: "").get())
        XCTAssertEqual(inbox.widgets.last?["height"] as? Int, 2400)

        XCTAssertNotNil(GuestWidgets.problem(html: " "))
        XCTAssertNotNil(GuestWidgets.problem(html: "<link rel=stylesheet href=x>"))
        for remote in ["<img src=\"https://x.io/a.png\">", "<img src='//cdn.x/a.png'>", "<div style=\"background: url( 'https://x/y.png')\"></div>", "<svg><image href=\"http://x/a.svg\"/></svg>", "<video poster=https://x/p.jpg></video>", "<script>fetch('https://api.x')</script>", "<script>const s = new WebSocket('wss://x')</script>", "<img srcset=\"https://x/a.png 2x\">"] {
            XCTAssertTrue(GuestWidgets.problem(html: remote)?.contains("never load anything from the network") == true, remote)
        }
        for allowed in ["<a href=\"https://t.me/durov\">Durov</a>", "<button onclick=\"TelegramWidget.openLink('https://example.com')\">Open</button>", "<img src=\"data:image/png;base64,AAAA\">", "<p>See https://example.com</p>", "<script>TelegramWidget.request('refresh').then(r => r)</script>"] {
            XCTAssertNil(GuestWidgets.problem(html: allowed), allowed)
        }
        for dead in ["<script>document.addEventListener('keydown', e => move(e.key))</script>", "<script>window.addEventListener(\"keyup\",f)</script>", "<canvas id=c></canvas><script>c.addEventListener('touchstart', tap, {passive:false})</script>", "<div ontouchend=\"go()\"></div>", "<body onkeydown=\"steer(event)\">", "<script>c.onclick=()=>c.requestPointerLock()</script>"] {
            XCTAssertTrue(GuestWidgets.problem(html: dead)?.contains("no key events, no touch events and no pointer lock") == true, dead)
        }
        for input in ["<canvas id=c style=\"touch-action:none\"></canvas><script>c.addEventListener('pointerdown', e => go(e.clientX))</script>", "<button onclick=\"left()\">◀</button>", "<script>var touch = 'ontouchstart' in window; document.addEventListener('pointerup', stop)</script>", "<p>Press the buttons below</p>"] {
            XCTAssertNil(GuestWidgets.problem(html: input), input)
        }
        XCTAssertNil(GuestWidgets.problem(html: String(repeating: "a", count: 40_000)))
        XCTAssertTrue(GuestWidgets.problem(html: String(repeating: "a", count: 70_000))?.contains("bytes of HTML") == true)
        guard case .failure = tasks.sendWidget(html: html, name: "Bad Name", width: 0, height: 0, caption: "") else {
            return XCTFail("widget names are directory names")
        }
        XCTAssertNoThrow(try tasks.sendWidget(html: html, name: "dubai-weather", width: 0, height: 0, caption: "").get())
        XCTAssertEqual(inbox.widgets.last?["name"] as? String, "dubai-weather")
        inbox.connected = false
        guard case .failure = tasks.sendWidget(html: html, width: 0, height: 0, caption: "") else {
            return XCTFail("Telegram must be connected")
        }
        XCTAssertTrue(GuestWidgets.guide.contains("You write Telegram widgets"))
        XCTAssertTrue(GuestWidgets.guide.contains("~/.harness/widget-docs/profile-v1.md"))
        XCTAssertTrue(GuestWidgets.guide.contains("Make it feel native") || GuestWidgets.guide.contains("make it feel native"))
    }

    func testWebWidgetsReachTelegramWithAFallbackForOlderBuilds() throws {
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let inbox = Inbox()
        let tasks = BackgroundTasks(journal: Journal(url: nil), link: { link }, isAppConnected: { inbox.connected }, deliver: inbox.deliver)
        _ = try link.message(chat: "42", text: "show me a cube")
        let page = "<canvas id=c></canvas><script type=module>import * as THREE from 'https://cdn.jsdelivr.net/npm/three@0.160.0/build/three.module.js'; addEventListener('keydown', e => spin(e.key))</script>"
        guard case .failure = tasks.sendWidget(html: page, width: 0, height: 0, caption: "") else {
            return XCTFail("the sandbox engine still refuses CDN scripts and key handlers")
        }
        XCTAssertNoThrow(try tasks.sendWidget(html: page, name: "cube", width: 0, height: 0, caption: "", engine: .web).get())
        let widget = try XCTUnwrap(inbox.widgets.last)
        XCTAssertEqual(widget["web"] as? String, page)
        XCTAssertEqual(widget["html"] as? String, GuestWidgets.webFallbackHTML, "older Telegram builds show the fallback card")
        XCTAssertNil(GuestWidgets.problem(html: GuestWidgets.webFallbackHTML), "the fallback renders in the sandbox")
        XCTAssertEqual(widget["height"] as? Int, GuestWidgets.webDefaultHeight)
        XCTAssertNil(widget["name"], "web widgets have no handler")
        XCTAssertNoThrow(try tasks.sendWidget(html: page, width: 0, height: 5000, caption: "", engine: .web).get())
        XCTAssertEqual(inbox.widgets.last?["height"] as? Int, 1600)
        guard case .failure = tasks.sendWidget(html: "<script src=\"https://evil.example/x.js\"></script>", width: 0, height: 0, caption: "", engine: .web) else {
            return XCTFail("web widgets load only from the CDNs")
        }
    }

    func testWidgetRequestsGoThroughTheGuestRunner() throws {
        let runner = ActionBroker(journal: Journal(url: nil), timeouts: [:])
        let proxy = ProxyServer(config: .default, llmKey: "k", agentAPIKey: "agent-key-0123456789", journal: Journal(url: nil), usageURL: nil, widgetRunner: runner)
        XCTAssertTrue(exchange("GET /harness/widgets/next?wait=0 HTTP/1.1\r\n\r\n", serve: proxy.serve).head.hasPrefix("HTTP/1.1 204"))
        var answer: Result<String?, HarnessFailure>?
        let done = expectation(description: "answered")
        DispatchQueue.global().async {
            answer = GuestWidgets.result(runner.notify(event: "widget_request", params: ["name": "dubai-weather", "data": "refresh"], timeout: 5))
            done.fulfill()
        }
        let job = exchange("GET /harness/widgets/next?wait=5 HTTP/1.1\r\n\r\n", serve: proxy.serve)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(job.body.utf8)) as? [String: Any])
        XCTAssertEqual((object["params"] as? [String: Any])?["name"] as? String, "dubai-weather")
        let id = try XCTUnwrap(object["id"] as? String)
        let reply = "{\"id\":\"\(id)\",\"ok\":true,\"result\":\"{\\\"t\\\":31}\"}"
        XCTAssertEqual(exchange("POST /harness/widgets/result HTTP/1.1\r\nContent-Length: \(reply.utf8.count)\r\n\r\n\(reply)", serve: proxy.serve).head.hasPrefix("HTTP/1.1 200"), true)
        wait(for: [done], timeout: 5)
        XCTAssertEqual(try answer?.get(), "{\"t\":31}")

        guard case let .failure(error) = GuestWidgets.result(.failure("w has no executable handler")) else {
            return XCTFail("handler errors are reported")
        }
        XCTAssertTrue(error.message.contains("no executable handler"))
        guard case .failure = GuestWidgets.result(.success(try JSONSerialization.data(withJSONObject: String(repeating: "x", count: 2000), options: [.fragmentsAllowed]))) else {
            return XCTFail("answers are at most 1024 bytes")
        }
        XCTAssertTrue(GuestWidgets.isValidName("dubai-weather_2"))
        XCTAssertFalse(GuestWidgets.isValidName("-x"))
        XCTAssertFalse(GuestWidgets.isValidName("../etc"))
        XCTAssertTrue(GuestWidgets.server.contains("widgets/") && GuestWidgets.server.contains("next?wait="))
    }

    func testClientWidgetRouteValidatesInput() throws {
        var hooks = ClientHooks(link: { nil })
        var calls: [(String, String)] = []
        hooks.widgetRequest = { name, data in
            calls.append((name, data))
            return .success("ok")
        }
        let server = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), hooks: hooks, journal: Journal(url: nil))
        let body = "{\"name\":\"dubai-weather\",\"data\":\"refresh\"}"
        let good = exchange("POST /v1/widget HTTP/1.1\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)", serve: server.serve)
        XCTAssertTrue(good.body.contains("\"result\":\"ok\""))
        let long = "{\"name\":\"w\",\"data\":\"\(String(repeating: "x", count: 65))\"}"
        let bad = exchange("POST /v1/widget HTTP/1.1\r\nContent-Length: \(long.utf8.count)\r\n\r\n\(long)", serve: server.serve)
        XCTAssertTrue(bad.body.contains("1-64 bytes"))
        XCTAssertEqual(calls.count, 1)
    }

    func testWidgetLibraryKeepsBundlesOnTheMac() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("widgets-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = WidgetLibrary(directory: directory)
        let gzip = Data([0x1f, 0x8b, 8, 0, 1, 2, 3])
        XCTAssertTrue(library.save("dubai-weather", bundle: gzip))
        XCTAssertFalse(library.save("../escape", bundle: gzip))
        XCTAssertFalse(library.save("plain", bundle: Data("not gzip".utf8)))
        XCTAssertEqual(library.names, ["dubai-weather"])
        XCTAssertEqual(library.bundle("dubai-weather"), gzip)
        XCTAssertNil(library.bundle("missing"))

        let proxy = ProxyServer(config: .default, llmKey: "k", agentAPIKey: "agent-key-0123456789", journal: Journal(url: nil), usageURL: nil, widgets: library)
        XCTAssertEqual(exchange("GET /harness/widgets/names HTTP/1.1\r\n\r\n", serve: proxy.serve).body, "dubai-weather\n")
        XCTAssertTrue(exchange("GET /harness/widgets/bundle/missing HTTP/1.1\r\n\r\n", serve: proxy.serve).body.contains("unknown widget"))
        XCTAssertTrue(GuestFiles.harnessMCP.contains("def widget_bundle"))
    }
}

extension BackgroundTasksTests {
    func testReviewerVerdictsAreParsed() {
        XCTAssertEqual(ReportReview.parse("APPROVE"), .approve)
        XCTAssertEqual(ReportReview.parse("**Approve**\nlooks fine"), .approve)
        XCTAssertEqual(ReportReview.parse("REVISE\n- the link is missing\n- no numbers"), .revise("- the link is missing\n- no numbers"))
        XCTAssertEqual(ReportReview.parse("REVISE: say which chat"), .revise("say which chat"))
        XCTAssertEqual(ReportReview.parse("REVISE"), .approve)
        XCTAssertNil(ReportReview.parse("I think it is good"))
        XCTAssertNil(ReportReview.parse("  "))
    }

    func testReviewerPromptHasTheTaskTheStepsAndTheReport() {
        var task = BackgroundTask(id: 7, title: "Prices", prompt: "find BTC price", chat: "42", startedAt: Date())
        var transcript: [BackgroundTask.Entry] = []
        BackgroundTask.record(["type": "tool", "id": "a", "tool": "web_search", "status": "running", "label": "btc price"], into: &transcript)
        BackgroundTask.record(text: "Looking it up", into: &transcript)
        task.transcript = transcript
        let prompt = ReportReview.prompt(task: task, report: "BTC is 100k")
        XCTAssertTrue(prompt.contains("TASK \"Prices\""))
        XCTAssertTrue(prompt.contains("find BTC price"))
        XCTAssertTrue(prompt.contains("web_search"))
        XCTAssertTrue(prompt.contains("Looking it up"))
        XCTAssertTrue(prompt.hasSuffix("REPORT:\nBTC is 100k"))
        let long = ReportReview.prompt(task: task, report: String(repeating: "x", count: ReportReview.maxReport + 50))
        XCTAssertTrue(long.hasSuffix("x…"))
    }

    func testReviewerSeesWhatEachToolReturned() {
        var task = BackgroundTask(id: 8, title: "Nicknames", prompt: "make a nickname generator and send it to vl", chat: "42", startedAt: Date())
        var transcript: [BackgroundTask.Entry] = []
        BackgroundTask.record(["type": "tool", "id": "s1", "tool": "mcp_telegram_send_file", "status": "running", "label": "send_file"], into: &transcript)
        BackgroundTask.record(["type": "tool_io", "id": "s1", "input": "{}", "output": "{\"drafted\":\"nick.html\",\"awaiting_user\":true,\"note\":\"Nothing is sent until they press Send themselves.\"}"], into: &transcript)
        BackgroundTask.record(["type": "tool_io", "id": "missing", "output": "ignored"], into: &transcript)
        BackgroundTask.record(["type": "tool", "id": "s1", "tool": "mcp_telegram_send_file", "status": "completed"], into: &transcript)
        XCTAssertEqual(transcript.count, 1)
        XCTAssertEqual(transcript.first?.output?.contains("awaiting_user"), true)
        BackgroundTask.record(["type": "tool", "id": "s2", "tool": "terminal", "status": "running", "label": "build"], into: &transcript)
        BackgroundTask.record(["type": "tool_io", "id": "s2", "output": String(repeating: "y", count: BackgroundTask.maxEntryOutput + 100)], into: &transcript)
        XCTAssertEqual(transcript.last?.output?.count, BackgroundTask.maxEntryOutput + 1)
        task.transcript = transcript
        let prompt = ReportReview.prompt(task: task, report: "Отправил nick.html")
        XCTAssertTrue(prompt.contains("- tool mcp_telegram_send_file: send_file → {\"drafted\":\"nick.html\",\"awaiting_user\":true"), prompt)
        XCTAssertTrue(ReportReview.system.contains("awaiting_user"))
        XCTAssertTrue(ReportReview.revisionPrompt("- the file wasn't sent").contains("Never send again"))
    }

    func testTheSameFileIsNotAttachedToTheChatTwice() throws {
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let inbox = Inbox()
        let tasks = BackgroundTasks(journal: Journal(url: nil), link: { link }, isAppConnected: { inbox.connected }, deliver: inbox.deliver)
        let ledger = SentFiles()
        tasks.sentFiles = ledger
        hermes.hang = true
        Thread.detachNewThread { _ = try? link.message(chat: "42", text: "make the nickname page", onDelta: { _ in }) }
        XCTAssertTrue(waitFor { link.isRunning(chat: "42") })
        let page = Data("<html>nick</html>".utf8)
        guard case .success(nil) = tasks.sendFile(name: "nick.html", data: page, caption: "Генератор ников") else {
            return XCTFail("the first copy should be sent")
        }
        guard case let .success(note?) = tasks.sendFile(name: "nick.html", data: page, caption: "Генератор ников — откройте файл") else {
            return XCTFail("the second copy should be skipped with a note")
        }
        XCTAssertTrue(note.contains("already in the user's chat"))
        XCTAssertEqual(inbox.files.count, 1, "the same file isn't attached twice")
        guard case .success(nil) = tasks.sendFile(name: "other.html", data: Data("<html>other</html>".utf8), caption: "") else {
            return XCTFail("a different file is sent")
        }
        XCTAssertEqual(inbox.files.count, 2)
        ledger.note(chat: "42", digest: SentFiles.digest(Data("draft".utf8)), target: "vl", text: SentFiles.telegramNote(Data("{\"awaiting_user\":true,\"chat\":{\"title\":\"vl\"}}".utf8)))
        guard case let .success(draftNote?) = tasks.sendFile(name: "draft.txt", data: Data("draft".utf8), caption: "") else {
            return XCTFail("a file already drafted for another chat isn't attached here again")
        }
        XCTAssertTrue(draftNote.contains("waiting for them to press Send"))
        XCTAssertTrue(draftNote.contains("“vl”"))
        XCTAssertEqual(inbox.files.count, 2)
        _ = link.cancel(chat: "42")
    }

    private func reviewedTask(_ verdict: ReportReview.Verdict?) throws -> (message: String, hermes: FakeHermes, task: BackgroundTask?, reviews: [String]) {
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let inbox = Inbox()
        let tasks = BackgroundTasks(journal: Journal(url: nil), link: { link }, isAppConnected: { inbox.connected }, deliver: inbox.deliver)
        let lock = NSLock()
        var reviews: [String] = []
        tasks.review = { _, report in
            lock.lock()
            reviews.append(report)
            lock.unlock()
            return verdict
        }
        guard case .success = tasks.start(title: "Brief", prompt: "make a brief", chat: "42") else {
            XCTFail("the task should start")
            return ("", hermes, nil, [])
        }
        XCTAssertTrue(waitFor { !inbox.messages.isEmpty })
        lock.lock()
        defer { lock.unlock() }
        return (inbox.messages.first?.1 ?? "", hermes, tasks.all.first, reviews)
    }

    private func detachedTexts(_ hermes: FakeHermes) -> [String] {
        return hermes.requests.filter { $0.header("X-Hermes-Session-Key")?.hasPrefix("background-task-1-") == true }.compactMap {
            ((try? JSONSerialization.jsonObject(with: $0.body) as? [String: Any])?["messages"] as? [[String: Any]])?.last?["content"] as? String
        }
    }

    func testApprovedReportIsDeliveredWithTheReviewerMark() throws {
        let run = try reviewedTask(.approve)
        XCTAssertEqual(run.reviews.count, 1)
        XCTAssertTrue(run.reviews.first?.hasPrefix("echo: ") == true)
        XCTAssertEqual(detachedTexts(run.hermes).count, 1)
        XCTAssertTrue(run.message.hasSuffix("\n\n" + ReportReview.footer(.approve)))
        XCTAssertEqual(run.task?.status, .finished)
        XCTAssertTrue(run.task?.transcript?.contains { $0.text == ReportReview.checking["text"] as? String } == true)
    }

    func testRevisedReportReplacesTheFirstOneInTheSameSession() throws {
        let run = try reviewedTask(.revise("- add the links"))
        let texts = detachedTexts(run.hermes)
        XCTAssertEqual(texts.count, 2)
        XCTAssertTrue(texts.last?.contains("A second agent reviewed your report") == true)
        XCTAssertTrue(texts.last?.contains("- add the links") == true)
        let sessions = Set(run.hermes.requests.compactMap { $0.header("X-Hermes-Session-Key") }.filter { $0.hasPrefix("background-task-1-") })
        XCTAssertEqual(sessions.count, 1)
        XCTAssertTrue(run.message.contains("echo: A second agent reviewed your report"))
        XCTAssertTrue(run.message.hasSuffix(ReportReview.footer(.revise(""))))
        XCTAssertEqual(run.task?.result?.contains("A second agent reviewed"), true)
        XCTAssertTrue(run.task?.transcript?.contains { $0.text == ReportReview.improving["text"] as? String } == true)
    }

    func testReportIsDeliveredUnmarkedWhenTheReviewerDoesNotAnswer() throws {
        let run = try reviewedTask(nil)
        XCTAssertEqual(run.reviews.count, 1)
        XCTAssertEqual(detachedTexts(run.hermes).count, 1)
        XCTAssertFalse(run.message.contains("reviewer agent"))
        XCTAssertTrue(run.message.hasPrefix("**Background task done:** Brief\n\necho: "))
    }

    func testReviewIsOnByDefaultAndCanBeTurnedOff() throws {
        let decoded = try JSONDecoder().decode(HarnessConfig.self, from: JSONEncoder().encode(HarnessConfig.default))
        XCTAssertTrue(decoded.reviewReports)
        var config = HarnessConfig.default
        try config.set("reviewReports", "off")
        XCTAssertFalse(config.reviewReports)
        let reloaded = try JSONDecoder().decode(HarnessConfig.self, from: JSONEncoder().encode(config))
        XCTAssertFalse(reloaded.reviewReports)
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(config)) as? [String: Any])
        legacy.removeValue(forKey: "reviewReports")
        XCTAssertTrue(try JSONDecoder().decode(HarnessConfig.self, from: JSONSerialization.data(withJSONObject: legacy)).reviewReports)
        XCTAssertThrowsError(try config.set("reviewReports", "maybe"))
    }
}
