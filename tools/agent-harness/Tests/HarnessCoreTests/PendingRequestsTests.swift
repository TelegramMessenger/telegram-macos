import XCTest
@testable import HarnessCore

final class PendingRequestsTests: XCTestCase {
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

    private func temporaryFile() -> URL {
        return URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("pending-\(UUID().uuidString).json")
    }

    func testAMessageCutOffByARestartSurvivesOnDiskAndIsAnsweredWhenTheAgentIsBack() throws {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let first = PendingRequests(url: url, journal: Journal(url: nil))
        _ = first.add(chat: "42", key: "42", text: "make the footer blue", remember: true)
        let reloaded = PendingRequests(url: url, journal: Journal(url: nil))
        XCTAssertEqual(reloaded.all.map(\.text), ["make the footer blue"], "a harness crash keeps the message")
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let delivered = expectation(description: "delivered")
        var reply: (String, String)?
        reloaded.replay(link: link) { chat, text in
            reply = (chat, text)
            delivered.fulfill()
        }
        wait(for: [delivered], timeout: 5)
        XCTAssertEqual(reply?.0, "42")
        XCTAssertTrue(reply?.1.contains("make the footer blue") ?? false)
        XCTAssertTrue(reply?.1.contains("restarted while answering") ?? false, "the agent is told it was cut off")
        XCTAssertTrue(reloaded.all.isEmpty)
        XCTAssertTrue(PendingRequests(url: url, journal: Journal(url: nil)).all.isEmpty, "answered messages leave the file")
    }

    func testARetryCutOffByARestartIsAnsweredWithTheChatItRefersTo() throws {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let history = [ChatTurn(role: "user", text: "paint the header red"), ChatTurn(role: "assistant", text: "Your ChatGPT plan's usage limit for Dictator is reached.")]
        _ = PendingRequests(url: url, journal: Journal(url: nil)).add(chat: "42", key: "42", text: "retry", remember: true, history: history)
        let reloaded = PendingRequests(url: url, journal: Journal(url: nil))
        XCTAssertEqual(reloaded.all.first?.history, history)
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let delivered = expectation(description: "delivered")
        reloaded.replay(link: link) { _, _ in
            delivered.fulfill()
        }
        wait(for: [delivered], timeout: 5)
        let sent = hermes.requests.map { String(decoding: $0.body, as: UTF8.self) }.joined()
        XCTAssertTrue(sent.contains("paint the header red"), "a session lost in the restart is seeded with the chat")
        XCTAssertTrue(sent.contains("retry"))
    }

    func testAReplayedMessageGivesMemoryTheUsersOwnWords() throws {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let pending = PendingRequests(url: url, journal: Journal(url: nil))
        _ = pending.add(chat: "42", key: "42", text: "Plan first, then do it: organize dinner with Anna", memoryText: "organize dinner with Anna", remember: true)
        XCTAssertEqual(PendingRequests(url: url, journal: Journal(url: nil)).all.first?.memoryText, "organize dinner with Anna", "kept across a crash")
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        var asked: [String] = []
        link.memoryContext = { _, text, _, _ in
            asked.append(text)
            return nil
        }
        let delivered = expectation(description: "delivered")
        pending.replay(link: link) { _, _ in delivered.fulfill() }
        wait(for: [delivered], timeout: 5)
        XCTAssertEqual(asked, ["organize dinner with Anna"], "not the plan wrapper or the restart note")
        let plain = pending.add(chat: "43", key: "43", text: "make the footer blue", memoryText: "make the footer blue", remember: true)
        XCTAssertNil(pending.all.first { $0.id == plain }?.memoryText, "nothing extra is stored when it's the same text")
    }

    func testAPendingMessageKeepsOnlyTheRecentChat() {
        let long = String(repeating: "a", count: AgentLink.historyLimit / 2 + 1)
        let history = [ChatTurn(role: "summary", text: "earlier"), ChatTurn(role: "user", text: "first " + long), ChatTurn(role: "assistant", text: long), ChatTurn(role: "user", text: "last")]
        let kept = PendingRequests.kept(history)
        XCTAssertEqual(kept.map(\.role), ["summary", "assistant", "user"])
        XCTAssertEqual(kept.last?.text, "last")
        XCTAssertTrue(PendingRequests.kept([]).isEmpty)
    }

    func testAMessageTheAgentRejectsIsDroppedWithANote() throws {
        let pending = PendingRequests(url: nil, journal: Journal(url: nil))
        _ = pending.add(chat: "7", key: "7", text: "hi", remember: true)
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        hermes.status = 400
        let delivered = expectation(description: "delivered")
        var text = ""
        pending.replay(link: link) { _, value in
            text = value
            delivered.fulfill()
        }
        wait(for: [delivered], timeout: 5)
        XCTAssertTrue(text.hasPrefix("⚠️"))
        XCTAssertTrue(pending.all.isEmpty)
    }

    func testOnlyConnectionProblemsCountAsInterruptions() {
        XCTAssertTrue(PendingRequests.isInterruption(AgentLinkError.agentNotReady))
        XCTAssertFalse(PendingRequests.isInterruption(AgentLinkError.agent(status: 502, message: "permission_denied")))
        XCTAssertFalse(PendingRequests.isInterruption(AgentLinkError.agent(status: 502, message: "HTTP 400: conflicting reasoning effort")))
        XCTAssertTrue(PendingRequests.isInterruption(AgentLinkError.agent(status: 502, message: "x")))
        XCTAssertFalse(PendingRequests.isInterruption(AgentLinkError.agent(status: 400, message: "x")))
        XCTAssertFalse(PendingRequests.isInterruption(AgentLinkError.cancelled))
    }

    func testAnAgentStillRestartingIsAskedAgainLaterInsteadOfThreeTimesInARow() throws {
        let pending = PendingRequests(url: nil, journal: Journal(url: nil))
        _ = pending.add(chat: "7", key: "7", text: "hi", remember: true)
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        hermes.status = 503
        var delivered: [String] = []
        pending.replay(link: link) { _, text in
            delivered.append(text)
        }
        XCTAssertTrue(waitFor(5) { pending.all.first?.retryAt != nil })
        Thread.sleep(forTimeInterval: 0.5)
        let asked = hermes.requests.filter { $0.path.hasPrefix("/v1/chat") || $0.path.hasPrefix("/v1/responses") }.count
        XCTAssertEqual(asked, 1, "one try, then a pause")
        XCTAssertEqual(pending.all.first?.attempts, 1)
        XCTAssertTrue(delivered.isEmpty, "the message isn't given up on")
        let retryAt = try XCTUnwrap(pending.all.first?.retryAt)
        XCTAssertEqual(retryAt.timeIntervalSinceNow, PendingRequests.retryDelay, accuracy: 2)
        XCTAssertNil(pending.claim(), "nothing is due before the pause ends")
        XCTAssertNotNil(pending.claim(now: retryAt.addingTimeInterval(1)))
    }

    func testAnAgentThatWasNotReadyDoesNotUseUpAnAttempt() throws {
        let pending = PendingRequests(url: nil, journal: Journal(url: nil))
        let id = pending.add(chat: "7", key: "7", text: "hi", remember: true)
        XCTAssertEqual(pending.claim()?.attempts, 1)
        XCTAssertFalse(PendingRequests.countsAsAttempt(AgentLinkError.notConnected))
        XCTAssertFalse(PendingRequests.countsAsAttempt(AgentLinkError.agentNotReady))
        XCTAssertTrue(PendingRequests.countsAsAttempt(AgentLinkError.transport("reset")))
        XCTAssertTrue(PendingRequests.countsAsAttempt(AgentLinkError.agent(status: 503, message: "x")))
        let now = Date()
        pending.postpone(id, by: 10, refund: true, now: now)
        XCTAssertEqual(pending.all.first?.attempts, 0)
        XCTAssertEqual(pending.all.first?.retryAt, now.addingTimeInterval(10))
    }

    func testAMessageThatWaitedTooLongOrRanOutOfTriesGetsAResendNote() throws {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let old = Date().addingTimeInterval(-PendingRequests.maxAge - 60)
        let entries = [
            PendingRequests.Entry(id: "a", chat: "1", key: "1", text: "old", remember: true, received: old, attempts: 0, history: nil, turn: nil, retryAt: nil),
            PendingRequests.Entry(id: "b", chat: "2", key: "2", text: "tried", remember: true, received: Date(), attempts: PendingRequests.maxAttempts, history: nil, turn: nil, retryAt: nil),
            PendingRequests.Entry(id: "c", chat: "3", key: "3", text: "fresh", remember: true, received: Date(), attempts: 1, history: nil, turn: nil, retryAt: nil),
        ]
        try JSONEncoder().encode(entries).write(to: url)
        let pending = PendingRequests(url: url, journal: Journal(url: nil))
        XCTAssertEqual(pending.all.count, 3, "an old message is kept until its sender is told")
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let lock = NSLock()
        var delivered: [String: String] = [:]
        pending.replay(link: link) { chat, text in
            lock.lock()
            delivered[chat] = text
            lock.unlock()
        }
        XCTAssertTrue(waitFor(5) { lock.lock(); defer { lock.unlock() }; return delivered.count == 3 })
        lock.lock()
        XCTAssertTrue(delivered["1"]?.contains("Please send it again") ?? false)
        XCTAssertTrue(delivered["2"]?.contains("Please send it again") ?? false)
        XCTAssertTrue(delivered["3"]?.contains("fresh") ?? false, "a message with tries left is answered")
        lock.unlock()
        XCTAssertTrue(PendingRequests(url: url, journal: Journal(url: nil)).all.isEmpty)
    }

    func testTheResendNoteNamesTheDayForAnOlderMessage() {
        let today = PendingRequests.Entry(id: "a", chat: "1", key: "1", text: "x", remember: true, received: Date(), attempts: 0, history: nil, turn: nil, retryAt: nil)
        let earlier = PendingRequests.Entry(id: "b", chat: "1", key: "1", text: "x", remember: true, received: Date().addingTimeInterval(-3 * 86_400), attempts: 0, history: nil, turn: nil, retryAt: nil)
        XCTAssertFalse(PendingRequests.staleNote(today).contains(earlier.received.formatted(date: .abbreviated, time: .omitted)))
        XCTAssertTrue(PendingRequests.staleNote(earlier).contains(earlier.received.formatted(date: .abbreviated, time: .omitted)))
    }

    func testAMessageStillBeingAnsweredIsNeverReplayedAlongsideItsTurn() throws {
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let pending = PendingRequests(url: nil, journal: Journal(url: nil))
        var hooks = ClientHooks(link: { link })
        hooks.pending = pending
        let server = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), hooks: hooks, journal: Journal(url: nil))
        let gate = DispatchSemaphore(value: 0)
        hermes.answer = { _, _ in
            gate.wait()
            return "done"
        }
        let finished = expectation(description: "turn ended")
        DispatchQueue.global().async {
            _ = groupsRequest(server, "POST", "/v1/message", ["chat": "42", "text": "build the site", "stream": true])
            finished.fulfill()
        }
        XCTAssertTrue(waitFor { link.isRunning(chat: "42") })
        XCTAssertEqual(pending.all.count, 1, "the message is on disk in case of a crash")
        let lock = NSLock()
        var replayed: [String] = []
        pending.replay(link: link) { _, text in
            lock.lock()
            replayed.append(text)
            lock.unlock()
        }
        Thread.sleep(forTimeInterval: 0.3)
        gate.signal()
        wait(for: [finished], timeout: 5)
        gate.signal()
        Thread.sleep(forTimeInterval: 0.5)
        let asked = hermes.requests.filter { $0.path.hasPrefix("/v1/chat") }.count
        XCTAssertEqual(asked, 1, "the health check's replay doesn't send a message its turn is answering")
        lock.lock()
        XCTAssertTrue(replayed.isEmpty)
        lock.unlock()
        XCTAssertTrue(pending.all.isEmpty)
    }

    func testAnInterruptedTurnHandsItsMessageToTheReplay() {
        let pending = PendingRequests(url: nil, journal: Journal(url: nil))
        let id = pending.add(chat: "42", key: "42", text: "hi", remember: true, answering: true)
        XCTAssertNil(pending.claim(), "a turn still answering it owns the message")
        XCTAssertFalse(pending.hasWaiting, "the health check has nothing to replay")
        XCTAssertTrue(pending.takeStale(now: Date().addingTimeInterval(PendingRequests.maxAge + 1)).isEmpty)
        pending.release(id)
        XCTAssertTrue(pending.hasWaiting)
        XCTAssertEqual(pending.claim()?.id, id)
        XCTAssertFalse(pending.hasWaiting, "a message being replayed isn't waiting")
    }

    func testStoppingAReplayedMessageEndsItWithoutAskingToSendItAgain() throws {
        let pending = PendingRequests(url: nil, journal: Journal(url: nil))
        _ = pending.add(chat: "42", key: "42", text: "deploy", remember: true)
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let entered = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        link.memoryContext = { _, _, _, _ in
            entered.signal()
            release.wait()
            return nil
        }
        let lock = NSLock()
        var delivered: [String] = []
        var dropped: [String] = []
        var stopped: [String] = []
        pending.onDropped = { chat in
            lock.lock()
            dropped.append(chat)
            lock.unlock()
        }
        pending.onStopped = { chat in
            lock.lock()
            stopped.append(chat)
            lock.unlock()
        }
        pending.replay(link: link) { _, text in
            lock.lock()
            delivered.append(text)
            lock.unlock()
        }
        XCTAssertEqual(entered.wait(timeout: .now() + 5), .success)
        XCTAssertTrue(link.cancel(chat: "42"))
        release.signal()
        XCTAssertTrue(waitFor(5) { pending.all.isEmpty })
        Thread.sleep(forTimeInterval: 0.2)
        lock.lock()
        XCTAssertEqual(delivered, [], "the user pressed Stop; no note asking to send it again")
        XCTAssertEqual(stopped, ["42"], "a goal hears about the Stop and ends, as after a Stop on a live turn")
        XCTAssertEqual(dropped, [], "a dropped message makes the goal carry on at once; a Stop must not")
        lock.unlock()
    }

    func testAReplayWithoutARestartAsksTheAgentToCheckBeforeRedoing() throws {
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let pending = PendingRequests(url: nil, journal: Journal(url: nil))
        let sameAgent = pending.add(chat: "42", key: "42", text: "send the invoice", remember: true)
        pending.release(sameAgent, link: link.identity)
        let restarted = pending.add(chat: "43", key: "43", text: "deploy the site", remember: true)
        pending.release(restarted, link: "an agent from before a restart")
        pending.replay(link: link) { _, _ in }
        XCTAssertTrue(waitFor(5) { pending.all.isEmpty })
        let bodies = hermes.requests.filter { $0.path == "/v1/chat/completions" }.map { String(decoding: $0.body, as: UTF8.self) }
        let invoice = try XCTUnwrap(bodies.first { $0.contains("send the invoice") })
        let deploy = try XCTUnwrap(bodies.first { $0.contains("deploy the site") })
        XCTAssertTrue(invoice.contains("may already have finished it"), "the agent may still be working on the first copy, so it checks before sending the invoice twice")
        XCTAssertFalse(invoice.contains("You were restarted"))
        XCTAssertTrue(deploy.contains("You were restarted"), "after a real restart the old note stays")
    }

    func testATryAgainstAnAgentThatIsDownIsNotCounted() throws {
        let pending = PendingRequests(url: nil, journal: Journal(url: nil))
        _ = pending.add(chat: "42", key: "42", text: "deploy", remember: true)
        let hermes = FakeHermes()
        let lock = NSLock()
        var down = false
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil)) {
            lock.lock()
            let isDown = down
            lock.unlock()
            if isDown {
                throw AgentLinkError.transport("connection refused")
            }
            return try hermes.connect()
        }
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        lock.lock()
        down = true
        lock.unlock()
        pending.replay(link: link) { _, _ in }
        XCTAssertTrue(waitFor(5) { pending.all.first?.retryAt != nil })
        XCTAssertEqual(pending.all.first?.attempts, 0, "the agent being down isn't the message's fault")
        XCTAssertFalse(link.isReady, "the failed health check marks the agent down so the replay waits for it")
    }

    func testAReplayedAnswerIsReportedLikeANormalTurnButANoteIsNot() throws {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let old = PendingRequests.Entry(id: "a", chat: "1", key: "1", text: "old", remember: true, received: Date().addingTimeInterval(-PendingRequests.maxAge - 60), attempts: 0, history: nil, turn: nil, retryAt: nil)
        let fresh = PendingRequests.Entry(id: "b", chat: "2", key: "2", text: "fresh", remember: true, received: Date(), attempts: 0, history: nil, turn: nil, retryAt: nil)
        try JSONEncoder().encode([old, fresh]).write(to: url)
        let pending = PendingRequests(url: url, journal: Journal(url: nil))
        let lock = NSLock()
        var answered: [String] = []
        var dropped: [String] = []
        pending.onAnswered = { chat, _ in
            lock.lock()
            answered.append(chat)
            lock.unlock()
        }
        pending.onDropped = { chat in
            lock.lock()
            dropped.append(chat)
            lock.unlock()
        }
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        pending.replay(link: link) { _, _ in }
        XCTAssertTrue(waitFor(5) { pending.all.isEmpty })
        Thread.sleep(forTimeInterval: 0.1)
        lock.lock()
        XCTAssertEqual(answered, ["2"], "a goal hears about the answer, not about the resend note")
        XCTAssertEqual(dropped, ["1"], "and a goal waiting on a message that was given up on carries on")
        lock.unlock()
    }

    func testABackgroundTaskCutOffByARestartResumesInsteadOfFailing() throws {
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let lock = NSLock()
        var delivered: [String] = []
        let tasks = BackgroundTasks(journal: Journal(url: nil), link: { link }, isAppConnected: { true }) { params in
            lock.lock()
            delivered.append(params["text"] as? String ?? "")
            lock.unlock()
            return true
        }
        hermes.hang = true
        guard case let .success(task) = tasks.start(title: "Deploy", prompt: "deploy it", chat: "42") else {
            return XCTFail("the task should start")
        }
        XCTAssertTrue(waitFor { link.isRunning(chat: BackgroundTasks.runKey(task)) })
        tasks.prepareForRestart()
        link.cancel(chat: BackgroundTasks.runKey(task))
        XCTAssertTrue(waitFor { !link.isRunning(chat: BackgroundTasks.runKey(task)) })
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertEqual(tasks.task(id: task.id)?.status, .running, "a restart doesn't fail the task")
        hermes.hang = false
        tasks.resumeInterrupted()
        XCTAssertTrue(waitFor(5) { tasks.task(id: task.id)?.status == .finished })
        XCTAssertEqual(tasks.task(id: task.id)?.attempts, 2)
        lock.lock()
        XCTAssertTrue(delivered.contains { $0.hasPrefix("**Background task done:**") })
        lock.unlock()
    }

    private final class ChunkedAgent {
        private let lock = NSLock()
        private var down = false
        private var answers = false
        private var streams: [DispatchSemaphore] = []

        var streamCount: Int {
            lock.lock()
            defer { lock.unlock() }
            return streams.count
        }

        func set(down: Bool? = nil, answers: Bool? = nil) {
            lock.lock()
            if let down { self.down = down }
            if let answers { self.answers = answers }
            lock.unlock()
        }

        func drop(_ index: Int) {
            lock.lock()
            let stream = streams[index]
            lock.unlock()
            stream.signal()
        }

        func connect() throws -> Int32 {
            lock.lock()
            let isDown = down
            let answering = answers
            lock.unlock()
            if isDown {
                throw AgentLinkError.transport("connection refused")
            }
            var fds: [Int32] = [0, 0]
            precondition(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0)
            var noSignal: Int32 = 1
            for fd in fds {
                setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
            }
            let server = fds[1]
            Thread { [self] in
                defer { close(server) }
                guard let request = try? HTTPRequestReader(source: FileDescriptorSource(fd: server)).readRequest() else { return }
                let writer = SocketWriter(fd: server)
                if request.path == "/health" {
                    writer.respondJSON(status: 200, ["status": "ok"])
                    return
                }
                writer.write(Data("HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nTransfer-Encoding: chunked\r\n\r\n".utf8))
                func chunk(_ text: String) {
                    writer.write(Data((String(text.utf8.count, radix: 16) + "\r\n" + text + "\r\n").utf8))
                }
                if answering {
                    chunk("data: {\"choices\":[{\"delta\":{\"content\":\"done\"}}]}\n\n")
                    chunk("data: [DONE]\n\n")
                    writer.write(Data("0\r\n\r\n".utf8))
                    return
                }
                chunk("event: hermes.tool.progress\ndata: {\"tool\":\"terminal\",\"toolCallId\":\"t1\",\"status\":\"running\"}\n\n")
                let dropped = DispatchSemaphore(value: 0)
                lock.lock()
                streams.append(dropped)
                lock.unlock()
                dropped.wait()
            }.start()
            return fds[0]
        }
    }

    func testABackgroundTaskWhoseVMDiedOnItsOwnWaitsForTheAgentInsteadOfFailing() throws {
        let agent = ChunkedAgent()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: agent.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let lock = NSLock()
        var delivered: [String] = []
        let tasks = BackgroundTasks(journal: Journal(url: nil), link: { link }, isAppConnected: { true }) { params in
            lock.lock()
            delivered.append(params["text"] as? String ?? "")
            lock.unlock()
            return true
        }
        guard case let .success(task) = tasks.start(title: "Deploy", prompt: "deploy it", chat: "42") else {
            return XCTFail("the task should start")
        }
        XCTAssertTrue(waitFor { agent.streamCount == 1 })
        agent.set(down: true)
        agent.drop(0)
        XCTAssertTrue(waitFor { !link.isRunning(chat: BackgroundTasks.runKey(task)) })
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertEqual(tasks.task(id: task.id)?.status, .running, "the VM died under the task: it waits for the agent instead of failing")
        XCTAssertTrue(tasks.hasInterrupted, "the watchdog's next good probe sees it waiting")
        XCTAssertTrue(link.isReady, "one task's failed check doesn't tell every other chat the agent is still starting; that is the watchdog's call")
        XCTAssertTrue(link.wantsProbe, "and the watchdog checks at its next tick instead of waiting out its quiet interval")
        lock.lock()
        XCTAssertFalse(delivered.contains { $0.hasPrefix("**Background task failed:**") }, "\(delivered)")
        lock.unlock()
        agent.set(down: false, answers: true)
        XCTAssertTrue(link.probe())
        XCTAssertFalse(link.wantsProbe)
        tasks.resumeInterrupted()
        XCTAssertTrue(waitFor(5) { tasks.task(id: task.id)?.status == .finished }, "the gateway came back on the same VM: the watchdog's resume picks the task up without a reboot")
    }

    func testAStopDoesNotWaitForTelegramToTakeTheRestartNotes() throws {
        let hermes = FakeHermes()
        hermes.hang = true
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let slow = DispatchSemaphore(value: 0)
        let reported = DispatchSemaphore(value: 0)
        let tasks = BackgroundTasks(journal: Journal(url: nil), link: { link }, isAppConnected: { true }, report: { params in
            if (params["progress"] as? [String: Any])?["reset"] as? Bool == true {
                _ = slow.wait(timeout: .now() + 2)
                reported.signal()
            }
        }, deliver: { _ in true })
        guard case let .success(task) = tasks.start(title: "Deploy", prompt: "deploy it", chat: "42") else {
            return XCTFail("the task should start")
        }
        XCTAssertTrue(waitFor { link.isRunning(chat: BackgroundTasks.runKey(task)) })
        let started = Date()
        tasks.prepareForRestart()
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.5, "Stop runs on the main thread; a Telegram slow to take the note must not hold it")
        slow.signal()
        XCTAssertEqual(reported.wait(timeout: .now() + 5), .success, "the note still goes out")
        link.cancel(chat: BackgroundTasks.runKey(task))
    }

    func testARestartNoteForATaskAlreadyResumedIsNotSentLate() throws {
        let hermes = FakeHermes()
        hermes.hang = true
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let lock = NSLock()
        let first = DispatchSemaphore(value: 0)
        let gate = DispatchSemaphore(value: 0)
        var notes: [Int] = []
        let tasks = BackgroundTasks(journal: Journal(url: nil), link: { link }, isAppConnected: { true }, report: { params in
            guard (params["progress"] as? [String: Any])?["text"] as? String == BackgroundTasks.restartNote(BackgroundTask(id: 0, title: "", prompt: "", chat: "", startedAt: Date()))["text"] as? String else { return }
            lock.lock()
            notes.append(params["task"] as? Int ?? 0)
            let count = notes.count
            lock.unlock()
            if count == 1 {
                first.signal()
                _ = gate.wait(timeout: .now() + 5)
            }
        }, deliver: { _ in true })
        guard case let .success(a) = tasks.start(title: "A", prompt: "a", chat: "42"), case let .success(b) = tasks.start(title: "B", prompt: "b", chat: "42") else {
            return XCTFail("both tasks start")
        }
        XCTAssertTrue(waitFor { link.isRunning(chat: BackgroundTasks.runKey(a)) && link.isRunning(chat: BackgroundTasks.runKey(b)) })
        tasks.prepareForRestart()
        XCTAssertEqual(first.wait(timeout: .now() + 5), .success)
        tasks.resumeInterrupted()
        gate.signal()
        Thread.sleep(forTimeInterval: 0.5)
        lock.lock()
        XCTAssertEqual(notes.count, 1, "the second task already resumed when Telegram took the first note, so its stale \"restarting\" note isn't sent after its \"resumed\" one")
        lock.unlock()
        for task in tasks.all {
            link.cancel(chat: BackgroundTasks.runKey(task))
        }
    }

    func testAnOldAttemptEndingLateNeitherFailsNorRestartsTheTask() throws {
        let agent = ChunkedAgent()
        let first = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: agent.connect)
        XCTAssertTrue(first.waitUntilReady(timeout: 5))
        let lock = NSLock()
        var current = first
        var delivered: [String] = []
        let tasks = BackgroundTasks(journal: Journal(url: nil), link: { lock.lock(); defer { lock.unlock() }; return current }, isAppConnected: { true }) { params in
            lock.lock()
            delivered.append(params["text"] as? String ?? "")
            lock.unlock()
            return true
        }
        guard case let .success(task) = tasks.start(title: "Deploy", prompt: "deploy it", chat: "42") else {
            return XCTFail("the task should start")
        }
        XCTAssertTrue(waitFor { agent.streamCount == 1 })
        tasks.prepareForRestart()
        let second = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: agent.connect)
        XCTAssertTrue(second.waitUntilReady(timeout: 5))
        lock.lock()
        current = second
        lock.unlock()
        tasks.resumeInterrupted()
        XCTAssertTrue(waitFor { agent.streamCount == 2 })
        XCTAssertEqual(tasks.task(id: task.id)?.attempts, 2)
        agent.drop(0)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(tasks.task(id: task.id)?.status, .running, "attempt 2 is still working")
        XCTAssertEqual(tasks.task(id: task.id)?.attempts, 2, "attempt 1's late end doesn't start a third run beside it")
        XCTAssertEqual(agent.streamCount, 2)
        lock.lock()
        XCTAssertFalse(delivered.contains { $0.hasPrefix("**Background task failed:**") }, "\(delivered)")
        lock.unlock()
        agent.drop(1)
    }
}

final class StateFileTests: XCTestCase {
    func testAnUnreadableStateFileIsKeptAsideInsteadOfBeingOverwritten() throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("state-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("automations.json")
        try Data("[{\"id\": 1, \"title\": \"half writ".utf8).write(to: url)
        let agents = CustomAgents(url: url, journal: Journal(url: nil))
        XCTAssertTrue(agents.all.isEmpty)
        let kept = try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { $0.hasPrefix("automations.unreadable-") }
        XCTAssertEqual(kept.count, 1, "the damaged file is kept for recovery")
        XCTAssertEqual(try String(contentsOf: directory.appendingPathComponent(kept[0]), encoding: .utf8), "[{\"id\": 1, \"title\": \"half writ")
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testSessionsPluginsAndMacServersSurviveAFileTheyCantRead() throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("state-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        for name in ["sessions.json", "integrations.json", "mcp.json", "phone.json"] {
            try Data("{\"written by\": \"a newer Dictator\"".utf8).write(to: directory.appendingPathComponent(name))
        }
        _ = AgentSessions(url: directory.appendingPathComponent("sessions.json"))
        _ = Integrations(url: directory.appendingPathComponent("integrations.json"), journal: Journal(url: nil))
        _ = MacMCPServers(url: directory.appendingPathComponent("mcp.json"), journal: Journal(url: nil))
        let kept = try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { $0.contains(".unreadable-") }
        XCTAssertEqual(kept.count, 3, "each unreadable file is kept aside instead of being overwritten by the next save: \(kept)")
    }

    func testAMissingStateFileJustStartsEmpty() {
        XCTAssertNil(StateFile.load([String].self, from: URL(fileURLWithPath: "/nonexistent/\(UUID().uuidString).json")))
    }
}

final class JournalTests: XCTestCase {
    func testTheJournalRotatesInsteadOfGrowingForever() throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("journal-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("journal.log")
        let journal = Journal(url: url, maxBytes: 1000)
        for index in 0 ..< 40 {
            journal.log("test", "line \(index) " + String(repeating: "x", count: 40))
        }
        journal.flush()
        let current = try Data(contentsOf: url)
        let previous = try Data(contentsOf: Journal.previous(url))
        XCTAssertLessThanOrEqual(current.count, 1100)
        XCTAssertGreaterThan(previous.count, 1000)
        XCTAssertTrue(String(decoding: current, as: UTF8.self).contains("line 39"), "the newest lines are in the current file")
        let reopened = Journal(url: url, maxBytes: 10)
        reopened.flush()
        XCTAssertEqual(try Data(contentsOf: url).count, 0, "an oversized journal rotates when the harness starts")
    }
}
