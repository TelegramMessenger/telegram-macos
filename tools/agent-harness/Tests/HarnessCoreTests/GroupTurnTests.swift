import XCTest
@testable import HarnessCore

final class GroupGates {
    private let lock = NSLock()
    private var opened: Set<String> = []

    func release(_ names: String...) {
        lock.lock()
        opened.formUnion(names)
        lock.unlock()
    }

    func wait(_ name: String, timeout: TimeInterval = 8) {
        _ = GroupGates.until(timeout) {
            self.lock.lock()
            defer { self.lock.unlock() }
            return self.opened.contains(name)
        }
    }

    @discardableResult
    static func until(_ timeout: TimeInterval = 8, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else {
                return false
            }
            Thread.sleep(forTimeInterval: 0.01)
        }
        return true
    }
}

final class GroupTurnTests: XCTestCase {
    private func lines(_ body: String) -> [[String: Any]] {
        return body.split(separator: "\n").compactMap { (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any] }
    }

    private func content(_ request: HTTPRequest) -> String {
        return ((try? JSONSerialization.jsonObject(with: request.body) as? [String: Any])?["messages"] as? [[String: Any]])?.last?["content"] as? String ?? ""
    }

    private func setUp(_ hermes: FakeHermes, names: [String] = ["Kai", "Mia", "Leo"], discuss: Bool = false, summary: Bool = false) throws -> (server: ClientServer, link: AgentLink, agents: [CustomAgent], group: AgentGroup) {
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let store = CustomAgents(url: nil, journal: Journal(url: nil))
        let agents = try names.map { try store.create(name: $0, instructions: "\($0) knows things. More.").get() }
        let groups = AgentGroups(url: nil, journal: Journal(url: nil), agents: store)
        let group = try groups.create(name: "Trip", members: agents.map(\.id), discuss: discuss, summary: summary).get()
        let server = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), hooks: ClientHooks(link: { link }), journal: Journal(url: nil), agents: store, groups: groups)
        return (server, link, agents, group)
    }

    private func who(_ request: HTTPRequest, _ agents: [CustomAgent]) -> CustomAgent? {
        let key = request.header("X-Hermes-Session-Key") ?? ""
        return agents.first { key.hasPrefix("telegram-chat-\($0.chatKey)-in-") }
    }

    func testAddresseesFollowToMentionsReplyThenEveryone() throws {
        let store = CustomAgents(url: nil, journal: Journal(url: nil))
        let release = try store.create(name: "Release", instructions: "x").get()
        let manager = try store.create(name: "Release manager", instructions: "x").get()
        let kai = try store.create(name: "Kai", instructions: "x").get()
        let members = [release, manager, kai]
        XCTAssertEqual(AgentGroups.addressees(members, text: "hi", to: [kai.id, 99], replyTo: release.id).ids, [kai.id])
        XCTAssertEqual(AgentGroups.addressees(members, text: "hi", to: [99], replyTo: nil).ids, members.map(\.id), "to without members falls through")
        XCTAssertEqual(AgentGroups.addressees(members, text: "@release MANAGER, ship it", to: nil, replyTo: nil).ids, [manager.id])
        XCTAssertEqual(AgentGroups.addressees(members, text: "@Release and @kai?", to: nil, replyTo: nil).ids, [release.id, kai.id])
        XCTAssertTrue(AgentGroups.addressees(members, text: "@Kai", to: nil, replyTo: nil).named)
        let all = AgentGroups.addressees(members, text: "@Kai @all what now", to: nil, replyTo: kai.id)
        XCTAssertEqual(all.ids, members.map(\.id))
        XCTAssertFalse(all.named)
        XCTAssertEqual(AgentGroups.addressees(members, text: "@everyone", to: nil, replyTo: nil).ids.count, 3)
        XCTAssertEqual(AgentGroups.addressees(members, text: "mail me at kai@kaiser.com", to: nil, replyTo: nil).ids.count, 3)
        XCTAssertEqual(AgentGroups.addressees(members, text: "and you?", to: nil, replyTo: manager.id).ids, [manager.id])
        XCTAssertEqual(AgentGroups.addressees(members, text: "and you?", to: nil, replyTo: 99).ids, members.map(\.id))
    }

    func testMemberHistoryNamesTheOtherAgents() throws {
        let history: [[String: Any]] = [["role": "summary", "text": "Earlier: Lisbon."], ["role": "user", "text": "plan it"], ["role": "assistant", "text": "Trains!", "agent": 3, "name": "Kai"], ["role": "assistant", "text": "Food!", "agent": 5, "name": "Mia"]]
        let turns = AgentGroups.history(history, for: 3)
        XCTAssertEqual(turns, [ChatTurn(role: "summary", text: "Earlier: Lisbon."), ChatTurn(role: "user", text: "plan it"), ChatTurn(role: "assistant", text: "Trains!"), ChatTurn(role: "assistant", text: "Food!", name: "Mia")])
        let seed = try XCTUnwrap(AgentLink.seed(turns))
        XCTAssertTrue(seed.contains("User: plan it\nYou: Trains!\nMia: Food!"), seed)
    }

    func testEveryoneAnswersAtOnceWithSilentAndFailingMembers() throws {
        let hermes = FakeHermes()
        var agents: [CustomAgent] = []
        hermes.failing = { [unowned self] request in self.who(request, agents)?.name == "Leo" }
        hermes.answer = { [unowned self] text, request in
            GroupGates.until { Set(hermes.requests.compactMap { self.who($0, agents)?.id }).count == agents.count }
            switch self.who(request, agents)?.name {
            case "Mia": return "NO_REPLY"
            default: return "Take the train."
            }
        }
        let (server, link, members, group) = try setUp(hermes)
        agents = members
        let (kai, mia, leo) = (members[0], members[1], members[2])
        let response = groupsRequest(server, "POST", "/v1/groups/message", ["chat": "12345-7", "group": group.id, "text": "plan a weekend in Lisbon", "history": [["role": "user", "text": "hello"]]])
        XCTAssertEqual(response.status, 200)
        let stream = lines(response.body)
        let kinds = stream.map { line -> String in
            let agent = (line["agent"] as? Int).map(String.init) ?? "-"
            return agent + ":" + (line.keys.filter { $0 != "agent" && $0 != "round" }.sorted().first ?? "")
        }
        let firstReply = try XCTUnwrap(kinds.firstIndex { $0.hasSuffix(":reply") || $0.hasSuffix(":silent") || $0.hasSuffix(":error") }, "\(kinds)")
        XCTAssertEqual(Set(kinds[..<firstReply].filter { $0.hasSuffix(":start") }), Set(members.map { "\($0.id):start" }), "all members start before anyone answers: \(kinds)")
        XCTAssertTrue(stream.contains { $0["agent"] as? Int == kai.id && $0["reply"] as? String == "Take the train." && $0["round"] as? Int == 1 })
        XCTAssertTrue(stream.contains { $0["agent"] as? Int == mia.id && $0["silent"] as? Bool == true })
        XCTAssertTrue(stream.contains { $0["agent"] as? Int == leo.id && ($0["error"] as? String)?.contains("boom") == true })
        XCTAssertTrue(stream.contains { $0["agent"] as? Int == kai.id && $0["delta"] as? String == "Take the train." })
        XCTAssertFalse(stream.contains { ($0["delta"] as? String)?.contains("NO_REPLY") == true })
        let done = try XCTUnwrap(stream.last)
        XCTAssertEqual(done["done"] as? Bool, true)
        XCTAssertEqual(done["answered"] as? [Int], [kai.id])
        XCTAssertEqual(done["silent"] as? [Int], [mia.id])
        let kaiRequest = try XCTUnwrap(hermes.requests.first { $0.header("X-Hermes-Session-Key") == "telegram-chat-\(kai.memberKey(in: "12345-7"))" })
        XCTAssertTrue(content(kaiRequest).contains("You are \"Kai\" in a Telegram group chat with the user and these AI agents: Mia (Mia knows things); Leo (Leo knows things)."), content(kaiRequest))
        XCTAssertTrue(content(kaiRequest).contains(CustomAgent.everyoneLine))
        XCTAssertTrue(content(kaiRequest).contains("User: hello"))
        XCTAssertTrue(content(kaiRequest).hasSuffix("The user writes to the group:\nplan a weekend in Lisbon"))
        hermes.failing = nil
        hermes.answer = { _, _ in "ok" }
        _ = try link.message(chat: mia.memberKey(in: "12345-7"), text: "next")
        XCTAssertTrue(content(hermes.requests.last!).contains("Kai answered in the group: Take the train."))
        _ = try link.message(chat: kai.memberKey(in: "12345-7"), text: "next")
        XCTAssertFalse(content(hermes.requests.last!).contains("answered in the group"), "a member gets no note of its own answer")
    }

    func testDiscussRoundAndLeadSummary() throws {
        let hermes = FakeHermes()
        var agents: [CustomAgent] = []
        let discussing = { (request: HTTPRequest) in self.content(request).contains("Here is what the others answered") }
        hermes.answer = { [unowned self] text, request in
            let name = self.who(request, agents)?.name ?? "?"
            if text.contains("Combine these answers") {
                return "Summary by \(name)"
            }
            if text.contains("Here is what the others answered") {
                GroupGates.until { hermes.requests.filter(discussing).count == 3 }
                switch name {
                case "Kai": return "I disagree with Mia."
                case "Mia": return "Mia adds one thing."
                default: return "NO_REPLY"
                }
            }
            return "\(name) says hi"
        }
        let (server, link, members, group) = try setUp(hermes, names: ["Kai", "Mia", "Leo", "Zed"], discuss: true, summary: true)
        agents = members
        let response = groupsRequest(server, "POST", "/v1/groups/message", ["chat": "777", "group": group.id, "text": "@Kai @Mia @Leo thoughts?"])
        let stream = lines(response.body)
        XCTAssertTrue(stream.contains { $0.count == 1 && $0["round"] as? Int == 2 }, response.body)
        XCTAssertTrue(stream.contains { $0["agent"] as? Int == members[0].id && $0["reply"] as? String == "I disagree with Mia." && $0["round"] as? Int == 2 })
        XCTAssertTrue(stream.contains { $0["agent"] as? Int == members[2].id && $0["silent"] as? Bool == true && $0["round"] as? Int == 2 })
        let roundTwo = hermes.requests.filter(discussing)
        XCTAssertEqual(roundTwo.count, 3)
        for request in roundTwo {
            XCTAssertFalse(content(request).contains("answered in the group"), "the round 1 answers come once, in the prompt: \(content(request))")
        }
        let lead = try XCTUnwrap(hermes.requests.first { content($0).contains("Combine these answers") })
        XCTAssertFalse(content(lead).contains("answered in the group"), content(lead))
        XCTAssertTrue(content(lead).contains("Mia: Mia adds one thing."))
        hermes.answer = { _, _ in "ok" }
        _ = try link.message(chat: members[3].memberKey(in: "777"), text: "next")
        XCTAssertTrue(content(hermes.requests.last!).contains("Kai answered in the group: Kai says hi"), "a member outside the rounds keeps its notes")
        XCTAssertTrue(content(hermes.requests.last!).contains("Mia answered in the group: Mia adds one thing."))
        let summary = try XCTUnwrap(stream.first { $0["summary"] as? Bool == true && $0["reply"] != nil })
        XCTAssertEqual(summary["agent"] as? Int, members[0].id)
        XCTAssertEqual(summary["reply"] as? String, "Summary by Kai")
        let combine = try XCTUnwrap(hermes.requests.first { content($0).contains("Combine these answers") })
        XCTAssertTrue(content(combine).contains("Kai: Kai says hi") && content(combine).contains("Mia: Mia says hi") && content(combine).contains("Kai: I disagree with Mia."), content(combine))
        let discuss = try XCTUnwrap(hermes.requests.first { content($0).contains("Here is what the others answered") && who($0, members)?.name == "Kai" })
        XCTAssertTrue(content(discuss).contains("Mia: Mia says hi"))
        XCTAssertFalse(content(discuss).contains("Kai: Kai says hi"), "a member sees only the others' answers")
        XCTAssertEqual(stream.last?["answered"] as? [Int], Array(members.map(\.id).prefix(3)))
        XCTAssertEqual(stream.last?["silent"] as? [Int], [])
    }

    func testOneMemberCanBeStoppedWhileTheOthersFinish() throws {
        let hermes = FakeHermes()
        var agents: [CustomAgent] = []
        hermes.hangs = { [unowned self] request in self.who(request, agents)?.name == "Mia" }
        hermes.answer = { _, _ in "done" }
        let (server, link, members, group) = try setUp(hermes, names: ["Kai", "Mia"])
        agents = members
        var response: (status: Int, json: [String: Any], body: String)?
        let finished = expectation(description: "stream")
        DispatchQueue.global().async {
            response = groupsRequest(server, "POST", "/v1/groups/message", ["chat": "777", "group": group.id, "text": "go"])
            finished.fulfill()
        }
        let deadline = Date().addingTimeInterval(5)
        while !link.isRunning(chat: members[1].memberKey(in: "777")), Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        let cancelled = groupsRequest(server, "POST", "/v1/groups/cancel", ["chat": "777", "group": group.id, "agent": members[1].id])
        XCTAssertEqual(cancelled.json["stopped"] as? Int, 1, cancelled.body)
        wait(for: [finished], timeout: 10)
        let stream = lines(response?.body ?? "")
        XCTAssertTrue(stream.contains { $0["agent"] as? Int == members[1].id && $0["stopped"] as? Bool == true }, response?.body ?? "")
        XCTAssertTrue(stream.contains { $0["agent"] as? Int == members[0].id && $0["reply"] as? String == "done" })
        XCTAssertEqual(stream.last?["answered"] as? [Int], [members[0].id])
    }

    func testAMemberStoppedBeforeItsMessageLeavesNeverReachesTheAgent() throws {
        let hermes = FakeHermes()
        hermes.answer = { _, _ in "done" }
        let (server, link, members, group) = try setUp(hermes, names: ["Kai", "Mia"])
        let preparing = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        link.memoryCard = {
            preparing.signal()
            release.wait()
            return nil
        }
        var response: (status: Int, json: [String: Any], body: String)?
        let finished = expectation(description: "stream")
        DispatchQueue.global().async {
            response = groupsRequest(server, "POST", "/v1/groups/message", ["chat": "777", "group": group.id, "text": "go"])
            finished.fulfill()
        }
        XCTAssertEqual(preparing.wait(timeout: .now() + 5), .success)
        XCTAssertEqual(preparing.wait(timeout: .now() + 5), .success)
        let cancelled = groupsRequest(server, "POST", "/v1/groups/cancel", ["chat": "777", "group": group.id, "agent": members[1].id])
        XCTAssertGreaterThanOrEqual(cancelled.json["stopped"] as? Int ?? 0, 1, cancelled.body)
        release.signal()
        release.signal()
        wait(for: [finished], timeout: 10)
        let asked = hermes.requests.filter { $0.path.hasPrefix("/v1/chat") }.compactMap { who($0, members)?.name }
        XCTAssertEqual(asked, ["Kai"], "Mia was stopped while her message was being prepared")
        let stream = lines(response?.body ?? "")
        XCTAssertTrue(stream.contains { $0["agent"] as? Int == members[0].id && $0["reply"] as? String == "done" }, response?.body ?? "")
    }

    func testTurnBookkeepingBelongsToEachTurn() {
        let turns = GroupTurns()
        let first = turns.open(chat: "777")
        let second = turns.open(chat: "777")
        let elsewhere = turns.open(chat: "888")
        turns.queue([1, 2], turn: first)
        turns.queue([1, 3], turn: second)
        turns.queue([1], turn: elsewhere)
        XCTAssertTrue(turns.begin(1, turn: first))
        turns.close(first)
        XCTAssertTrue(turns.begin(1, turn: second), "a finished turn doesn't clear another turn's members")
        XCTAssertFalse(turns.begin(1, turn: second), "a member begins once per turn")
        XCTAssertEqual(turns.stop(chat: "777", agents: [3], all: false), 1)
        XCTAssertFalse(turns.begin(3, turn: second))
        XCTAssertTrue(turns.isStopped(3, turn: second))
        XCTAssertFalse(turns.isStopped(1, turn: second))
        XCTAssertFalse(turns.isHalted(second))
        XCTAssertEqual(turns.stop(chat: "777", agents: [1, 2, 3], all: true), 0)
        XCTAssertTrue(turns.isHalted(second))
        XCTAssertTrue(turns.isStopped(1, turn: second))
        XCTAssertFalse(turns.isHalted(elsewhere))
        XCTAssertTrue(turns.begin(1, turn: elsewhere))
        let later = turns.open(chat: "777")
        turns.queue([2], turn: later)
        XCTAssertFalse(turns.isHalted(later), "a cancel stops only the turns running at that moment")
        XCTAssertTrue(turns.begin(2, turn: later))
        [second, elsewhere, later].forEach(turns.close)
        XCTAssertEqual(turns.openCount, 0)
    }

    func testOverlappingTurnsInOneChatKeepTheirOwnMembers() throws {
        let hermes = FakeHermes()
        let gates = GroupGates()
        var agents: [CustomAgent] = []
        hermes.answer = { [unowned self] _, request in
            let name = self.who(request, agents)?.name ?? ""
            gates.wait(name)
            return "\(name) done"
        }
        let names = ["A1", "A2", "A3", "A4", "A5", "B1"]
        let (server, link, members, group) = try setUp(hermes, names: names)
        agents = members
        let first = members.prefix(5)
        gates.release("B1")
        var firstResponse: (status: Int, json: [String: Any], body: String)?
        let firstDone = expectation(description: "first turn")
        DispatchQueue.global().async {
            firstResponse = groupsRequest(server, "POST", "/v1/groups/message", ["chat": "777", "group": group.id, "text": "go", "to": first.map(\.id)])
            firstDone.fulfill()
        }
        XCTAssertTrue(GroupGates.until { first.prefix(4).allSatisfy { link.isRunning(chat: $0.memberKey(in: "777")) } }, "four members hold every slot")
        XCTAssertFalse(link.isRunning(chat: members[4].memberKey(in: "777")), "the fifth waits for a slot")
        let second = groupsRequest(server, "POST", "/v1/groups/message", ["chat": "777", "group": group.id, "text": "you too", "to": [members[5].id]])
        XCTAssertEqual(lines(second.body).last?["answered"] as? [Int], [members[5].id], second.body)
        gates.release("A1", "A2", "A3", "A4", "A5")
        wait(for: [firstDone], timeout: 10)
        let stream = lines(firstResponse?.body ?? "")
        XCTAssertFalse(stream.contains { $0["stopped"] as? Bool == true }, "the other turn ending stops nobody here: \(firstResponse?.body ?? "")")
        XCTAssertEqual(Set(stream.last?["answered"] as? [Int] ?? []), Set(first.map(\.id)))
        XCTAssertTrue(stream.contains { $0["agent"] as? Int == members[4].id && $0["reply"] as? String == "A5 done" })
        XCTAssertEqual(server.groupTurns.openCount, 0)
    }

    func testQueryFlagsReadOneAndTrue() {
        XCTAssertTrue(ClientServer.queryFlag("all=1", "all"))
        XCTAssertTrue(ClientServer.queryFlag("chat=5&all=true", "all"))
        XCTAssertFalse(ClientServer.queryFlag("all=0", "all"))
        XCTAssertFalse(ClientServer.queryFlag("chat=5", "all"))
        XCTAssertFalse(ClientServer.queryFlag(nil, "all"))
    }

    func testAllHooksIncludingPausedOnlyWhenAsked() throws {
        let hooks = AppHooks(url: nil, journal: Journal(url: nil))
        let active = try hooks.create(event: "before_send", instructions: "fix grammar", title: "Grammar", agent: 3, chats: ["123"]).get()
        let paused = try hooks.create(event: "message_received", instructions: "tell me", title: "Landlord", agent: nil, chats: nil, reportTo: "42").get()
        _ = hooks.pause(id: paused.id, paused: true)
        let server = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), hooks: ClientHooks(link: { nil }), journal: Journal(url: nil))
        server.appHooks = hooks
        let runtime = groupsRequest(server, "GET", "/v1/hooks")
        let runtimeHooks = try XCTUnwrap(runtime.json["hooks"] as? [[String: Any]])
        XCTAssertEqual(runtimeHooks.map { $0["id"] as? Int }, [active.id])
        XCTAssertNil(runtimeHooks.first?["instructions"], "the runtime list stays as it was")
        let everything = groupsRequest(server, "GET", "/v1/hooks?all=1")
        XCTAssertEqual(everything.status, 200)
        XCTAssertEqual(everything.json["version"] as? Int, hooks.stamp, "the per-launch stamp, so Telegram refetches after a restart")
        let all = try XCTUnwrap(everything.json["hooks"] as? [[String: Any]])
        XCTAssertEqual(all.map { $0["id"] as? Int }, [active.id, paused.id])
        XCTAssertEqual(all.first?["instructions"] as? String, "fix grammar")
        XCTAssertEqual(all.first?["agent"] as? Int, 3)
        XCTAssertEqual(all.first?["chats"] as? [String], ["123"])
        XCTAssertEqual(all.last?["paused"] as? Bool, true)
        XCTAssertEqual(all.last?["event"] as? String, "message_received")
        XCTAssertEqual(all.last?["runs"] as? Int, 0)
        XCTAssertEqual((groupsRequest(server, "GET", "/v1/hooks?all=0").json["hooks"] as? [[String: Any]])?.count, 1)
    }

    func testValidationResetAndCompact() throws {
        let hermes = FakeHermes()
        let (server, link, members, group) = try setUp(hermes, names: ["Kai", "Mia"])
        let missing = groupsRequest(server, "POST", "/v1/groups/message", ["chat": "777", "group": 99, "text": "hi"])
        XCTAssertEqual(missing.status, 404)
        XCTAssertEqual(missing.json["error"] as? String, "This group was removed.")
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/groups/message", ["chat": "777", "group": group.id, "text": "  "]).status, 422)
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/groups/message", ["chat": "../x", "group": group.id, "text": "hi"]).status, 400)
        let offline = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), hooks: ClientHooks(link: { nil }), journal: Journal(url: nil), agents: server.agents, groups: server.groups)
        XCTAssertEqual(groupsRequest(offline, "POST", "/v1/groups/message", ["chat": "777", "group": group.id, "text": "hi"]).status, 503)

        _ = try link.message(chat: members[0].memberKey(in: "777"), text: "hi")
        _ = try link.message(chat: members[1].memberKey(in: "777"), text: "hi")
        let compacted = groupsRequest(server, "POST", "/v1/groups/compact", ["chat": "777", "group": group.id, "history": [["role": "user", "text": "hi"], ["role": "assistant", "text": "yo", "agent": members[1].id, "name": "Mia"]]])
        XCTAssertEqual(compacted.status, 200, compacted.body)
        XCTAssertTrue((compacted.json["summary"] as? String)?.contains("say who said what") == true)
        XCTAssertEqual(hermes.requests.last?.header("X-Hermes-Session-Key"), "telegram-chat-\(members[0].memberKey(in: "777"))", "the lead writes the summary")
        _ = try link.message(chat: members[1].memberKey(in: "777"), text: "after")
        XCTAssertTrue(hermes.requests.last?.startedFresh == true, "every member session starts fresh")
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/groups/reset", ["chat": "777", "group": group.id]).status, 200)
        _ = try link.message(chat: members[1].memberKey(in: "777"), text: "again")
        XCTAssertTrue(hermes.requests.last?.startedFresh == true)
    }

    func testResetReachesTheMembersOfARemovedGroup() throws {
        let hermes = FakeHermes()
        let (server, link, members, group) = try setUp(hermes, names: ["Kai", "Mia"])
        for member in members {
            _ = try link.message(chat: member.memberKey(in: "777"), text: "hi")
            link.addNote("Someone answered in the group: hi", for: member.memberKey(in: "777"))
        }
        _ = try link.message(chat: members[0].memberKey(in: "888"), text: "elsewhere")
        link.addNote("Mia answered in the group: elsewhere", for: members[0].memberKey(in: "888"))
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/groups/remove", ["id": group.id]).status, 200)
        let reset = groupsRequest(server, "POST", "/v1/groups/reset", ["chat": "777", "group": group.id])
        XCTAssertEqual(reset.status, 200, reset.body)
        XCTAssertEqual(reset.json["reset"] as? Int, 2, reset.body)
        for member in members {
            XCTAssertTrue(link.pendingNotes(for: member.memberKey(in: "777")).isEmpty, "a reset drops the member's notes for that chat")
        }
        XCTAssertEqual(link.pendingNotes(for: members[0].memberKey(in: "888")).count, 1, "other chats keep their notes")
        _ = try link.message(chat: members[1].memberKey(in: "777"), text: "again")
        XCTAssertTrue(hermes.requests.last?.startedFresh == true, "a removed group's member sessions start fresh")
        _ = try link.message(chat: members[0].memberKey(in: "888"), text: "still here")
        XCTAssertFalse(hermes.requests.last?.startedFresh ?? true, "a reset leaves other chats' sessions alone")
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/groups/reset", ["chat": "777"]).status, 200, "the group id is optional")
    }
}
