import XCTest
@testable import LocalAgent

final class LocalAgentGroupModelTests: LocalAgentTestCase {
    func testAgentJsonCarriesTheProfileFields() throws {
        let agent = try XCTUnwrap(LocalAgentCustomAgent(["id": 3, "name": "Kai", "instructions": "Plans trips. Keeps it short.", "speed": "deep", "folder": "~/work/agents/kai", "created": "2026-11-02T10:00:00Z", "avatar": ["emoji": "🐙", "palette": 4, "shape": 2], "role": "Plans trips", "routines": 2]))
        XCTAssertEqual(agent.speed, "deep")
        XCTAssertEqual(agent.created, ISO8601DateFormatter().date(from: "2026-11-02T10:00:00Z"))
        XCTAssertEqual(agent.avatar, LocalAgentAvatar(emoji: "🐙", palette: 4, shape: 2))
        XCTAssertEqual(agent.role, "Plans trips")
        XCTAssertEqual(agent.routines, 2)

        let old = try XCTUnwrap(LocalAgentCustomAgent(["id": 4, "name": "Old", "instructions": "x"]))
        XCTAssertEqual(old.speed, "auto")
        XCTAssertNil(old.created)
        XCTAssertEqual(old.avatar, LocalAgentAvatar.default(for: 4, group: false), "an older harness without avatars gets the same default it would draw")
        XCTAssertEqual(old.role, "")
        XCTAssertEqual(old.routines, 0)
        XCTAssertEqual(LocalAgentCustomAgent(id: 1, name: "A", instructions: "b"), LocalAgentCustomAgent(["id": 1, "name": "A", "instructions": "b"]))
        XCTAssertNil(LocalAgentCustomAgent(["name": "No id"]))
    }

    func testDefaultAvatarsFollowTheHarnessFormula() {
        XCTAssertEqual(LocalAgentAvatar.default(for: 1, group: false), LocalAgentAvatar(emoji: "🐧", palette: 1, shape: 0))
        XCTAssertEqual(LocalAgentAvatar.default(for: 4, group: false), LocalAgentAvatar(emoji: "🦁", palette: 4, shape: 1))
        XCTAssertEqual(LocalAgentAvatar.default(for: 13, group: false), LocalAgentAvatar(emoji: "🐶", palette: 1, shape: 4))
        XCTAssertEqual(LocalAgentAvatar.default(for: 2, group: true), LocalAgentAvatar(emoji: "🌋", palette: 2, shape: 0))
        XCTAssertEqual(LocalAgentAvatar(["emoji": "🦊", "palette": 40, "shape": -3]), LocalAgentAvatar(emoji: "🦊", palette: 11, shape: 0), "out of range values are clamped")
        XCTAssertNil(LocalAgentAvatar(["emoji": "", "palette": 1, "shape": 1]))
        XCTAssertNil(LocalAgentAvatar("🦊"))
        XCTAssertEqual(LocalAgentAvatar(LocalAgentAvatar(emoji: "🐝", palette: 3, shape: 5).json), LocalAgentAvatar(emoji: "🐝", palette: 3, shape: 5))
    }

    func testAutomationsAndHooksNameTheirAgent() throws {
        let automation = try XCTUnwrap(LocalAgentAutomation(["id": 2, "kind": "schedule", "title": "Digest", "instructions": "Summarize", "every_minutes": 1440, "paused": false, "runs": 3, "chat_key": "42-3", "next_run": "2026-11-03T15:00:00Z", "agent": 3]))
        XCTAssertEqual(automation.agent, 3)
        XCTAssertNil(LocalAgentAutomation(["id": 2, "kind": "watch", "title": "Watch", "chat_key": "42"])?.agent)

        let hook = try XCTUnwrap(LocalAgentHook(["id": 5, "event": "message_received", "title": "Design replies", "instructions": "Draft a reply", "paused": true, "runs": 7, "chats": ["12345", "-1001"], "agent": 3, "last_run": "2026-11-02T09:00:00Z"]))
        XCTAssertEqual(hook, LocalAgentHook(id: 5, event: "message_received", title: "Design replies", instructions: "Draft a reply", chats: [12345, -1001], paused: true, runs: 7, agent: 3, lastRun: ISO8601DateFormatter().date(from: "2026-11-02T09:00:00Z")))
        XCTAssertEqual(hook.appEvent, .messageReceived)
        let everywhere = try XCTUnwrap(LocalAgentHook(["id": 6, "event": "brand_new_event", "title": "New", "chats": "all"]))
        XCTAssertNil(everywhere.chats, "\"all\" means every chat")
        XCTAssertNil(everywhere.appEvent, "events this app doesn't know still list")
        XCTAssertFalse(everywhere.paused)
        XCTAssertEqual(everywhere.runs, 0)
        XCTAssertNil(everywhere.agent)
        XCTAssertNil(LocalAgentHook(["id": 7, "title": "No event"]))

        XCTAssertEqual(LocalAgentRoutine(["type": "hook", "id": 5, "event": "message_sent", "title": "Log", "agent": 3]).map { $0.agent }, 3)
        guard case let .automation(routine)? = LocalAgentRoutine(["type": "schedule", "id": 2, "kind": "schedule", "title": "Digest", "agent": 3, "paused": true]) else {
            return XCTFail("schedules are automations")
        }
        XCTAssertEqual(routine.kind, .schedule)
        XCTAssertEqual(LocalAgentRoutine.automation(routine).title, "Digest")
        XCTAssertTrue(LocalAgentRoutine.automation(routine).paused)
        XCTAssertNil(LocalAgentRoutine(["type": "hook", "id": 1]))
    }

    func testGroupStatusAndRemovalJson() throws {
        let group = try XCTUnwrap(LocalAgentGroup(["id": 2, "name": "Lisbon crew", "members": [3, 5, 7], "discuss": true, "summary": false, "avatar": ["emoji": "🪐", "palette": 1, "shape": 3], "created": "2026-11-02T10:00:00Z"]))
        XCTAssertEqual(group, LocalAgentGroup(id: 2, name: "Lisbon crew", members: [3, 5, 7], discuss: true, summary: false, avatar: LocalAgentAvatar(emoji: "🪐", palette: 1, shape: 3), created: ISO8601DateFormatter().date(from: "2026-11-02T10:00:00Z")))
        XCTAssertEqual(group.lead, 3)
        let bare = try XCTUnwrap(LocalAgentGroup(["id": 4, "name": "Bare"]))
        XCTAssertEqual(bare.members, [])
        XCTAssertNil(bare.lead)
        XCTAssertFalse(bare.discuss)
        XCTAssertEqual(bare.avatar, LocalAgentAvatar.default(for: 4, group: true))
        XCTAssertNil(LocalAgentGroup(["name": "No id"]))

        XCTAssertEqual(LocalAgentStatus(["phase": "ready", "features": ["groups", "profiles", "routines"]]).features, ["groups", "profiles", "routines"])
        XCTAssertEqual(LocalAgentStatus(["phase": "ready"]).features, [], "an older harness lists no features")
        XCTAssertEqual(LocalAgentRemovedAgent(["automations": 2, "hooks": 1, "groups": [4]]), LocalAgentRemovedAgent(automations: 2, hooks: 1, groups: [4]))
        XCTAssertEqual(LocalAgentRemovedAgent(nil), LocalAgentRemovedAgent())
    }
}

private final class OneShotHarness {
    let path: String
    let served: XCTestExpectation
    private let server: Int32
    private(set) var request = ""

    init(_ test: LocalAgentTestCase, name: String, status: String = "200 OK", contentType: String = "application/json", body: String) {
        path = NSTemporaryDirectory() + "\(name)-\(getpid()).sock"
        unlink(path)
        server = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let path = self.path
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: path.utf8)
            raw[path.utf8.count] = 0
        }
        let server = self.server
        XCTAssertEqual(withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(server, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }, 0)
        XCTAssertEqual(Darwin.listen(server, 1), 0)
        served = test.expectation(description: "served \(name)")
        DispatchQueue.global().async { [self] in
            let fd = accept(server, nil, nil)
            var on: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 65536)
            while true {
                if let separator = data.range(of: Data("\r\n\r\n".utf8)) {
                    let head = String(decoding: data[data.startIndex ..< separator.lowerBound], as: UTF8.self)
                    let length = head.components(separatedBy: "\r\n").first { $0.lowercased().hasPrefix("content-length:") }.flatMap { Int($0.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)) } ?? 0
                    if data.count - (separator.upperBound - data.startIndex) >= length {
                        break
                    }
                }
                let count = read(fd, &buffer, buffer.count)
                if count <= 0 {
                    break
                }
                data.append(buffer, count: count)
            }
            self.request = String(decoding: data, as: UTF8.self)
            let response = "HTTP/1.1 \(status)\r\nContent-Type: \(contentType)\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
            _ = response.withCString { write(fd, $0, strlen($0)) }
            close(fd)
            self.served.fulfill()
        }
    }

    var client: LocalAgentClient {
        return LocalAgentClient(socketPath: path, requirement: nil)
    }

    var json: [String: Any] {
        guard let range = request.range(of: "\r\n\r\n") else {
            return [:]
        }
        return (try? JSONSerialization.jsonObject(with: Data(request[range.upperBound...].utf8))) as? [String: Any] ?? [:]
    }

    func finish() {
        close(server)
        unlink(path)
    }
}

final class LocalAgentGroupClientTests: LocalAgentTestCase {
    private func event(_ line: String) -> LocalAgentGroupEvent? {
        return ((try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any]).flatMap(LocalAgentGroupEvent.init)
    }

    func testGroupLinesParse() {
        XCTAssertEqual(event(#"{"transcript": "hi all"}"#), .transcript("hi all"))
        XCTAssertEqual(event(#"{"agent": 3, "start": true, "round": 1}"#), .start(agent: 3, round: 1, summary: false))
        XCTAssertEqual(event(#"{"agent": 3, "delta": "Day"}"#), .delta(agent: 3, text: "Day"))
        XCTAssertEqual(event(#"{"agent": 3, "progress": {"step": "search"}}"#), .progress(agent: 3, ["step": "search"]))
        XCTAssertNotEqual(event(#"{"agent": 3, "progress": {"step": "search"}}"#), .progress(agent: 3, ["step": "read"]))
        XCTAssertEqual(event(#"{"agent": 3, "reply": "Day one", "round": 1}"#), .reply(agent: 3, text: "Day one", round: 1, summary: false))
        XCTAssertEqual(event(#"{"agent": 5, "silent": true, "round": 2}"#), .silent(agent: 5, round: 2, summary: false))
        XCTAssertEqual(event(#"{"agent": 3, "start": true, "summary": true}"#), .start(agent: 3, round: nil, summary: true))
        XCTAssertEqual(event(#"{"agent": 3, "silent": true, "summary": true}"#), .silent(agent: 3, round: nil, summary: true))
        XCTAssertNotEqual(event(#"{"agent": 3, "silent": true, "summary": true}"#), .silent(agent: 3, round: 1, summary: true))
        XCTAssertEqual(event(#"{"agent": 7, "error": "rate limited"}"#), .error(agent: 7, text: "rate limited"))
        XCTAssertEqual(event(#"{"agent": 7, "stopped": true}"#), .stopped(agent: 7))
        XCTAssertEqual(event(#"{"round": 2}"#), .round(2))
        XCTAssertEqual(event(#"{"agent": 3, "reply": "In short", "summary": true}"#), .reply(agent: 3, text: "In short", round: nil, summary: true))
        XCTAssertEqual(event(#"{"done": true, "answered": [3], "silent": [5]}"#), .done(LocalAgentGroupResult(answered: [3], silent: [5])))
        XCTAssertEqual(event(#"{"done": true, "answered": [3], "silent": [], "stopped": true}"#), .done(LocalAgentGroupResult(answered: [3], silent: [], stopped: true)))
        XCTAssertEqual(event(#"{"error": "This group was removed."}"#), .error(agent: nil, text: "This group was removed."))
        XCTAssertEqual(event(#"{"stopped": true}"#), .stopped(agent: nil))
        XCTAssertNil(event(#"{"agent": 3}"#))
        XCTAssertNil(event(#"{"hello": 1}"#))
    }

    func testGroupStreamDeliversInterleavedMembers() throws {
        let lines = [
            #"{"transcript": "plan Lisbon"}"#,
            #"{"agent": 3, "start": true, "round": 1}"#,
            #"{"agent": 5, "start": true, "round": 1}"#,
            #"{"agent": 3, "delta": "Day "}"#,
            #"{"agent": 5, "progress": {"step": "maps"}}"#,
            #"{"agent": 3, "delta": "one"}"#,
            #"{"agent": 3, "reply": "Day one", "round": 1}"#,
            #"{"agent": 5, "silent": true, "round": 1}"#,
            #"{"agent": 7, "start": true, "round": 1}"#,
            #"{"agent": 7, "error": "rate limited"}"#,
            #"{"round": 2}"#,
            #"{"agent": 3, "start": true, "round": 2}"#,
            #"{"agent": 3, "reply": "Still day one", "round": 2}"#,
            #"{"agent": 3, "start": true, "summary": true}"#,
            #"{"agent": 3, "reply": "In short: day one", "summary": true}"#,
            #"{"done": true, "answered": [3], "silent": [5]}"#
        ].joined(separator: "\n") + "\n"
        let harness = OneShotHarness(self, name: "lg-stream", contentType: "application/x-ndjson", body: lines)
        defer { harness.finish() }
        var events: [LocalAgentGroupEvent] = []
        let result = harness.client.streamGroup(chatKey: "42-7", group: 2, text: "plan a weekend in Lisbon", history: [AIAssistantGroupTurn(role: "user", text: "hi"), AIAssistantGroupTurn(role: "assistant", text: "hello", agent: 3, name: "Kai")], to: [3, 5], replyTo: 3, onEvent: { events.append($0) })
        wait(for: [harness.served], timeout: 5)
        XCTAssertEqual(result, .success(LocalAgentGroupResult(answered: [3], silent: [5])))
        XCTAssertEqual(events, [
            .transcript("plan Lisbon"),
            .start(agent: 3, round: 1, summary: false),
            .start(agent: 5, round: 1, summary: false),
            .delta(agent: 3, text: "Day "),
            .progress(agent: 5, ["step": "maps"]),
            .delta(agent: 3, text: "one"),
            .reply(agent: 3, text: "Day one", round: 1, summary: false),
            .silent(agent: 5, round: 1, summary: false),
            .start(agent: 7, round: 1, summary: false),
            .error(agent: 7, text: "rate limited"),
            .round(2),
            .start(agent: 3, round: 2, summary: false),
            .reply(agent: 3, text: "Still day one", round: 2, summary: false),
            .start(agent: 3, round: nil, summary: true),
            .reply(agent: 3, text: "In short: day one", round: nil, summary: true)
        ])
        XCTAssertTrue(harness.request.hasPrefix("POST /v1/groups/message HTTP/1.1"))
        let json = harness.json
        XCTAssertEqual(json["chat"] as? String, "42-7")
        XCTAssertEqual(json["group"] as? Int, 2)
        XCTAssertEqual(json["text"] as? String, "plan a weekend in Lisbon")
        XCTAssertEqual(json["to"] as? [Int], [3, 5])
        XCTAssertEqual(json["reply_to"] as? Int, 3)
        XCTAssertNil(json["stream"], "the group route always streams")
        let history = try XCTUnwrap(json["history"] as? [[String: Any]])
        XCTAssertEqual(history.count, 2)
        XCTAssertEqual(Set(history[0].keys), ["role", "text"])
        XCTAssertEqual(history[1]["agent"] as? Int, 3)
        XCTAssertEqual(history[1]["name"] as? String, "Kai")
    }

    func testGroupStreamFailures() {
        let removed = OneShotHarness(self, name: "lg-404", status: "404 Not Found", body: #"{"error": "This group was removed."}"#)
        var events: [LocalAgentGroupEvent] = []
        XCTAssertEqual(removed.client.streamGroup(chatKey: "42-7", group: 9, text: "hi", onEvent: { events.append($0) }), .failure(.agent("This group was removed.")))
        wait(for: [removed.served], timeout: 5)
        removed.finish()

        let cut = OneShotHarness(self, name: "lg-cut", contentType: "application/x-ndjson", body: #"{"agent": 3, "start": true, "round": 1}"# + "\n" + #"{"agent": 3, "delta": "Par"}"# + "\n")
        XCTAssertEqual(cut.client.streamGroup(chatKey: "42-7", group: 2, text: "hi", onEvent: { events.append($0) }), .failure(.agent(LocalAgentClient.groupTurnEndedEarly)), "a stream without done says it ended early")
        wait(for: [cut.served], timeout: 5)
        cut.finish()

        let stopped = OneShotHarness(self, name: "lg-stop", contentType: "application/x-ndjson", body: #"{"agent": 3, "stopped": true}"# + "\n" + #"{"stopped": true}"# + "\n")
        XCTAssertEqual(stopped.client.streamGroup(chatKey: "42-7", group: 2, text: "hi", onEvent: { events.append($0) }), .failure(.stopped))
        wait(for: [stopped.served], timeout: 5)
        stopped.finish()
        let halted = OneShotHarness(self, name: "lg-halt", contentType: "application/x-ndjson", body: #"{"agent": 3, "reply": "Day one", "round": 1}"# + "\n" + #"{"done": true, "answered": [3], "silent": [], "stopped": true}"# + "\n")
        XCTAssertEqual(halted.client.streamGroup(chatKey: "42-7", group: 2, text: "hi", onEvent: { events.append($0) }), .failure(.stopped), "a turn the user stopped ends stopped even though done arrives")
        wait(for: [halted.served], timeout: 5)
        halted.finish()

        let failed = OneShotHarness(self, name: "lg-fail", contentType: "application/x-ndjson", body: #"{"error": "transcription failed"}"# + "\n")
        XCTAssertEqual(failed.client.streamGroup(chatKey: "42-7", group: 2, text: "hi", onEvent: { events.append($0) }), .failure(.agent("transcription failed")))
        wait(for: [failed.served], timeout: 5)
        failed.finish()
        XCTAssertEqual(events, [.start(agent: 3, round: 1, summary: false), .delta(agent: 3, text: "Par"), .stopped(agent: 3), .reply(agent: 3, text: "Day one", round: 1, summary: false)])
    }

    func testSaveGroupSendsOnlyTheFieldsGiven() throws {
        let harness = OneShotHarness(self, name: "lg-save", body: #"{"ok": true, "group": {"id": 2, "name": "Crew", "members": [3, 5], "discuss": true, "summary": false, "avatar": {"emoji": "🪐", "palette": 1, "shape": 2}, "created": "2026-11-02T10:00:00Z"}}"#)
        defer { harness.finish() }
        let group = try harness.client.saveGroup(id: 2, discuss: true).get()
        wait(for: [harness.served], timeout: 5)
        XCTAssertEqual(group.members, [3, 5])
        XCTAssertTrue(harness.request.hasPrefix("POST /v1/groups HTTP/1.1"))
        XCTAssertEqual(harness.json as NSDictionary, ["id": 2, "discuss": true] as NSDictionary)
    }

    func testUpdateHookTellsEveryChatFromUnchanged() throws {
        let reply = #"{"ok": true, "hook": {"id": 5, "event": "message_received", "title": "Replies", "instructions": "Draft", "paused": false, "runs": 1, "chats": "all", "agent": 3}}"#
        for (chats, expected) in [(.some(nil), NSNull()), (.some([12, -100]), ["12", "-100"] as NSArray), (nil, nil)] as [([Int64]??, NSObject?)] {
            let harness = OneShotHarness(self, name: "lg-hook", body: reply)
            let hook = try harness.client.updateHook(id: 5, title: "Replies", chats: chats).get()
            wait(for: [harness.served], timeout: 5)
            harness.finish()
            XCTAssertNil(hook.chats)
            XCTAssertEqual(hook.agent, 3)
            XCTAssertEqual(harness.json["title"] as? String, "Replies")
            XCTAssertEqual(harness.json["chats"] as? NSObject, expected)
            XCTAssertEqual(harness.json["chats"] == nil, chats == nil)
        }
    }

    func testHooksListEveryHookWithItsFullJson() throws {
        let harness = OneShotHarness(self, name: "lg-hooks", body: #"{"hooks": [{"id": 4, "event": "message_received", "title": "Replies", "instructions": "Draft", "paused": true, "runs": 3, "chats": ["12"], "agent": 3}, {"id": 5, "event": "before_send", "title": "Polish", "instructions": "", "paused": false, "runs": 0, "chats": "all"}], "version": 7}"#)
        defer { harness.finish() }
        let hooks = try harness.client.hooks().get()
        wait(for: [harness.served], timeout: 5)
        XCTAssertTrue(harness.request.hasPrefix("GET /v1/hooks?all=1 HTTP/1.1"), "the plain route lists only active hooks for the hook runtime")
        XCTAssertEqual(hooks, [LocalAgentHook(id: 4, event: "message_received", title: "Replies", instructions: "Draft", chats: [12], paused: true, runs: 3, agent: 3), LocalAgentHook(id: 5, event: "before_send", title: "Polish", instructions: "", chats: nil, paused: false, runs: 0, agent: nil)])
    }

    func testProfileAndRemovalAnswers() throws {
        let profile = OneShotHarness(self, name: "lg-prof", body: #"{"agent": {"id": 3, "name": "Kai", "instructions": "Plans trips.", "role": "Plans trips", "routines": 2}, "routines": [{"type": "schedule", "id": 1, "kind": "schedule", "title": "Digest", "agent": 3}, {"type": "hook", "id": 4, "event": "message_received", "title": "Replies", "agent": 3}], "groups": [{"id": 2, "name": "Crew", "members": [3]}]}"#)
        let answer = try profile.client.agentProfile(id: 3).get()
        wait(for: [profile.served], timeout: 5)
        profile.finish()
        XCTAssertEqual(answer.agent.name, "Kai")
        XCTAssertEqual(answer.routines.map(\.title), ["Digest", "Replies"])
        XCTAssertEqual(answer.groups.map(\.id), [2])
        XCTAssertEqual(profile.json["id"] as? Int, 3)

        let missing = OneShotHarness(self, name: "lg-miss", status: "404 Not Found", body: #"{"error": "no agent 9"}"#)
        XCTAssertEqual(missing.client.agentProfile(id: 9).map { $0.agent }, .failure(.agent("no agent 9")))
        wait(for: [missing.served], timeout: 5)
        missing.finish()

        let removal = OneShotHarness(self, name: "lg-rm", body: #"{"ok": true, "removed": {"automations": 2, "hooks": 1, "groups": [4]}}"#)
        XCTAssertEqual(removal.client.removeAgent(id: 3), .success(LocalAgentRemovedAgent(automations: 2, hooks: 1, groups: [4])))
        wait(for: [removal.served], timeout: 5)
        removal.finish()
    }
}

final class LocalAgentGroupAccessTests: LocalAgentTestCase {
    private var url: URL!

    override func setUp() {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("group-access-\(UUID().uuidString).json")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: url)
    }

    func testNarrowestAccessIsTheStrictestOfTheMembers() {
        let scopes: [Int32: Set<String>] = [2: ["-100", "2"], 3: ["1"]]
        let scope: ([Int32]) -> Set<String> = { folders in folders.reduce(into: Set<String>()) { $0.formUnion(scopes[$1] ?? []) } }
        XCTAssertEqual(LocalAgentActionService.narrowest([AIAgentAccess(), AIAgentAccess(level: .ask), AIAgentAccess(level: .readOnly)], scope: scope).level, .readOnly)
        XCTAssertEqual(LocalAgentActionService.narrowest([AIAgentAccess(), AIAgentAccess(level: .ask)], scope: scope).level, .ask)
        let open = LocalAgentActionService.narrowest([AIAgentAccess(), AIAgentAccess()], scope: scope)
        XCTAssertEqual(open.level, .full)
        XCTAssertNil(open.allowedChats, "no member with a folder scope means no chat limit")
        XCTAssertEqual(LocalAgentActionService.narrowest([AIAgentAccess(folders: [2]), AIAgentAccess(), AIAgentAccess(folders: [2, 3])], scope: scope).allowedChats, ["-100", "2"], "only scoped members narrow the chats")
        XCTAssertEqual(LocalAgentActionService.narrowest([AIAgentAccess(folders: [2]), AIAgentAccess(folders: [3])], scope: scope).allowedChats, [])
        let empty = LocalAgentActionService.narrowest([], scope: scope)
        XCTAssertEqual(empty.level, .readOnly, "a group without members fails closed")
        XCTAssertEqual(empty.allowedChats, [])
    }

    func testGroupChatsUseTheMembersAccessAndNeverGeneral() {
        let write = LocalAgentPermissions.defaultActions.first { $0.value == .confirm }!.key
        let store = AIAgentAccessStore(url: url)
        store.set(AIAgentAccess(level: .readOnly), for: AIAgentAccess.key(agent: nil))
        store.set(AIAgentAccess(level: .readOnly), for: AIAgentAccess.key(agent: 3))
        store.set(AIAgentAccess(level: .ask, folders: [2]), for: AIAgentAccess.key(agent: 4))
        store.set(AIAgentAccess(folders: [3]), for: AIAgentAccess.key(agent: 10))
        let service = LocalAgentActionService(accessStore: store)
        let dispatcher = LocalAgentActionDispatcher(environment: FakeEnvironment(), permissions: { LocalAgentPermissions() })
        service.setConversationAgents(["42-6": 4], account: 42)
        service.setConversationGroups(["42-5": [3, 4], "42-8": [5, 6], "42-9": []], account: 42)
        service.setConversationGroups(["43-2": [3]], account: 43)

        let narrow = service.resolve(nil, chatKey: "42-5", caller: nil, dispatcher: dispatcher)
        XCTAssertNil(narrow.agent)
        XCTAssertEqual(narrow.policy?.rule(for: write), .deny)
        XCTAssertEqual(narrow.policy?.allowedChats, ["-100", "2"])

        let named = service.resolve(nil, chatKey: "42-5", caller: 4, dispatcher: dispatcher)
        XCTAssertEqual(named.agent, 4)
        XCTAssertEqual(named.policy?.rule(for: write), .confirm, "the calling member gets its own access")
        XCTAssertEqual(named.policy?.allowedChats, ["-100", "2"])

        let stranger = service.resolve(nil, chatKey: "42-5", caller: 9, dispatcher: dispatcher)
        XCTAssertEqual(stranger.agent, 9)
        XCTAssertEqual(stranger.policy, narrow.policy, "an _agent missing from a stale member list never widens the members' access")
        let narrower = service.resolve(nil, chatKey: "42-5", caller: 10, dispatcher: dispatcher)
        XCTAssertEqual(narrower.policy?.rule(for: write), .deny)
        XCTAssertEqual(narrower.policy?.allowedChats, [], "and its own limits narrow it further")

        let open = service.resolve(nil, chatKey: "42-8", caller: nil, dispatcher: dispatcher)
        XCTAssertNil(open.policy, "members with full access keep the harness policy, not General's read-only one")
        let base = LocalAgentPermissions(fullAccess: false)
        XCTAssertEqual(service.resolve(base, chatKey: "42-8", caller: 5, dispatcher: dispatcher).policy, base)
        let pending = service.resolve(nil, chatKey: "42-9", caller: nil, dispatcher: dispatcher)
        XCTAssertEqual(pending.policy?.rule(for: write), .deny, "a group published before its members are known fails closed")
        XCTAssertEqual(pending.policy?.allowedChats, [])
        XCTAssertEqual(service.resolve(nil, chatKey: "42-9", caller: 4, dispatcher: dispatcher).policy, service.policy(nil, agent: 4, dispatcher: dispatcher), "the named member's own access applies there")

        let unpublished = service.resolve(nil, chatKey: "42-11", caller: 5, dispatcher: dispatcher)
        XCTAssertEqual(unpublished.agent, 5)
        XCTAssertNil(unpublished.policy, "a member of a group the app hasn't published yet gets its own access, not General's read-only one")
        XCTAssertEqual(service.resolve(nil, chatKey: "42-11", caller: 4, dispatcher: dispatcher).policy?.rule(for: write), .confirm)
        XCTAssertNil(service.resolve(nil, chatKey: "42", caller: 5, dispatcher: dispatcher).policy, "a named member in General's key never gets General's access")

        XCTAssertEqual(service.resolve(nil, chatKey: "42-6", caller: nil, dispatcher: dispatcher).agent, 4)
        XCTAssertEqual(service.resolve(nil, chatKey: "42-6", caller: nil, dispatcher: dispatcher).policy, service.policy(nil, agent: 4, dispatcher: dispatcher))
        XCTAssertEqual(service.resolve(nil, chatKey: "42-6", caller: 4, dispatcher: dispatcher).policy, service.policy(nil, agent: 4, dispatcher: dispatcher))
        let mixed = service.resolve(nil, chatKey: "42-6", caller: 3, dispatcher: dispatcher)
        XCTAssertEqual(mixed.policy?.rule(for: write), .deny, "another agent named in a 1:1 agent chat gets the narrower of the two")
        XCTAssertEqual(mixed.policy?.allowedChats, ["-100", "2"])
        XCTAssertEqual(service.resolve(nil, chatKey: "42", caller: nil, dispatcher: dispatcher).policy?.rule(for: write), .deny, "General keeps its own access")
        XCTAssertNil(service.resolve(nil, chatKey: "42", caller: nil, dispatcher: dispatcher).agent)

        service.setConversationGroups([:], account: 42)
        XCTAssertNil(service.members(forChat: "42-5"), "each account's groups are replaced as a whole")
        XCTAssertEqual(service.members(forChat: "43-2"), [3], "other accounts keep theirs")
    }

    func testGuestParametersStripTheCallingAgent() {
        let split = LocalAgentActionService.guestParameters(["chat": "1", "_account": "42-5", "_hook": true, "_agent": 3])
        XCTAssertEqual(split.params as NSDictionary, ["chat": "1"] as NSDictionary)
        XCTAssertEqual(split.owner, "42-5")
        XCTAssertTrue(split.fromHook)
        XCTAssertEqual(split.caller, 3)
        XCTAssertEqual(LocalAgentActionService.guestParameters(["_agent": "7"]).caller, 7)
        let plain = LocalAgentActionService.guestParameters(["chat": "1"])
        XCTAssertNil(plain.caller)
        XCTAssertNil(plain.owner)
        XCTAssertFalse(plain.fromHook)
    }
}
