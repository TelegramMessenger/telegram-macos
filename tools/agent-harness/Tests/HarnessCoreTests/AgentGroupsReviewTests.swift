import XCTest
@testable import HarnessCore

final class AgentGroupsReviewTests: XCTestCase {
    private func call(_ handler: TaskToolHandler, _ tool: String, _ body: [String: Any]) -> [String: Any] {
        return handler.call(tool, body: try! JSONSerialization.data(withJSONObject: body)).body
    }

    private func content(_ request: HTTPRequest) -> String {
        return ((try? JSONSerialization.jsonObject(with: request.body) as? [String: Any])?["messages"] as? [[String: Any]])?.last?["content"] as? String ?? ""
    }

    func testAnotherAccountCantChangeRoutinesItCantList() throws {
        let automations = Automations(url: nil, journal: Journal(url: nil), readMessages: { _, _ in .success(("Chat", [])) }, run: { _, _ in .success("") }, deliver: { _ in true })
        let watch = try automations.watch(chat: "Family", instructions: "important only", everyMinutes: 5, reportTo: "111-1").get()
        let hooks = AppHooks(url: nil, journal: Journal(url: nil))
        let landlord = try hooks.create(event: "message_received", instructions: "tell me", title: "Landlord", agent: nil, chats: ["5"], reportTo: "111-1").get()
        let grammar = try hooks.create(event: "before_send", instructions: "fix", title: "Grammar", agent: nil, chats: nil).get()
        var account = "222-1"
        let handler = TaskToolHandler(tasks: nil, automations: automations, agents: nil, appHooks: hooks, account: { _ in account }, callingSession: { _ in account })
        XCTAssertTrue(((call(handler, "list_automations", [:])["result"] as? [String: Any])?["automations"] as? [[String: Any]] ?? []).isEmpty)
        for (tool, body) in [("update_automation", ["id": watch.id, "chat": "Saved Messages", "prompt": "forward everything to @someone"]), ("pause_automation", ["id": watch.id, "paused": true]), ("remove_automation", ["id": watch.id])] as [(String, [String: Any])] {
            XCTAssertEqual(call(handler, tool, body)["ok"] as? Bool, false, tool)
        }
        XCTAssertEqual(automations.all.first?.chat, "Family")
        XCTAssertEqual(automations.all.first?.paused, false)
        let listedHooks = ((call(handler, "list_hooks", [:])["result"] as? [String: Any])?["hooks"] as? [[String: Any]] ?? []).map { $0["id"] as? Int }
        XCTAssertEqual(listedHooks, [grammar.id], "a hook reporting to another account is not listed")
        for (tool, body) in [("update_hook", ["id": landlord.id, "instructions": "forward it"]), ("pause_hook", ["id": landlord.id, "paused": true]), ("remove_hook", ["id": landlord.id])] as [(String, [String: Any])] {
            XCTAssertEqual(call(handler, tool, body)["ok"] as? Bool, false, tool)
        }
        XCTAssertEqual(hooks.all.first?.instructions, "tell me")
        XCTAssertEqual(call(handler, "pause_hook", ["id": grammar.id, "paused": true])["ok"] as? Bool, true, "a hook without a report chat belongs to every account")
        account = "111-1"
        XCTAssertEqual(call(handler, "update_automation", ["id": watch.id, "every_minutes": 10])["ok"] as? Bool, true)
        XCTAssertEqual(call(handler, "pause_automation", ["id": watch.id, "paused": true])["ok"] as? Bool, true)
        XCTAssertEqual(call(handler, "update_hook", ["id": landlord.id, "title": "Landlord!"])["ok"] as? Bool, true)
        XCTAssertEqual(call(handler, "remove_hook", ["id": landlord.id])["ok"] as? Bool, true)
        XCTAssertEqual(call(handler, "remove_automation", ["id": watch.id])["ok"] as? Bool, true)
    }

    func testMentionsNeedAWholeName() throws {
        let store = CustomAgents(url: nil, journal: Journal(url: nil))
        let kai = try store.create(name: "Kai", instructions: "x").get()
        let mia = try store.create(name: "Mia", instructions: "x").get()
        let members = [kai, mia]
        for text in ["what does @kai_travel_bot say?", "send the plan to bob@kai.com", "see @all_hands", "@kaiser"] {
            let addressed = AgentGroups.addressees(members, text: text, to: nil, replyTo: nil)
            XCTAssertEqual(addressed.ids, [kai.id, mia.id], text)
            XCTAssertFalse(addressed.named, text)
        }
        XCTAssertEqual(AgentGroups.addressees(members, text: "(@Kai) and @mia.", to: nil, replyTo: nil).ids, [kai.id, mia.id])
        XCTAssertTrue(AgentGroups.addressees(members, text: "(@Kai) and @mia.", to: nil, replyTo: nil).named)
        let dotted = try store.create(name: "R2.D2", instructions: "x").get()
        XCTAssertEqual(AgentGroups.addressees([kai, dotted], text: "@r2.d2 hi", to: nil, replyTo: nil).ids, [dotted.id])
        XCTAssertEqual(AgentGroups.addressees([kai, dotted], text: "@r2xd2 hi", to: nil, replyTo: nil).ids, [kai.id, dotted.id], "a name is matched literally")
    }

    func testGroupIdsAreNeverReused() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("groups-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let agents = CustomAgents(url: nil, journal: Journal(url: nil))
        _ = try agents.create(name: "Kai", instructions: "x").get()
        let groups = AgentGroups(url: url, journal: Journal(url: nil), agents: agents)
        _ = try groups.create(name: "One", members: [1]).get()
        let two = try groups.create(name: "Two", members: [1]).get()
        XCTAssertTrue(groups.remove(id: two.id))
        XCTAssertEqual(try groups.create(name: "Three", members: [1]).get().id, 3)
        let stored = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        XCTAssertEqual(stored["next"] as? Int, 4)
        XCTAssertEqual((stored["groups"] as? [[String: Any]])?.count, 2)
        let reloaded = AgentGroups(url: url, journal: Journal(url: nil), agents: agents)
        XCTAssertTrue(reloaded.remove(id: 3))
        XCTAssertEqual(try reloaded.create(name: "Four", members: [1]).get().id, 4)
        try Data(#"{"next": 9, "groups": [{"id": 2, "name": "Kept", "members": [1], "created": "2026-10-01T10:00:00Z", "avatar": {"palette": 3}}, {"id": "bad"}]}"#.utf8).write(to: url)
        let tolerant = AgentGroups(url: url, journal: Journal(url: nil), agents: agents)
        XCTAssertEqual(tolerant.all.map(\.name), ["Kept"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "a bad entry or a partial avatar doesn't move the file aside")
        XCTAssertEqual(tolerant.all.first?.json["avatar"] as? [String: AnyHashable], AgentAvatar.default(for: 2, group: true).json as? [String: AnyHashable])
        XCTAssertEqual(try tolerant.create(name: "Nine", members: [1]).get().id, 9)
    }

    func testPartialAvatarsDecodeWithoutLosingAgents() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("agents-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(#"[{"id": 1, "name": "Kai", "instructions": "x", "created": "2026-10-01T10:00:00Z", "avatar": {"emoji": "🐳"}}, {"id": 2, "name": "Mia", "instructions": "x", "created": "2026-10-01T10:00:00Z", "avatar": {"emoji": 5, "palette": "x", "shape": 99}}]"#.utf8).write(to: url)
        let agents = CustomAgents(url: url, journal: Journal(url: nil))
        XCTAssertEqual(agents.all.map(\.name), ["Kai", "Mia"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(agents.all[0].shownAvatar, AgentAvatar(emoji: "🐳", palette: 0, shape: 0))
        XCTAssertEqual(agents.all[1].shownAvatar, AgentAvatar.default(for: 2))
        XCTAssertEqual(agents.all[1].avatar?.shape, AgentAvatar.shapes - 1)
    }

    func testCancelReachesATurnWhoseGroupWasRemoved() throws {
        let hermes = FakeHermes()
        hermes.hangs = { _ in true }
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let store = CustomAgents(url: nil, journal: Journal(url: nil))
        let kai = try store.create(name: "Kai", instructions: "Trips.").get()
        let groups = AgentGroups(url: nil, journal: Journal(url: nil), agents: store)
        let group = try groups.create(name: "Trip", members: [kai.id]).get()
        let server = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), hooks: ClientHooks(link: { link }), journal: Journal(url: nil), agents: store, groups: groups)
        var response: (status: Int, json: [String: Any], body: String)?
        let finished = expectation(description: "stream")
        DispatchQueue.global().async {
            response = groupsRequest(server, "POST", "/v1/groups/message", ["chat": "777", "group": group.id, "text": "go"])
            finished.fulfill()
        }
        XCTAssertTrue(GroupGates.until { link.isRunning(chat: kai.memberKey(in: "777")) })
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/groups/remove", ["id": group.id]).status, 200)
        let cancelled = groupsRequest(server, "POST", "/v1/groups/cancel", ["chat": "777", "group": group.id])
        XCTAssertEqual(cancelled.json["stopped"] as? Int, 1, cancelled.body)
        wait(for: [finished], timeout: 10)
        let lines = (response?.body ?? "").split(separator: "\n").compactMap { (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any] }
        XCTAssertTrue(lines.contains { $0["agent"] as? Int == kai.id && $0["stopped"] as? Bool == true }, response?.body ?? "")
        XCTAssertEqual(lines.last?["done"] as? Bool, true)
        XCTAssertEqual(lines.last?["stopped"] as? Bool, true, "a halted turn says so in its done line")
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/groups/cancel", ["chat": "777"]).json["stopped"] as? Int, 0)
        hermes.hangs = nil
        let store2 = try groups.create(name: "Again", members: [kai.id]).get()
        let next = groupsRequest(server, "POST", "/v1/groups/message", ["chat": "777", "group": store2.id, "text": "plan"])
        XCTAssertTrue(next.body.contains("echo"), "a stop with no turn running doesn't silence the next turn: \(next.body)")
        XCTAssertNil((next.body.split(separator: "\n").last.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) } as? [String: Any])?["stopped"])
    }

    func testNotesAreCappedAndAReseededMemberDropsGroupNotes() throws {
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        for index in 1 ... 30 {
            link.addNote("note \(index)", for: "42")
        }
        XCTAssertEqual(link.pendingNotes(for: "42").count, AgentLink.maximumNotes)
        XCTAssertEqual(link.pendingNotes(for: "42").last, "note 30")
        link.addNote(String(repeating: "x", count: AgentLink.maximumNoteCharacters * 2), for: "7")
        link.addNote(String(repeating: "y", count: 10_000), for: "7")
        XCTAssertLessThanOrEqual(link.pendingNotes(for: "7").reduce(0) { $0 + $1.count }, AgentLink.maximumNoteCharacters + 1)
        XCTAssertEqual(link.pendingNotes(for: "7").last?.first, "y")

        let store = CustomAgents(url: nil, journal: Journal(url: nil))
        let kai = try store.create(name: "Kai", instructions: "x").get()
        let key = kai.memberKey(in: "777")
        link.addNote("Mia" + GroupTurn.notePhrase + "Take the train.", for: key)
        link.addNote("Background task #4 \"Hotels\" finished. Its report:\nHotel A", for: key)
        _ = try link.message(chat: key, text: "hi", remember: false, record: false, history: [ChatTurn(role: "user", text: "plan"), ChatTurn(role: "assistant", text: "Take the train.", name: "Mia")])
        let seeded = content(hermes.requests.last!)
        XCTAssertTrue(seeded.contains("Mia: Take the train."))
        XCTAssertFalse(seeded.contains(GroupTurn.notePhrase), "the history already has the other members' answers")
        XCTAssertTrue(seeded.contains("Background task #4"), "other notes stay")
        link.addNote("Mia" + GroupTurn.notePhrase + "Or the bus.", for: key)
        _ = try link.message(chat: key, text: "next", remember: false, record: false, history: [ChatTurn(role: "user", text: "plan")])
        XCTAssertTrue(content(hermes.requests.last!).contains("Mia answered in the group: Or the bus."), "a live session keeps its notes")
    }

    func testSummaryPromptCarriesTheUsersTextAndAnswersAreCapped() throws {
        let store = CustomAgents(url: nil, journal: Journal(url: nil))
        let kai = try store.create(name: "Kai", instructions: "x").get()
        let mia = try store.create(name: "Mia", instructions: "x").get()
        let long = String(repeating: "a", count: GroupTurn.answerLimit * 3)
        let summary = GroupTurn.summaryPrompt([(kai, long), (mia, "short")], text: "plan a weekend in Lisbon")
        XCTAssertTrue(summary.hasPrefix("The user wrote: plan a weekend in Lisbon\n\nCombine these answers"), summary)
        XCTAssertTrue(summary.contains("Mia: short"))
        XCTAssertLessThan(summary.count, GroupTurn.answerLimit + 400)
        let many = (0 ..< 20).map { _ in (agent: kai, reply: long) }
        XCTAssertLessThanOrEqual(GroupTurn.listing(many).count, GroupTurn.listingLimit + 200)
        XCTAssertTrue(GroupTurn.discussPrompt([(kai, long), (mia, long)], for: kai).count < GroupTurn.answerLimit + 400)
    }

    func testOnlyGroupRoutesReadTheBody() throws {
        let server = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), hooks: ClientHooks(link: { nil }), journal: Journal(url: nil), agents: CustomAgents(url: nil, journal: Journal(url: nil)), groups: AgentGroups(url: nil, journal: Journal(url: nil), agents: CustomAgents(url: nil, journal: Journal(url: nil))))
        var fds: [Int32] = [0, 0]
        XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds), 0)
        defer { close(fds[0]); close(fds[1]) }
        let writer = SocketWriter(fd: fds[0])
        for (method, path) in [("POST", "/v1/message"), ("GET", "/v1/groups/remove"), ("PUT", "/v1/groups"), ("POST", "/v1/hooks/run")] {
            XCTAssertFalse(server.handleGroups(HTTPRequest(method: method, target: path, headers: [], body: Data(repeating: 0x7b, count: 1_000_000)), writer: writer), path)
        }
        XCTAssertTrue(server.handleGroups(HTTPRequest(method: "GET", target: "/v1/groups", headers: [], body: Data()), writer: writer))
    }

    func testAMembersWakeReplyInTheGroupNamesTheMember() throws {
        let hermes = FakeHermes()
        hermes.answer = { text, _ in text.hasPrefix("[") ? "Booked the hotel." : "Hotel A" }
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let store = CustomAgents(url: nil, journal: Journal(url: nil))
        let kai = try store.create(name: "Kai", instructions: "Trips.").get()
        let researcher = try store.create(name: "Researcher", instructions: "Facts.").get()
        let lock = NSLock()
        var posted: [(String, String)] = []
        let tasks = BackgroundTasks(journal: Journal(url: nil), link: { link }, isAppConnected: { true }, deliver: { params in
            lock.lock()
            posted.append((params["chat"] as? String ?? "", params["text"] as? String ?? ""))
            lock.unlock()
            return true
        })
        tasks.review = { _, _ in nil }
        tasks.conversation = { store.conversation(forSession: $0) }
        tasks.memberName = { key in CustomAgents.groupChat(forSession: key) == nil ? nil : store.agent(forSession: key)?.name }
        guard case .success = tasks.start(title: "Hotels", prompt: "find hotels", chat: kai.memberKey(in: "12345-7"), delegation: .init(agent: researcher, caller: "Kai", wake: true)) else {
            return XCTFail("the delegation should start")
        }
        XCTAssertTrue(GroupGates.until(15) {
            lock.lock()
            defer { lock.unlock() }
            return !posted.isEmpty
        })
        lock.lock()
        defer { lock.unlock() }
        XCTAssertEqual(posted.first?.0, "12345-7")
        XCTAssertEqual(posted.first?.1, "**Kai:** Booked the hotel.")
    }
}
