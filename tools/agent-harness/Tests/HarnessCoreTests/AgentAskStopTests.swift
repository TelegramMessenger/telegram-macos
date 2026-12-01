import XCTest
@testable import HarnessCore

final class AgentAskStopTests: XCTestCase {
    private final class Record {
        private let lock = NSLock()
        private var items: [String] = []
        private var gates: [String: DispatchSemaphore] = [:]

        func add(_ value: String) {
            lock.lock()
            items.append(value)
            lock.unlock()
        }

        var all: [String] {
            lock.lock()
            defer { lock.unlock() }
            return items
        }

        func gate(_ session: String) -> DispatchSemaphore {
            lock.lock()
            defer { lock.unlock() }
            if let gate = gates[session] {
                return gate
            }
            let gate = DispatchSemaphore(value: 0)
            gates[session] = gate
            return gate
        }
    }

    private func waitFor(_ timeout: TimeInterval = 10, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() {
                return true
            }
            Thread.sleep(forTimeInterval: 0.02)
        }
        return condition()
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

    private func handler(_ agents: CustomAgents, main: String = "42-7") -> TaskToolHandler {
        return TaskToolHandler(tasks: nil, automations: nil, agents: agents, account: { _ in nil }, callingSession: { _ in
            Thread.current.threadDictionary["session"] as? String ?? main
        })
    }

    func testStoppingTheAskingChatStopsTheAgentItAsked() throws {
        let hermes = FakeHermes()
        hermes.hang = true
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let (agents, researcher, _) = try team()
        agents.converse = { chat, prompt, lane, onProgress in
            do {
                return .success(try link.message(chat: chat, text: prompt, remember: false, lane: lane, onProgress: onProgress).text)
            } catch {
                return .failure(HarnessFailure((error as? AgentLinkError)?.description ?? "\(error)"))
            }
        }
        agents.cancel = { link.cancel(chat: $0, because: "with the chat that asked") }
        let server = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), hooks: ClientHooks(link: { link }), journal: Journal(url: nil), agents: agents)
        let handler = handler(agents)
        var reply: ToolReply?
        let finished = expectation(description: "ask")
        DispatchQueue.global().async {
            reply = self.call(handler, "ask_agent", ["agent": "Researcher", "message": "What does Hotel Lisboa cost?"])
            finished.fulfill()
        }
        XCTAssertTrue(waitFor { link.isRunning(chat: researcher.chatKey) })
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/cancel", ["chat": "999"]).json["stopped"] as? Bool, false, "another chat's Stop leaves the question alone")
        XCTAssertTrue(link.isRunning(chat: researcher.chatKey))
        let stopped = groupsRequest(server, "POST", "/v1/cancel", ["chat": "42-7"])
        XCTAssertEqual(stopped.json["stopped"] as? Bool, true, stopped.body)
        wait(for: [finished], timeout: 10)
        XCTAssertNotNil(reply?.body["error"], "the asked agent's turn ended with the chat that asked")
        XCTAssertTrue(waitFor { !link.isRunning(chat: researcher.chatKey) })
        XCTAssertEqual(agents.stopAsks(by: "42-7"), 0, "a finished question is forgotten")
    }

    func testStoppingReachesAnAgentAskedByTheAskedAgent() throws {
        let (agents, researcher, writer) = try team()
        let cancelled = Record()
        let started = Record()
        let handler = handler(agents)
        agents.cancel = { session in
            cancelled.add(session)
            cancelled.gate(session).signal()
        }
        agents.converse = { session, _, _, _ in
            started.add(session)
            if session == researcher.chatKey {
                Thread.current.threadDictionary["session"] = session
                defer { Thread.current.threadDictionary["session"] = nil }
                let nested = self.call(handler, "ask_agent", ["agent": "Writer", "message": "Word it nicely."])
                return nested.body["error"] == nil ? .success("worded") : .failure(HarnessFailure("stopped"))
            }
            return cancelled.gate(session).wait(timeout: .now() + 10) == .success ? .failure(HarnessFailure("stopped")) : .success("never stopped")
        }
        var reply: ToolReply?
        let finished = expectation(description: "ask")
        DispatchQueue.global().async {
            reply = self.call(handler, "ask_agent", ["agent": "Researcher", "message": "Find and word it."])
            finished.fulfill()
        }
        XCTAssertTrue(waitFor { started.all == [researcher.chatKey, writer.chatKey] })
        XCTAssertEqual(agents.stopAsks(by: "42-7"), 2)
        wait(for: [finished], timeout: 10)
        XCTAssertEqual(cancelled.all, [researcher.chatKey, writer.chatKey], "the question's own question is stopped too")
        XCTAssertNotNil(reply?.body["error"])
        XCTAssertEqual(agents.stopAsks(by: "42-7"), 0)
        XCTAssertEqual(agents.stopAsks(by: researcher.chatKey), 0)
    }

    func testAnAgentThatDoesNotAnswerInTimeIsStoppedAndTheCallerIsTold() throws {
        let (agents, researcher, writer) = try team()
        let cancelled = Record()
        var stages: [AgentExchange.Stage] = []
        agents.askTimeout = 0.2
        agents.onExchange = { stages.append($0.stage) }
        agents.cancel = { session in
            cancelled.add(session)
            cancelled.gate(session).signal()
        }
        agents.converse = { session, _, _, _ in
            return cancelled.gate(session).wait(timeout: .now() + 10) == .success ? .failure(HarnessFailure("stopped")) : .success("never stopped")
        }
        let handler = TaskToolHandler(tasks: nil, automations: nil, agents: agents, account: { _ in nil }, callingSession: { _ in writer.chatKey })
        let began = Date()
        let reply = call(handler, "ask_agent", ["agent": "Researcher", "message": "What does Hotel Lisboa cost?"])
        XCTAssertLessThan(Date().timeIntervalSince(began), 5)
        let expected = "Researcher didn't answer in 1 second and was stopped. Ask something narrower, or hand it the whole job with delegate_to_agent."
        XCTAssertEqual(reply.body["error"] as? String, expected)
        XCTAssertEqual(cancelled.all, [researcher.chatKey])
        XCTAssertEqual(stages, [.asked, .failed(expected)])
        XCTAssertEqual(AskDeadline.describe(300), "5 minutes")
        XCTAssertEqual(AskDeadline.describe(60), "1 minute")
        XCTAssertEqual(AskDeadline.describe(45), "45 seconds")
        XCTAssertLessThan(CustomAgents(url: nil, journal: Journal(url: nil)).askTimeout, TimeInterval(ToolCatalog.tasks.timeout) - 10, "the caller hears why before its own tool call gives up")
    }

    func testAnAgentStoppedAtItsDeadlineTakesTheAgentItAskedWithIt() throws {
        let (agents, researcher, writer) = try team()
        let cancelled = Record()
        let nested = Record()
        let handler = handler(agents)
        agents.askTimeout = 0.2
        agents.cancel = { session in
            cancelled.add(session)
            cancelled.gate(session).signal()
        }
        agents.converse = { session, _, _, _ in
            if session == researcher.chatKey {
                agents.askTimeout = 30
                Thread.current.threadDictionary["session"] = session
                defer { Thread.current.threadDictionary["session"] = nil }
                let reply = self.call(handler, "ask_agent", ["agent": "Writer", "message": "Word it nicely."])
                nested.add(reply.body["error"] as? String ?? "answered")
                return .failure(HarnessFailure("stopped"))
            }
            return cancelled.gate(session).wait(timeout: .now() + 8) == .success ? .failure(HarnessFailure("stopped")) : .success("never stopped")
        }
        let began = Date()
        let reply = call(handler, "ask_agent", ["agent": "Researcher", "message": "Find and word it."])
        XCTAssertLessThan(Date().timeIntervalSince(began), 5, "the agent it asked did not run on to a deadline of its own")
        XCTAssertEqual(cancelled.all, [researcher.chatKey, writer.chatKey])
        XCTAssertEqual(nested.all, [CustomAgents.stoppedWithAsker])
        XCTAssertTrue((reply.body["error"] as? String ?? "").hasPrefix("Researcher didn't answer in 1 second and was stopped."), "\(reply.body)")
    }

    func testAQuestionStillWaitingForItsTurnIsRefusedAndTheTurnBeforeItIsLeftAlone() throws {
        let hermes = FakeHermes()
        hermes.hang = true
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let (agents, researcher, _) = try team()
        let reached = DispatchSemaphore(value: 0)
        let through = CustomAgents.turns(through: { link })
        agents.converseTurn = { chat, prompt, lane, progress, begins in
            reached.signal()
            return through(chat, prompt, lane, progress, begins)
        }
        agents.cancel = { _ = link.cancel(chat: $0, because: "with the chat that asked") }
        let own = expectation(description: "the agent's own turn")
        DispatchQueue.global().async {
            _ = try? link.message(chat: researcher.chatKey, text: "the user's own message", remember: false)
            own.fulfill()
        }
        XCTAssertTrue(waitFor { link.isRunning(chat: researcher.chatKey) })
        func turns() -> [String] {
            return hermes.requests.filter { $0.body.count > 0 && String(decoding: $0.body, as: UTF8.self).contains("price?") }.map(\.path)
        }
        var result: Result<String, HarnessFailure>?
        let asked = expectation(description: "ask")
        DispatchQueue.global().async {
            result = agents.ask(researcher, message: "price?", from: BackgroundTasks.mainAssistant, session: researcher.chatKey, callerSession: "42-7")
            asked.fulfill()
        }
        XCTAssertEqual(reached.wait(timeout: .now() + 5), .success)
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertEqual(agents.stopAsks(by: "42-7"), 1)
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertTrue(link.isRunning(chat: researcher.chatKey), "the turn in front of the question is somebody else's")
        XCTAssertTrue(link.cancel(chat: researcher.chatKey))
        wait(for: [own, asked], timeout: 10)
        guard case let .failure(failure)? = result else {
            return XCTFail("the question was answered: \(String(describing: result))")
        }
        XCTAssertEqual(failure.message, CustomAgents.stoppedWithAsker)
        XCTAssertEqual(turns(), [], "a question stopped while it waited never reaches the agent")
        XCTAssertTrue(hermes.requests.contains { String(decoding: $0.body, as: UTF8.self).contains("the user's own message") })
    }

    func testAStopThatArrivesWhileTheQuestionIsBeingPlacedStillStopsIt() throws {
        let (agents, researcher, _) = try team()
        let asked = Record()
        var stages: [AgentExchange.Stage] = []
        agents.onExchange = { stages.append($0.stage) }
        agents.converse = { session, _, _, _ in
            asked.add(session)
            return .success("120 EUR")
        }
        let called = Date()
        XCTAssertEqual(agents.stopAsks(by: "42-7", now: called.addingTimeInterval(0.01)), 0)
        guard case let .failure(failure) = agents.ask(researcher, message: "price?", from: BackgroundTasks.mainAssistant, callerSession: "42-7", calledAt: called) else {
            return XCTFail("a question placed before the Stop was asked after it")
        }
        XCTAssertEqual(failure.message, CustomAgents.stoppedWithAsker)
        XCTAssertEqual(asked.all, [])
        XCTAssertEqual(stages, [], "nothing was asked, so nothing is shown")
        XCTAssertNotNil(try? agents.ask(researcher, message: "price?", from: BackgroundTasks.mainAssistant, callerSession: "43-7", calledAt: called).get(), "another chat's Stop is not this one's")
        XCTAssertNotNil(try? agents.ask(researcher, message: "price?", from: BackgroundTasks.mainAssistant, callerSession: "42-7", calledAt: called.addingTimeInterval(0.02)).get(), "the next message in the stopped chat asks as usual")

        let racing = TaskToolHandler(tasks: nil, automations: nil, agents: agents, account: { _ in nil }, callingSession: { _ in
            agents.stopAsks(by: "44-7", now: Date().addingTimeInterval(1))
            return "44-7"
        })
        XCTAssertEqual(call(racing, "ask_agent", ["agent": "Researcher", "message": "price?"]).body["error"] as? String, CustomAgents.stoppedWithAsker)
        XCTAssertEqual(asked.all.count, 2)
        XCTAssertEqual(agents.stopAsks(by: "45-7", now: Date().addingTimeInterval(CustomAgents.stopMemory + 5)), 0)
        XCTAssertNotNil(try? agents.ask(researcher, message: "price?", from: BackgroundTasks.mainAssistant, callerSession: "42-7", calledAt: called).get(), "a Stop is remembered for a minute, not for good")
    }

    func testAQuestionIsStoppedOnceAndOnlyWhileItRuns() {
        let waiting = AskDeadline()
        XCTAssertEqual(waiting.stop(), .waiting, "nothing to cancel yet")
        XCTAssertFalse(waiting.begin(), "and it never starts")
        XCTAssertEqual(waiting.expire(), .tooLate)
        XCTAssertEqual(waiting.finish(), .stopped)

        let running = AskDeadline()
        XCTAssertTrue(running.begin())
        XCTAssertEqual(running.expire(), .running)
        XCTAssertEqual(running.stop(), .tooLate, "one turn is cancelled once")
        XCTAssertEqual(running.finish(), .expired)

        let answered = AskDeadline()
        XCTAssertTrue(answered.begin())
        XCTAssertEqual(answered.finish(), .answered)
        XCTAssertEqual(answered.stop(), .tooLate, "the next turn in that chat is not this question")
        XCTAssertEqual(answered.expire(), .tooLate)
        XCTAssertFalse(answered.begin())
    }

    func testAskAgentsKeepsTheAnswersItGotWhenOneAgentNeverAnswers() throws {
        let (agents, researcher, _) = try team()
        let cancelled = Record()
        agents.askTimeout = 0.3
        agents.cancel = { session in
            cancelled.add(session)
            cancelled.gate(session).signal()
        }
        agents.converse = { session, _, _, _ in
            guard session == researcher.chatKey else {
                return .success("Here is the friendly version.")
            }
            return cancelled.gate(session).wait(timeout: .now() + 10) == .success ? .failure(HarnessFailure("stopped")) : .success("never stopped")
        }
        let reply = call(handler(agents), "ask_agents", ["questions": [["agent": "Researcher", "message": "price?"], ["agent": "Writer", "message": "word it"]]])
        let answers = (reply.body["result"] as? [String: Any])?["answers"] as? [[String: Any]] ?? []
        XCTAssertEqual(answers.count, 2)
        XCTAssertTrue((answers.first?["error"] as? String ?? "").hasPrefix("Researcher didn't answer in 1 second and was stopped."), "\(answers)")
        XCTAssertEqual(answers.last?["reply"] as? String, "Here is the friendly version.")
        XCTAssertEqual(cancelled.all, [researcher.chatKey])
    }

    func testAnAnswerInTimeStopsNothingLater() throws {
        let (agents, _, _) = try team()
        let cancelled = Record()
        agents.askTimeout = 0.1
        agents.cancel = { cancelled.add($0) }
        agents.converse = { _, _, _, _ in .success("120 EUR") }
        let reply = call(handler(agents), "ask_agent", ["agent": "Researcher", "message": "price?"])
        XCTAssertEqual((reply.body["result"] as? [String: Any])?["reply"] as? String, "120 EUR")
        Thread.sleep(forTimeInterval: 0.4)
        XCTAssertEqual(cancelled.all, [], "the next turn in that chat is not the one the deadline was for")
    }

    func testAnAnswerThatArrivesWithTheDeadlineIsKept() throws {
        let (agents, _, _) = try team()
        agents.askTimeout = 0.1
        agents.cancel = { _ in }
        agents.converse = { _, _, _, _ in
            Thread.sleep(forTimeInterval: 0.4)
            return .success("Late but whole.")
        }
        let reply = call(handler(agents), "ask_agent", ["agent": "Researcher", "message": "price?"])
        XCTAssertEqual((reply.body["result"] as? [String: Any])?["reply"] as? String, "Late but whole.")
    }

    func testTheQuestionRunsInTheSessionItsChainWasRecordedUnder() throws {
        let (agents, researcher, _) = try team()
        let sessions = Record()
        var checks = 0
        agents.isBusy = { _ in
            checks += 1
            return checks > 1
        }
        agents.converse = { session, _, _, _ in
            sessions.add(session)
            return .success("ok")
        }
        _ = call(handler(agents), "ask_agent", ["agent": "Researcher", "message": "price?"])
        XCTAssertEqual(sessions.all, [researcher.chatKey], "the session is chosen once, so a chat that gets busy a moment later doesn't split the question from its chain")
        XCTAssertEqual(checks, 1)
    }

    func testACallerNobodyCanNameIsHeldToTheDeepestChainNotToAllOfThemTogether() throws {
        XCTAssertEqual(TaskToolHandler.chain(of: "42", agent: nil, open: ["42": [1, 2], "43": [3]]).chain, [1, 2])
        XCTAssertEqual(TaskToolHandler.chain(of: "42", agent: nil, open: ["42": [1, 2], "43": [3]]).answering, [], "a chat Dictator can name is held to its own chain only")
        XCTAssertEqual(TaskToolHandler.chain(of: "44", agent: 5, open: ["42": [1, 2]]).chain, [], "a chat with no question open starts a chain of its own")
        XCTAssertEqual(TaskToolHandler.chain(of: nil, agent: nil, open: ["42": [1], "43": [2], "44": [3]]).chain, [1], "three chats each asking one agent are not one chain three levels deep")
        XCTAssertEqual(TaskToolHandler.chain(of: nil, agent: nil, open: ["42": [1], "43": [2], "44": [3]]).answering, [1, 2, 3], "but nobody it can't name may ask an agent that is answering right now")
        XCTAssertEqual(TaskToolHandler.chain(of: nil, agent: nil, open: ["42": [1], "43": [2, 3]]).chain, [2, 3])
        XCTAssertEqual(TaskToolHandler.chain(of: nil, agent: 3, open: ["42": [1, 2], "43": [4, 3], "44": [5, 6, 7]]).chain, [4, 3], "an agent that says who it is is held to the chain it is answering in")
        XCTAssertEqual(TaskToolHandler.chain(of: nil, agent: 9, open: ["42": [1, 2]]).chain, [])
        XCTAssertEqual(TaskToolHandler.chain(of: nil, agent: 9, open: ["42": [1, 2]]).floor, 2, "a name that ends no chain is held to the deepest one, like no name at all")
        XCTAssertEqual(TaskToolHandler.chain(of: nil, agent: 3, open: ["42": [1, 2], "43": [4, 3], "44": [5, 6, 7]]).floor, 0)
        XCTAssertEqual(TaskToolHandler.chain(of: "44", agent: 5, open: ["42": [1, 2]]).floor, 0)
        XCTAssertEqual(TaskToolHandler.chain(of: nil, agent: nil, open: [:]).chain, [])
        XCTAssertEqual(TaskToolHandler.chain(of: "43", agent: nil, open: ["42": [1, 2], "43": [9, 4]], depths: ["43": 3]).floor, 3, "a chain recorded deeper than its names keeps that depth")
        XCTAssertEqual(TaskToolHandler.chain(of: nil, agent: 4, open: ["42": [1, 2], "43": [9, 4]], depths: ["43": 3]).floor, 3)
        XCTAssertEqual(TaskToolHandler.chain(of: nil, agent: 7, open: ["42": [1, 2], "43": [9, 4]], depths: ["43": 3]).floor, 3)
        XCTAssertEqual(TaskToolHandler.chain(of: nil, agent: nil, open: ["42": [1, 2], "43": [9, 4]], depths: ["43": 3]).floor, 3)

        let agents = CustomAgents(url: nil, journal: Journal(url: nil))
        let names = ["Kai", "Mia", "Leo", "Zoe"]
        for name in names {
            _ = try agents.create(name: name, instructions: "\(name) knows things. More.").get()
        }
        let release = DispatchSemaphore(value: 0)
        let started = Record()
        agents.converse = { session, _, _, _ in
            started.add(session)
            _ = release.wait(timeout: .now() + 10)
            return .success("ok")
        }
        let handler = TaskToolHandler(tasks: nil, automations: nil, agents: agents, account: { _ in nil }, callingSession: { _ in
            Thread.current.threadDictionary["session"] as? String
        })
        let finished = DispatchGroup()
        for (index, name) in names.prefix(3).enumerated() {
            finished.enter()
            let thread = Thread {
                Thread.current.threadDictionary["session"] = "4\(index)"
                _ = self.call(handler, "ask_agent", ["agent": name, "message": "price?"])
                finished.leave()
            }
            thread.start()
        }
        XCTAssertTrue(waitFor { started.all.count == 3 })
        var reply: ToolReply?
        finished.enter()
        Thread {
            reply = self.call(handler, "ask_agent", ["agent": "Zoe", "message": "and you?"])
            finished.leave()
        }.start()
        XCTAssertTrue(waitFor { started.all.count == 4 }, "the fourth question is asked, not refused as three levels deep: \(String(describing: reply?.body))")
        for _ in 0 ..< 4 {
            release.signal()
        }
        XCTAssertEqual(finished.wait(timeout: .now() + 10), .success)
        XCTAssertNil(reply?.body["error"])
    }

    func testAnAgentAskedByAHookOrAutomationRunIsToldItIsNotTheUsersAssistantAsking() throws {
        let (agents, _, writer) = try team()
        let prompts = Record()
        agents.converse = { _, prompt, _, _ in
            prompts.add(prompt)
            return .success("ok")
        }
        let handler = handler(agents)
        defer { Thread.current.threadDictionary["session"] = nil }
        for session in ["42-7", "hook-3-1700000000", "automation-5-1700000000", writer.chatKey + "-hook-3-1700000000"] {
            Thread.current.threadDictionary["session"] = session
            XCTAssertNil(call(handler, "ask_agent", ["agent": "Researcher", "message": "price?"]).body["error"], session)
        }
        let who = prompts.all.map { prompt in prompt.components(separatedBy: "\n").first { $0.hasSuffix("asks you:") } ?? "" }
        XCTAssertEqual(who, [
            "The user's main assistant asks you:",
            "An automatic run started by a hook or an automation, which may pass on text written by someone other than the user, asks you:",
            "An automatic run started by a hook or an automation, which may pass on text written by someone other than the user, asks you:",
            "Your fellow agent \"Writer\", in an automatic run started by a hook or an automation, which may pass on text written by someone other than the user, asks you:"
        ])
    }

    func testAnAgentAskedUnderANameThatEndsNoChainIsHeldToTheDepthItsAskerWasHeldTo() throws {
        let agents = CustomAgents(url: nil, journal: Journal(url: nil))
        for name in ["Kai", "Mia", "Leo", "Zoe", "Ada"] {
            _ = try agents.create(name: name, instructions: "\(name) knows things. More.").get()
        }
        let release = DispatchSemaphore(value: 0)
        let started = Record()
        let further = Record()
        let handler = TaskToolHandler(tasks: nil, automations: nil, agents: agents, account: { _ in nil }, callingSession: { _ in
            Thread.current.threadDictionary["session"] as? String
        })
        agents.converse = { session, _, _, _ in
            let name = agents.agent(forSession: session)?.name ?? ""
            started.add(name)
            let outer = Thread.current.threadDictionary["session"]
            Thread.current.threadDictionary["session"] = session
            if name == "Kai" {
                _ = self.call(handler, "ask_agent", ["agent": "Mia", "message": "and you?"])
            } else if name == "Mia" {
                _ = release.wait(timeout: .now() + 10)
            } else if name == "Ada" {
                further.add(self.call(handler, "ask_agent", ["agent": "Leo", "message": "and you?"]).body["error"] as? String ?? "asked")
            }
            Thread.current.threadDictionary["session"] = outer
            return .success("ok")
        }
        let finished = expectation(description: "the chain")
        Thread {
            Thread.current.threadDictionary["session"] = "40"
            _ = self.call(handler, "ask_agent", ["agent": "Kai", "message": "price?"])
            finished.fulfill()
        }.start()
        XCTAssertTrue(waitFor { started.all.count == 2 })
        XCTAssertNil(call(handler, "ask_agent", ["agent": "Ada", "message": "price?", "from": "Zoe"]).body["error"], "two levels are open, so one more question is allowed")
        XCTAssertEqual(further.all, ["agents are already 3 levels deep in questions; answer with what you have"], "but the agent it reached is at the third level, not the second its two names suggest")
        XCTAssertFalse(started.all.contains("Leo"))
        release.signal()
        wait(for: [finished], timeout: 10)
    }

    func testANameThatEndsNoChainDoesNotGetAroundTheDepthLimit() throws {
        let agents = CustomAgents(url: nil, journal: Journal(url: nil))
        for name in ["Kai", "Mia", "Leo", "Zoe", "Ada"] {
            _ = try agents.create(name: name, instructions: "\(name) knows things. More.").get()
        }
        let release = DispatchSemaphore(value: 0)
        let started = Record()
        let handler = TaskToolHandler(tasks: nil, automations: nil, agents: agents, account: { _ in nil }, callingSession: { _ in
            Thread.current.threadDictionary["session"] as? String
        })
        let passes = ["Kai": "Mia", "Mia": "Leo"]
        agents.converse = { session, _, _, _ in
            started.add(session)
            let name = agents.agent(forSession: session)?.name ?? ""
            if let next = passes[name] {
                let outer = Thread.current.threadDictionary["session"]
                Thread.current.threadDictionary["session"] = session
                _ = self.call(handler, "ask_agent", ["agent": next, "message": "and you?"])
                Thread.current.threadDictionary["session"] = outer
            } else if name == "Leo" {
                _ = release.wait(timeout: .now() + 10)
            }
            return .success("ok")
        }
        let finished = expectation(description: "the chain")
        Thread {
            Thread.current.threadDictionary["session"] = "40"
            _ = self.call(handler, "ask_agent", ["agent": "Kai", "message": "price?"])
            finished.fulfill()
        }.start()
        XCTAssertTrue(waitFor { started.all.count == 3 })
        let named = call(handler, "ask_agent", ["agent": "Ada", "message": "price?", "from": "Zoe"])
        XCTAssertEqual(named.body["error"] as? String, "agents are already 3 levels deep in questions; answer with what you have")
        let unnamed = call(handler, "ask_agent", ["agent": "Ada", "message": "price?"])
        XCTAssertEqual(unnamed.body["error"] as? String, "agents are already 3 levels deep in questions; answer with what you have")
        XCTAssertEqual(started.all.count, 3)
        release.signal()
        wait(for: [finished], timeout: 10)
        XCTAssertNil(call(handler, "ask_agent", ["agent": "Ada", "message": "price?", "from": "Zoe"]).body["error"])
    }

    func testQuestionsAskedAtTheSameMomentCannotPassTheLimitTogether() throws {
        let agents = CustomAgents(url: nil, journal: Journal(url: nil))
        _ = try agents.create(name: "Kai", instructions: "Kai knows things. More.").get()
        let release = DispatchSemaphore(value: 0)
        let started = Record()
        agents.askTimeout = 30
        agents.converse = { session, _, _, _ in
            started.add(session)
            _ = release.wait(timeout: .now() + 20)
            return .success("ok")
        }
        let handler = TaskToolHandler(tasks: nil, automations: nil, agents: agents, account: { _ in nil }, callingSession: { _ in
            Thread.current.threadDictionary["session"] as? String
        })
        let finished = DispatchGroup()
        let refused = Record()
        let together = TaskToolHandler.maximumOpenAsks * 3
        let go = DispatchSemaphore(value: 0)
        for index in 0 ..< together {
            finished.enter()
            Thread {
                Thread.current.threadDictionary["session"] = "chat-\(index)"
                go.wait()
                if let error = self.call(handler, "ask_agent", ["agent": "Kai", "message": "price?"]).body["error"] as? String {
                    refused.add(error)
                }
                finished.leave()
            }.start()
        }
        Thread.sleep(forTimeInterval: 0.2)
        for _ in 0 ..< together {
            go.signal()
        }
        XCTAssertTrue(waitFor { started.all.count + refused.all.count == together })
        XCTAssertEqual(started.all.count, TaskToolHandler.maximumOpenAsks, "the limit holds when the questions arrive in the same instant")
        XCTAssertEqual(refused.all.count, together - TaskToolHandler.maximumOpenAsks)
        for _ in 0 ..< together {
            release.signal()
        }
        XCTAssertEqual(finished.wait(timeout: .now() + 20), .success)
    }

    func testAQuestionStoppedWhileItWaitedTakesNobodyElsesQuestionsWithIt() throws {
        let (agents, researcher, writer) = try team()
        let cancelled = Record()
        agents.cancel = { cancelled.add($0) }
        let inner = DispatchSemaphore(value: 0)
        let turn = DispatchSemaphore(value: 0)
        let reached = Record()
        agents.converseTurn = { session, _, _, _, begins in
            reached.add(session)
            if session == "writer-side" {
                guard begins() else {
                    return .failure(HarnessFailure(AgentLinkError.cancelled.description))
                }
                _ = inner.wait(timeout: .now() + 10)
                return .success("written")
            }
            _ = turn.wait(timeout: .now() + 10)
            guard begins() else {
                return .failure(HarnessFailure(AgentLinkError.cancelled.description))
            }
            return .success("120 EUR")
        }
        var written: Result<String, HarnessFailure>?
        let own = expectation(description: "the question of the turn that is running")
        DispatchQueue.global().async {
            written = agents.ask(writer, message: "word it", from: "Researcher", session: "writer-side", callerSession: researcher.chatKey)
            own.fulfill()
        }
        XCTAssertTrue(waitFor { reached.all.contains("writer-side") })
        var priced: Result<String, HarnessFailure>?
        let queued = expectation(description: "the question that waits for its turn")
        DispatchQueue.global().async {
            priced = agents.ask(researcher, message: "price?", from: BackgroundTasks.mainAssistant, session: researcher.chatKey, callerSession: "42-7")
            queued.fulfill()
        }
        XCTAssertTrue(waitFor { reached.all.contains(researcher.chatKey) })
        XCTAssertEqual(agents.stopAsks(by: "42-7"), 1)
        turn.signal()
        wait(for: [queued], timeout: 10)
        XCTAssertEqual(cancelled.all, [], "the turn in front of the stopped question keeps the question it asked")
        var later: Result<String, HarnessFailure>?
        agents.converseTurn = { _, _, _, _, begins in
            return begins() ? .success("again") : .failure(HarnessFailure(AgentLinkError.cancelled.description))
        }
        later = agents.ask(writer, message: "once more", from: "Researcher", session: "writer-later", callerSession: researcher.chatKey, calledAt: Date().addingTimeInterval(-1))
        XCTAssertEqual(try later?.get(), "again", "and that turn was not marked as stopped")
        inner.signal()
        wait(for: [own], timeout: 10)
        XCTAssertEqual(try written?.get(), "written")
        guard case let .failure(failure)? = priced else {
            return XCTFail("the stopped question was answered")
        }
        XCTAssertEqual(failure.message, CustomAgents.stoppedWithAsker)
    }

    func testAQuestionThatRanOutOfTimeWhileItWaitedTakesNobodyElsesQuestionsWithIt() throws {
        let (agents, researcher, writer) = try team()
        let cancelled = Record()
        agents.cancel = { cancelled.add($0) }
        let inner = DispatchSemaphore(value: 0)
        let turn = DispatchSemaphore(value: 0)
        let reached = Record()
        agents.converseTurn = { session, _, _, _, begins in
            reached.add(session)
            if session == "writer-side" {
                guard begins() else {
                    return .failure(HarnessFailure(AgentLinkError.cancelled.description))
                }
                _ = inner.wait(timeout: .now() + 10)
                return .success("written")
            }
            _ = turn.wait(timeout: .now() + 10)
            guard begins() else {
                return .failure(HarnessFailure(AgentLinkError.cancelled.description))
            }
            return .success("120 EUR")
        }
        agents.askTimeout = 30
        var written: Result<String, HarnessFailure>?
        let own = expectation(description: "the question of the turn that is running")
        DispatchQueue.global().async {
            written = agents.ask(writer, message: "word it", from: "Researcher", session: "writer-side", callerSession: researcher.chatKey)
            own.fulfill()
        }
        XCTAssertTrue(waitFor { reached.all.contains("writer-side") })
        agents.askTimeout = 0.2
        var priced: Result<String, HarnessFailure>?
        let queued = expectation(description: "the question that waits for its turn")
        DispatchQueue.global().async {
            priced = agents.ask(researcher, message: "price?", from: BackgroundTasks.mainAssistant, session: researcher.chatKey, callerSession: "42-7")
            queued.fulfill()
        }
        XCTAssertTrue(waitFor { reached.all.contains(researcher.chatKey) })
        Thread.sleep(forTimeInterval: 2)
        XCTAssertEqual(cancelled.all, [], "a question that never began has no turn and no questions of its own to stop")
        turn.signal()
        inner.signal()
        wait(for: [own, queued], timeout: 10)
        XCTAssertEqual(try written?.get(), "written")
        guard case let .failure(failure)? = priced else {
            return XCTFail("the late question was answered")
        }
        XCTAssertTrue(failure.message.contains("didn't answer in"), failure.message)
    }

    func testOnlySoManyQuestionsBetweenAgentsWaitAtOnce() throws {
        let agents = CustomAgents(url: nil, journal: Journal(url: nil))
        let asked = try agents.create(name: "Kai", instructions: "Kai knows things. More.").get()
        let release = DispatchSemaphore(value: 0)
        let started = Record()
        agents.askTimeout = 30
        agents.converse = { session, _, _, _ in
            started.add(session)
            _ = release.wait(timeout: .now() + 20)
            return .success("ok")
        }
        let handler = TaskToolHandler(tasks: nil, automations: nil, agents: agents, account: { _ in nil }, callingSession: { _ in
            Thread.current.threadDictionary["session"] as? String
        })
        let finished = DispatchGroup()
        for index in 0 ..< TaskToolHandler.maximumOpenAsks {
            finished.enter()
            Thread {
                Thread.current.threadDictionary["session"] = "chat-\(index)"
                _ = self.call(handler, "ask_agent", ["agent": "Kai", "message": "price?"])
                finished.leave()
            }.start()
        }
        XCTAssertTrue(waitFor { started.all.count == TaskToolHandler.maximumOpenAsks })
        Thread.current.threadDictionary["session"] = "one-more"
        defer { Thread.current.threadDictionary["session"] = nil }
        let refused = call(handler, "ask_agent", ["agent": "Kai", "message": "price?"])
        XCTAssertEqual(refused.body["error"] as? String, "\(TaskToolHandler.maximumOpenAsks) questions between agents are already waiting for an answer; answer with what you have")
        XCTAssertEqual(started.all.count, TaskToolHandler.maximumOpenAsks)
        XCTAssertEqual(Set(started.all).count, TaskToolHandler.maximumOpenAsks, "each waiting question has a session of its own")
        XCTAssertTrue(started.all.allSatisfy { asked.owns(session: $0) })
        for _ in 0 ..< TaskToolHandler.maximumOpenAsks {
            release.signal()
        }
        XCTAssertEqual(finished.wait(timeout: .now() + 20), .success)
        release.signal()
        XCTAssertNil(call(handler, "ask_agent", ["agent": "Kai", "message": "price?"]).body["error"], "once they answered there is room again")
    }

    func testStoppingADelegatedJobNamesItsRunSoItsQuestionsStop() throws {
        let hermes = FakeHermes()
        hermes.hang = true
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let (agents, researcher, _) = try team()
        let tasks = BackgroundTasks(journal: Journal(url: nil), link: { link }, isAppConnected: { true }) { _ in true }
        let stoppedRuns = Record()
        let cancelled = Record()
        agents.cancel = { cancelled.add($0) }
        tasks.onRunStopped = { runKey in
            stoppedRuns.add(runKey)
            agents.stopAsks(by: runKey)
        }
        let job = try tasks.start(title: "Research", prompt: "Find three hotels.", chat: "42", delegation: BackgroundTasks.Delegation(agent: researcher, caller: "The user's main assistant", wake: false)).get()
        let runKey = BackgroundTasks.runKey(job)
        XCTAssertTrue(waitFor { link.isRunning(chat: runKey) })
        let asking = expectation(description: "nested ask")
        agents.converse = { session, _, _, _ in
            asking.fulfill()
            Thread.sleep(forTimeInterval: 0.5)
            return .failure(HarnessFailure("stopped"))
        }
        let handler = TaskToolHandler(tasks: tasks, automations: nil, agents: agents, account: { _ in nil }, callingSession: { _ in runKey })
        DispatchQueue.global().async {
            _ = self.call(handler, "ask_agent", ["agent": "Writer", "message": "Word it."])
        }
        wait(for: [asking], timeout: 5)
        XCTAssertNotNil(try? tasks.stop(id: job.id).get())
        XCTAssertEqual(stoppedRuns.all, [runKey])
        XCTAssertEqual(cancelled.all.count, 1, "the agent the job asked is stopped with it")
    }

    func testStoppingAGroupMemberStopsTheAgentItAsked() throws {
        let hermes = FakeHermes()
        hermes.hang = true
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let store = CustomAgents(url: nil, journal: Journal(url: nil))
        let kai = try store.create(name: "Kai", instructions: "Kai knows things. More.").get()
        let mia = try store.create(name: "Mia", instructions: "Mia knows things. More.").get()
        let leo = try store.create(name: "Leo", instructions: "Leo knows things. More.").get()
        let groups = AgentGroups(url: nil, journal: Journal(url: nil), agents: store)
        let group = try groups.create(name: "Trip", members: [kai.id, mia.id], discuss: false, summary: false).get()
        let server = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), hooks: ClientHooks(link: { link }), journal: Journal(url: nil), agents: store, groups: groups)
        let cancelled = Record()
        store.cancel = { session in
            cancelled.add(session)
            cancelled.gate(session).signal()
        }
        store.converse = { session, _, _, _ in
            return cancelled.gate(session).wait(timeout: .now() + 10) == .success ? .failure(HarnessFailure("stopped")) : .success("never stopped")
        }
        let finished = expectation(description: "stream")
        DispatchQueue.global().async {
            _ = groupsRequest(server, "POST", "/v1/groups/message", ["chat": "777", "group": group.id, "text": "go"])
            finished.fulfill()
        }
        let member = kai.memberKey(in: "777")
        XCTAssertTrue(waitFor { link.isRunning(chat: member) })
        let handler = TaskToolHandler(tasks: nil, automations: nil, agents: store, account: { _ in nil }, callingSession: { _ in member })
        let asked = expectation(description: "ask")
        DispatchQueue.global().async {
            _ = self.call(handler, "ask_agent", ["agent": "Leo", "message": "What about trains?"])
            asked.fulfill()
        }
        XCTAssertTrue(waitFor { store.stopAsks(by: "nobody") == 0 && cancelled.all.isEmpty })
        Thread.sleep(forTimeInterval: 0.2)
        let stopped = groupsRequest(server, "POST", "/v1/groups/cancel", ["chat": "777", "group": group.id])
        XCTAssertGreaterThanOrEqual(stopped.json["stopped"] as? Int ?? 0, 1, stopped.body)
        wait(for: [asked, finished], timeout: 10)
        XCTAssertEqual(cancelled.all, [leo.chatKey])
    }
}
