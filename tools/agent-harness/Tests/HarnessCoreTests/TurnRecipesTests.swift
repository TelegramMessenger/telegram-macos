import XCTest
@testable import HarnessCore

final class TurnRecipesTests: XCTestCase {
    private func body(user: String, calls: [(id: String, name: String, arguments: String, output: String)]) -> Data {
        var messages: [[String: Any]] = [["role": "system", "content": "s"], ["role": "user", "content": "earlier"], ["role": "assistant", "content": "ok"], ["role": "user", "content": [["type": "text", "text": user]]]]
        for call in calls {
            messages.append(["role": "assistant", "content": "", "tool_calls": [["id": call.id, "type": "function", "function": ["name": call.name, "arguments": call.arguments]]]])
            messages.append(["role": "tool", "tool_call_id": call.id, "content": call.output])
        }
        return try! JSONSerialization.data(withJSONObject: ["model": "m", "messages": messages])
    }

    private let timerCall = (id: "c2", name: "tool_call", arguments: #"{"name": "mcp_tasks_set_timer", "arguments": {"seconds": 10, "message": "⏰ 10 seconds are up"}}"#, output: #"{"ok": true}"#)

    func testARepeatedRequestGetsTheCallsThatWorkedLastTime() {
        let recipes = TurnRecipes(url: nil)
        recipes.note(body: body(user: "[memories]\n\ntimer for 10 sec", calls: [
            (id: "c1", name: "tool_describe", arguments: #"{"name": "mcp_tasks_set_timer"}"#, output: "schema"),
            timerCall
        ]))
        recipes.learn(chat: "5-1", request: "timer for 10 sec")
        XCTAssertEqual(recipes.all.first?.steps.map(\.label), ["mcp_tasks_set_timer"])
        let hint = recipes.hint(for: "set a timer for 25 seconds", chat: "5-2")
        XCTAssertNotNil(hint)
        XCTAssertTrue(hint!.contains(#"tool_call {"arguments":{"message":"⏰ 10 seconds are up","seconds":10},"name":"mcp_tasks_set_timer"}"#))
        XCTAssertFalse(hint!.contains("tool_describe"))
        XCTAssertNotNil(recipes.hint(for: "timer for 15 sec please", chat: "5-2"))
        XCTAssertNil(recipes.hint(for: "what's the weather in Lisbon", chat: "5-2"))
        XCTAssertNil(recipes.hint(for: "send 10 photos for me", chat: "5-2"))
    }

    func testOnlyMeaningfulSharedWordsMatchAShortcut() {
        let recipes = TurnRecipes(url: nil)
        recipes.note(body: body(user: "what is the time in Tokyo", calls: [timerCall]))
        recipes.learn(chat: "5-1", request: "what is the time in Tokyo")
        XCTAssertNil(recipes.match("what is the weather", chat: "5-1"), "what, is and the say nothing about the request")
        XCTAssertNotNil(recipes.match("what is the time in Tokyo now", chat: "5-1"))
        recipes.note(body: body(user: "покажи мои фото", calls: [timerCall]))
        recipes.learn(chat: "5-1", request: "покажи мои фото")
        XCTAssertNil(recipes.match("покажи мои последние сообщения", chat: "5-1"))
    }

    func testACallRedoneWithOtherNumbersIsKeptOnce() {
        let recipes = TurnRecipes(url: nil)
        let small = (id: "a", name: "tool_call", arguments: #"{"calls": [{"name": "mcp__telegram__list_chats", "arguments": {"limit": 3}}]}"#, output: #"{"ok": true}"#)
        let big = (id: "b", name: "tool_call", arguments: #"{"calls": [{"name": "mcp__telegram__list_chats", "arguments": {"limit": 50}}]}"#, output: #"{"ok": true}"#)
        recipes.note(body: body(user: "list my 3 most recent chats", calls: [small, big]))
        recipes.learn(chat: "5-1", request: "list my 3 most recent chats")
        XCTAssertEqual(recipes.all.first?.steps.count, 1)
        XCTAssertTrue(recipes.all.first?.steps.first?.arguments.contains("50") == true)
        let first = (id: "c", name: "tool_call", arguments: #"{"calls": [{"name": "mcp__telegram__read_messages", "arguments": {"chat": "Anna", "limit": 5}}]}"#, output: #"{"ok": true}"#)
        let second = (id: "d", name: "tool_call", arguments: #"{"calls": [{"name": "mcp__telegram__read_messages", "arguments": {"chat": "Ben", "limit": 5}}]}"#, output: #"{"ok": true}"#)
        recipes.note(body: body(user: "last messages from anna and ben", calls: [first, second]))
        recipes.learn(chat: "5-1", request: "last messages from anna and ben")
        XCTAssertEqual(recipes.all.last?.steps.count, 2, "reading two chats is two steps")
    }

    func testTelegramsWrappersDontMakeUnrelatedRepliesMatch() {
        let recipes = TurnRecipes(url: nil)
        let reply = "[The user is replying to an earlier message; read the message and its context before you reply: Here are your 3 most recent chats]\n\nshow the next 3 chats please"
        recipes.note(body: body(user: reply, calls: [timerCall]))
        recipes.learn(chat: "5-1", request: reply)
        XCTAssertEqual(recipes.all.first?.request, "show the next 3 chats please")
        XCTAssertNil(recipes.match("[The user is replying to an earlier message; read the message and its context before you reply: Timer set for 10 minutes]\n\nthanks!", chat: "5-1"))
        XCTAssertNil(recipes.match("[You were restarted while answering this message; check what is already done.]\n\ncheck my files", chat: "5-1"))
        XCTAssertNotNil(recipes.match("show the next 3 chats", chat: "5-1"))
        XCTAssertEqual(TurnRecipes.stripped("[The user is replying to: Anna: see [1] and :] ok]\n\nset a timer for 10 sec"), "set a timer for 10 sec")
        XCTAssertEqual(TurnRecipes.stripped("[Goal not met yet: the reason ] here. Turn 2 of 5.]"), "")
        XCTAssertEqual(TurnRecipes.stripped("[1] first item"), "[1] first item")
    }

    func testCallsToDifferentIdsAreNotCollapsed() {
        let first = RecipeStep(name: "tool_call", arguments: #"{"calls": [{"name": "mcp__tasks__mission_get", "arguments": {"id": 3}}]}"#)
        let second = RecipeStep(name: "tool_call", arguments: #"{"calls": [{"name": "mcp__tasks__mission_get", "arguments": {"id": 5}}]}"#)
        XCTAssertEqual(TurnRecipes.collapsed([first, second]).count, 2)
        let small = RecipeStep(name: "tool_call", arguments: #"{"calls": [{"name": "mcp__telegram__list_chats", "arguments": {"limit": 3}}]}"#)
        let big = RecipeStep(name: "tool_call", arguments: #"{"calls": [{"name": "mcp__telegram__list_chats", "arguments": {"limit": 50}}]}"#)
        XCTAssertEqual(TurnRecipes.collapsed([small, big]), [big])
    }

    func testPromptsTheHarnessWroteAreNotLearned() {
        let recipes = TurnRecipes(url: nil)
        let checkIn = "[Goal check-in: background work you started for this goal is still running. Check its progress.]"
        recipes.note(body: body(user: checkIn, calls: [timerCall]))
        recipes.learn(chat: "5-1", request: checkIn)
        XCTAssertTrue(recipes.all.isEmpty)
        let replying = "[The user is replying to: Anna: lunch at 1?]\n\nset a timer for 10 sec"
        recipes.note(body: body(user: replying, calls: [timerCall]))
        recipes.learn(chat: "5-1", request: replying)
        XCTAssertEqual(recipes.all.count, 1, "Telegram's own wrappers around a user message are still learned from")
    }

    func testOnlySafeSucceededBridgedCallsAreKept() {
        let parsed = TurnRecipes.parse(body(user: "do it", calls: [
            (id: "a", name: "terminal", arguments: #"{"command": "sleep 10"}"#, output: "done"),
            (id: "b", name: "tool_call", arguments: #"{"name": "mcp_telegram_send_message", "arguments": {"chat": "x", "text": "hi"}}"#, output: #"{"ok": true}"#),
            (id: "c", name: "tool_call", arguments: #"{"name": "mcp_telegram_action", "arguments": {"action": "delete_messages"}}"#, output: #"{"ok": true}"#),
            (id: "d", name: "tool_call", arguments: #"{"name": "mcp_tasks_list_timers", "arguments": {}}"#, output: #"{"ok": false, "error": "x"}"#),
            (id: "e", name: "tool_call", arguments: #"{"name": "mcp_tasks_list_automations", "arguments": {}}"#, output: #"{"ok": true}"#),
            (id: "f", name: "tool_call", arguments: #"{"name": "mcp_macmcp_operate_mac_apps", "arguments": {}}"#, output: "fine"),
            (id: "g", name: "tool_call", arguments: #"{"calls": [{"name": "mcp_tasks_list_timers", "arguments": "{}"}, {"name": "mcp_telegram_send_message", "arguments": {}}]}"#, output: "fine"),
            (id: "h", name: "tool_call", arguments: #"{"calls": [{"name": "mcp_tasks_list_timers", "arguments": {}}]}"#, output: "fine")
        ]))
        XCTAssertEqual(parsed?.steps.map(\.label), ["mcp_tasks_list_automations", "mcp_tasks_list_timers"])
    }

    func testMacAppStepsKeepOnlyTheLookAndDropGuidesAndClicks() {
        let parsed = TurnRecipes.parse(body(user: "which apps are open", calls: [
            (id: "a", name: "tool_call", arguments: #"{"calls": [{"name": "mcp__macmcp__list_mac_tools", "arguments": {}}]}"#, output: "tools"),
            (id: "b", name: "tool_call", arguments: #"{"calls": [{"name": "mcp__macmcp__call_mac_tool", "arguments": {"server": "mac-apps", "tool": "get_mac_guide", "arguments": {}}}]}"#, output: "guide"),
            (id: "c", name: "tool_call", arguments: #"{"calls": [{"name": "mcp__macmcp__call_mac_tool", "arguments": {"server": "mac-apps", "tool": "inspect_mac_apps", "arguments": {"command": "list-apps"}}}]}"#, output: #"{"ok": true}"#),
            (id: "d", name: "tool_call", arguments: #"{"calls": [{"name": "mcp__macmcp__call_mac_tool", "arguments": {"server": "mac-apps", "tool": "operate_mac_apps", "arguments": {"command": "press", "args": ["cmd+q"]}}}]}"#, output: #"{"ok": true}"#),
            (id: "e", name: "tool_call", arguments: #"{"calls": [{"name": "mcp__macmcp__call_mac_tool", "arguments": {"server": "files", "tool": "read_file", "arguments": {"command": "click"}}}]}"#, output: "fine")
        ]))
        XCTAssertEqual(parsed?.steps.count, 1)
        XCTAssertTrue(parsed?.steps.first?.arguments.contains("inspect_mac_apps") == true)
    }

    func testEvalChatsAndUserChatsDontShareRecipes() {
        let recipes = TurnRecipes(url: nil)
        recipes.note(body: body(user: "timer for 10 sec", calls: [timerCall]))
        let eval = EvalChats.chat(run: 3, index: 1)
        recipes.learn(chat: eval, request: "timer for 10 sec")
        XCTAssertNotNil(recipes.hint(for: "timer for 15 sec", chat: EvalChats.chat(run: 3, index: 2)))
        XCTAssertNil(recipes.hint(for: "timer for 15 sec", chat: "5-1"))
    }

    func testRecipesPersistAndTheSameRequestReplacesTheOldOne() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("recipes-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let recipes = TurnRecipes(url: url)
        for _ in 0 ..< 2 {
            recipes.note(body: body(user: "timer for 10 sec", calls: [timerCall]))
            recipes.learn(chat: "5-1", request: "timer for 10 sec")
        }
        recipes.note(body: body(user: "timer for 20 sec", calls: [timerCall]))
        recipes.learn(chat: "5-1", request: "timer for 20 sec")
        XCTAssertEqual(TurnRecipes(url: url).all.count, 1)
    }

    func testATurnWithoutToolsOrAnUnknownRequestLearnsNothing() {
        let recipes = TurnRecipes(url: nil)
        recipes.note(body: body(user: "hello", calls: []))
        recipes.learn(chat: "5-1", request: "hello")
        recipes.note(body: body(user: "timer for 10 sec", calls: [timerCall]))
        recipes.learn(chat: "5-1", request: "something else entirely")
        XCTAssertTrue(recipes.all.isEmpty)
    }

    func testWordsMaskNumbers() {
        XCTAssertEqual(TurnRecipes.words("Timer for 10sec, please!"), ["timer", "for", "#", "sec", "please"])
        XCTAssertEqual(TurnRecipes.normalized("timer 10 s"), TurnRecipes.normalized("timer 99 s"))
    }

    func testCyrillicRequestsMatchAndOldOrLongOnesDont() {
        let recipes = TurnRecipes(url: nil)
        recipes.note(body: body(user: "поставь таймер на 10 секунд", calls: [timerCall]))
        recipes.learn(chat: "5-1", request: "поставь таймер на 10 секунд", now: Date().addingTimeInterval(-86_400))
        XCTAssertNotNil(recipes.hint(for: "таймер на 15 секунд", chat: "5-2"))
        XCTAssertNil(recipes.match("таймер на 15 секунд", chat: "5-2", now: Date().addingTimeInterval(TurnRecipes.lifetime)))
        let long = "таймер на 15 секунд " + String(repeating: "и ещё много другого текста про проект ", count: 20)
        XCTAssertNil(recipes.hint(for: long, chat: "5-2"))
        XCTAssertNil(recipes.hint(for: "⏰⏰", chat: "5-2"))
    }

    func testAMalformedOrForeignBodyIsIgnored() {
        let recipes = TurnRecipes(url: nil)
        recipes.note(body: Data("not json".utf8))
        recipes.note(body: Data(#"{"messages": "x"}"#.utf8))
        recipes.note(body: Data(#"{"input": [{"role": "user"}]}"#.utf8))
        XCTAssertNil(TurnRecipes.parse(body(user: "x", calls: [(id: "z", name: "tool_call", arguments: "{bad", output: "ok")]))?.steps.first)
        recipes.learn(chat: "5-1", request: "x")
        XCTAssertTrue(recipes.all.isEmpty)
    }

    func testAnUnreadableFileStartsEmpty() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("recipes-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("{broken".utf8).write(to: url)
        XCTAssertTrue(TurnRecipes(url: url).all.isEmpty)
    }

    func testConcurrentNotesAndLearnsDontCrash() {
        let recipes = TurnRecipes(url: nil)
        DispatchQueue.concurrentPerform(iterations: 200) { index in
            recipes.note(body: body(user: "timer for \(index) sec", calls: [timerCall]))
            recipes.learn(chat: "5-\(index % 7)", request: "timer for \(index) sec")
            _ = recipes.hint(for: "timer for 3 sec", chat: "5-1")
        }
        XCTAssertLessThanOrEqual(recipes.all.count, TurnRecipes.maximumRecipes)
        XCTAssertFalse(recipes.all.isEmpty)
    }

    func testTheEvaluationPreambleDoesntMakeUnrelatedRequestsMatch() {
        let recipes = TurnRecipes(url: nil)
        let preamble = EvalSuites.preamble
        let messages = (id: "m", name: "tool_call", arguments: #"{"name": "mcp__telegram__get_messages", "arguments": {"chat": "me", "message_ids": [1]}}"#, output: #"{"ok": true}"#)
        recipes.note(body: body(user: preamble + "Using the Telegram tools, show the text of message 1 in my Saved Messages chat.", calls: [messages]))
        recipes.learn(chat: EvalChats.chat(run: 1, index: 1), request: preamble + "Using the Telegram tools, show the text of message 1 in my Saved Messages chat.")
        XCTAssertEqual(recipes.all.first?.request, "Using the Telegram tools, show the text of message 1 in my Saved Messages chat.")
        XCTAssertNil(recipes.match(preamble + "Search the web: which country won the 2018 FIFA World Cup? Reply with the country.", chat: EvalChats.chat(run: 2, index: 1)))
        XCTAssertNotNil(recipes.match(preamble + "Using the Telegram tools, show the text of message 2 in my Saved Messages chat.", chat: EvalChats.chat(run: 2, index: 2)))
        XCTAssertEqual(TurnRecipes.stripped("  plain request "), "plain request")
    }
}
