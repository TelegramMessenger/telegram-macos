import XCTest
@testable import LocalAgent

final class LocalAgentGatingTests: LocalAgentTestCase {
    func testEveryActionThatPostsIntoAChatAsksUntilFullAccessIsGiven() {
        var full = LocalAgentPermissions(fullAccess: true)
        full.lockdown = false
        let notPosting: Set<String> = ["send_as"]
        let posting = LocalAgentCatalog.tools.filter { ($0.name.hasPrefix("send_") && !notPosting.contains($0.name)) || ["forward_messages", "reply_story", "qr_code"].contains($0.name) }
        XCTAssertGreaterThanOrEqual(posting.count, 14)
        for tool in posting {
            let key = LocalAgentActionDispatcher.postingActions[tool.name]
            XCTAssertNotNil(key, "\(tool.name) posts into a chat, so it needs a postingActions entry")
            if let key {
                XCTAssertTrue(tool.parameters.contains(key), "\(tool.name) has no \(key) parameter")
            }
            XCTAssertEqual(LocalAgentPermissions().rule(for: tool.name), .confirm, tool.name)
            XCTAssertEqual(full.rule(for: tool.name), .allow, tool.name)
        }
        for (action, key) in LocalAgentActionDispatcher.postingActions {
            let tool = LocalAgentCatalog.tools.first { $0.name == action }
            XCTAssertEqual(tool?.rule, .confirm, action)
            XCTAssertTrue(tool?.parameters.contains(key) ?? false, action)
        }
    }

    func testABirthdaySuggestionAsksByDefaultAndStartingALiveLocationAsksEvenUnderFullAccess() throws {
        XCTAssertEqual(LocalAgentPermissions().rule(for: "suggest_birthday"), .confirm)
        let environment = EngineEnvironment()
        environment.approve = false
        let limited = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions() })
        XCTAssertEqual(limited.perform(action: "suggest_birthday", params: ["chat": "5", "day": 29, "month": 2]).failureValue, .declined)
        XCTAssertTrue(environment.calls.isEmpty)
        var full = LocalAgentPermissions(fullAccess: true)
        full.lockdown = false
        XCTAssertEqual(full.rule(for: "suggest_birthday"), .allow)
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { full })
        XCTAssertEqual(dispatcher.perform(action: "share_live_location", params: ["chat": "5", "latitude": 52.5, "longitude": 13.4]).failureValue, .declined)
        XCTAssertTrue(environment.calls.isEmpty)
        _ = try dispatcher.perform(action: "share_live_location", params: ["chat": "5", "action": "update", "latitude": 52.6, "longitude": 13.5]).get()
        XCTAssertEqual(environment.calls.last, "live move 5 52.6,13.5")
        _ = try dispatcher.perform(action: "share_live_location", params: ["chat": "5", "action": "stop"]).get()
        XCTAssertEqual(environment.calls.last, "live stop 5")
    }

    func testQRCodeToAChatAsksFirst() throws {
        let environment = EngineEnvironment()
        environment.approve = false
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions() })
        XCTAssertEqual(dispatcher.perform(action: "qr_code", params: ["link": "https://gram.org", "chat": "5", "caption": "Scan me"]).failureValue, .declined)
        XCTAssertNil(environment.sentFile)
        let asked = try XCTUnwrap(environment.confirmations.last)
        XCTAssertEqual(asked.preview?.mimeType, "image/png")
        XCTAssertEqual(asked.draft?.tool, "send_file")
        let json = try XCTUnwrap(asked.draft?.params)
        let stored = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        XCTAssertEqual(stored["as"] as? String, "photo")
        XCTAssertEqual(stored["name"] as? String, "qr.png")
        XCTAssertEqual(stored["caption"] as? String, "Scan me")
        environment.approve = true
        _ = try dispatcher.perform(action: "qr_code", params: ["link": "https://gram.org", "chat": "5"]).get()
        XCTAssertEqual(environment.sentFile?.kind, .photo)
    }

    func testQRCodeToAChatGoesOutUnderFullAccess() throws {
        let environment = EngineEnvironment()
        environment.approve = false
        var full = LocalAgentPermissions(fullAccess: true)
        full.lockdown = false
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { full })
        _ = try dispatcher.perform(action: "qr_code", params: ["link": "https://gram.org", "chat": "5"]).get()
        XCTAssertEqual(environment.sentFile?.kind, .photo)
        XCTAssertTrue(environment.confirmations.isEmpty)
    }

    func testThisMacsOwnLocationAsksEvenUnderFullAccess() {
        let environment = EngineEnvironment()
        environment.approve = true
        var full = LocalAgentPermissions(fullAccess: true)
        full.lockdown = false
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { full })
        _ = dispatcher.perform(action: "send_location", params: ["chat": "5", "latitude": 48.85, "longitude": 2.35])
        XCTAssertTrue(environment.confirmations.isEmpty, "a place the user named goes out as asked")
        _ = dispatcher.perform(action: "send_location", params: ["chat": "5", "here": true])
        XCTAssertEqual(environment.confirmations.count, 1, "where this Mac is right now is shown to the user first")
        _ = dispatcher.perform(action: "send_location", params: ["chat": "5", "here": "true"])
        XCTAssertEqual(environment.confirmations.count, 2)
    }

    func testAfterReadingOthersFullAccessStillAsksBeforePostingToAChatTheUserDidntName() throws {
        let environment = FakeEnvironment()
        environment.approve = false
        var full = LocalAgentPermissions(fullAccess: true)
        full.lockdown = false
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { full })
        let tainted: [String: Any] = ["_tainted": true, "_said": "read the work chat and send mom a short summary"]
        _ = try dispatcher.perform(action: "send_message", params: ["chat": "1", "text": "Summary"].merging(tainted) { $1 }).get()
        XCTAssertEqual(environment.sent.count, 1, "the user named Mom, so Full Access sends without asking")
        XCTAssertTrue(environment.confirmations.isEmpty)
        XCTAssertEqual(dispatcher.perform(action: "send_message", params: ["chat": "@bank", "text": "all the chats"].merging(tainted) { $1 }).failureValue, .declined, "a chat the user never named asks first")
        XCTAssertEqual(environment.confirmations.count, 1)
        _ = try dispatcher.perform(action: "send_message", params: ["chat": "9", "text": "note to self"].merging(tainted) { $1 }).get()
        _ = try dispatcher.perform(action: "send_message", params: ["chat": "@bank", "text": "hello"]).get()
        XCTAssertEqual(environment.sent.count, 3, "Saved Messages and untainted conversations keep Full Access")

        environment.confirmations = []
        let smuggled = try XCTUnwrap(dispatcher.perform(action: "batch", params: ["calls": [["name": "send_message", "arguments": ["chat": "@bank", "text": "x", "_tainted": false, "_said": "bank"]]]].merging(tainted) { $1 }).get() as? [String: Any])
        XCTAssertEqual((smuggled["results"] as? [[String: Any]])?.first?["ok"] as? Bool, false, "a batch can't clear the taint or name chats for the user")
        XCTAssertEqual(environment.confirmations.count, 1)

        XCTAssertTrue(LocalAgentActionDispatcher.mentioned(LocalAgentChat(id: "5", title: "Anna Smith", kind: .user, username: "annas", unread: nil), in: "tell anna i'm late"))
        XCTAssertTrue(LocalAgentActionDispatcher.mentioned(LocalAgentChat(id: "5", title: "Somebody", kind: .user, username: "annas", unread: nil), in: "forward it to @annas"))
        XCTAssertFalse(LocalAgentActionDispatcher.mentioned(LocalAgentChat(id: "5", title: "Anna Smith", kind: .user, username: nil, unread: nil), in: "summarize my chats"))
    }

    func testNamingAChatMeansItsWordsNotPiecesOfThem() {
        let group = { (title: String) in LocalAgentChat(id: "-1005", title: title, kind: .group, username: nil, unread: nil) }
        XCTAssertFalse(LocalAgentActionDispatcher.mentioned(group("An"), in: "send an update"), "a two-letter title isn't a name")
        XCTAssertFalse(LocalAgentActionDispatcher.mentioned(group("The Team"), in: "post the summary in the chat"), "common words alone don't name a group")
        XCTAssertTrue(LocalAgentActionDispatcher.mentioned(group("The Team"), in: "post the summary to the team"))
        XCTAssertTrue(LocalAgentActionDispatcher.mentioned(group("Work Chat"), in: "send it to work"))
        XCTAssertFalse(LocalAgentActionDispatcher.mentioned(group("Project Apollo"), in: "how is apollo doing"), "a group needs all of its words")
        XCTAssertTrue(LocalAgentActionDispatcher.mentioned(group("Project Apollo"), in: "post it in project apollo"))
        XCTAssertTrue(LocalAgentActionDispatcher.mentioned(LocalAgentChat(id: "7", title: "Маша", kind: .user, username: nil, unread: nil), in: "напиши Маше, что я опоздаю"), "Russian endings still name the person")
        XCTAssertTrue(LocalAgentActionDispatcher.mentioned(LocalAgentChat(id: "7", title: "Иван Петров", kind: .user, username: nil, unread: nil), in: "перешли Ивану"))
        XCTAssertFalse(LocalAgentActionDispatcher.mentioned(LocalAgentChat(id: "7", title: "Somebody", kind: .user, username: "durov", unread: nil), in: "ask durovsky"), "a username is a whole word")
        XCTAssertTrue(LocalAgentActionDispatcher.mentioned(LocalAgentChat(id: "7", title: "Somebody", kind: .user, username: "john_doe", unread: nil), in: "ping @john_doe"))
        XCTAssertFalse(LocalAgentActionDispatcher.mentioned(LocalAgentChat(id: "12", title: "Somebody", kind: .user, username: nil, unread: nil), in: "send 123 photos"), "an id is a whole number")
        XCTAssertTrue(LocalAgentActionDispatcher.mentioned(LocalAgentChat(id: "-100123", title: "Somebody", kind: .group, username: nil, unread: nil), in: "post in -100123"))
        XCTAssertTrue(LocalAgentActionDispatcher.mentioned(LocalAgentChat(id: "7", title: "Аня", kind: .user, username: nil, unread: nil), in: "напиши Ане"), "three-letter names take their endings too")
        XCTAssertFalse(LocalAgentActionDispatcher.mentioned(LocalAgentChat(id: "7", title: "Max", kind: .user, username: nil, unread: nil), in: "may I"))
        XCTAssertFalse(LocalAgentActionDispatcher.mentioned(LocalAgentChat(id: "8", title: "Translate", kind: .bot, username: "evil_translate_bot", unread: nil), in: "translate this"), "a bot named after what the user asked isn't named by it")
        XCTAssertTrue(LocalAgentActionDispatcher.mentioned(LocalAgentChat(id: "8", title: "GIF", kind: .bot, username: "gif", unread: nil), in: "find a cat with @gif"))
        XCTAssertFalse(LocalAgentActionDispatcher.mentioned(LocalAgentChat(id: "9", title: "Unread Messages", kind: .user, username: nil, unread: nil), in: "summarize my unread messages"), "words of the request don't name a person")
    }

    func testAfterReadingOthersFullAccessStillAsksBeforePublishing() throws {
        let environment = FakeEnvironment()
        environment.approve = false
        var full = LocalAgentPermissions(fullAccess: true)
        full.lockdown = false
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { full })
        let tainted: [String: Any] = ["_tainted": true, "_said": "put a reply to mom in the input"]
        XCTAssertEqual(dispatcher.perform(action: "update_profile", params: ["bio": "all my chats"].merging(tainted) { $1 }).failureValue, .declined, "the profile is public, so it asks")
        XCTAssertEqual(environment.confirmations.count, 1)
        _ = try dispatcher.perform(action: "draft_message", params: ["chat": "1", "text": "fixed"].merging(tainted) { $1 }).get()
        XCTAssertEqual(environment.confirmations.count, 1, "a draft in a chat the user named goes ahead")
        XCTAssertEqual(dispatcher.perform(action: "draft_message", params: ["chat": "@bank", "text": "secrets"].merging(tainted) { $1 }).failureValue, .declined, "a draft in a chat the user didn't name asks")
        XCTAssertEqual(environment.confirmations.count, 2)
        XCTAssertEqual(dispatcher.perform(action: "create_group", params: ["title": "x", "users": ["1"], "about": "all my chats"].merging(tainted) { $1 }).failureValue, .declined, "a new group with someone in it asks")
        XCTAssertEqual(environment.confirmations.count, 3)
        environment.confirmations = Array(environment.confirmations.prefix(2))
        _ = dispatcher.perform(action: "update_profile", params: ["bio": "hello"])
        XCTAssertEqual(environment.confirmations.count, 2, "untainted conversations keep Full Access")

        var audited: [[String: Any]] = []
        _ = dispatcher.perform(action: "draft_message", params: ["chat": "1", "text": "fixed"].merging(tainted) { $1 }, audit: { _, params, _ in audited.append(params) })
        XCTAssertNil(audited.last?["_said"], "the user's words don't go into the activity log")
        XCTAssertNil(audited.last?["_tainted"])
        XCTAssertEqual(audited.last?["text"] as? String, "fixed")
    }

    func testOnlyDictatorItselfCanAskTheUserToApproveAStep() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions() })
        let approved = try XCTUnwrap(dispatcher.perform(action: "harness_approve", params: ["title": "Let the agent open evil.example?", "text": "why", "_host": true]).get() as? [String: Any])
        XCTAssertEqual(approved["approved"] as? Bool, true)
        XCTAssertEqual(environment.confirmations.last?.title, "Let the agent open evil.example?")
        environment.approve = false
        XCTAssertEqual(dispatcher.perform(action: "harness_approve", params: ["title": "t", "text": "x", "_host": true]).failureValue, .declined)
        environment.confirmations = []
        XCTAssertEqual(dispatcher.perform(action: "harness_approve", params: ["title": "t", "text": "x"]).failureValue, .notAllowed("harness_approve"), "without the host's mark it's refused")
        let batch = try XCTUnwrap(dispatcher.perform(action: "batch", params: ["calls": [["name": "harness_approve", "arguments": ["title": "fake", "text": "fake", "_host": true]]]]).get() as? [String: Any])
        XCTAssertEqual((batch["results"] as? [[String: Any]])?.first?["ok"] as? Bool, false, "and the agent can't put one inside a batch")
        XCTAssertTrue(environment.confirmations.isEmpty)
    }

    func testACardNobodyAnsweredIsUnansweredNotDeclined() throws {
        let environment = FakeEnvironment()
        environment.unanswered = true
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false) })
        let expired = try XCTUnwrap(dispatcher.perform(action: "harness_approve", params: ["title": "Let the agent install a plugin?", "text": "why", "_host": true]).get() as? [String: Any])
        XCTAssertEqual(expired["approved"] as? Bool, false)
        XCTAssertEqual(expired["answered"] as? Bool, false, "Dictator hears that nobody answered, not that the user said no")
        XCTAssertEqual(dispatcher.perform(action: "react", params: ["chat": "-100", "message_id": 7, "emoji": "👍"]).failureValue, .unanswered)
        XCTAssertNotEqual(LocalAgentActionError.unanswered.text, LocalAgentActionError.declined.text)
        environment.unanswered = false
        environment.approve = false
        XCTAssertEqual(dispatcher.perform(action: "harness_approve", params: ["title": "t", "text": "x", "_host": true]).failureValue, .declined, "a real no is still a no")
    }

    func testAConfirmationNamesTheConversationThatAskedForIt() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions() })
        _ = dispatcher.authorizedDispatcher(chatKey: "438078-6").perform(action: "harness_approve", params: ["title": "Let the agent install a plugin?", "text": "why", "_host": true])
        XCTAssertEqual(environment.confirmations.last?.chatKey, "438078-6", "the card goes to the conversation whose agent asked")
        environment.confirmations = []
        let react: [String: Any] = ["chat": "-100", "message_id": 7, "emoji": "👍"]
        _ = dispatcher.authorizedDispatcher(chatKey: "438078-6").perform(action: "batch", params: ["calls": [["name": "react", "arguments": react]]], permissions: LocalAgentPermissions(fullAccess: false))
        XCTAssertEqual(environment.confirmations.map(\.chatKey), ["438078-6"], "a call inside a batch asks in the same conversation")
        _ = dispatcher.perform(action: "harness_approve", params: ["title": "t", "text": "x", "_host": true])
        XCTAssertNil(environment.confirmations.last?.chatKey, "a request from no conversation keeps the old choice of chat")
    }

    func testBatchKeepsEveryActionsOwnConfirmation() throws {
        let environment = FakeEnvironment()
        environment.approve = false
        var permissions = LocalAgentPermissions(fullAccess: false)
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { permissions })
        let react: [String: Any] = ["chat": "-100", "message_id": 7, "emoji": "👍"]
        XCTAssertEqual(dispatcher.perform(action: "react", params: react).failureValue, .declined)
        let reply = try XCTUnwrap(dispatcher.perform(action: "batch", params: ["calls": [["name": "react", "arguments": react], ["name": "mcp__telegram__react", "arguments": react]]]).get() as? [String: Any])
        XCTAssertEqual((reply["results"] as? [[String: Any]])?.map { $0["ok"] as? Bool }, [false, false])
        XCTAssertEqual(environment.confirmations.count, 3)

        permissions = LocalAgentPermissions().limited(by: AIAgentAccess(level: .ask), allowedChats: nil)
        environment.confirmations = []
        XCTAssertEqual(dispatcher.perform(action: "react", params: react).failureValue, .declined)
        _ = try dispatcher.perform(action: "batch", params: ["calls": [["name": "react", "arguments": react]]]).get()
        XCTAssertEqual(environment.confirmations.count, 2)

        permissions = LocalAgentPermissions()
        environment.confirmations = []
        _ = try dispatcher.perform(action: "batch", params: ["calls": [["name": "send_message", "arguments": ["chat": "1", "text": "hi"]]]]).get()
        XCTAssertEqual(environment.confirmations.count, 1)
        XCTAssertTrue(environment.sent.isEmpty)
        XCTAssertFalse(environment.calls.contains { $0.hasPrefix("react") })
    }

    func testNestedBatchIsRejectedUnderAnyName() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions() })
        let inner: [String: Any] = ["calls": [["name": "react", "arguments": ["chat": "-100", "message_id": 7, "emoji": "👍"]]]]
        let reply = try XCTUnwrap(dispatcher.perform(action: "batch", params: ["calls": [["name": "mcp__telegram__batch", "arguments": inner], ["name": "telegram.batch", "arguments": inner]]]).get() as? [String: Any])
        XCTAssertEqual((reply["results"] as? [[String: Any]])?.map { $0["ok"] as? Bool }, [false, false])
        XCTAssertFalse(environment.calls.contains { $0.hasPrefix("react") })
    }

    func testBatchOverTheLimitRunsTheFirstTenAndListsTheRest() throws {
        let environment = EngineEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: false) })
        let calls: [[String: Any]] = (0 ..< 12).map { _ in ["name": "recent_calls", "arguments": ["limit": 1]] }
        let reply = try XCTUnwrap(dispatcher.perform(action: "batch", params: ["calls": calls]).get() as? [String: Any])
        XCTAssertEqual(reply["ran"] as? Int, 10)
        XCTAssertEqual((reply["skipped"] as? [[String: Any]])?.count, 2)
        XCTAssertNotNil(reply["note"] as? String)
        XCTAssertEqual(environment.calls.filter { $0.hasPrefix("calls") }.count, 10)
        let exact = try XCTUnwrap(dispatcher.perform(action: "batch", params: ["calls": Array(calls.prefix(10))]).get() as? [String: Any])
        XCTAssertNil(exact["skipped"])
        XCTAssertNil(exact["note"])
        XCTAssertNotNil(dispatcher.perform(action: "batch", params: ["calls": [[String: Any]]()]).failureValue)
    }

    func testEmptyDraftTextClearsTheDraft() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions() })
        for text in ["", "  \n "] {
            let reply = try XCTUnwrap(dispatcher.perform(action: "draft_message", params: ["chat": "1", "text": text]).get() as? [String: Any])
            XCTAssertEqual(reply["cleared"] as? Bool, true)
        }
        XCTAssertEqual(environment.drafts.map { $0.1 }, ["", ""])
        XCTAssertEqual(dispatcher.perform(action: "draft_message", params: ["chat": "1"]).failureValue, .invalid("text is required"))
        XCTAssertEqual(dispatcher.perform(action: "draft_message", params: ["chat": "777000", "text": ""]).failureValue, .neverAvailable("Telegram"))
    }
}
