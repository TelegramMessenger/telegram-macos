import XCTest
@testable import HarnessCore

final class UserMemoryTests: XCTestCase {
    private var clock = Date(timeIntervalSince1970: 1_800_000_000)

    private func make(_ url: URL? = nil) -> UserMemory {
        return UserMemory(url: url, journal: Journal(url: nil), now: { [unowned self] in self.clock })
    }

    func testAQuickLookupDoesNotWaitForSlowDeepMemory() throws {
        let memory = make()
        _ = try memory.remember("The user's flight to Berlin leaves from terminal 2", kind: .fact, source: "chat").get()
        let slowDeep: (String) -> [String] = { _ in
            Thread.sleep(forTimeInterval: 1)
            return ["- deep memory line"]
        }
        let started = Date()
        let quick = memory.context(for: "when does my flight to Berlin leave", chat: "1:1", includeMemories: true, deep: slowDeep, deepWait: 1.5, quick: true)
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.5, "a fast-lane message doesn't wait for deep memory")
        XCTAssertTrue(quick?.contains("terminal 2") == true, "what the Mac already has is still used")
        let full = Date()
        let normal = memory.context(for: "when does my flight to Berlin leave", chat: "1:1", includeMemories: true, deep: slowDeep, deepWait: 1.5)
        XCTAssertGreaterThan(Date().timeIntervalSince(full), 0.9, "other turns still wait for deep memory")
        XCTAssertTrue(normal?.contains("deep memory line") == true)
    }

    func testAMemorySavedBeforeTheRenameIsShownUnderTheNewName() throws {
        let memory = make()
        let old = try memory.remember("Prefers short answers", kind: .preference, source: "Teleharness").get()
        let chat = try memory.remember("Works from Dubai", kind: .fact, source: "chat").get()
        XCTAssertEqual(old.shownSource, "Dictator")
        XCTAssertEqual(old.json["source"] as? String, "Dictator")
        XCTAssertEqual(chat.shownSource, "chat")
    }

    func testAQuickLookupStillDeliversWhatDeepMemoryFoundTooLateLastTime() {
        let memory = make()
        memory.keepLateRecall(["- the deploy moved to Friday"], chat: "1:1")
        let quick = memory.context(for: "what's on for friday", chat: "1:1", includeMemories: true, deep: { _ in [] }, deepWait: 1.5, quick: true)
        XCTAssertTrue(quick?.contains("the deploy moved to Friday") == true, "a short message after a long one still gets the late recall")
        XCTAssertNil(memory.context(for: "what's on for friday", chat: "1:1", includeMemories: true, deep: { _ in [] }, deepWait: 1.5, quick: true), "it is delivered once")
    }

    func testDeepRecallAsksWithTheUserOwnWordsKeptShort() {
        XCTAssertEqual(UserMemory.recallQuery("[Updates since the user's last message: a long report]\n\nwhen does my flight to Berlin leave"), "when does my flight to Berlin leave")
        let quoted = UserMemory.recallQuery("[The user selected these messages: Anna: the dinner moved to Friday at Luigi's]\nwhat is this about?")
        XCTAssertTrue(quoted.hasPrefix("what is this about?"))
        XCTAssertTrue(quoted.contains("dinner moved to Friday"), "a short question keeps what it points at")
        let long = UserMemory.recallQuery("Planning the trip " + String(repeating: "with lots of detail ", count: 100) + "so which hotel did my sister recommend?")
        XCTAssertLessThanOrEqual(long.count, UserMemory.recallQueryLimit + 3)
        XCTAssertTrue(long.hasPrefix("Planning the trip"))
        XCTAssertTrue(long.hasSuffix("which hotel did my sister recommend?"))
    }

    func testLongMessagesWithoutSpacesStillGetARecallQuery() {
        let chinese = String(repeating: "我妹妹推荐的那家酒店在里斯本哪里", count: 30)
        let query = UserMemory.recallQuery(chinese)
        XCTAssertGreaterThan(query.count, 200, "Chinese, Japanese and Thai have no spaces to cut at")
        XCTAssertTrue(query.hasPrefix("我妹妹推荐"))
        XCTAssertEqual(ClientServer.commandPayload("/plan organize dinner with Anna"), "organize dinner with Anna")
        XCTAssertNil(ClientServer.commandPayload("/models"))
        XCTAssertNil(ClientServer.commandPayload("organize dinner"))
    }

    func testALateRecallOnlyJoinsARelatedOrShortFollowUp() {
        let memory = make()
        let now = Date()
        memory.keepLateRecall(["- the deploy moved to Friday"], query: "when is the release deploy planned", chat: "1:1", now: now)
        XCTAssertEqual(memory.takeLateRecall(chat: "1:1", for: "please write a long poem about autumn leaves falling in the park", now: now.addingTimeInterval(30)), [], "an unrelated message doesn't get it")
        memory.keepLateRecall(["- the deploy moved to Friday"], query: "when is the release deploy planned", chat: "1:1", now: now)
        XCTAssertEqual(memory.takeLateRecall(chat: "1:1", for: "and who is doing the deploy this week, and do we need a checklist for it", now: now.addingTimeInterval(30)), ["- the deploy moved to Friday"])
        memory.keepLateRecall(["- the deploy moved to Friday"], query: "when is the release deploy planned", chat: "1:1", now: now)
        XCTAssertEqual(memory.takeLateRecall(chat: "1:1", for: "and on monday?", now: now.addingTimeInterval(30)), ["- the deploy moved to Friday"], "a short follow-up continues the topic")
        memory.keepLateRecall(["- the deploy moved to Friday"], query: "when is the release deploy planned", chat: "1:1", now: now)
        XCTAssertEqual(memory.takeLateRecall(chat: "1:1", for: "and on monday?", now: now.addingTimeInterval(UserMemory.lateRecallLifetime + 1)), [], "a stale recall is dropped")
        memory.keepLateRecall(["- the deploy moved to Friday"], query: "when is the release deploy planned", chat: "1:1", now: now)
        XCTAssertEqual(memory.takeLateRecall(chat: "1:2", for: "and on monday?", now: now.addingTimeInterval(30)), [], "another chat never gets it")
    }

    func testAMemoryAlreadySentInThisSessionIsNotSentAgain() {
        let memory = make()
        let deep: (String) -> [String] = { _ in ["- the deploy moved to Friday"] }
        let first = memory.context(for: "when is the release deploy planned", chat: "1:1", includeMemories: true, deep: deep, deepWait: 1)
        XCTAssertTrue(first?.contains("the deploy moved to Friday") == true)
        XCTAssertNil(memory.context(for: "and when is the deploy review", chat: "1:1", includeMemories: true, deep: deep, deepWait: 1), "the session already has it")
        XCTAssertTrue(memory.context(for: "and when is the deploy review", chat: "1:2", includeMemories: true, deep: deep, deepWait: 1)?.contains("the deploy moved to Friday") == true, "another chat's session doesn't")
        XCTAssertTrue(memory.context(for: "when is the release deploy planned", chat: "1:1", includeMemories: false, deep: deep, deepWait: 1)?.contains("the deploy moved to Friday") == true, "a new session gets it again")
    }

    func testAFailedTurnLetsItsMemoriesBeSentAgain() {
        let memory = make()
        let deep: (String) -> [String] = { _ in ["- the deploy moved to Friday"] }
        XCTAssertNotNil(memory.context(for: "when is the release deploy planned", chat: "1:1", includeMemories: true, deep: deep, deepWait: 1))
        memory.forgetShown(chat: "1:1")
        XCTAssertTrue(memory.context(for: "when is the release deploy planned", chat: "1:1", includeMemories: true, deep: deep, deepWait: 1)?.contains("the deploy moved to Friday") == true, "the agent never saw them")
    }

    func testItemsTheSessionGotOnItsCardArentRepeatedAsRelated() throws {
        let memory = make()
        _ = try memory.remember("Sister Anna lives in Lisbon and works as a dentist", kind: .fact, source: "chat").get()
        XCTAssertNil(memory.context(for: "hi there, how are you doing today", chat: "1:1", includeMemories: false))
        XCTAssertNil(memory.context(for: "what does my sister Anna do in Lisbon as a dentist", chat: "1:1", includeMemories: true), "the card that started the session already has it")
        XCTAssertTrue(memory.context(for: "what does my sister Anna do in Lisbon as a dentist", chat: "1:2", includeMemories: true)?.contains("Sister Anna lives in Lisbon") == true)
    }

    func testKeywordsDontGlueWordsAcrossLines() {
        XCTAssertEqual(UserMemory.normalized("Ане\nзавтра, в 10:00"), "ане завтра в 10 00")
        XCTAssertEqual(UserMemory.normalized("Prefers answers in Russian!"), UserMemory.normalized("prefers answers in russian"))
    }

    func testRememberDeduplicatesAndRefusesSecrets() throws {
        let memory = make()
        let first = try memory.remember("Prefers answers in Russian", kind: .preference, source: "chat").get()
        let again = try memory.remember("prefers answers in russian!", kind: .preference, source: "chat").get()
        XCTAssertEqual(first.id, again.id)
        let longer = try memory.remember("Prefers answers in Russian, short and with examples", kind: .preference, source: "chat").get()
        XCTAssertEqual(longer.id, first.id, "a longer version updates the memory")
        XCTAssertEqual(memory.all.count, 1)
        XCTAssertThrowsError(try memory.remember("Card 4111 1111 1111 1111", source: "chat").get())
        XCTAssertThrowsError(try memory.remember("  ", source: "chat").get())
        XCTAssertThrowsError(try memory.remember(String(repeating: "a", count: 600), source: "chat").get())
        XCTAssertNoThrow(try memory.remember("Born in 1990, call at 10:30", source: "chat").get())
    }

    func testSearchCardAndPersistence() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("memory-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("memory.json")
        let memory = make(url)
        _ = try memory.remember("Name is Mikhail", kind: .profile, source: "chat").get()
        _ = try memory.remember("Anna is their sister in Berlin", kind: .person, source: "agent Call notes").get()
        _ = try memory.remember("Works on the Telegram macOS app", kind: .project, source: "chat").get()
        XCTAssertEqual(memory.search("where does Anna live").first?.text, "Anna is their sister in Berlin")
        XCTAssertTrue(memory.search("unrelated words here").isEmpty)
        XCTAssertEqual(memory.search("").count, 3)
        let card = try XCTUnwrap(memory.card())
        XCTAssertTrue(card.hasPrefix("- [profile] Name is Mikhail"), card)
        XCTAssertTrue(card.contains("- [person] Anna is their sister in Berlin"))
        XCTAssertLessThanOrEqual(try XCTUnwrap(memory.card(limit: 40)).count, 40)
        let reloaded = make(url)
        XCTAssertEqual(reloaded.all.map(\.text), memory.all.map(\.text))
        XCTAssertTrue(reloaded.forget(id: 1))
        XCTAssertFalse(reloaded.forget(id: 1))
        XCTAssertNil(make(nil).card())
    }

    func testDailyReviewAppliesOperations() throws {
        let memory = make()
        _ = try memory.remember("Lives in Moscow", kind: .profile, source: "chat").get()
        _ = try memory.remember("Likes long answers", kind: .preference, source: "chat").get()
        XCTAssertFalse(memory.dueForReflection)
        for index in 0 ..< UserMemory.reflectAfterTurns {
            memory.record(chat: "42", user: "message \(index)", reply: "ok")
        }
        memory.record(chat: "42", user: "[Agent Harness: compact this conversation]", reply: "summary")
        XCTAssertEqual(memory.turns.count, UserMemory.reflectAfterTurns, "harness prompts are not the user's words")
        XCTAssertTrue(memory.dueForReflection)
        let prompt = memory.reflectionPrompt()
        XCTAssertTrue(prompt.contains("#1 [profile] Lives in Moscow"))
        XCTAssertTrue(prompt.contains("User: message 5"))
        let applied = memory.applyReflection("""
        Here you go:
        [{"op":"update","id":1,"text":"Lives in Amsterdam since 2026"},{"op":"remove","id":2},{"op":"add","kind":"routine","text":"Works late, usually after 22:00"},{"op":"add","text":"PIN 123456789012"},{"op":"remove","id":99}]
        """)
        XCTAssertEqual(applied, 3)
        XCTAssertEqual(memory.all.map(\.text), ["Lives in Amsterdam since 2026", "Works late, usually after 22:00"])
        XCTAssertEqual(memory.all.last?.source, "daily review")
        XCTAssertFalse(memory.dueForReflection, "reviewed just now")
        clock += UserMemory.reflectEvery + 1
        XCTAssertFalse(memory.dueForReflection, "no new conversations since")
        XCTAssertEqual(memory.applyReflection("no json"), 0)
    }

    func testToolHandler() throws {
        let memory = make()
        var reviews = 0
        let handler = MemoryToolHandler(memory: memory) {
            reviews += 1
            return .success(2)
        }
        let saved = handler.call("remember", body: Data("{\"text\":\"Has a dog named Bublik\",\"kind\":\"fact\"}".utf8))
        XCTAssertEqual(saved.body["ok"] as? Bool, true)
        let recalled = (handler.call("recall", body: Data("{\"query\":\"dog\"}".utf8)).body["result"] as? [String: Any])?["memories"] as? [[String: Any]]
        XCTAssertEqual(recalled?.first?["text"] as? String, "Has a dog named Bublik")
        XCTAssertEqual(handler.call("update_memory", body: Data("{\"id\":1,\"text\":\"Has a dog named Bublik, a corgi\"}".utf8)).body["ok"] as? Bool, true)
        XCTAssertEqual(((handler.call("list_memory", body: Data("{}".utf8)).body["result"] as? [String: Any])?["count"] as? Int), 1)
        XCTAssertEqual(handler.call("review_memory", body: Data()).body["ok"] as? Bool, true)
        XCTAssertEqual(reviews, 1)
        XCTAssertEqual(handler.call("forget", body: Data("{\"id\":1}".utf8)).body["ok"] as? Bool, true)
        XCTAssertEqual(handler.call("forget", body: Data("{\"id\":1}".utf8)).body["ok"] as? Bool, false)
    }

    func testClientsCanListAndForgetMemories() throws {
        let memory = make()
        let saved = try memory.remember("Has a corgi", kind: .fact, source: "chat").get()
        let server = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), hooks: ClientHooks(link: { nil }), journal: Journal(url: nil), memory: memory)
        XCTAssertTrue(exchange("GET /v1/memory HTTP/1.1\r\n\r\n", serve: server.serve).body.contains("Has a corgi"))
        let body = "{\"id\":\(saved.id)}"
        XCTAssertTrue(exchange("POST /v1/memory/forget HTTP/1.1\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)", serve: server.serve).body.contains("\"ok\":true"))
        XCTAssertTrue(memory.all.isEmpty)
        XCTAssertTrue(exchange("POST /v1/memory/forget HTTP/1.1\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)", serve: server.serve).head.contains("404"))
        let unavailable = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), hooks: ClientHooks(link: { nil }), journal: Journal(url: nil))
        XCTAssertTrue(exchange("GET /v1/memory HTTP/1.1\r\n\r\n", serve: unavailable.serve).head.contains("404"))
    }

    func testNewSessionsCarryTheMemoryAndTurnsAreRecorded() throws {
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        let memory = make()
        _ = try memory.remember("Name is Mikhail", kind: .profile, source: "chat").get()
        link.memoryCard = { memory.card() }
        link.onTurn = { chat, user, reply in memory.record(chat: chat, user: user, reply: reply) }
        _ = try link.message(chat: "42", text: "hi")
        let first = String(decoding: hermes.requests.last?.body ?? Data(), as: UTF8.self)
        XCTAssertTrue(first.contains("What you remember about the user") && first.contains("Name is Mikhail"))
        _ = try link.message(chat: "42", text: "again")
        XCTAssertFalse(String(decoding: hermes.requests.last?.body ?? Data(), as: UTF8.self).contains("What you remember"), "only new sessions get the card")
        _ = try link.message(chat: "agent-1-1", text: "asked by another agent", remember: false)
        _ = try link.message(chat: "43", text: "a test request", record: false)
        XCTAssertTrue(String(decoding: hermes.requests.last?.body ?? Data(), as: UTF8.self).contains("Name is Mikhail"), "unrecorded requests still get the card")
        XCTAssertEqual(memory.turns.map(\.user), ["hi", "again"])
        XCTAssertTrue(memory.turns.first?.reply.hasSuffix("hi") == true)
        _ = try link.runDetached(key: "background-task-1", text: "task", timeout: 10)
        XCTAssertTrue(String(decoding: hermes.requests.last?.body ?? Data(), as: UTF8.self).contains("Name is Mikhail"))
        _ = try link.runDetached(key: "memory-review-1", text: "review", timeout: 10, memory: false)
        XCTAssertFalse(String(decoding: hermes.requests.last?.body ?? Data(), as: UTF8.self).contains("Name is Mikhail"))
    }

    func testNewSessionsListTheInstalledPluginsSoTheirGuidesGetRead() throws {
        let hermes = FakeHermes()
        let link = AgentLink(apiKey: "k", sessions: AgentSessions(url: nil), journal: Journal(url: nil), connect: hermes.connect)
        XCTAssertTrue(link.waitUntilReady(timeout: 5))
        var plugins: [(id: String, name: String, summary: String)] = []
        link.pluginsCard = { plugins }
        _ = try link.message(chat: "41", text: "hi")
        XCTAssertFalse(String(decoding: hermes.requests.last?.body ?? Data(), as: UTF8.self).contains("Plugins installed"), "no plugins, no block")
        plugins = [(id: "capy-facts", name: "Capy Facts", summary: "Answers capybara questions with one fun fact")]
        _ = try link.message(chat: "42", text: "tell me about capybaras")
        let first = String(decoding: hermes.requests.last?.body ?? Data(), as: UTF8.self)
        XCTAssertTrue(first.contains("Plugins installed in your VM") && first.contains("Capy Facts (capy-facts): Answers capybara questions"))
        XCTAssertTrue(first.contains("GUIDE.md first and follow it"))
        _ = try link.message(chat: "42", text: "again")
        XCTAssertFalse(String(decoding: hermes.requests.last?.body ?? Data(), as: UTF8.self).contains("Plugins installed"), "only new sessions get the list")
        _ = try link.runDetached(key: "background-task-9", text: "task", timeout: 10)
        XCTAssertTrue(String(decoding: hermes.requests.last?.body ?? Data(), as: UTF8.self).contains("Capy Facts"), "background tasks know the plugins too")
        _ = try link.runDetached(key: "memory-review-9", text: "review", timeout: 10, memory: false)
        XCTAssertFalse(String(decoding: hermes.requests.last?.body ?? Data(), as: UTF8.self).contains("Capy Facts"))
    }
}
