import XCTest
@testable import HarnessCore

final class AgentExchangeTests: XCTestCase {
    private final class Inbox {
        private let lock = NSLock()
        private var items: [[String: Any]] = []
        var accepts = true

        func deliver(_ params: [String: Any]) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard accepts else {
                return false
            }
            items.append(params)
            return true
        }

        var messages: [[String: Any]] {
            lock.lock()
            defer { lock.unlock() }
            return items
        }
    }

    private final class Exchanges {
        private let lock = NSLock()
        private var items: [AgentExchange] = []

        func add(_ exchange: AgentExchange) {
            lock.lock()
            items.append(exchange)
            lock.unlock()
        }

        var all: [AgentExchange] {
            lock.lock()
            defer { lock.unlock() }
            return items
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

    private func outbox(features: Set<String> = [], connected: Bool = true) -> (tasks: BackgroundTasks, inbox: Inbox) {
        let inbox = Inbox()
        let tasks = BackgroundTasks(journal: Journal(url: nil), link: { nil }, isAppConnected: { connected }, deliver: inbox.deliver)
        tasks.appFeatures = { features }
        tasks.deliveryPause = 0.02
        return (tasks, inbox)
    }

    func testAnAskIsAnnouncedBeforeAndAfterTheAgentAnswers() throws {
        let (agents, researcher, writer) = try team()
        let exchanges = Exchanges()
        var stagesWhenAsked: [AgentExchange.Stage] = []
        agents.onExchange = { exchanges.add($0) }
        agents.converse = { _, _, _, _ in
            stagesWhenAsked = exchanges.all.map(\.stage)
            return .success("About 120 EUR a night.")
        }
        let handler = TaskToolHandler(tasks: nil, automations: nil, agents: agents, account: { _ in nil }, callingSession: { _ in writer.chatKey })
        let reply = call(handler, "ask_agent", ["agent": "Researcher", "message": "  What does Hotel Lisboa cost?  "])
        XCTAssertEqual((reply.body["result"] as? [String: Any])?["reply"] as? String, "About 120 EUR a night.")
        XCTAssertEqual(stagesWhenAsked, [.asked], "the question is shown while the agent is still working")
        XCTAssertEqual(exchanges.all.map(\.stage), [.asked, .answered("About 120 EUR a night.")])
        XCTAssertTrue(exchanges.all.allSatisfy { $0.agent.id == researcher.id && $0.sender?.id == writer.id })
        XCTAssertEqual(exchanges.all.first?.message, "What does Hotel Lisboa cost?")
        XCTAssertEqual(exchanges.all.first?.callerChat, writer.chatKey)
    }

    func testTheMainAssistantIsTheSenderWhenNoAgentAsks() throws {
        let (agents, _, _) = try team()
        let exchanges = Exchanges()
        agents.onExchange = { exchanges.add($0) }
        agents.converse = { _, _, _, _ in .success("ok") }
        let handler = TaskToolHandler(tasks: nil, automations: nil, agents: agents, account: { _ in nil }, callingSession: { _ in "42-7" })
        _ = call(handler, "ask_agent", ["agent": "Researcher", "message": "facts?"])
        XCTAssertNil(exchanges.all.first?.sender)
        XCTAssertEqual(exchanges.all.first?.callerChat, "42-7")
        XCTAssertEqual(AgentSender(exchanges.all.first?.sender), .assistant)
    }

    func testAFailedAskSaysSoAndARefusedOneIsNeverAnnounced() throws {
        let (agents, _, writer) = try team()
        let exchanges = Exchanges()
        agents.onExchange = { exchanges.add($0) }
        agents.converse = { _, _, _, _ in .failure(HarnessFailure("the agent isn't running")) }
        let handler = TaskToolHandler(tasks: nil, automations: nil, agents: agents, account: { _ in nil }, callingSession: { _ in writer.chatKey })
        XCTAssertNotNil(call(handler, "ask_agent", ["agent": "Researcher", "message": "facts?"]).body["error"])
        XCTAssertEqual(exchanges.all.map(\.stage), [.asked, .failed("the agent isn't running")])
        XCTAssertNotNil(call(handler, "ask_agent", ["agent": "Writer", "message": "me?"]).body["error"])
        XCTAssertNotNil(call(handler, "ask_agent", ["agent": "Researcher", "message": "   "]).body["error"])
        XCTAssertEqual(exchanges.all.count, 2, "an agent asking itself and an empty question show nothing")
    }

    func testEvaluationAgentsNeverShowTheirExchanges() throws {
        let agents = CustomAgents(url: nil, journal: Journal(url: nil))
        let chat = EvalChats.chat(run: 3, index: 1)
        _ = try agents.create(name: "Eval Pricer", instructions: "Prices.", scratchFor: chat).get()
        let exchanges = Exchanges()
        agents.onExchange = { exchanges.add($0) }
        agents.converse = { _, _, _, _ in .success("20 EUR") }
        let handler = TaskToolHandler(tasks: nil, automations: nil, agents: agents, account: { _ in nil }, callingSession: { _ in chat })
        XCTAssertEqual((call(handler, "ask_agent", ["agent": "Eval Pricer", "message": "price?"]).body["result"] as? [String: Any])?["reply"] as? String, "20 EUR")
        XCTAssertTrue(exchanges.all.isEmpty)
    }

    func testAskAgentsAnnouncesEveryQuestion() throws {
        let (agents, researcher, writer) = try team()
        let exchanges = Exchanges()
        agents.onExchange = { exchanges.add($0) }
        agents.converse = { chat, _, _, _ in .success("answer in \(chat)") }
        let handler = TaskToolHandler(tasks: nil, automations: nil, agents: agents, account: { _ in nil }, callingSession: { _ in "42" })
        _ = call(handler, "ask_agents", ["questions": [["agent": "Researcher", "message": "a"], ["agent": "Writer", "message": "b"]]])
        XCTAssertEqual(exchanges.all.count, 4)
        for agent in [researcher, writer] {
            XCTAssertEqual(exchanges.all.filter { $0.agent.id == agent.id }.map(\.stage), [.asked, .answered("answer in \(agent.chatKey)")])
        }
    }

    func testTelegramGetsTheQuestionWithItsSenderAndTheAnswerForTheAgentsChat() throws {
        let (agents, researcher, writer) = try team()
        agents.noteConversation("42-3", for: researcher.id)
        let bound = try XCTUnwrap(agents.find("Researcher"))
        let (tasks, inbox) = outbox(features: [ActionBroker.agentMessagesFeature])
        tasks.post(exchange: AgentExchange(agent: bound, sender: writer, callerChat: "42-9", message: "What does it cost?", stage: .asked))
        tasks.post(exchange: AgentExchange(agent: bound, sender: writer, callerChat: "42-9", message: "What does it cost?", stage: .answered("120 EUR")))
        XCTAssertTrue(waitFor { inbox.messages.count == 2 })
        let question = inbox.messages[0]
        XCTAssertEqual(question["chat"] as? String, "42-3")
        XCTAssertEqual(question["text"] as? String, "What does it cost?")
        XCTAssertEqual(question["agent"] as? Int, researcher.id)
        XCTAssertEqual(question["agent_name"] as? String, "Researcher")
        let from = try XCTUnwrap(question["from"] as? [String: Any])
        XCTAssertEqual(from["agent"] as? Int, writer.id)
        XCTAssertEqual(from["name"] as? String, "Writer")
        XCTAssertEqual(from["emoji"] as? String, writer.shownAvatar.emoji)
        XCTAssertEqual(inbox.messages[1]["text"] as? String, "120 EUR")
        XCTAssertEqual(inbox.messages[1]["agent"] as? Int, researcher.id)
        XCTAssertNil(inbox.messages[1]["from"])
    }

    func testAnOlderTelegramIsNotSentAgentsMessagesItWouldShowAsTheAssistants() throws {
        let (agents, researcher, writer) = try team()
        agents.noteConversation("42-3", for: researcher.id)
        let bound = try XCTUnwrap(agents.find("Researcher"))
        let (tasks, inbox) = outbox()
        tasks.post(exchange: AgentExchange(agent: bound, sender: writer, callerChat: "42-9", message: "What does it cost?", stage: .asked))
        tasks.post(exchange: AgentExchange(agent: bound, sender: writer, callerChat: "42-9", message: "What does it cost?", stage: .answered("120 EUR")))
        tasks.post(chat: "42-9", text: "a report for the user")
        XCTAssertTrue(waitFor { inbox.messages.count == 1 && !tasks.hasPendingDeliveries })
        XCTAssertEqual(inbox.messages[0]["text"] as? String, "a report for the user")
        XCTAssertEqual(inbox.messages[0].keys.sorted(), ["chat", "text"])
    }

    func testAnAgentWhoseChatWasNeverOpenedGetsOneInTheAskersAccount() throws {
        let (_, researcher, _) = try team()
        let (tasks, inbox) = outbox(features: [ActionBroker.agentMessagesFeature])
        tasks.post(exchange: AgentExchange(agent: researcher, sender: nil, callerChat: "42-9", message: "facts?", stage: .asked))
        XCTAssertTrue(waitFor { inbox.messages.count == 1 })
        XCTAssertEqual(inbox.messages[0]["chat"] as? String, "42", "only the account is known")
        XCTAssertEqual(inbox.messages[0]["agent"] as? Int, researcher.id)
        XCTAssertEqual((inbox.messages[0]["from"] as? [String: Any])?["name"] as? String, "Assistant")

        let nowhere = outbox(features: [ActionBroker.agentMessagesFeature])
        nowhere.tasks.post(exchange: AgentExchange(agent: researcher, sender: nil, callerChat: nil, message: "facts?", stage: .asked))
        nowhere.tasks.post(exchange: AgentExchange(agent: researcher, sender: nil, callerChat: "automation-3", message: "facts?", stage: .asked))
        nowhere.tasks.post(exchange: AgentExchange(agent: researcher, sender: nil, callerChat: EvalChats.chat(run: 1, index: 1), message: "facts?", stage: .asked))
        XCTAssertFalse(nowhere.tasks.hasPendingDeliveries)
        XCTAssertTrue(nowhere.inbox.messages.isEmpty)
    }

    func testASilentAnswerShowsNothingAndAFailureIsShort() throws {
        let (agents, researcher, _) = try team()
        agents.noteConversation("42-3", for: researcher.id)
        let bound = try XCTUnwrap(agents.find("Researcher"))
        let (tasks, inbox) = outbox(features: [ActionBroker.agentMessagesFeature])
        tasks.post(exchange: AgentExchange(agent: bound, sender: nil, callerChat: "42", message: "q", stage: .answered("  \n")))
        tasks.post(exchange: AgentExchange(agent: bound, sender: nil, callerChat: "42", message: "q", stage: .failed(String(repeating: "x", count: 900))))
        tasks.post(exchange: AgentExchange(agent: bound, sender: nil, callerChat: "42", message: String(repeating: "y", count: BackgroundTasks.exchangeTextLimit + 50), stage: .asked))
        XCTAssertTrue(waitFor { inbox.messages.count == 2 })
        let failure = try XCTUnwrap(inbox.messages[0]["text"] as? String)
        XCTAssertTrue(failure.hasPrefix("⚠️ Couldn't answer: xxx"))
        XCTAssertLessThan(failure.count, 340)
        XCTAssertEqual((inbox.messages[1]["text"] as? String)?.count, BackgroundTasks.exchangeTextLimit + 1)
    }

    func testAgentsTalkingWhileTelegramIsClosedCannotFillTheOutbox() throws {
        let (agents, researcher, writer) = try team()
        agents.noteConversation("42-3", for: researcher.id)
        let bound = try XCTUnwrap(agents.find("Researcher"))
        let inbox = Inbox()
        var connected = false
        let tasks = BackgroundTasks(journal: Journal(url: nil), link: { nil }, isAppConnected: { connected }, deliver: inbox.deliver)
        tasks.appFeatures = { [ActionBroker.agentMessagesFeature] }
        tasks.deliveryPause = 0.02
        for index in 0 ..< BackgroundTasks.exchangeBacklogLimit + 25 {
            tasks.post(exchange: AgentExchange(agent: bound, sender: writer, callerChat: "42", message: "question \(index)", stage: .asked))
        }
        tasks.post(chat: "42", text: "a report the user is waiting for")
        connected = true
        XCTAssertTrue(waitFor { !tasks.hasPendingDeliveries })
        XCTAssertEqual(inbox.messages.count, BackgroundTasks.exchangeBacklogLimit + 1)
        XCTAssertEqual(inbox.messages.last?["text"] as? String, "a report the user is waiting for")
    }

    func testAnAskerNobodyCanNameShowsNoCaption() throws {
        let (agents, _, _) = try team()
        let exchanges = Exchanges()
        agents.onExchange = { exchanges.add($0) }
        agents.converse = { _, _, _, _ in .success("ok") }
        let unknown = TaskToolHandler(tasks: nil, automations: nil, agents: agents, account: { _ in nil }, callingSession: { _ in nil })
        XCTAssertNotNil(call(unknown, "ask_agent", ["agent": "Researcher", "message": "facts?"]).body["result"])
        XCTAssertTrue(exchanges.all.isEmpty, "the caption would name the wrong sender")
        XCTAssertNotNil(call(unknown, "ask_agent", ["agent": "Researcher", "message": "facts?", "from": "Writer"]).body["result"])
        XCTAssertTrue(exchanges.all.isEmpty, "a name that came with the call is not proof of who asked")
    }

    func testAQuestionFromACallerThatCannotBeToldApartIsNotPassedOn() throws {
        let (agents, _, _) = try team()
        let exchanges = Exchanges()
        agents.onExchange = { exchanges.add($0) }
        let lock = NSLock()
        var asked = 0
        agents.converse = { _, _, _, _ in
            lock.lock()
            asked += 1
            lock.unlock()
            return .success("ok")
        }
        let handler = TaskToolHandler(tasks: nil, automations: nil, agents: agents, account: { _ in nil }, calling: { _ in ActiveCaller(ambiguous: true) })
        XCTAssertEqual(call(handler, "ask_agent", ["agent": "Researcher", "message": "facts?"]).body["error"] as? String, BackgroundTasks.ambiguousCaller, "the question may be a stopped hook run's, and it would reach the agent as the main assistant's own")
        XCTAssertEqual(call(handler, "ask_agents", ["questions": [["agent": "Researcher", "message": "facts?"], ["agent": "Writer", "message": "words?"]]]).body["error"] as? String, BackgroundTasks.ambiguousCaller)
        XCTAssertEqual(asked, 0)
        XCTAssertTrue(exchanges.all.isEmpty)
        let unknown = TaskToolHandler(tasks: nil, automations: nil, agents: agents, account: { _ in nil }, calling: { _ in ActiveCaller() })
        XCTAssertNotNil(call(unknown, "ask_agent", ["agent": "Researcher", "message": "facts?"]).body["result"], "a caller nobody knows, with nobody else who could be calling, is still answered")
        XCTAssertEqual(asked, 1)
    }

    func testANameThatCameWithTheCallNeverBecomesTheVisibleSender() throws {
        let (agents, _, writer) = try team()
        let exchanges = Exchanges()
        agents.onExchange = { exchanges.add($0) }
        agents.converse = { _, _, _, _ in .success("ok") }
        let main = TaskToolHandler(tasks: nil, automations: nil, agents: agents, account: { _ in nil }, callingSession: { _ in "42-7" })
        XCTAssertNotNil(call(main, "ask_agent", ["agent": "Researcher", "message": "facts?", "from": "Writer"]).body["result"])
        XCTAssertEqual(exchanges.all.map(\.sender?.name), [nil, nil], "the main chat asked, whatever name the call carried")
        XCTAssertEqual(exchanges.all.map(\.callerChat), ["42-7", "42-7"])
        let own = TaskToolHandler(tasks: nil, automations: nil, agents: agents, account: { _ in nil }, callingSession: { _ in writer.chatKey })
        XCTAssertNotNil(call(own, "ask_agent", ["agent": "Researcher", "message": "facts?", "from": "Somebody Else"]).body["result"])
        XCTAssertEqual(exchanges.all.suffix(2).map(\.sender?.name), ["Writer", "Writer"], "the chat the call came from says who asked")
    }

    func testAQuestionFromADelegatedJobIsShownForTheChatTheJobReportsTo() throws {
        let hermes = FakeHermes()
        hermes.hang = true
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let (agents, researcher, _) = try team()
        let exchanges = Exchanges()
        agents.onExchange = { exchanges.add($0) }
        agents.converse = { _, _, _, _ in .success("worded") }
        let tasks = BackgroundTasks(journal: Journal(url: nil), link: { link }, isAppConnected: { true }) { _ in true }
        let job = try tasks.start(title: "Research", prompt: "Find three hotels.", chat: "42", delegation: BackgroundTasks.Delegation(agent: researcher, caller: BackgroundTasks.mainAssistant, wake: false)).get()
        let runKey = BackgroundTasks.runKey(job)
        XCTAssertTrue(waitFor { link.isRunning(chat: runKey) })
        let handler = TaskToolHandler(tasks: tasks, automations: nil, agents: agents, account: { _ in nil }, callingSession: { _ in runKey })
        XCTAssertNotNil(call(handler, "ask_agent", ["agent": "Writer", "message": "Word it."]).body["result"])
        XCTAssertEqual(exchanges.all.map(\.callerChat), ["42", "42"], "a job's own key is not a chat Telegram can show anything in")
        XCTAssertEqual(exchanges.all.map(\.sender?.name), ["Researcher", "Researcher"])
        _ = try? tasks.stop(id: job.id).get()
    }

    func testAnExchangeTelegramRefusesIsNotOfferedAgain() throws {
        let (agents, researcher, writer) = try team()
        agents.noteConversation("42-3", for: researcher.id)
        let bound = try XCTUnwrap(agents.find("Researcher"))
        let offered = Inbox()
        let tasks = BackgroundTasks(journal: Journal(url: nil), link: { nil }, isAppConnected: { true }, deliver: { params in
            _ = offered.deliver(params)
            return false
        })
        tasks.appFeatures = { [ActionBroker.agentMessagesFeature] }
        tasks.deliveryPause = 0.02
        tasks.post(exchange: AgentExchange(agent: bound, sender: writer, callerChat: "42", message: "price?", stage: .asked))
        XCTAssertTrue(waitFor { !tasks.hasPendingDeliveries })
        XCTAssertEqual(offered.messages.count, 1, "a caption nobody waits for doesn't hold the reports behind it for twelve tries")
    }

    func testAnExchangeIsKeptWhenTelegramLeavesBeforeItSaysWhatItUnderstands() throws {
        let (agents, researcher, writer) = try team()
        agents.noteConversation("42-3", for: researcher.id)
        let bound = try XCTUnwrap(agents.find("Researcher"))
        let inbox = Inbox()
        let state = NSLock()
        var online = false
        var checks = 0
        let tasks = BackgroundTasks(journal: Journal(url: nil), link: { nil }, isAppConnected: {
            state.lock()
            defer { state.unlock() }
            checks += 1
            return online || checks == 1
        }, deliver: inbox.deliver)
        tasks.appFeatures = {
            state.lock()
            defer { state.unlock() }
            return online ? [ActionBroker.agentMessagesFeature] : []
        }
        tasks.deliveryPause = 0.02
        tasks.post(exchange: AgentExchange(agent: bound, sender: writer, callerChat: "42", message: "price?", stage: .asked))
        XCTAssertTrue(waitFor {
            state.lock()
            defer { state.unlock() }
            return checks >= 4
        })
        XCTAssertTrue(tasks.hasPendingDeliveries, "a Telegram that just disconnected lists no features; that is not an old Telegram")
        state.lock()
        online = true
        state.unlock()
        XCTAssertTrue(waitFor { inbox.messages.count == 1 })
        XCTAssertEqual(inbox.messages.first?["text"] as? String, "price?")
    }

    func testAnExchangeIsNotCountedAsRefusedWhenItWasNeverOffered() throws {
        let (agents, researcher, writer) = try team()
        agents.noteConversation("42-3", for: researcher.id)
        let bound = try XCTUnwrap(agents.find("Researcher"))
        let inbox = Inbox()
        let state = NSLock()
        var checks = 0
        let tasks = BackgroundTasks(journal: Journal(url: nil), link: { nil }, isAppConnected: {
            state.lock()
            defer { state.unlock() }
            checks += 1
            return checks > 1
        }, deliver: inbox.deliver)
        tasks.appFeatures = { [ActionBroker.agentMessagesFeature] }
        tasks.deliveryPause = 0.02
        tasks.post(exchange: AgentExchange(agent: bound, sender: writer, callerChat: "42", message: "price?", stage: .asked))
        XCTAssertTrue(waitFor(3) { inbox.messages.count == 1 }, "Telegram came back between the two looks; the message it was never shown is still owed")
        XCTAssertEqual(inbox.messages.first?["text"] as? String, "price?")
    }

    func testAnExchangeWaitingForTelegramSurvivesARestartWithItsSender() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tasks-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let (agents, researcher, writer) = try team()
        agents.noteConversation("42-3", for: researcher.id)
        let bound = try XCTUnwrap(agents.find("Researcher"))
        let offline = BackgroundTasks(url: url, journal: Journal(url: nil), link: { nil }, isAppConnected: { false }, deliver: { _ in false })
        offline.deliveryPause = 0.02
        offline.post(exchange: AgentExchange(agent: bound, sender: writer, callerChat: "42", message: "price?", stage: .asked))
        offline.post(chat: "42", text: "an ordinary report")
        XCTAssertTrue(offline.hasPendingDeliveries)

        let inbox = Inbox()
        let restarted = BackgroundTasks(url: url, journal: Journal(url: nil), link: { nil }, isAppConnected: { true }, deliver: inbox.deliver)
        restarted.appFeatures = { [ActionBroker.agentMessagesFeature] }
        restarted.deliveryPause = 0.02
        restarted.post(chat: "42", text: "after the restart")
        XCTAssertTrue(waitFor { inbox.messages.count == 3 })
        XCTAssertEqual((inbox.messages[0]["from"] as? [String: Any])?["name"] as? String, "Writer")
        XCTAssertEqual(inbox.messages[0]["agent"] as? Int, researcher.id)
        XCTAssertEqual(inbox.messages.map { $0["text"] as? String }, ["price?", "an ordinary report", "after the restart"])
    }

    func testAWaitingExchangeIsSavedWhereABuildThatCantShowItWontReadIt() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tasks-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let (agents, researcher, writer) = try team()
        agents.noteConversation("42-3", for: researcher.id)
        let bound = try XCTUnwrap(agents.find("Researcher"))
        let offline = BackgroundTasks(url: url, journal: Journal(url: nil), link: { nil }, isAppConnected: { false }, deliver: { _ in false })
        offline.deliveryPause = 0.02
        offline.post(chat: "42", text: "first report")
        offline.post(exchange: AgentExchange(agent: bound, sender: writer, callerChat: "42", message: "price?", stage: .asked))
        offline.post(exchange: AgentExchange(agent: bound, sender: writer, callerChat: "42", message: "price?", stage: .answered("120 EUR")))
        offline.post(chat: "42", text: "second report")
        let saved = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let plain = saved["outbox"] as? [[String: Any]] ?? []
        XCTAssertEqual(plain.map { $0["text"] as? String }, ["first report", "second report"], "an older build delivers everything under outbox as the assistant's own words")
        XCTAssertTrue(plain.allSatisfy { $0["agent"] == nil })
        XCTAssertEqual((saved["exchanges"] as? [[String: Any]] ?? []).map { $0["text"] as? String }, ["price?", "120 EUR"])

        let inbox = Inbox()
        let restarted = BackgroundTasks(url: url, journal: Journal(url: nil), link: { nil }, isAppConnected: { true }, deliver: inbox.deliver)
        restarted.appFeatures = { [ActionBroker.agentMessagesFeature] }
        restarted.deliveryPause = 0.02
        restarted.post(chat: "42", text: "after the restart")
        XCTAssertTrue(waitFor { inbox.messages.count == 5 })
        XCTAssertEqual(inbox.messages.map { $0["text"] as? String }, ["first report", "price?", "120 EUR", "second report", "after the restart"], "they come back in the order they were written")
        XCTAssertTrue(inbox.messages.allSatisfy { $0["after"] == nil })
    }

    func testAnOutboxSavedByAnOlderBuildStillLoads() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tasks-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try JSONSerialization.data(withJSONObject: ["tasks": [], "outbox": [["chat": "42", "text": "an undelivered report"]], "nextId": 4]).write(to: url)
        let inbox = Inbox()
        let tasks = BackgroundTasks(url: url, journal: Journal(url: nil), link: { nil }, isAppConnected: { true }, deliver: inbox.deliver)
        tasks.deliveryPause = 0.02
        tasks.post(chat: "42", text: "next")
        XCTAssertTrue(waitFor { inbox.messages.count == 2 })
        XCTAssertEqual(inbox.messages[0]["text"] as? String, "an undelivered report")
        XCTAssertEqual(inbox.messages[0].keys.sorted(), ["chat", "text"])
    }

    func testADelegatedJobShowsItsBriefAndItsReportInTheAgentsChat() throws {
        let hermes = FakeHermes()
        hermes.answer = { text, _ in text.hasPrefix("[") ? "NO_REPLY" : "Three hotels found." }
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let tasks = BackgroundTasks(journal: Journal(url: nil), link: { link }, isAppConnected: { true }, deliver: { _ in true })
        tasks.review = { _, _ in nil }
        let (agents, researcher, writer) = try team()
        let exchanges = Exchanges()
        agents.onExchange = { exchanges.add($0) }
        tasks.onDelegationEnded = { task in
            guard let id = task.agent, let agent = agents.find(NSNumber(value: id)) else { return }
            agents.announce(agent, sender: nil, callerChat: task.chat, message: task.prompt, task.status == .finished ? .answered(task.result ?? "") : .failed(task.result ?? ""))
        }
        _ = try link.message(chat: "42", text: "hi")
        let handler = TaskToolHandler(tasks: tasks, automations: nil, agents: agents, account: { _ in nil }, callingSession: { _ in writer.chatKey })
        let reply = call(handler, "delegate_to_agent", ["agent": "Researcher", "task": "Find 3 hotels in Lisbon under 150 EUR", "wake": false])
        XCTAssertNotNil(reply.body["result"], "\(reply.body)")
        XCTAssertEqual(exchanges.all.first?.stage, .asked)
        XCTAssertEqual(exchanges.all.first?.sender?.id, writer.id)
        XCTAssertEqual(exchanges.all.first?.message, "Find 3 hotels in Lisbon under 150 EUR")
        XCTAssertTrue(waitFor { exchanges.all.count == 2 })
        XCTAssertEqual(exchanges.all.last?.stage, .answered("Three hotels found."))
        XCTAssertEqual(exchanges.all.last?.agent.id, researcher.id)
    }

    func testAStoppedDelegatedJobSaysSoInTheAgentsChat() throws {
        let hermes = FakeHermes()
        hermes.hang = true
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let tasks = BackgroundTasks(journal: Journal(url: nil), link: { link }, isAppConnected: { true }, deliver: { _ in true })
        let (_, researcher, _) = try team()
        var ended: [BackgroundTask] = []
        tasks.onDelegationEnded = { ended.append($0) }
        guard case let .success(task) = tasks.start(title: "Hotels", prompt: "find hotels", chat: "42", delegation: .init(agent: researcher, caller: "The user's main assistant", wake: false)) else {
            return XCTFail("the delegation should start")
        }
        _ = tasks.stop(id: task.id)
        XCTAssertEqual(ended.map(\.status), [.stopped])
        XCTAssertEqual(ended.first?.result, "Stopped by the user.")
    }

    func testTheAskedAgentsStepsBecomeTheCallersProgressLine() throws {
        XCTAssertEqual(AgentAskProgress.line(["type": "tool", "id": "c1", "status": "running", "tool": "mcp__telegram__read_messages", "label": "Reading Work", "emoji": "💬"]), "💬 Reading Work")
        XCTAssertEqual(AgentAskProgress.line(["type": "tool", "id": "c1", "status": "running", "tool": "mcp__web__web_search"]), "web search")
        XCTAssertNil(AgentAskProgress.line(["type": "tool", "id": "c1", "status": "completed", "tool": "mcp__web__web_search"]))
        XCTAssertEqual(AgentAskProgress.line(["type": "status", "text": " Thinking "]), "Thinking")
        XCTAssertEqual(AgentAskProgress.line(["type": "tool_progress", "id": "c1", "text": "page 2 of 3"]), "page 2 of 3")
        XCTAssertNil(AgentAskProgress.line(["type": "tool_io", "id": "c1", "output": "secret"]), "tool output never reaches the caller's chat")
        XCTAssertEqual(AgentAskProgress.title(String(repeating: "n", count: 60)).count, "Asking ".count + 30)

        let previous = ToolProgress.sink
        defer { ToolProgress.sink = previous }
        let lock = NSLock()
        var updates: [(tools: Set<String>, update: ToolProgressUpdate)] = []
        ToolProgress.sink = { tools, update in
            lock.lock()
            updates.append((tools, update))
            lock.unlock()
        }
        let (agents, _, _) = try team()
        agents.converse = { _, _, _, onProgress in
            onProgress?(["type": "tool", "id": "c1", "status": "running", "tool": "mcp__web__web_search", "label": "hotel prices"])
            onProgress?(["type": "tool", "id": "c1", "status": "completed", "tool": "mcp__web__web_search"])
            return .success("120 EUR")
        }
        let handler = TaskToolHandler(tasks: nil, automations: nil, agents: agents, account: { _ in nil }, callingSession: { _ in "42" })
        _ = call(handler, "ask_agent", ["agent": "Researcher", "message": "price?"])
        lock.lock()
        let single = updates
        updates = []
        lock.unlock()
        XCTAssertEqual(single.map(\.update.title), ["Asking Researcher", "Asking Researcher"])
        XCTAssertEqual(single.map(\.update.text), ["", "hotel prices"])
        XCTAssertTrue(single.allSatisfy { $0.tools == ["ask_agent"] })

        _ = call(handler, "ask_agents", ["questions": [["agent": "Researcher", "message": "a"], ["agent": "Writer", "message": "b"]]])
        lock.lock()
        let many = updates
        lock.unlock()
        XCTAssertTrue(many.allSatisfy { $0.tools == ["ask_agents"] && $0.update.title == "Asking 2 agents" })
        XCTAssertEqual(Set(many.map(\.update.text).filter { !$0.isEmpty }), ["Researcher: hotel prices", "Writer: hotel prices"])
    }

    func testTelegramSaysWhatItUnderstandsWithEveryPoll() {
        XCTAssertEqual(ActionBroker.features(query: "wait=20&features=agent_messages,other"), ["agent_messages", "other"])
        XCTAssertEqual(ActionBroker.features(query: "wait=20"), [])
        XCTAssertEqual(ActionBroker.features(query: nil), [])
        XCTAssertEqual(ActionBroker.features(query: "features=,%20,a"), ["a"])
        XCTAssertEqual(ActionBroker.features(query: "features=" + String(repeating: "x", count: 41)), [])

        let broker = ActionBroker(journal: Journal(url: nil), connectionGrace: 0.3, reconnectWait: 0)
        XCTAssertEqual(broker.appFeatures, [])
        XCTAssertNil(broker.next(wait: 0, features: [ActionBroker.agentMessagesFeature]))
        XCTAssertEqual(broker.appFeatures, [ActionBroker.agentMessagesFeature])
        XCTAssertNil(broker.next(wait: 0))
        XCTAssertEqual(broker.appFeatures, [], "an older Telegram taking over the socket doesn't inherit the features")
        XCTAssertNil(broker.next(wait: 0, features: [ActionBroker.agentMessagesFeature]))
        Thread.sleep(forTimeInterval: 0.4)
        XCTAssertEqual(broker.appFeatures, [], "nothing is assumed about a Telegram that went away")
    }
}
