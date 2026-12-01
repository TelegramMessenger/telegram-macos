import XCTest
@testable import HarnessCore

final class ToolAttributionTests: XCTestCase {
    private final class ScopeProbe: ToolHandler {
        var scopes: [Int?] = []
        var nested: Int?

        func call(_ tool: String, body: Data) -> ToolReply {
            scopes.append(ToolCallScope.current?.id)
            return .ok(["done": true])
        }
    }

    private func waitFor(_ timeout: TimeInterval = 5, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() {
                return true
            }
            Thread.sleep(forTimeInterval: 0.02)
        }
        return condition()
    }

    private func grace(_ seconds: TimeInterval) {
        let usual = AgentLink.abruptEndGrace
        AgentLink.abruptEndGrace = seconds
        addTeardownBlock {
            AgentLink.abruptEndGrace = usual
        }
    }

    private func twoChats() -> (link: AgentLink, hermes: FakeHermes) {
        let (link, hermes) = oneChat()
        begin(link, "990006", "a quick test")
        return (link, hermes)
    }

    private func oneChat() -> (link: AgentLink, hermes: FakeHermes) {
        let hermes = FakeHermes()
        hermes.hang = true
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        begin(link, "42", "ask the researcher")
        return (link, hermes)
    }

    private func begin(_ link: AgentLink, _ chat: String, _ text: String) {
        Thread.detachNewThread { _ = try? link.message(chat: chat, text: text, onDelta: { _ in }) }
        XCTAssertTrue(waitFor { link.isRunning(chat: chat) })
        addTeardownBlock {
            _ = link.cancel(chat: chat)
        }
    }

    private func step(_ id: String, _ tool: String, label: String? = nil) -> [String: Any] {
        var progress: [String: Any] = ["type": "tool", "id": id, "tool": tool, "status": "running"]
        progress["label"] = label
        return progress
    }

    private func caller(_ link: AgentLink, _ tool: String, wait: TimeInterval = 0.5) -> String? {
        return link.activeCaller(tool: tool, wait: wait, resolve: { $0 }).session
    }

    private func candidates() -> [AgentLink.ActiveCandidate] {
        return [AgentLink.ActiveCandidate(key: "42", session: "42", chat: "42"), AgentLink.ActiveCandidate(key: "990006", session: "990006", chat: "990006")]
    }

    func testAFinishedCallNoLongerAttractsAnotherChatsCall() {
        let (link, _) = twoChats()
        link.noteProgress(["type": "tool", "id": "a", "tool": "mcp_tasks_ask_agent", "status": "running"], key: "42")
        XCTAssertEqual(caller(link, "ask_agent"), "42")
        link.noteProgress(["type": "tool", "id": "a", "status": "completed"], key: "42")
        XCTAssertFalse(link.openToolStarts("42").contains { $0.id == "a" })
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.08) {
            link.noteProgress(["type": "tool", "id": "b", "tool": "mcp_tasks_ask_agent", "status": "running"], key: "990006")
        }
        XCTAssertEqual(caller(link, "ask_agent"), "990006", "the chat that finished its call two steps ago is not the one calling now")
    }

    func testAnAskedAgentsCallIsNotTakenForItsAskersOpenCall() {
        let (link, _) = twoChats()
        link.noteProgress(["type": "tool", "id": "a", "tool": "mcp_tasks_ask_agent", "status": "running"], key: "42")
        var asker: String?
        var again: String?
        var asked: String?
        ToolCallScope.run {
            asker = caller(link, "ask_agent")
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.08) {
                link.noteProgress(["type": "tool", "id": "b", "tool": "mcp_tasks_ask_agent", "status": "running"], key: "990006")
            }
            ToolCallScope.run {
                asked = caller(link, "ask_agent")
            }
            again = caller(link, "ask_agent")
        }
        XCTAssertEqual(asker, "42")
        XCTAssertEqual(asked, "990006", "the asker's call is already being served, so a new call waits for its own chat's step instead")
        XCTAssertEqual(again, "42", "every lookup inside one tool request names the same chat, also after a newer call started elsewhere")
        XCTAssertEqual(link.openToolStarts("42").first { $0.id == "a" }?.claim != nil, true)
    }

    func testTwoCallsStartedTogetherInOneChatBothFindIt() {
        let (link, _) = twoChats()
        link.noteProgress(["type": "tool", "id": "z", "tool": "mcp_telegram_read_messages", "status": "running"], key: "990006")
        link.noteProgress(["type": "tool", "id": "x", "tool": "mcp_tasks_ask_agent", "status": "running"], key: "42")
        link.noteProgress(["type": "tool", "id": "y", "tool": "mcp_telegram_send_message", "status": "running"], key: "42")
        XCTAssertEqual(caller(link, "ask_agent", wait: 0.1), "42", "a chat's earlier call of the same step still counts after it started another")
        XCTAssertEqual(caller(link, "send_message", wait: 0.1), "42")
        XCTAssertEqual(caller(link, "read_messages", wait: 0.1), "990006")
        var first: String?
        var second: String?
        link.noteProgress(["type": "tool", "id": "w", "tool": "mcp_tasks_ask_agent", "status": "running"], key: "42")
        ToolCallScope.run { first = caller(link, "ask_agent", wait: 0.1) }
        ToolCallScope.run { second = caller(link, "ask_agent", wait: 0.1) }
        XCTAssertEqual([first, second], ["42", "42"], "two questions asked in one step are two requests, each with a step of its own")
        XCTAssertEqual(link.openToolStarts("42").filter { $0.claim != nil }.map(\.id).sorted(), ["w", "x"])
    }

    func testARepeatedStepKeepsItsPlaceAndAnEndWithoutAnIdChangesNothing() {
        let (link, _) = twoChats()
        link.noteProgress(["type": "tool", "id": "a", "tool": "tool_call", "status": "running"], key: "42")
        link.noteProgress(["type": "tool", "id": "a", "tool": "tool_call", "status": "running", "label": "send_widget"], key: "42")
        XCTAssertEqual(link.openToolStarts("42").filter { $0.id == "a" }.map(\.label), ["send_widget"])
        let before = link.openToolStarts("42").count
        link.noteProgress(["type": "tool", "status": "completed"], key: "42")
        link.noteProgress(["type": "status", "text": "Compressing"], key: "42")
        XCTAssertEqual(link.openToolStarts("42").count, before)
        for index in 0 ..< 60 {
            link.noteProgress(["type": "tool", "id": "n\(index)", "tool": "terminal", "status": "running"], key: "42")
        }
        XCTAssertEqual(link.openToolStarts("42").count, AgentLink.maximumToolStarts, "a chat whose ends never arrive can't grow the list without limit")
        link.noteProgress(["type": "tool", "id": "n59", "status": "failed"], key: "42")
        XCTAssertFalse(link.openToolStarts("42").contains { $0.id == "n59" })
    }

    func testAStepWhoseEndWasMissedStopsCountingOnceTheChatMovedOn() {
        let start = Date(timeIntervalSince1970: 1_000)
        func open(_ id: String, _ tool: String, _ offset: TimeInterval, claim: Int? = nil) -> AgentLink.ToolStart {
            return AgentLink.ToolStart(id: id, tool: tool, label: "", at: start.addingTimeInterval(offset), claim: claim)
        }
        let together = ["42": [open("a", "mcp_tasks_ask_agent", 0), open("c", "terminal", 1)]]
        XCTAssertEqual(AgentLink.rank(candidates(), starts: together, tool: "ask_agent", now: start.addingTimeInterval(2))?.candidate.key, "42")
        let movedOn = ["42": [open("a", "mcp_tasks_ask_agent", 0), open("c", "terminal", 30)]]
        XCTAssertNil(AgentLink.rank(candidates(), starts: movedOn, tool: "ask_agent", now: start.addingTimeInterval(31)), "the model only takes a new step after the last one's calls returned")
        let old = ["42": [open("a", "mcp_tasks_ask_agent", 0)]]
        XCTAssertNotNil(AgentLink.rank(candidates(), starts: old, tool: "ask_agent", now: start.addingTimeInterval(AgentLink.toolStartLifetime - 1)))
        XCTAssertNil(AgentLink.rank(candidates(), starts: old, tool: "ask_agent", now: start.addingTimeInterval(AgentLink.toolStartLifetime + 1)))
    }

    func testAnExactNameBeatsALabelAndALabelBeatsAnUnnamedCall() {
        let start = Date(timeIntervalSince1970: 1_000)
        func open(_ id: String, _ tool: String, _ label: String, _ offset: TimeInterval, claim: Int? = nil) -> AgentLink.ToolStart {
            return AgentLink.ToolStart(id: id, tool: tool, label: label, at: start.addingTimeInterval(offset), claim: claim)
        }
        let now = start.addingTimeInterval(1)
        XCTAssertEqual(AgentLink.rank(candidates(), starts: ["42": [open("a", "mcp_tasks_ask_agent", "", 0)], "990006": [open("b", "tool_call", "ask_agent", 0.5)]], tool: "ask_agent", now: now)?.candidate.key, "42")
        XCTAssertEqual(AgentLink.rank(candidates(), starts: ["42": [open("a", "tool_call", "", 0.5)], "990006": [open("b", "call_tool", "ask_agent", 0)]], tool: "ask_agent", now: now)?.candidate.key, "990006")
        let equal = ["42": [open("a", "mcp_tasks_ask_agent", "", 0)], "990006": [open("b", "mcp_tasks_ask_agent", "", 0.5)]]
        XCTAssertEqual(AgentLink.rank(candidates(), starts: equal, tool: "ask_agent", now: now)?.candidate.key, "42", "of two steps that just began, the call that arrives first belongs to the one that began first")
        XCTAssertEqual(AgentLink.rank(candidates(), starts: equal, tool: "ask_agent", now: start.addingTimeInterval(AgentLink.toolCallInFlight + 1))?.candidate.key, "990006", "of two steps open for a while the newer one is the likelier caller")
        let served = ["42": [open("a", "mcp_tasks_ask_agent", "", 0, claim: 7)], "990006": [open("b", "mcp_tasks_ask_agent", "", 0.5)]]
        XCTAssertEqual(AgentLink.rank(candidates(), starts: served, tool: "ask_agent", now: now)?.candidate.key, "990006", "a step whose call has not come yet goes before one that is being served")
        XCTAssertEqual(AgentLink.rank(candidates(), starts: equal, tool: "ask_agent", now: now)?.rank, 2)
        XCTAssertEqual(AgentLink.rank(candidates(), starts: ["42": [open("a", "tool_call", "", 0)]], tool: "ask_agent", now: now)?.rank, 0)
        XCTAssertNil(AgentLink.rank(candidates(), starts: ["42": [open("a", "terminal", "ask_agent", 0)]], tool: "ask_agent", now: now))
        let claimed = ["42": [open("a", "mcp_tasks_ask_agent", "", 0, claim: 7)], "990006": [open("b", "tool_call", "", 0)]]
        XCTAssertEqual(AgentLink.rank(candidates(), starts: claimed, tool: "ask_agent", scope: 8, now: now)?.candidate.key, "990006", "a step another request is serving is passed over")
        XCTAssertEqual(AgentLink.rank(candidates(), starts: claimed, tool: "ask_agent", scope: 7, now: now)?.candidate.key, "42")
        XCTAssertEqual(AgentLink.rank(candidates(), starts: claimed, tool: "ask_agent", now: now)?.candidate.key, "42", "a lookup outside a tool request sees every step, as before")
    }

    func testACallFromTheOnlyChatMarksItsStepSoALaterChatsCallIsNotTakenForIt() {
        let (link, _) = oneChat()
        link.noteProgress(step("a", "mcp_tasks_ask_agent"), key: "42")
        var asker: String?
        var asked: String?
        var serving: Int?
        ToolCallScope.run {
            serving = ToolCallScope.current?.id
            asker = caller(link, "ask_agent")
            begin(link, "990006", "the asked agent's turn")
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.08) {
                link.noteProgress(self.step("b", "mcp_tasks_ask_agent"), key: "990006")
            }
            ToolCallScope.run {
                asked = caller(link, "ask_agent")
            }
        }
        XCTAssertEqual(asker, "42")
        XCTAssertEqual(link.openToolStarts("42").first { $0.id == "a" }?.claim, serving, "the only chat's call takes its step like any other call")
        XCTAssertEqual(asked, "990006", "the asked agent's own question is not taken for the question that is waiting for it")
    }

    func testACallThatArrivesBeforeItsStepTakesTheStepWhenItComes() {
        let (link, _) = oneChat()
        var asked: String?
        var serving: Int?
        ToolCallScope.run {
            serving = ToolCallScope.current?.id
            XCTAssertEqual(caller(link, "ask_agent"), "42")
            XCTAssertEqual(link.awaitedClaimCount("42"), 1)
            XCTAssertEqual(caller(link, "ask_agent"), "42")
            XCTAssertEqual(link.awaitedClaimCount("42"), 1, "one request waits for one step")
            link.noteProgress(step("r", "mcp_telegram_read_messages"), key: "42")
            XCTAssertNil(link.openToolStarts("42").first { $0.id == "r" }?.claim, "a step of another tool is not the one this call waits for")
            link.noteProgress(step("a", "mcp_tasks_ask_agent"), key: "42")
            XCTAssertEqual(link.openToolStarts("42").first { $0.id == "a" }?.claim, serving)
            XCTAssertEqual(link.awaitedClaimCount("42"), 0)
            begin(link, "990006", "the asked agent's turn")
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.08) {
                link.noteProgress(self.step("b", "mcp_tasks_ask_agent"), key: "990006")
            }
            ToolCallScope.run {
                asked = caller(link, "ask_agent")
            }
        }
        XCTAssertEqual(asked, "990006")
    }

    func testAStepThatNeverComesIsForgottenWhenTheRequestEnds() {
        let (link, _) = oneChat()
        ToolCallScope.run {
            XCTAssertEqual(caller(link, "send_file"), "42")
            XCTAssertEqual(link.awaitedClaimCount("42"), 1)
        }
        XCTAssertEqual(link.awaitedClaimCount("42"), 0)
        link.noteProgress(step("c", "mcp_plugins_send_file"), key: "42")
        XCTAssertNil(link.openToolStarts("42").first?.claim, "a later step of the same tool belongs to a later request")
    }

    func testTwoChatsCallingTheSameToolTogetherEachGetTheirOwnCall() {
        let (link, _) = twoChats()
        link.noteProgress(step("a", "mcp_telegram_read_messages"), key: "42")
        link.noteProgress(step("b", "mcp_telegram_read_messages"), key: "990006")
        var first: String?
        var second: String?
        ToolCallScope.run { first = caller(link, "read_messages") }
        ToolCallScope.run { second = caller(link, "read_messages") }
        XCTAssertEqual([first, second], ["42", "990006"], "the calls are taken in the order their steps began, not both swapped")
    }

    func testAnUnnamedStepIsNotKeptByTheCallThatGuessedIt() {
        let (link, _) = twoChats()
        link.noteProgress(step("g", "tool_call"), key: "42")
        var first: String?
        var second: String?
        ToolCallScope.run { first = caller(link, "send_file", wait: 0.1) }
        ToolCallScope.run { second = caller(link, "send_file", wait: 0.1) }
        XCTAssertEqual([first, second], ["42", "42"], "a step that names no tool may stand for several calls")
        XCTAssertNil(link.openToolStarts("42").first?.claim)
        link.noteProgress(step("h", "tool_call", label: "send_widget"), key: "990006")
        var labelled: String?
        var other: String?
        ToolCallScope.run { labelled = caller(link, "send_widget", wait: 0.1) }
        ToolCallScope.run { other = caller(link, "send_widget", wait: 0.1) }
        XCTAssertEqual(labelled, "990006")
        XCTAssertEqual(other, "42", "a step that names the tool is one call, so the next call of it is somebody else's")
    }

    func testARequestNobodyCouldPlaceKeepsItsAnswerWhenAStepComesLater() {
        let (link, _) = twoChats()
        var answers: [String?] = []
        ToolCallScope.run {
            answers.append(caller(link, "send_file", wait: 0.1))
            link.noteProgress(step("a", "mcp_plugins_send_file"), key: "42")
            answers.append(caller(link, "send_file", wait: 0.1))
        }
        XCTAssertEqual(answers, ["990006", "990006"], "one request names one chat from start to end")
        XCTAssertNil(link.openToolStarts("42").first?.claim)
    }

    func testARequestKeepsItsChatAfterThatChatsTurnEnds() {
        let (link, _) = twoChats()
        link.noteProgress(step("a", "mcp_plugins_send_file"), key: "42")
        var answers: [String?] = []
        ToolCallScope.run {
            answers.append(caller(link, "send_file"))
            XCTAssertTrue(link.cancel(chat: "42"))
            XCTAssertTrue(waitFor { !link.isRunning(chat: "42") })
            answers.append(caller(link, "send_file"))
        }
        XCTAssertEqual(answers, ["42", "42"], "a call still being served when its turn was stopped is not handed to the chat that is left")
    }

    private func nobodyAnswering() -> AgentLink {
        let hermes = FakeHermes()
        hermes.hang = true
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        return link
    }

    func testACallOfAJobThatEndedMeanwhileIsNotGivenToTheChatThatIsLeft() {
        let link = nobodyAnswering()
        let job = "background-task-7-1700000000"
        begin(link, job, "a job")
        var answers: [ActiveCaller] = []
        ToolCallScope.run {
            answers.append(link.activeCaller(tool: "send_file", wait: 0.3, resolve: { $0 }))
            begin(link, "42", "hi")
            answers.append(link.activeCaller(tool: "send_file", wait: 0.3, resolve: { _ in nil }))
        }
        XCTAssertEqual(answers.first?.session, job)
        XCTAssertEqual(answers.last, ActiveCaller(), "the job is no longer running, and its call is not the other chat's")
    }

    func testACallThatCameWhenNobodyWasAnsweringIsNotGivenToAChatThatBeginsLater() {
        let link = nobodyAnswering()
        var answers: [ActiveCaller] = []
        ToolCallScope.run {
            answers.append(link.activeCaller(tool: "send_file", wait: 0.3, resolve: { $0 }))
            begin(link, "42", "hi")
            link.noteProgress(step("a", "mcp_plugins_send_file"), key: "42")
            answers.append(link.activeCaller(tool: "send_file", wait: 0.3, resolve: { $0 }))
        }
        XCTAssertEqual(answers.count, 2)
        XCTAssertEqual(answers.first, answers.last)
        let later = link.openToolStarts("42").first { $0.id == "a" }
        XCTAssertNotNil(later)
        XCTAssertNil(later?.claim, "the step of the chat that began later is left for its own call")
    }

    func testAStepAwaitedByACallOfAnEndedTurnIsLeftForTheNextTurn() {
        let (link, _) = oneChat()
        ToolCallScope.run {
            XCTAssertEqual(caller(link, "send_file"), "42")
            XCTAssertEqual(link.awaitedClaimCount("42"), 1)
            XCTAssertTrue(link.cancel(chat: "42"))
            XCTAssertTrue(waitFor { !link.isRunning(chat: "42") })
            XCTAssertEqual(link.awaitedClaimCount("42"), 0, "the turn the call waited on is over, so its step will never come")
            begin(link, "42", "again")
            link.noteProgress(step("n", "mcp_plugins_send_file"), key: "42")
            let next = link.openToolStarts("42").first { $0.id == "n" }
            XCTAssertNotNil(next)
            XCTAssertNil(next?.claim, "the new turn's step belongs to the new turn's call")
        }
    }

    func testACallWhileAStoppedJobIsWindingDownIsNotGivenToTheChatThatIsLeft() {
        let (link, _) = oneChat()
        let job = "background-task-7-1700000000"
        begin(link, job, "a job")
        let stopped: (String) -> String? = { $0 == job ? nil : $0 }
        XCTAssertEqual(link.activeCaller(tool: "send_message", wait: 0.3, resolve: stopped), ActiveCaller(ambiguous: true), "the stopped job's agent may still be working, and nothing says this call isn't its own")
        ToolCallScope.run {
            XCTAssertEqual(link.activeCaller(tool: "send_message", wait: 0.3, resolve: stopped), ActiveCaller(ambiguous: true))
            XCTAssertEqual(link.activeCaller(tool: "send_message", wait: 0.3, resolve: { $0 }), ActiveCaller(ambiguous: true), "one request gets one answer")
        }
        XCTAssertEqual(link.activeCaller(tool: "send_message", wait: 0.3, resolve: stopped, origin: { $0 == job ? "77" : nil }), ActiveCaller(ambiguous: true), "the job was another chat's")
        XCTAssertEqual(link.activeCaller(tool: "send_message", wait: 0.3, resolve: stopped, origin: { $0 == job ? "42" : nil }).session, "42", "the job was this chat's own, so the call is this chat's either way")
        link.noteProgress(step("a", "mcp_plugins_send_file"), key: "42")
        XCTAssertEqual(link.activeCaller(tool: "send_file", wait: 0.3, resolve: stopped).session, "42", "a step seen in the chat's own answer says whose call it is")
        grace(1.5)
        XCTAssertTrue(link.cancel(chat: job))
        XCTAssertTrue(waitFor { !link.isRunning(chat: job) })
        XCTAssertEqual(link.activeCaller(tool: "send_message", wait: 0.05, resolve: stopped), ActiveCaller(ambiguous: true), "a call the stopped job had already made can arrive just after its run is gone")
        Thread.sleep(forTimeInterval: 1.6)
        XCTAssertEqual(link.activeCaller(tool: "send_message", wait: 0.3, resolve: stopped).session, "42", "a moment after the job is gone the only chat answering is the caller")
    }

    func testAStoppedTurnThatIsStillWindingDownIsNotTakenForACaller() {
        let usual = AgentLink.runIdWait
        AgentLink.runIdWait = 4
        addTeardownBlock {
            AgentLink.runIdWait = usual
        }
        let hermes = FakeHermes()
        hermes.hang = true
        hermes.namesRunAfter = 30
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        begin(link, "42", "a long one")
        begin(link, "990006", "another")
        link.noteProgress(step("g", "tool_call", label: "working"), key: "42")
        XCTAssertEqual(link.activeCaller(tool: "send_message", wait: 0.2, resolve: { $0 }).session, "42", "while both answer, the step is what there is to go by")
        XCTAssertTrue(link.cancel(chat: "990006"))
        XCTAssertTrue(link.isRunning(chat: "990006"), "the stopped turn's request is still open")
        XCTAssertEqual(link.activeCaller(tool: "send_message", wait: 0.2, resolve: { $0 }), ActiveCaller(ambiguous: true), "the stopped turn may still be calling, and a step that names no tool doesn't say it isn't")
        link.noteProgress(step("n", "mcp_plugins_send_file"), key: "42")
        XCTAssertEqual(link.activeCaller(tool: "send_file", wait: 0.2, resolve: { $0 }).session, "42", "a step that names the tool does")
        link.noteProgress(step("s", "mcp_plugins_send_widget"), key: "990006")
        XCTAssertEqual(link.activeCaller(tool: "send_widget", wait: 0.2, resolve: { $0 }), ActiveCaller(ambiguous: true), "the stopped turn's own step is not a reason to run its call")
    }

    func testAChatStoppedInTheMiddleOfARequestIsNotNamedByItsLaterLookups() {
        let usual = AgentLink.runIdWait
        AgentLink.runIdWait = 4
        addTeardownBlock {
            AgentLink.runIdWait = usual
        }
        let hermes = FakeHermes()
        hermes.hang = true
        hermes.namesRunAfter = 30
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        begin(link, "42", "a long one")
        begin(link, "990006", "another")
        ToolCallScope.run {
            XCTAssertEqual(link.activeCaller(tool: "send_message", wait: 0.1, resolve: { $0 }).session, "990006", "with no step to go by, the chat that spoke last")
            XCTAssertTrue(link.cancel(chat: "990006"))
            XCTAssertTrue(link.isRunning(chat: "990006"))
            XCTAssertEqual(link.activeCaller(tool: "send_message", wait: 0.1, resolve: { $0 }), ActiveCaller(ambiguous: true), "the request was taken for a chat the user has stopped since, so it isn't carried out for either")
        }
    }

    func testACallThatAStoppedJobAndAChatBothHaveAStepForIsRefusedWithoutTakingEither() {
        let (link, _) = oneChat()
        let job = "background-task-7-1700000000"
        Thread.detachNewThread { _ = try? link.message(chat: job, text: "a job", remember: false, onDelta: { _ in }) }
        XCTAssertTrue(waitFor { link.isRunning(chat: job) })
        addTeardownBlock {
            _ = link.cancel(chat: job)
        }
        let stopped: (String) -> String? = { $0 == job ? nil : $0 }
        let own: (String) -> String? = { $0 == job ? "42" : nil }
        link.noteProgress(step("j", "mcp_plugins_send_file"), key: job)
        link.noteProgress(step("c", "mcp_plugins_send_file"), key: "42")
        ToolCallScope.run {
            XCTAssertEqual(link.activeCaller(tool: "send_file", wait: 0.2, resolve: stopped, origin: own), ActiveCaller(ambiguous: true), "either of the two may have made it")
            XCTAssertNil(link.openToolStarts(job).first { $0.id == "j" }?.claim, "taking the job's step would give the job's own call to the chat")
            XCTAssertNil(link.openToolStarts("42").first { $0.id == "c" }?.claim)
        }
        ToolCallScope.run {
            XCTAssertEqual(link.activeCaller(tool: "send_file", wait: 0.2, resolve: stopped, origin: own), ActiveCaller(ambiguous: true), "the job's call is refused the same way, not given the chat's step")
        }
        link.noteProgress(step("w", "mcp_plugins_send_widget"), key: job)
        ToolCallScope.run {
            XCTAssertEqual(link.activeCaller(tool: "send_widget", wait: 0.2, resolve: stopped, origin: own), ActiveCaller(ambiguous: true))
            XCTAssertNotNil(link.openToolStarts(job).first { $0.id == "w" }?.claim, "only the job has a step for it, so the call is the job's and takes that step")
            XCTAssertEqual(link.activeCaller(tool: "send_widget", wait: 0.2, resolve: { $0 }, origin: own), ActiveCaller(ambiguous: true), "one request gets one answer")
        }
    }

    func testARunWhoseWritesAreCappedIsNotOneCallerWithTheChatItReportsTo() {
        let (link, _) = oneChat()
        let hook = "hook-3-1700000000"
        begin(link, hook, "a hook run")
        let deliver: (String) -> String = { $0 == hook ? "42" : $0 }
        let kin: (String) -> String = { $0 == hook ? "capped 42" : $0 }
        XCTAssertTrue(link.cancel(chat: hook))
        XCTAssertTrue(waitFor { !link.isRunning(chat: hook) })
        XCTAssertEqual(link.activeCaller(tool: "send_message", wait: 0.05, resolve: { $0 }, deliver: deliver).session, "42", "by the chat alone the two are one caller")
        XCTAssertEqual(link.activeCaller(tool: "send_message", wait: 0.05, resolve: { $0 }, deliver: deliver, kin: kin), ActiveCaller(ambiguous: true), "the stopped run's write would otherwise go out as the user's own turn, which may send without asking")
    }

    func testACallWhenOnlyAStoppedJobIsLeftIsNotGivenToTheLastChat() {
        let (link, _) = oneChat()
        XCTAssertTrue(link.cancel(chat: "42"))
        XCTAssertTrue(waitFor { !link.isRunning(chat: "42") })
        XCTAssertEqual(link.activeCaller(tool: "send_message", wait: 0.3, resolve: { $0 }).session, "42", "nobody is answering, so the last chat it is")
        let job = "background-task-7-1700000000"
        Thread.detachNewThread { _ = try? link.message(chat: job, text: "a job", remember: false, onDelta: { _ in }) }
        XCTAssertTrue(waitFor { link.isRunning(chat: job) })
        addTeardownBlock {
            _ = link.cancel(chat: job)
        }
        XCTAssertEqual(link.activeCaller(tool: "send_message", wait: 0.3, resolve: { _ in nil }), ActiveCaller(ambiguous: true))
        XCTAssertEqual(link.activeCaller(tool: "send_message", wait: 0.3, resolve: { _ in nil }, origin: { _ in "77" }), ActiveCaller(ambiguous: true))
        XCTAssertEqual(link.activeCaller(tool: "send_message", wait: 0.3, resolve: { _ in nil }, origin: { _ in "42" }).session, "42", "the stopped job was started from the last chat")
    }

    func testAChatsOwnJobEndingWhileACallWaitsLeavesTheCallWithTheChat() {
        let (link, _) = oneChat()
        let job = "background-task-7-1700000000"
        begin(link, job, "a job")
        var stopped = false
        let answer = link.activeCaller(tool: "send_message", wait: 3, resolve: { key in
            if !stopped {
                stopped = true
                XCTAssertTrue(link.cancel(chat: job))
            }
            return key
        }, origin: { $0 == job ? "42" : nil })
        XCTAssertEqual(answer.session, "42", "whoever of the two called, the call belongs to this chat")
        XCTAssertTrue(waitFor { !link.isRunning(chat: job) })
    }

    func testARequestStoppedBeforeItWasSentLeavesNoDoubtAboutTheChatsThatAnswer() {
        let (link, _) = oneChat()
        let job = "background-task-9-1700000000"
        XCTAssertTrue(link.cancel(chat: job, upcoming: true))
        XCTAssertThrowsError(try link.runDetached(key: job, text: "never sent", timeout: 5, cancelKey: job))
        XCTAssertEqual(link.activeCaller(tool: "send_message", wait: 0.05, resolve: { $0 }).session, "42", "nothing of that job ever reached the agent, so no call of it can be on its way")
    }

    func testACallIsNotGivenToTheChatThatIsLeftWhenAnotherStoppedWhileItWaited() {
        let (link, _) = twoChats()
        var stopped = false
        let answer = link.activeCaller(tool: "send_message", wait: 3, resolve: { key in
            if !stopped {
                stopped = true
                XCTAssertTrue(link.cancel(chat: "990006"))
                XCTAssertTrue(self.waitFor { !link.isRunning(chat: "990006") })
            }
            return key
        })
        XCTAssertEqual(answer, ActiveCaller(ambiguous: true), "the call may be the stopped chat's, which was still answering when it came")
    }

    func testACallIsNotGivenToTheChatThatIsLeftWhenAnothersRequestBrokeOffWhileItWaited() {
        let (link, hermes) = oneChat()
        let cut = DispatchSemaphore(value: 0)
        hermes.breaksOff = { $0.header("X-Hermes-Session-Key") == "telegram-chat-990006" ? cut : nil }
        begin(link, "990006", "a quick test")
        var broken = false
        let answer = link.activeCaller(tool: "send_message", wait: 3, resolve: { key in
            if !broken {
                broken = true
                cut.signal()
                XCTAssertTrue(self.waitFor { !link.isRunning(chat: "990006") })
            }
            return key
        })
        XCTAssertEqual(answer, ActiveCaller(ambiguous: true), "nobody stopped that chat, its request broke off, and a call it had made may still be on its way")
        grace(0.5)
        Thread.sleep(forTimeInterval: 0.6)
        XCTAssertEqual(link.activeCaller(tool: "send_message", wait: 0.05, resolve: { $0 }).session, "42", "a moment later the chat that is left is the only one that can be calling")
    }

    func testACallJustAfterAnotherChatWasStoppedIsNotGivenToTheChatThatIsLeft() {
        let (link, _) = twoChats()
        grace(1.5)
        XCTAssertTrue(link.cancel(chat: "990006"))
        XCTAssertTrue(waitFor { !link.isRunning(chat: "990006") })
        XCTAssertEqual(link.activeCaller(tool: "send_message", wait: 0.05, resolve: { $0 }), ActiveCaller(ambiguous: true), "a call the stopped turn had already made arrives after its request is gone")
        link.noteProgress(step("n", "mcp_plugins_send_file"), key: "42")
        XCTAssertEqual(link.activeCaller(tool: "send_file", wait: 0.05, resolve: { $0 }).session, "42", "a step that names the tool still says whose call it is")
        Thread.sleep(forTimeInterval: 1.6)
        XCTAssertEqual(link.activeCaller(tool: "send_message", wait: 0.05, resolve: { $0 }).session, "42", "a moment later nothing of the stopped turn can still be on its way")
    }

    func testACallWhoseTurnEndedBeforeItsClaimLeavesNothingForTheNextTurn() {
        let (link, _) = oneChat()
        ToolCallScope.run {
            var ended = false
            _ = link.activeCaller(tool: "send_file", wait: 0.3, resolve: { key in
                if !ended {
                    ended = true
                    XCTAssertTrue(link.cancel(chat: "42"))
                    XCTAssertTrue(self.waitFor { !link.isRunning(chat: "42") })
                }
                return key
            })
            XCTAssertEqual(link.awaitedClaimCount("42"), 0, "the turn ended between looking at who answers and claiming its step")
            begin(link, "42", "again")
            link.noteProgress(step("n", "mcp_plugins_send_file"), key: "42")
            let next = link.openToolStarts("42").first { $0.id == "n" }
            XCTAssertNotNil(next)
            XCTAssertNil(next?.claim)
        }
    }

    func testAChatThatFinishedItsAnswerWhileACallWaitedLeavesTheCallWithTheOther() {
        let hermes = FakeHermes()
        hermes.hangs = { $0.header("X-Hermes-Session-Key") == "telegram-chat-42" }
        let finish = DispatchSemaphore(value: 0)
        hermes.answer = { _, _ in
            _ = finish.wait(timeout: .now() + 10)
            return "done"
        }
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        begin(link, "42", "a long one")
        begin(link, "990006", "a short one")
        var seen = Set<String>()
        var released = false
        let answer = link.activeCaller(tool: "send_file", wait: 5, resolve: { key in
            seen.insert(key)
            if seen.count == 2, !released {
                released = true
                finish.signal()
            }
            return key
        })
        XCTAssertTrue(released, "both chats were answering when the call came")
        XCTAssertFalse(link.isRunning(chat: "990006"))
        XCTAssertEqual(answer.session, "42", "a turn that ended with its answer has no call still on its way, so the call is the other chat's")
    }

    func testACallThatMatchesAStepOfAStoppedJobDoesNotRun() {
        let (link, _) = oneChat()
        let job = "background-task-7-1700000000"
        Thread.detachNewThread { _ = try? link.message(chat: job, text: "a job", remember: false, onDelta: { _ in }) }
        XCTAssertTrue(waitFor { link.isRunning(chat: job) })
        addTeardownBlock {
            _ = link.cancel(chat: job)
        }
        let stopped: (String) -> String? = { $0 == job ? nil : $0 }
        let own: (String) -> String? = { $0 == job ? "42" : nil }
        link.noteProgress(step("j", "mcp_plugins_send_file"), key: job)
        link.noteProgress(step("c", "mcp_plugins_send_widget"), key: "42")
        XCTAssertEqual(link.activeCaller(tool: "send_file", wait: 0.3, resolve: stopped, origin: own), ActiveCaller(ambiguous: true), "the step is the stopped job's, so the call is too, whichever chat the job was started from")
        XCTAssertEqual(link.activeCaller(tool: "send_widget", wait: 0.3, resolve: stopped, origin: own).session, "42")
        XCTAssertEqual(link.activeCaller(tool: "read_messages", wait: 0.3, resolve: stopped, origin: own).session, "42", "no step at all: the chat and its own stopped job are one caller")
    }

    func testAStepThatNamesNoToolDecidesNothingWhileAStoppedJobMayBeCalling() {
        let (link, _) = oneChat()
        let job = "background-task-7-1700000000"
        Thread.detachNewThread { _ = try? link.message(chat: job, text: "a job", remember: false, onDelta: { _ in }) }
        XCTAssertTrue(waitFor { link.isRunning(chat: job) })
        addTeardownBlock {
            _ = link.cancel(chat: job)
        }
        let stopped: (String) -> String? = { $0 == job ? nil : $0 }
        link.noteProgress(step("g", "tool_call", label: "working"), key: "42")
        XCTAssertEqual(link.activeCaller(tool: "send_message", wait: 0.3, resolve: stopped, origin: { $0 == job ? "77" : nil }), ActiveCaller(ambiguous: true), "a step that could be any tool's doesn't say the call is this chat's")
        XCTAssertEqual(link.activeCaller(tool: "send_message", wait: 0.3, resolve: { $0 }).session, "42", "with nobody else who could be calling, the same step is enough")
        link.noteProgress(step("n", "tool_call", label: "send_message to Bob"), key: "42")
        XCTAssertEqual(link.activeCaller(tool: "send_message", wait: 0.3, resolve: stopped, origin: { $0 == job ? "77" : nil }).session, "42", "a step that names the tool does")
    }

    func testOneToolRequestWaitsForItsChatOnlyOnce() {
        let (link, _) = twoChats()
        var first: TimeInterval = 0
        var second: TimeInterval = 0
        var answers: [String?] = []
        ToolCallScope.run {
            var began = Date()
            answers.append(caller(link, "send_file", wait: 0.3))
            first = Date().timeIntervalSince(began)
            began = Date()
            answers.append(caller(link, "send_file", wait: 0.3))
            second = Date().timeIntervalSince(began)
        }
        XCTAssertGreaterThanOrEqual(first, 0.28)
        XCTAssertLessThan(second, 0.1, "the second lookup of one request doesn't wait again for a step that didn't come")
        XCTAssertEqual(answers, ["990006", "990006"], "with nothing to go by, the chat that spoke last")
        let began = Date()
        _ = caller(link, "send_file", wait: 0.3)
        XCTAssertGreaterThanOrEqual(Date().timeIntervalSince(began), 0.28, "another request waits for its own")
    }

    func testAStepThatArrivesLateIsFoundQuickly() {
        let (link, _) = twoChats()
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.03) {
            link.noteProgress(["type": "tool", "id": "b", "tool": "mcp_plugins_send_file", "status": "running"], key: "42")
        }
        let began = Date()
        XCTAssertEqual(caller(link, "send_file", wait: 1), "42")
        XCTAssertLessThan(Date().timeIntervalSince(began), 0.2)
    }

    func testEveryToolRequestFromTheAgentRunsInItsOwnScope() {
        let proxy = ProxyServer(config: .default, llmKey: nil, agentAPIKey: "k", journal: Journal(url: nil), usageURL: nil)
        let probe = ScopeProbe()
        proxy.tools.register("tasks", probe)
        for _ in 0 ..< 2 {
            let response = exchange("POST /harness/tasks/list_agents HTTP/1.1\r\nContent-Length: 2\r\n\r\n{}", serve: proxy.serve)
            XCTAssertTrue(response.body.contains("done"), response.body)
        }
        XCTAssertEqual(probe.scopes.count, 2)
        XCTAssertNotNil(probe.scopes[0])
        XCTAssertNotNil(probe.scopes[1])
        XCTAssertNotEqual(probe.scopes[0], probe.scopes[1])
        XCTAssertNil(ToolCallScope.current, "nothing is left on the thread after a request")
        var outer: Int?
        var inner: Int?
        var back: Int?
        ToolCallScope.run {
            outer = ToolCallScope.current?.id
            ToolCallScope.run { inner = ToolCallScope.current?.id }
            back = ToolCallScope.current?.id
        }
        XCTAssertNotNil(outer)
        XCTAssertNotEqual(outer, inner)
        XCTAssertEqual(outer, back)
    }

    func testACallIsCertainOnlyWhenNoOtherTurnHasAStepForIt() {
        let (link, _) = oneChat()
        let hook = "custom-agent-11-1700000000-hook-3-555"
        begin(link, hook, "a hook run")
        let deliver: (String) -> String = { $0 == hook ? "42" : $0 }
        func lookup(_ tool: String) -> ActiveCaller {
            var found = ActiveCaller()
            ToolCallScope.run {
                found = link.activeCaller(tool: tool, wait: 0.2, resolve: { $0 }, deliver: deliver)
                XCTAssertEqual(link.activeCaller(tool: tool, wait: 0.2, resolve: { $0 }, deliver: deliver), found, "a second lookup in the same request gives the same answer")
            }
            return found
        }
        link.noteProgress(step("a", "mcp_telegram_create_app_theme"), key: "42")
        XCTAssertEqual(lookup("create_app_theme"), ActiveCaller(session: "42", chat: "42", exact: true), "only the chat's turn started this tool")
        link.noteProgress(step("b", "mcp_telegram_set_app_appearance"), key: "42")
        link.noteProgress(step("c", "mcp_telegram_set_app_appearance"), key: hook)
        XCTAssertFalse(lookup("set_app_appearance").exact, "both turns started it, so either may be calling")
        link.noteProgress(step("d", "mcp_telegram_send_message"), key: "42")
        link.noteProgress(step("e", "tool_call"), key: hook)
        XCTAssertFalse(lookup("send_message").exact, "the hook's unnamed call may be this one")
        link.noteProgress(["type": "tool", "id": "e", "status": "completed"], key: hook)
        link.noteProgress(step("f", "tool_call", label: "remove_app_theme"), key: "42")
        link.noteProgress(step("g", "mcp_web_search"), key: hook)
        let labelled = lookup("remove_app_theme")
        XCTAssertEqual(labelled.session, "42")
        XCTAssertTrue(labelled.exact, "a labelled call no other turn could be making")
    }
}
