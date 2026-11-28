import XCTest
@testable import HarnessCore

func groupsRequest(_ server: ClientServer, _ method: String, _ path: String, _ body: [String: Any]? = nil) -> (status: Int, json: [String: Any], body: String) {
    let data = body.map { try! JSONSerialization.data(withJSONObject: $0) } ?? Data()
    let text = String(decoding: data, as: UTF8.self)
    let response = exchange("\(method) \(path) HTTP/1.1\r\nContent-Length: \(data.count)\r\n\r\n\(text)", serve: server.serve)
    let status = Int(response.head.split(separator: " ").dropFirst().first ?? "") ?? 0
    let json = (try? JSONSerialization.jsonObject(with: Data(response.body.utf8))) as? [String: Any] ?? [:]
    return (status, json, response.body)
}

final class AgentAvatarTests: XCTestCase {
    func testDefaultIsDeterministicAndParseValidatesAndClamps() throws {
        XCTAssertEqual(AgentAvatar.default(for: 3), AgentAvatar(emoji: AgentAvatar.animals[21 % 24], palette: 3, shape: 1))
        XCTAssertEqual(AgentAvatar.default(for: 2, group: true), AgentAvatar(emoji: AgentAvatar.groupEmoji[14 % 8], palette: 2, shape: 0))
        XCTAssertEqual(AgentAvatar.default(for: 40), AgentAvatar.default(for: 40))
        XCTAssertEqual(try AgentAvatar.parse(["emoji": "🐳", "palette": 99, "shape": -4]).get(), AgentAvatar(emoji: "🐳", palette: AgentAvatar.palettes - 1, shape: 0))
        XCTAssertEqual(try AgentAvatar.parse(["emoji": "👩🏽‍💻", "palette": 2, "shape": 3]).get(), AgentAvatar(emoji: "👩🏽‍💻", palette: 2, shape: 3))
        XCTAssertNil(try AgentAvatar.parse(nil).get())
        XCTAssertNil(try AgentAvatar.parse(NSNull()).get())
        for bad: Any in [["emoji": "ab"], ["emoji": ""], ["emoji": "🦊🦊"], ["emoji": "👨‍👩‍👧‍👦‍👨‍👩‍👧‍👦"], "🦊"] {
            XCTAssertThrowsError(try AgentAvatar.parse(bad).get(), "\(bad)")
        }
    }

    func testOldAgentsFileWithoutAvatarStillLoads() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("agents-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(#"[{"id": 4, "name": "Kai", "instructions": "Plan trips. Keep it cheap.", "created": "2026-10-01T10:00:00Z", "speed": "fast"}]"#.utf8).write(to: url)
        let agents = CustomAgents(url: url, journal: Journal(url: nil))
        let kai = try XCTUnwrap(agents.all.first)
        XCTAssertNil(kai.avatar)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "the file is not moved aside")
        XCTAssertEqual(kai.json["avatar"] as? [String: AnyHashable], AgentAvatar.default(for: 4).json as? [String: AnyHashable])
        XCTAssertEqual(kai.json["role"] as? String, "Plan trips")
        let updated = try agents.update(id: 4, name: nil, instructions: nil, avatar: AgentAvatar(emoji: "🐙", palette: 1, shape: 2)).get()
        XCTAssertEqual(updated.avatar?.emoji, "🐙")
        XCTAssertEqual(CustomAgents(url: url, journal: Journal(url: nil)).all.first?.avatar, AgentAvatar(emoji: "🐙", palette: 1, shape: 2))
    }

    func testAgentRoutesCarryAvatarRoleAndRoutines() throws {
        let agents = CustomAgents(url: nil, journal: Journal(url: nil))
        let automations = Automations(url: nil, journal: Journal(url: nil), readMessages: { _, _ in .success(("Chat", [])) }, run: { _, _ in .success("") }, deliver: { _ in true })
        let hooks = AppHooks(url: nil, journal: Journal(url: nil))
        let server = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), hooks: ClientHooks(link: { nil }), journal: Journal(url: nil), automations: automations, agents: agents)
        server.appHooks = hooks
        let created = groupsRequest(server, "POST", "/v1/agents", ["name": "Kai", "instructions": "Plans trips. Loves trains.", "avatar": ["emoji": "🚂", "palette": 30, "shape": 2]])
        XCTAssertEqual(created.status, 200, created.body)
        let agent = try XCTUnwrap(created.json["agent"] as? [String: Any])
        XCTAssertEqual(agent["avatar"] as? [String: AnyHashable], ["emoji": "🚂", "palette": 11, "shape": 2])
        XCTAssertEqual(agent["role"] as? String, "Plans trips")
        XCTAssertEqual(agent["routines"] as? Int, 0)
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/agents", ["name": "Bad", "instructions": "x", "avatar": ["emoji": "no"]]).status, 422)
        let id = try XCTUnwrap(agent["id"] as? Int)
        _ = try automations.schedule(title: "Digest", prompt: "Digest", at: nil, inMinutes: 5, everyMinutes: nil, reportTo: "42", agent: id).get()
        _ = try hooks.create(event: "before_send", instructions: "fix", title: nil, agent: id, chats: nil).get()
        _ = try hooks.create(event: "before_send", instructions: "other", title: nil, agent: nil, chats: nil).get()
        let listed = groupsRequest(server, "GET", "/v1/agents")
        XCTAssertEqual(((listed.json["agents"] as? [[String: Any]])?.first)?["routines"] as? Int, 2)
    }
}

final class AgentGroupsStoreTests: XCTestCase {
    private func agents(_ count: Int) throws -> CustomAgents {
        let agents = CustomAgents(url: nil, journal: Journal(url: nil))
        for index in 1 ... count {
            _ = try agents.create(name: "Agent \(index)", instructions: "Role \(index).").get()
        }
        return agents
    }

    func testCreateUpdateRemoveLimitsAndPersistence() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("groups-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let agents = try agents(10)
        let scratch = try agents.create(name: "Scratch", instructions: "x", scratchFor: "-1001").get()
        let groups = AgentGroups(url: url, journal: Journal(url: nil), agents: agents, now: { Date(timeIntervalSince1970: 1_800_000_000) })
        let trip = try groups.create(name: " Trip\nteam ", members: [3, 1, 2]).get()
        XCTAssertEqual(trip.name, "Trip team")
        XCTAssertEqual(trip.lead, 3)
        XCTAssertEqual(trip.json["members"] as? [Int], [3, 1, 2])
        XCTAssertEqual(trip.json["discuss"] as? Bool, false)
        XCTAssertEqual(trip.json["avatar"] as? [String: AnyHashable], AgentAvatar.default(for: trip.id, group: true).json as? [String: AnyHashable])
        XCTAssertThrowsError(try groups.create(name: "TRIP TEAM", members: [1]).get())
        XCTAssertThrowsError(try groups.create(name: "", members: [1]).get())
        XCTAssertThrowsError(try groups.create(name: "Empty", members: []).get())
        XCTAssertThrowsError(try groups.create(name: "Dup", members: [1, 1]).get())
        XCTAssertThrowsError(try groups.create(name: "Ghost", members: [99]).get())
        XCTAssertThrowsError(try groups.create(name: "Scratchy", members: [scratch.id]).get())
        XCTAssertThrowsError(try groups.create(name: "Crowd", members: Array(1 ... 9)).get())
        XCTAssertNoThrow(try groups.create(name: "Eight", members: [1, 2, 4, 5, 6, 7, 8, 9]).get())
        XCTAssertEqual(try groups.create(name: String(repeating: "n", count: 80), members: [1]).get().name.count, 60)
        let updated = try groups.update(id: trip.id, name: "Lisbon", discuss: true, avatar: AgentAvatar(emoji: "🚀", palette: 1, shape: 1)).get()
        XCTAssertEqual(updated.members, [3, 1, 2], "fields that are not given stay")
        XCTAssertEqual(updated.discuss, true)
        XCTAssertNil(updated.summary)
        XCTAssertThrowsError(try groups.update(id: trip.id, name: "eight").get())
        XCTAssertThrowsError(try groups.update(id: 77, name: "x").get())
        let reloaded = AgentGroups(url: url, journal: Journal(url: nil), agents: agents)
        XCTAssertEqual(reloaded.group(trip.id), updated)
        XCTAssertEqual(reloaded.groups(containing: 3).map(\.id), [trip.id])
        XCTAssertTrue(reloaded.remove(id: trip.id))
        XCTAssertFalse(reloaded.remove(id: trip.id))
        while reloaded.all.count < AgentGroups.maximum {
            _ = try reloaded.create(name: "Group \(reloaded.all.count)", members: [1]).get()
        }
        XCTAssertThrowsError(try reloaded.create(name: "One too many", members: [1]).get())
    }

    func testOldGroupsFileWithoutOptionalFieldsLoads() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("groups-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(#"[{"id": 2, "name": "Team", "members": [1], "created": "2026-10-01T10:00:00Z"}]"#.utf8).write(to: url)
        let groups = AgentGroups(url: url, journal: Journal(url: nil), agents: try agents(1))
        XCTAssertEqual(groups.all.map(\.name), ["Team"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
    }

    func testRoutesForGroupsProfilesAndRoutines() throws {
        let agents = try agents(3)
        let groups = AgentGroups(url: nil, journal: Journal(url: nil), agents: agents)
        let automations = Automations(url: nil, journal: Journal(url: nil), readMessages: { _, _ in .success(("Chat", [])) }, run: { _, _ in .success("") }, deliver: { _ in true })
        let hooks = AppHooks(url: nil, journal: Journal(url: nil))
        let server = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), hooks: ClientHooks(link: { nil }), journal: Journal(url: nil), automations: automations, agents: agents, groups: groups)
        server.appHooks = hooks
        XCTAssertEqual(groupsRequest(server, "GET", "/v1/status").json["features"] as? [String], ["groups", "profiles", "routines"])
        XCTAssertNil(groupsRequest(ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), hooks: ClientHooks(link: { nil }), journal: Journal(url: nil)), "GET", "/v1/status").json["features"])

        let created = groupsRequest(server, "POST", "/v1/groups", ["name": "Trip", "members": [2, 1], "summary": true])
        XCTAssertEqual(created.status, 200, created.body)
        let group = try XCTUnwrap(created.json["group"] as? [String: Any])
        let id = try XCTUnwrap(group["id"] as? Int)
        XCTAssertEqual(group["summary"] as? Bool, true)
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/groups", ["name": "Bad", "members": [42]]).status, 422)
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/groups", ["name": "Bad", "members": [1], "avatar": ["emoji": "xy"]]).status, 422)
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/groups", ["id": 99, "name": "Nope"]).status, 422)
        let renamed = groupsRequest(server, "POST", "/v1/groups", ["id": id, "members": [3, 2, 1]])
        XCTAssertEqual((renamed.json["group"] as? [String: Any])?["members"] as? [Int], [3, 2, 1])
        XCTAssertEqual((renamed.json["group"] as? [String: Any])?["name"] as? String, "Trip")
        XCTAssertEqual((groupsRequest(server, "GET", "/v1/groups").json["groups"] as? [[String: Any]])?.count, 1)

        let watch = try automations.watch(chat: "Design", instructions: "anything urgent", everyMinutes: 5, reportTo: "42", agent: 2).get()
        let hook = try hooks.create(event: "message_received", instructions: "tell me", title: "Landlord", agent: 2, chats: ["777"], reportTo: "42").get()
        let profile = groupsRequest(server, "POST", "/v1/agents/profile", ["id": 2])
        XCTAssertEqual(profile.status, 200, profile.body)
        XCTAssertEqual((profile.json["agent"] as? [String: Any])?["routines"] as? Int, 2)
        let routines = try XCTUnwrap(profile.json["routines"] as? [[String: Any]])
        XCTAssertEqual(routines.map { $0["type"] as? String }, ["watch", "hook"])
        XCTAssertEqual(routines.last?["event"] as? String, "message_received")
        XCTAssertEqual((profile.json["groups"] as? [[String: Any]])?.map { $0["id"] as? Int }, [id])
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/agents/profile", ["id": 9]).status, 404)

        let changed = groupsRequest(server, "POST", "/v1/automations/update", ["id": watch.id, "chat": "Design Team", "every_minutes": 0, "instructions": "only releases"])
        XCTAssertEqual(changed.status, 200, changed.body)
        let automation = try XCTUnwrap(automations.all.first)
        XCTAssertEqual(automation.chat, "Design Team")
        XCTAssertEqual(automation.title, "Design Team")
        XCTAssertEqual(automation.everyMinutes, Automations.minimumWatchMinutes)
        XCTAssertEqual(automation.instructions, "only releases")
        XCTAssertNil(automation.lastSeen)
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/automations/update", ["id": 99, "title": "x"]).status, 404)
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/automations/update", ["id": watch.id, "title": "  "]).status, 422)
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/automations/update", ["id": watch.id, "at": "tomorrow"]).status, 422)
        let job = try automations.schedule(title: "Digest", prompt: "digest", at: nil, inMinutes: 10, everyMinutes: nil, reportTo: "42", agent: 2).get()
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/automations/update", ["id": job.id, "chat": "Design"]).status, 422)
        let later = Date().addingTimeInterval(3600)
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/automations/update", ["id": job.id, "at": ISO8601DateFormatter().string(from: later), "every_minutes": 1440]).status, 200)
        XCTAssertEqual(automations.all.last?.everyMinutes, 1440)
        XCTAssertEqual(automations.all.last.map { Int($0.nextRun.timeIntervalSince1970) }, Int(later.timeIntervalSince1970))

        let version = hooks.version
        let everyChat = groupsRequest(server, "POST", "/v1/hooks/update", ["id": hook.id, "chats": NSNull(), "title": "Anyone"])
        XCTAssertEqual(everyChat.status, 200, everyChat.body)
        XCTAssertNil(hooks.all.first?.chats)
        XCTAssertEqual(hooks.all.first?.title, "Anyone")
        XCTAssertGreaterThan(hooks.version, version)
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/hooks/update", ["id": hook.id, "chats": ["123", 456]]).status, 200)
        XCTAssertEqual(hooks.all.first?.chats, ["123", "456"])
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/hooks/update", ["id": hook.id, "instructions": "be brief"]).status, 200)
        XCTAssertEqual(hooks.all.first?.chats, ["123", "456"], "chats that are not given stay")
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/hooks/update", ["id": hook.id, "chats": ["Design"]]).status, 422)
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/hooks/update", ["id": 99, "title": "x"]).status, 404)
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/hooks/pause", ["id": hook.id, "paused": true]).status, 200)
        XCTAssertEqual(hooks.all.first?.paused, true)
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/hooks/pause", ["id": 99, "paused": true]).status, 404)
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/hooks/remove", ["id": hook.id]).status, 200)
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/hooks/remove", ["id": hook.id]).status, 404)

        XCTAssertEqual(groupsRequest(server, "POST", "/v1/groups/remove", ["id": id]).status, 200)
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/groups/remove", ["id": id]).status, 404)
    }
}

final class AgentRemovalCascadeTests: XCTestCase {
    func testRemovingAnAgentRemovesItsRoutinesAndTakesItOutOfGroups() throws {
        let agents = CustomAgents(url: nil, journal: Journal(url: nil))
        let kai = try agents.create(name: "Kai", instructions: "Trips.").get()
        let mia = try agents.create(name: "Mia", instructions: "Food.").get()
        let groups = AgentGroups(url: nil, journal: Journal(url: nil), agents: agents)
        let solo = try groups.create(name: "Solo", members: [kai.id]).get()
        let pair = try groups.create(name: "Pair", members: [kai.id, mia.id]).get()
        let automations = Automations(url: nil, journal: Journal(url: nil), readMessages: { _, _ in .success(("Chat", [])) }, run: { _, _ in .success("") }, deliver: { _ in true })
        let hooks = AppHooks(url: nil, journal: Journal(url: nil))
        _ = try automations.schedule(title: "A", prompt: "a", at: nil, inMinutes: 5, everyMinutes: nil, reportTo: "42", agent: kai.id).get()
        _ = try automations.watch(chat: "Design", instructions: "", everyMinutes: 5, reportTo: "42", agent: kai.id).get()
        _ = try automations.schedule(title: "B", prompt: "b", at: nil, inMinutes: 5, everyMinutes: nil, reportTo: "42", agent: mia.id).get()
        _ = try hooks.create(event: "before_send", instructions: "fix", title: nil, agent: kai.id, chats: nil).get()
        let server = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), hooks: ClientHooks(link: { nil }), journal: Journal(url: nil), automations: automations, agents: agents, groups: groups)
        server.appHooks = hooks
        let removed = groupsRequest(server, "POST", "/v1/agents/remove", ["id": kai.id])
        XCTAssertEqual(removed.status, 200, removed.body)
        XCTAssertEqual(removed.json["ok"] as? Bool, true)
        let counts = try XCTUnwrap(removed.json["removed"] as? [String: Any])
        XCTAssertEqual(counts["automations"] as? Int, 2)
        XCTAssertEqual(counts["hooks"] as? Int, 1)
        XCTAssertEqual(counts["groups"] as? [Int], [solo.id])
        XCTAssertEqual(counts["removed"] as? [Int], [solo.id])
        XCTAssertEqual(counts["left"] as? [Int], [pair.id])
        XCTAssertEqual(automations.all.map(\.agent), [mia.id])
        XCTAssertTrue(hooks.all.isEmpty)
        XCTAssertEqual(groups.all.map(\.id), [pair.id])
        XCTAssertEqual(groups.group(pair.id)?.members, [mia.id])
        XCTAssertEqual(groupsRequest(server, "POST", "/v1/agents/remove", ["id": kai.id]).status, 404)

        let handler = TaskToolHandler(tasks: nil, automations: automations, agents: agents, appHooks: hooks, groups: groups, account: { _ in "42" })
        let reply = try XCTUnwrap(handler.call("remove_agent", body: try JSONSerialization.data(withJSONObject: ["agent": "Mia"])).body["result"] as? [String: Any])
        XCTAssertEqual(reply["removed"] as? String, "Mia")
        XCTAssertEqual(reply["automations"] as? Int, 1)
        XCTAssertEqual(reply["groups"] as? [Int], [pair.id])
        XCTAssertTrue(automations.all.isEmpty)
        XCTAssertTrue(groups.all.isEmpty)
    }
}

final class GroupMemberKeyTests: XCTestCase {
    func testMemberKeysResolveToTheGroupChatAndStillNameTheAgent() throws {
        let agents = CustomAgents(url: nil, journal: Journal(url: nil))
        let kai = try agents.create(name: "Kai", instructions: "Trips.").get()
        let mia = try agents.create(name: "Mia", instructions: "Food.").get()
        agents.noteConversation("42-1", for: kai.id)
        let key = kai.memberKey(in: "12345-7")
        XCTAssertEqual(key, kai.chatKey + "-in-12345-7")
        XCTAssertEqual(agents.conversation(forSession: key), "12345-7")
        XCTAssertEqual(agents.agent(forSession: key)?.id, kai.id)
        XCTAssertEqual(agents.conversation(forSession: kai.chatKey), "42-1", "the 1:1 binding stays")
        XCTAssertEqual(agents.conversation(forSession: kai.chatKey + "-side"), "42-1")
        XCTAssertEqual(agents.conversation(forSession: kai.chatKey + "-in-abc"), "42-1", "a bad chat falls back to the prefix rule")
        XCTAssertNil(CustomAgents.groupChat(forSession: "42"))

        let other = mia.memberKey(in: "12345-7")
        XCTAssertEqual(agents.member(forSession: key, running: [key]), kai.id)
        XCTAssertEqual(agents.member(forSession: key, running: [key, mia.memberKey(in: "999-2"), "42"]), kai.id)
        XCTAssertNil(agents.member(forSession: key, running: [key, other]), "two members of one chat can't be told apart")
        XCTAssertNil(agents.member(forSession: kai.chatKey, running: [kai.chatKey]))
        XCTAssertNil(agents.member(forSession: "agent-77-1-in-12345-7", running: []))
    }

    func testAgentParameterIsStrippedFromGuestsAndStampedOnlyForMembers() throws {
        let broker = ActionBroker(journal: Journal(url: nil))
        var member: Int? = 3
        var memberChat = "12345-7"
        broker.caller = { _ in ActionCaller(account: "12345-7", agent: member, agentChat: memberChat) }
        let lock = NSLock()
        var seen: [[String: Any]] = []
        let app = FakeApp(broker: broker) { request in
            lock.lock()
            seen.append(request.json["params"] as? [String: Any] ?? [:])
            lock.unlock()
            return .success(Data("{}".utf8))
        }
        defer { app.stop() }
        app.waitUntilConnected()
        _ = broker.call(action: "open_chat", paramsJSON: Data(#"{"chat":"42","_agent":9}"#.utf8))
        _ = broker.call(action: "open_chat", paramsJSON: Data(#"{"chat":"42","_agent":9}"#.utf8), fromAgent: true)
        memberChat = "12345-1"
        _ = broker.call(action: "open_chat", paramsJSON: Data(#"{"chat":"42","_agent":9}"#.utf8), fromAgent: true)
        member = nil
        _ = broker.call(action: "open_chat", paramsJSON: Data(#"{"chat":"42","_agent":9}"#.utf8), fromAgent: true)
        lock.lock()
        defer { lock.unlock() }
        XCTAssertEqual(seen.count, 4)
        XCTAssertNil(seen[0]["_agent"], "a guest can't name an agent")
        XCTAssertNil(seen[0]["_account"])
        XCTAssertEqual(seen[1]["_agent"] as? Int, 3)
        XCTAssertEqual(seen[1]["_account"] as? String, "12345-7")
        XCTAssertNil(seen[2]["_agent"], "the member's group chat must be the account")
        XCTAssertNil(seen[3]["_agent"])
    }
}

final class GroupToolsTests: XCTestCase {
    private func call(_ handler: TaskToolHandler, _ tool: String, _ body: [String: Any]) -> [String: Any] {
        return handler.call(tool, body: try! JSONSerialization.data(withJSONObject: body)).body
    }

    func testRoutinesMadeInAnAgentsSessionBelongToItAndToolsEditThem() throws {
        let agents = CustomAgents(url: nil, journal: Journal(url: nil))
        let kai = try agents.create(name: "Kai", instructions: "Trips.").get()
        let mia = try agents.create(name: "Mia", instructions: "Food.").get()
        let automations = Automations(url: nil, journal: Journal(url: nil), readMessages: { _, _ in .success(("Chat", [])) }, run: { _, _ in .success("") }, deliver: { _ in true })
        let hooks = AppHooks(url: nil, journal: Journal(url: nil))
        var session = kai.memberKey(in: "777")
        var account = "777"
        let handler = TaskToolHandler(tasks: nil, automations: automations, agents: agents, appHooks: hooks, account: { _ in account }, callingSession: { _ in session })
        XCTAssertEqual(call(handler, "schedule_task", ["title": "Elsewhere", "prompt": "x", "in_minutes": 5])["ok"] as? Bool, true)
        XCTAssertEqual(automations.all.last?.reportTo, "777")
        XCTAssertEqual(automations.all.last?.agent, kai.id, "a member's routine reports to the group chat and belongs to the member")
        account = "42"
        XCTAssertEqual(call(handler, "schedule_task", ["title": "Mismatch", "prompt": "x", "in_minutes": 5])["ok"] as? Bool, true)
        XCTAssertNil(automations.all.last?.agent, "a member key from another chat than the account doesn't own it")
        _ = automations.remove(id: automations.all.last!.id)
        _ = automations.remove(id: automations.all.last!.id)
        account = "777"
        XCTAssertEqual(call(handler, "schedule_task", ["title": "Digest", "prompt": "digest", "in_minutes": 5])["ok"] as? Bool, true)
        XCTAssertEqual(automations.all.last?.agent, kai.id)
        session = kai.chatKey + "-side"
        account = "42"
        XCTAssertEqual(call(handler, "watch_chat", ["chat": "Design"])["ok"] as? Bool, true)
        XCTAssertEqual(automations.all.last?.agent, kai.id)
        session = kai.chatKey
        XCTAssertEqual(call(handler, "create_hook", ["event": "before_send", "instructions": "fix"])["ok"] as? Bool, true)
        XCTAssertEqual(hooks.all.last?.agent, kai.id)
        XCTAssertEqual(call(handler, "schedule_task", ["title": "Other", "prompt": "x", "in_minutes": 5, "agent": "Mia"])["ok"] as? Bool, true)
        XCTAssertEqual(automations.all.last?.agent, mia.id, "an explicit agent wins")
        session = "42"
        XCTAssertEqual(call(handler, "schedule_task", ["title": "Main", "prompt": "x", "in_minutes": 5])["ok"] as? Bool, true)
        XCTAssertNil(automations.all.last?.agent)
        session = kai.sessionKey + "-automation-1"
        XCTAssertEqual(call(handler, "schedule_task", ["title": "From a run", "prompt": "x", "in_minutes": 5])["ok"] as? Bool, true)
        XCTAssertNil(automations.all.last?.agent)

        let watch = try XCTUnwrap(automations.all.first { $0.kind == .watch })
        XCTAssertEqual(call(handler, "update_automation", ["id": watch.id, "chat": "Design Team", "every_minutes": 30])["ok"] as? Bool, true)
        XCTAssertEqual(automations.all.first { $0.id == watch.id }?.chat, "Design Team")
        XCTAssertEqual(automations.all.first { $0.id == watch.id }?.everyMinutes, 30)
        XCTAssertEqual(call(handler, "update_automation", ["id": 999, "title": "x"])["ok"] as? Bool, false)
        let hook = try XCTUnwrap(hooks.all.first)
        XCTAssertEqual(call(handler, "update_hook", ["id": hook.id, "chats": ["123"], "title": "Grammar"])["ok"] as? Bool, true)
        XCTAssertEqual(hooks.all.first?.chats, ["123"])
        XCTAssertEqual(call(handler, "update_hook", ["id": hook.id, "chats": [String]()])["ok"] as? Bool, true)
        XCTAssertNil(hooks.all.first?.chats)
        XCTAssertEqual(hooks.all.first?.title, "Grammar")
    }

    func testGroupToolsCreateListUpdateAndRemove() throws {
        let agents = CustomAgents(url: nil, journal: Journal(url: nil))
        let kai = try agents.create(name: "Kai", instructions: "Trips.").get()
        let mia = try agents.create(name: "Mia", instructions: "Food.").get()
        let groups = AgentGroups(url: nil, journal: Journal(url: nil), agents: agents)
        let handler = TaskToolHandler(tasks: nil, automations: nil, agents: agents, groups: groups, account: { _ in "42" })
        let created = call(handler, "create_group", ["name": "Trip", "members": ["Mia", "\(kai.id)"], "summary": true])
        XCTAssertEqual(created["ok"] as? Bool, true, "\(created)")
        XCTAssertEqual(groups.all.first?.members, [mia.id, kai.id])
        XCTAssertEqual(groups.all.first?.summary, true)
        XCTAssertEqual(call(handler, "create_group", ["name": "Ghosts", "members": ["Nobody"]])["ok"] as? Bool, false)
        let listed = try XCTUnwrap((call(handler, "list_groups", [:])["result"] as? [String: Any])?["groups"] as? [[String: Any]])
        XCTAssertEqual(listed.first?["member_names"] as? [String], ["Mia", "Kai"])
        XCTAssertEqual(call(handler, "update_group", ["group": "trip", "members": ["Kai"], "discuss": true])["ok"] as? Bool, true)
        XCTAssertEqual(groups.all.first?.members, [kai.id])
        XCTAssertEqual(groups.all.first?.discuss, true)
        XCTAssertEqual(call(handler, "update_group", ["group": "nope"])["ok"] as? Bool, false)
        XCTAssertEqual(call(handler, "remove_group", ["group": "Trip"])["ok"] as? Bool, true)
        XCTAssertTrue(groups.all.isEmpty)
        let names = ToolCatalog.tasks.names
        for tool in ["create_group", "list_groups", "update_group", "remove_group", "update_automation", "update_hook"] {
            XCTAssertTrue(names.contains { $0 == tool || $0.hasSuffix("__" + tool) }, tool)
        }
    }
}
