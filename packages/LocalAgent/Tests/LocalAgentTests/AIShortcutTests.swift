import XCTest
@testable import LocalAgent

final class AIShortcutScriptTests: LocalAgentTestCase {
    func testParsesEveryStepAndOutputs() throws {
        let script = """
        # Weekly digest
        input: topic | What about?
        run: search_messages {"chat": "{{chat_id}}", "query": "{{topic}}", "limit": 20} -> found
        require: Nothing about {{topic}}.
        ask: Summarize {{found}} for {{chat}} -> summary
        set: header = Digest {{date}}
        say: {{header}}
        confirm: Send it to {{chat}}?
        send: {{summary}}
        """
        let lines = try AIShortcutScript.parse(script).get()
        XCTAssertEqual(lines.map(\.step.keyword), ["input", "run", "require", "ask", "set", "say", "confirm", "send"])
        XCTAssertEqual(lines[1].output, "found")
        XCTAssertEqual(lines[3].output, "summary")
        XCTAssertEqual(lines[0].step, .input(name: "topic", prompt: "What about?"))
        XCTAssertEqual(lines[1].number, 3)
        XCTAssertTrue(AIShortcutScript.usesAgent(script))
        XCTAssertTrue(AIShortcutScript.needsChat(script))
        XCTAssertFalse(AIShortcutScript.usesAgent("run: unread_count"))
        XCTAssertFalse(AIShortcutScript.needsChat("run: unread_count\nsay: {{result}}"))
    }

    func testRejectsMistakesWithTheirLine() {
        let cases: [(String, Int, String)] = [
            ("", 1, "at least one step"),
            ("ask:", 1, "needs a prompt"),
            ("say: hi\nhello there", 2, "keyword: text"),
            ("jump: somewhere", 1, "unknown step"),
            ("run: read_messages {chat: 1}", 1, "JSON object"),
            ("run: 12", 1, "action name"),
            ("say: {{missing}}", 1, "isn't defined"),
            ("say: {{later}}\nset: later = 1", 1, "isn't defined"),
            ("input: | question", 1, "needs a name"),
            ("set: = 3", 1, "name = value"),
            (String(repeating: "say: x\n", count: 41), 41, "at most"),
        ]
        for (script, line, message) in cases {
            guard case let .failure(error) = AIShortcutScript.parse(script) else {
                XCTFail("accepted: \(script)")
                continue
            }
            XCTAssertEqual(error.line, line, script)
            XCTAssertTrue(error.message.contains(message), "\(script): \(error.message)")
        }
    }

    func testCheckCatchesWrongActionsAndParameters() throws {
        let tools = LocalAgentCatalog.tools
        let read = try XCTUnwrap(tools.first { $0.name == "read_messages" })
        XCTAssertTrue(read.signature.hasPrefix("read_messages(chat*,"), read.signature)
        XCTAssertNil(AIShortcutScript.check("run: read_messages {\"chat\": \"{{chat_id}}\", \"limit\": 20}\nask: sum up {{result}}", tools: tools))
        XCTAssertEqual(AIShortcutScript.check("say: ok\nrun: teleport {}", tools: tools)?.line, 2)
        XCTAssertTrue(AIShortcutScript.check("run: list_chats {\"unread_only\": true}", tools: tools)?.message.contains("has no parameter unread_only") == true)
        XCTAssertTrue(AIShortcutScript.check("run: read_messages {\"limit\": 5}", tools: tools)?.message.contains("needs chat") == true)
        XCTAssertNotNil(AIShortcutScript.check("ask:", tools: tools), "syntax errors come first")
        for template in AIShortcutSuggester.templates {
            XCTAssertNil(AIShortcutScript.check(template.script, tools: tools), template.id)
        }
        XCTAssertFalse(LocalAgentActionService.actionSignatures.isEmpty)
    }

    func testInterpolatesTextAndTypedJSON() throws {
        let values = ["chat_id": "12345", "topic": "say \"hi\"", "result": "x"]
        XCTAssertEqual(AIShortcutScript.interpolate("About {{topic}} in {{ chat_id }} {{unknown}}!", values), "About say \"hi\" in 12345 !")
        let object = try XCTUnwrap(AIShortcutScript.interpolate(json: "{\"chat\": \"{{chat_id}}\", \"query\": \"{{topic}} now\", \"nested\": [\"{{topic}}\"], \"limit\": 5}", values))
        XCTAssertEqual(object["chat"] as? Int64, 12345, "a lone numeric variable becomes a number")
        XCTAssertEqual(object["query"] as? String, "say \"hi\" now", "quotes in values can't break the JSON")
        XCTAssertEqual(object["nested"] as? [String], ["say \"hi\""])
        XCTAssertEqual(object["limit"] as? Int, 5)
    }
}

final class AIShortcutRunnerTests: LocalAgentTestCase {
    final class Host: AIShortcutHost {
        var actions: [(String, [String: Any])] = []
        var asked: [(String, String)] = []
        var written: [String] = []
        var said: [String] = []
        var inputs: [String?] = []
        var confirmAnswer = true
        var replies: [String?] = []
        var results: [String: Result<Any, LocalAgentActionError>] = [:]

        func perform(action: String, params: [String: Any], completion: @escaping (Result<Any, LocalAgentActionError>) -> Void) {
            actions.append((action, params))
            completion(results[action] ?? .success(["ok": true]))
        }

        func ask(_ prompt: String, title: String, completion: @escaping (String?) -> Void) {
            asked.append((prompt, title))
            completion(replies.isEmpty ? "answer" : replies.removeFirst())
        }

        func write(_ prompt: String, completion: @escaping (String?) -> Void) {
            written.append(prompt)
            completion(replies.isEmpty ? "written" : replies.removeFirst())
        }

        func input(_ prompt: String, completion: @escaping (String?) -> Void) {
            completion(inputs.isEmpty ? nil : inputs.removeFirst())
        }

        func confirm(_ text: String, completion: @escaping (Bool) -> Void) {
            completion(confirmAnswer)
        }

        func say(_ text: String) {
            said.append(text)
        }
    }

    func run(_ script: String, host: Host, chat: (title: String, id: Int64)? = ("Anna", 42)) -> AIShortcutOutcome {
        var outcome: AIShortcutOutcome?
        let runner = AIShortcutRunner(shortcut: AIShortcut(title: "Test", script: script), chat: chat, host: host)
        runner.start { outcome = $0 }
        return outcome ?? .cancelled
    }

    func testRunsStepsInOrderPassingResults() {
        let host = Host()
        host.results["unread_count"] = .success(["messages": 3, "chats": 1])
        host.inputs = ["budget"]
        host.replies = ["Short summary"]
        let outcome = run("""
        input: topic | Topic?
        run: unread_count -> unread
        ask: Tell me about {{topic}} in {{chat}} given {{unread}} -> summary
        say: Done: {{summary}}
        send: {{summary}}
        """, host: host)
        XCTAssertEqual(outcome, .finished("Short summary"), "send keeps the last result")
        XCTAssertEqual(host.actions.map(\.0), ["unread_count", "send_message"])
        XCTAssertEqual(host.asked.first?.0, "Tell me about budget in Anna given {\"chats\":1,\"messages\":3}")
        XCTAssertEqual(host.asked.first?.1, "Test")
        XCTAssertEqual(host.said, ["Done: Short summary"])
        XCTAssertEqual(host.actions.last?.1["chat"] as? Int64, 42)
        XCTAssertEqual(host.actions.last?.1["text"] as? String, "Short summary")
    }

    func testRunWithoutAgentSpendsNoTokens() {
        let host = Host()
        host.results["search_messages"] = .success(["messages": [["id": 1]]])
        XCTAssertEqual(run("run: search_messages {\"chat\": \"{{chat_id}}\", \"type\": \"link\"}\nsay: {{result}}", host: host), .finished("{\"messages\":[{\"id\":1}]}"))
        XCTAssertTrue(host.asked.isEmpty)
        XCTAssertEqual(host.actions.first?.1["chat"] as? Int64, 42)
    }

    func testFocusedRunWorksOnTheRepliedMessageOnly() {
        let host = Host()
        let quote = AIAssistantRecord.Quote(peer: 42, namespace: 0, id: 7, chat: "News", author: "Anna", text: "KuCoin leaves Russia")
        var outcome: AIShortcutOutcome?
        AIShortcutRunner(shortcut: AIShortcutSuggester.template("factcheck")!.shortcut, chat: ("News", 42), host: host, focus: quote).start { outcome = $0 }
        XCTAssertEqual(outcome, .finished("answer"))
        XCTAssertEqual(host.actions.map(\.0), ["get_messages"], "only the picked message is fetched")
        XCTAssertEqual(host.actions[0].1["message_ids"] as? [Int], [7])
        XCTAssertEqual(host.asked.count, 1)
        XCTAssertTrue(host.asked[0].0.hasPrefix("The user picked one message in News"))
        XCTAssertTrue(host.asked[0].0.contains("Anna (message 7): KuCoin leaves Russia"))
    }

    func testShortcutOnAnAssistantChatMessageUsesItsTextWithoutFetching() {
        let host = Host()
        let quote = AIAssistantRecord.Quote(peer: 9_990_777_001, namespace: AIAssistantRecord.Quote.assistantNamespace, id: 12, chat: "Trip plans", author: "AI Assistant", text: "Book the 9:40 train to Lyon")
        var outcome: AIShortcutOutcome?
        AIShortcutRunner(shortcut: AIShortcutSuggester.template("factcheck")!.shortcut, chat: ("Trip plans", 42), host: host, focus: quote).start { outcome = $0 }
        XCTAssertEqual(outcome, .finished("answer"))
        XCTAssertTrue(host.actions.isEmpty, "nothing is fetched from Telegram: \(host.actions.map(\.0))")
        XCTAssertEqual(host.asked.count, 1)
        XCTAssertTrue(host.asked[0].0.hasPrefix("The user picked one message in Trip plans"))
        XCTAssertTrue(host.asked[0].0.contains("Book the 9:40 train to Lyon"))
    }

    func testEveryStarterStaysOnThePickedMessage() {
        let quote = AIAssistantRecord.Quote(peer: 42, namespace: 0, id: 7, chat: "News", author: "Anna", text: "KuCoin leaves Russia")
        for template in AIShortcutSuggester.templates {
            let host = Host()
            host.results["get_messages"] = .success(["messages": [["id": 7, "text": "KuCoin leaves Russia"]]])
            var outcome: AIShortcutOutcome?
            AIShortcutRunner(shortcut: template.shortcut, chat: ("News", 42), host: host, focus: quote).start { outcome = $0 }
            XCTAssertNotNil(outcome, template.id)
            XCTAssertTrue(host.actions.allSatisfy { $0.0 == "get_messages" }, "\(template.id) read the chat: \(host.actions.map(\.0))")
            for prompt in host.asked.map(\.0) + host.written {
                XCTAssertTrue(prompt.hasPrefix("The user picked one message"), template.id)
                XCTAssertTrue(prompt.contains("KuCoin leaves Russia"), template.id)
            }
        }
    }

    func testWriteRunsOneModelCallOnTheFetchedDataWithoutTheAgent() {
        let host = Host()
        host.results["read_messages"] = .success(["messages": [["from": "Anna", "text": "lunch at 2?"]]])
        host.replies = ["Anna asks about lunch at 2."]
        let summary = AIShortcutSuggester.template("summary")!.shortcut
        var outcome: AIShortcutOutcome?
        AIShortcutRunner(shortcut: summary, chat: ("Anna", 42), host: host).start { outcome = $0 }
        XCTAssertEqual(outcome, .finished("Anna asks about lunch at 2."))
        XCTAssertTrue(host.asked.isEmpty, "the starter never wakes the agent")
        XCTAssertEqual(host.actions.first?.0, "read_messages")
        XCTAssertEqual(host.actions.first?.1["chat"] as? Int64, 42)
        XCTAssertEqual(host.written.count, 1)
        XCTAssertTrue(host.written[0].contains("lunch at 2?"), "the data goes into the one model call")
        XCTAssertFalse(AIShortcutScript.usesAgent(summary.script))
        XCTAssertTrue(AIShortcutScript.usesModel(summary.script))
        XCTAssertFalse(AIShortcutScript.usesModel("run: unread_count"))
        guard case .failure = AIShortcutScript.parse("write:") else {
            return XCTFail("write needs a prompt")
        }

        let empty = Host()
        empty.results["search_messages"] = .success(["messages": [Any]()])
        var linksOutcome: AIShortcutOutcome?
        AIShortcutRunner(shortcut: AIShortcutSuggester.template("links")!.shortcut, chat: ("Anna", 42), host: empty).start { linksOutcome = $0 }
        guard case .failed = linksOutcome else {
            return XCTFail("no links stops before spending tokens")
        }
        XCTAssertTrue(empty.written.isEmpty)
    }

    func testStopsCleanly() {
        let declined = Host()
        declined.confirmAnswer = false
        XCTAssertEqual(run("confirm: Go?\nsend: hi", host: declined), .cancelled)
        XCTAssertTrue(declined.actions.isEmpty, "nothing runs after a declined confirm")

        let empty = Host()
        empty.results["search_messages"] = .success(["messages": []])
        XCTAssertEqual(run("run: search_messages {}\nrequire: No links yet.\nask: x", host: empty), .failed(line: 2, message: "No links yet."))
        XCTAssertTrue(empty.asked.isEmpty)

        let failing = Host()
        failing.results["read_messages"] = .failure(.chatNotFound("x"))
        guard case let .failed(line, message) = run("say: start\nrun: read_messages {\"chat\": 1}\nsay: never", host: failing) else {
            return XCTFail("a failed action stops the shortcut")
        }
        XCTAssertEqual(line, 2)
        XCTAssertTrue(message.hasPrefix("read_messages:"))
        XCTAssertEqual(failing.said, ["start"])

        let silent = Host()
        silent.replies = [nil]
        XCTAssertEqual(run("ask: hi\nsay: never", host: silent), .failed(line: 1, message: "The agent didn't answer."))

        let noInput = Host()
        XCTAssertEqual(run("input: name | Who?\nsay: {{name}}", host: noInput), .cancelled)

        guard case .failed = run("send: hello", host: Host(), chat: nil) else {
            return XCTFail("chat steps need a chat")
        }
        XCTAssertEqual(run("say: {{date}}", host: Host(), chat: nil), .finished(""))
    }

    func testEmptyResults() {
        for empty in ["", " [] ", "{}", "null", "{\"messages\":[]}", "{\"messages\":[],\"count\":0}"] {
            XCTAssertTrue(AIShortcutRunner.isEmpty(empty), empty)
        }
        for full in ["hi", "{\"messages\":[1]}", "{\"name\":\"x\"}"] {
            XCTAssertFalse(AIShortcutRunner.isEmpty(full), full)
        }
        XCTAssertEqual(AIShortcutRunner.clip(String(repeating: "a", count: AIShortcutRunner.resultLimit + 1000)).count, AIShortcutRunner.resultLimit + 1)
    }

    func testTemplatesAreValid() {
        for template in AIShortcutSuggester.templates {
            XCTAssertNoThrow(try AIShortcutScript.parse(template.script).get(), template.id)
            XCTAssertTrue(template.needsChat, template.id)
        }
    }
}

final class AIShortcutStoreTests: LocalAgentTestCase {
    func testLearnsPatternsWithoutTokens() {
        let store = AIShortcutStore(file: nil)
        let anna = AIShortcutStore.scope(peer: 42, conversation: 3)
        XCTAssertEqual(anna, "peer:42")
        XCTAssertEqual(AIShortcutStore.scope(peer: nil, conversation: 3), "chat:3")
        store.learn("Сделай саммари чата", in: anna)
        XCTAssertTrue(store.suggestions(in: anna, hasChat: true).isEmpty, "one ask is not a pattern")
        store.learn("can you summarize this?", in: anna)
        XCTAssertEqual(store.suggestions(in: anna, hasChat: true).map(\.id), ["template-summary"])
        XCTAssertTrue(store.suggestions(in: anna, hasChat: false).isEmpty, "chat shortcuts need a chat")

        let bob = AIShortcutStore.scope(peer: 7, conversation: 4)
        XCTAssertTrue(store.suggestions(in: bob, hasChat: true).isEmpty)
        store.learn("summary please", in: bob)
        store.learn("tldr", in: AIShortcutStore.scope(peer: 8, conversation: 5))
        XCTAssertEqual(store.suggestions(in: bob, hasChat: true).map(\.id), ["template-summary"], "used in many chats, it's suggested everywhere")

        store.hide("template-summary", in: anna)
        XCTAssertTrue(store.suggestions(in: anna, hasChat: true).isEmpty)
        store.learn("/new", in: anna)
        store.learn("   ", in: anna)
    }

    func testRepeatedPromptsBecomeSuggestions() throws {
        let store = AIShortcutStore(file: nil)
        let scope = "peer:1"
        store.learn("Check the weather in Dubai", in: scope)
        store.learn("check the weather in dubai!", in: scope)
        let suggestion = try XCTUnwrap(store.suggestions(in: scope, hasChat: true).first)
        XCTAssertTrue(suggestion.id.hasPrefix("repeat-"))
        XCTAssertEqual(suggestion.title, "Check the weather in")
        XCTAssertEqual(suggestion.script, "ask: check the weather in dubai!")
        XCTAssertEqual(store.suggestion(suggestion.id, in: scope), suggestion)
        store.learn("ok", in: scope)
        store.learn("ok", in: scope)
        XCTAssertEqual(store.suggestions(in: scope, hasChat: true).count, 1, "tiny messages aren't patterns")
    }

    func testRepeatedQuestionsAnsweredByReadsReplayWithoutTheAgent() throws {
        let store = AIShortcutStore(file: nil)
        let scope = "chat:3"
        store.learn("How many unread messages do I have?", in: scope)
        store.observe(action: "unread_count", params: [:], in: scope)
        store.learn("how many unread messages do I have", in: scope)
        store.observe(action: "unread_count", params: [:], in: scope)
        let fast = try XCTUnwrap(store.suggestions(in: scope, hasChat: false).first)
        XCTAssertEqual(fast.script.components(separatedBy: "\n").first, "run: unread_count {} -> data1")
        XCTAssertTrue(fast.script.contains("write: Answer this request briefly"))
        XCTAssertTrue(fast.script.contains("\"how many unread messages do I have\". Data: {{data1}}"))
        XCTAssertFalse(AIShortcutScript.usesAgent(fast.script), "a learned read runs its action and one small write call")
        XCTAssertNil(AIShortcutScript.check(fast.script, tools: LocalAgentCatalog.tools))

        store.learn("which folders do I have and what is in them", in: scope)
        store.observe(action: "list_folders", params: [:], in: scope)
        store.observe(action: "list_chats", params: ["folder": "Work", "limit": 20], in: scope)
        store.observe(action: "list_folders", params: [:], in: scope)
        store.learn("Which folders do I have and what is in them?", in: scope)
        store.observe(action: "list_folders", params: [:], in: scope)
        store.observe(action: "list_chats", params: ["folder": "Work", "limit": 20], in: scope)
        let two = try XCTUnwrap(store.suggestions(in: scope, hasChat: false).first { $0.title.hasPrefix("Which folders") })
        XCTAssertTrue(two.script.contains("run: list_chats {\"folder\":\"Work\",\"limit\":20} -> data2"), "steps keep their order and repeated calls run once")
        XCTAssertTrue(two.script.contains("Data: {{data1}} {{data2}}"))

        store.learn("tidy up the old project chat please", in: scope)
        store.observe(action: "mark_read", params: ["chat": "1"], in: scope)
        store.learn("tidy up the old project chat please", in: scope)
        store.observe(action: "unread_count", params: [:], in: scope)
        store.observe(action: "mark_read", params: ["chat": "1"], in: scope)
        let write = try XCTUnwrap(store.suggestions(in: scope, hasChat: false).first { $0.title.hasPrefix("Tidy up") })
        XCTAssertEqual(write.script, "ask: tidy up the old project chat please", "anything that changes Telegram stays with the agent")

        store.learn("set my quick reaction to fire", in: scope)
        store.observe(action: "quick_reaction", params: ["emoji": "🔥"], in: scope)
        store.learn("set my quick reaction to fire", in: scope)
        store.observe(action: "quick_reaction", params: ["emoji": "🔥"], in: scope)
        XCTAssertTrue(try XCTUnwrap(store.suggestions(in: scope, hasChat: false).first { $0.title.hasPrefix("Set my") }).script.hasPrefix("ask:"), "a getter used as a setter isn't replayed")
        XCTAssertNotNil(AIShortcutSuggester.replayStep(action: "quick_reaction", params: [:]))

        store.learn("what is my stars balance today", in: scope)
        store.learn("what is my stars balance today", in: scope)
        store.observe(action: "stars_balance", params: [:], in: scope, now: Date().addingTimeInterval(AIShortcutStore.observeWindow + 1))
        XCTAssertTrue(try XCTUnwrap(store.suggestions(in: scope, hasChat: false).first { $0.title.hasPrefix("What is my") }).script.hasPrefix("ask:"), "late actions belong to something else")
        XCTAssertNil(AIShortcutSuggester.replayStep(action: "read_messages", params: ["query": "{{x}}"]))
        XCTAssertNil(AIShortcutSuggester.replayScript(prompt: "x", steps: []))
    }

    func testChipMenusFollowTheChipAndChangeTheStore() throws {
        XCTAssertEqual(AIShortcutChipMenu.actions(.suggested, isRunning: false), [.keep, .edit, .separator, .hide])
        XCTAssertEqual(AIShortcutChipMenu.actions(.pinned, isRunning: false), [.edit, .library, .separator, .remove, .delete])
        XCTAssertEqual(AIShortcutChipMenu.actions(.pinned, isRunning: true).first, .stop, "a running shortcut can be stopped first")

        let store = AIShortcutStore(file: nil)
        let scope = "peer:7"
        store.learn("summarize the last day", in: scope)
        store.learn("Summarize the last day", in: scope)
        let suggested = try XCTUnwrap(store.chips(in: scope, hasChat: true).first { $0.kind == .suggested }?.shortcut)
        XCTAssertTrue(AIShortcutChipMenu.apply(.keep, to: suggested, in: scope, store: store))
        let kept = try XCTUnwrap(store.pinned.first)
        XCTAssertEqual(kept.script, suggested.script)
        XCTAssertFalse(store.chips(in: scope, hasChat: true).contains { $0.kind == .suggested && $0.shortcut.script == suggested.script }, "a kept suggestion shows once, as pinned")

        store.learn("translate to english please", in: scope)
        store.learn("translate to english please", in: scope)
        let other = try XCTUnwrap(store.suggestions(in: scope, hasChat: true).first { $0.id == "template-translate" })
        AIShortcutChipMenu.apply(.hide, to: other, in: scope, store: store)
        XCTAssertFalse(store.suggestions(in: scope, hasChat: true).contains { $0.id == other.id }, "Don't Suggest hides it in this chat")

        XCTAssertEqual(store.chips(in: "peer:8", hasChat: true).first?.shortcut.id, kept.id, "a kept shortcut shows in every chat")
        XCTAssertEqual(AIShortcutChipMenu.deleteInformation(kept, store: store), "It's removed from the library and from every chat.")
        AIShortcutChipMenu.apply(.remove, to: kept, in: scope, store: store)
        XCTAssertFalse(store.isPinned(kept.id))
        XCTAssertNotNil(store.shortcut(kept.id), "Remove from All Chats keeps it in the library")
        XCTAssertEqual(AIShortcutChipMenu.deleteInformation(kept, store: store), "It's removed from the library.")
        AIShortcutChipMenu.apply(.delete, to: kept, in: scope, store: store)
        XCTAssertNil(store.shortcut(kept.id))
        XCTAssertEqual(store.pinned, [])
        XCTAssertFalse(AIShortcutChipMenu.apply(.edit, to: kept, in: scope, store: store), "UI-only actions leave the store alone")
    }

    func testStartersAreAddedToEveryChatOnce() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("shortcuts.json")
        AIAssistantTestStorage.configure(file.deletingLastPathComponent())
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let store = AIShortcutStore(file: file)
        let titles = ["Fact-check", "Summary", "What did I miss", "Draft reply"]
        XCTAssertEqual(store.shortcuts.map(\.title), titles)
        XCTAssertEqual(store.pinned.map(\.title), titles)
        XCTAssertEqual(store.starters.count, AIShortcutSuggester.templates.count - titles.count, "the other starters stay in Starters")
        XCTAssertFalse(store.shortcuts.contains { $0.id.hasPrefix("template-") })

        let removed = store.shortcuts[1]
        store.delete(removed.id)
        let reloaded = AIShortcutStore(file: file)
        XCTAssertEqual(reloaded.shortcuts.count, titles.count - 1, "a deleted starter doesn't come back")
        XCTAssertTrue(reloaded.starters.map(\.title).contains(removed.title))
        XCTAssertTrue(AIShortcutStore(file: nil).shortcuts.isEmpty)
    }

    func testStartersSkipOnesTheUserAlreadyHasUnderTheSameName() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("shortcuts.json")
        AIAssistantTestStorage.configure(file.deletingLastPathComponent())
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let mine = #"{"shortcuts":[{"id":"mine","title":"Fact-check","icon":"🔎","script":"ask: check {{chat}}","created":0,"updated":0}],"pins":{"all":["mine"]},"hidden":{},"usage":{},"repeats":{}}"#
        try Data(mine.utf8).write(to: file)
        let store = AIShortcutStore(file: file)
        XCTAssertEqual(store.shortcuts.filter { $0.title == "Fact-check" }.map(\.id), ["mine"])
        XCTAssertEqual(store.shortcuts.map(\.title), ["Fact-check", "Summary", "What did I miss", "Draft reply"])
    }

    func testMovingAShortcutReordersTheChips() {
        let store = AIShortcutStore(file: nil)
        let a = store.save(AIShortcut(title: "A", icon: "🅰️", script: "say: a"))
        let b = store.save(AIShortcut(title: "B", icon: "🅱️", script: "say: b"))
        let c = store.save(AIShortcut(title: "C", icon: "©️", script: "say: c"))
        store.pin(a.id)
        store.pin(c.id)
        store.move(c.id, to: 0)
        XCTAssertEqual(store.shortcuts.map(\.title), ["C", "A", "B"])
        XCTAssertEqual(store.pinned.map(\.title), ["C", "A"])
        store.move(c.id, to: 2)
        XCTAssertEqual(store.shortcuts.map(\.title), ["A", "B", "C"])
        XCTAssertEqual(store.pinned.map(\.title), ["A", "C"])
        store.move(b.id, to: 0)
        XCTAssertEqual(store.pinned.map(\.title), ["A", "C"], "moving an unpinned shortcut keeps the chips")
    }

    func testLibraryPinsAndPersistence() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("shortcuts.json")
        AIAssistantTestStorage.configure(file.deletingLastPathComponent())
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{\"shortcuts\":[],\"pins\":{},\"hidden\":{},\"usage\":{},\"repeats\":{},\"startersAdded\":true}".utf8).write(to: file)
        let store = AIShortcutStore(file: file)
        let scope = "peer:42"
        store.learn("summarize", in: scope)
        store.learn("summarize again", in: scope)
        store.pin("template-summary")
        XCTAssertEqual(store.chips(in: scope, hasChat: true).map(\.kind), [.pinned])
        XCTAssertTrue(store.suggestions(in: scope, hasChat: true).isEmpty, "a pinned suggestion isn't suggested twice")

        var edited = try XCTUnwrap(store.shortcut("template-summary"))
        edited.title = "  My summary "
        let saved = store.save(edited)
        XCTAssertFalse(saved.id.hasPrefix("template-"), "editing a template copies it into the library")
        XCTAssertEqual(saved.title, "My summary")
        XCTAssertEqual(store.pinned.map(\.id), [saved.id], "the chips keep the edited copy")

        let digest = store.save(AIShortcut(title: "Digest", icon: "📰", script: "run: unread_count\nsay: {{result}}"))
        store.pin(digest.id)
        store.pin(digest.id)
        store.movePin(digest.id, to: 0)
        XCTAssertEqual(store.pinned.map(\.id), [digest.id, saved.id])
        XCTAssertEqual(store.chips(in: "chat:1", hasChat: false).map(\.shortcut.id), [digest.id], "a chat without a Telegram chat skips shortcuts that need one")
        XCTAssertEqual(store.chips(in: "peer:5", hasChat: true).map(\.shortcut.id), [digest.id, saved.id])

        let reloaded = AIShortcutStore(file: file)
        XCTAssertEqual(reloaded.shortcuts.count, 2)
        XCTAssertEqual(reloaded.pinned.map(\.title), ["Digest", "My summary"])
        reloaded.delete(digest.id)
        XCTAssertEqual(reloaded.pinned.map(\.id), [saved.id])
        reloaded.unpin(saved.id)
        XCTAssertEqual(AIShortcutStore(file: file).pinned, [])
        XCTAssertEqual(AIShortcut(title: "x", script: "say: x").displayIcon, "⚡️")
    }

    func testPinsFromSeparateChatsMergeIntoOneListForAllChats() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("shortcuts.json")
        AIAssistantTestStorage.configure(file.deletingLastPathComponent())
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let legacy = #"{"shortcuts":[{"id":"a","title":"A","icon":"","script":"say: a","created":0,"updated":0}],"pins":{"peer:2":["template-summary","a"],"peer:1":["a"],"chat:3":["template-factcheck"]},"hidden":{},"usage":{},"repeats":{}}"#
        try Data(legacy.utf8).write(to: file)
        let store = AIShortcutStore(file: file)
        let merged = ["template-factcheck", "a", "template-summary"]
        let added = ["What did I miss", "Draft reply"]
        XCTAssertEqual(Array(store.pinned.map(\.id).prefix(3)), merged)
        XCTAssertEqual(store.pinned.dropFirst(3).map(\.title), added, "the other starters follow, without copies of pinned ones")
        XCTAssertEqual(Array(store.chips(in: "peer:99", hasChat: true).map(\.shortcut.id).prefix(3)), merged, "a chat that never had shortcuts shows them")
        XCTAssertEqual(AIShortcutStore(file: file).pinned.map(\.id), store.pinned.map(\.id), "the merge is saved")
    }
}

final class AIShortcutEditingTests: LocalAgentTestCase {
    private let tools = [
        LocalAgentTool(name: "read_messages", group: "messages", title: "Read", subtitle: "", rule: .allow, parameters: ["chat", "limit"], required: ["chat"]),
        LocalAgentTool(name: "unread_count", group: "chats", title: "Unread", subtitle: "", rule: .allow)
    ]

    func testWritingWithAIChecksAndFixesOnce() throws {
        var requests: [(String, String?)] = []
        var answers: [Result<AIShortcut, LocalAgentError>] = [
            .success(AIShortcut(title: "Digest", icon: "📰", script: "run: read_messages {\"chats\": \"{{chat_id}}\"}")),
            .success(AIShortcut(title: "", icon: "", script: "run: read_messages {\"chat\": \"{{chat_id}}\"} -> m\nwrite: Digest {{m}}"))
        ]
        let fixed = try AIShortcutEditing.write("daily digest", current: nil, tools: tools) { description, current in
            requests.append((description, current))
            return answers.removeFirst()
        }.get()
        XCTAssertEqual(requests.count, 2, "one retry for a wrong parameter")
        XCTAssertTrue(requests[1].0.contains("has no parameter chats"), "the retry names the problem")
        XCTAssertEqual(requests[1].1, "run: read_messages {\"chats\": \"{{chat_id}}\"}")
        XCTAssertEqual(fixed.title, "Digest", "the first title is kept when the fix has none")
        XCTAssertEqual(fixed.icon, "📰")
        XCTAssertNil(AIShortcutScript.check(fixed.script, tools: tools))

        var calls = 0
        let good = try AIShortcutEditing.write("unread", current: "say: old", tools: tools) { _, current in
            calls += 1
            XCTAssertEqual(current, "say: old", "editing passes the current script")
            return .success(AIShortcut(title: "Unread", script: "run: unread_count"))
        }.get()
        XCTAssertEqual(calls, 1, "a valid script costs one call")
        XCTAssertEqual(good.script, "run: unread_count")

        guard case .failure = AIShortcutEditing.write("x", current: nil, tools: tools, generate: { _, _ in .failure(.agent("offline")) }) else {
            return XCTFail("an offline model is an error, not an empty shortcut")
        }
    }

    func testSavingValidatesAndShowsInTheChat() throws {
        let store = AIShortcutStore(file: nil)
        guard case .failure = AIShortcutEditing.save(nil, title: "Bad", icon: "", script: "run: nope", in: store, showInChats: true, tools: tools) else {
            return XCTFail("an unknown action can't be saved")
        }
        XCTAssertTrue(store.shortcuts.isEmpty)

        let saved = try AIShortcutEditing.save(nil, title: "  ", icon: " 📬 ", script: "  write: Plan my week\n", in: store, showInChats: true, tools: tools).get()
        XCTAssertFalse(saved.title.isEmpty, "an empty title is made from the script")
        XCTAssertEqual(saved.icon, "📬")
        XCTAssertEqual(saved.script, "write: Plan my week")
        XCTAssertEqual(store.pinned.map(\.id), [saved.id])

        let starter = AIShortcutSuggester.template("summary")!.shortcut
        store.pin(starter.id)
        let adopted = try AIShortcutEditing.save(starter, title: "My summary", icon: "", script: starter.script, in: store, showInChats: true, tools: LocalAgentCatalog.tools).get()
        XCTAssertNotEqual(adopted.id, starter.id, "an edited starter becomes the user's own shortcut")
        XCTAssertEqual(store.pinned.map(\.id), [saved.id, adopted.id], "and replaces the starter in the chips")

        _ = try AIShortcutEditing.save(adopted, title: "My summary", icon: "", script: adopted.script, in: store, showInChats: false, tools: LocalAgentCatalog.tools).get()
        XCTAssertEqual(store.pinned.map(\.id), [saved.id])
        XCTAssertEqual(store.shortcuts.count, 2, "hiding from a chat keeps it in the library")

        XCTAssertEqual(AIShortcutEditing.append("say: hi", to: ""), "say: hi")
        XCTAssertEqual(AIShortcutEditing.append("say: hi", to: "run: unread_count\n\n"), "run: unread_count\nsay: hi")
    }
}

final class AIShortcutLibraryTests: LocalAgentTestCase {
    func testLibraryRowsAndStarters() {
        let store = AIShortcutStore(file: nil)
        XCTAssertEqual(store.starters.count, AIShortcutSuggester.templates.count)
        let summary = AIShortcutSuggester.template("summary")!.shortcut
        store.save(summary)
        XCTAssertFalse(store.starters.contains { $0.script == summary.script }, "a starter the user saved isn't offered twice")
        XCTAssertEqual(store.starters.count, AIShortcutSuggester.templates.count - 1)

        XCTAssertEqual(AIShortcutScript.summary("run: unread_count", inChat: false), "1 step · no AI")
        XCTAssertEqual(AIShortcutScript.summary(summary.script, inChat: true), "2 steps · fast · in this chat")
        XCTAssertEqual(AIShortcutScript.summary("ask: plan my day\nsay: done", inChat: false), "2 steps")
    }
}
