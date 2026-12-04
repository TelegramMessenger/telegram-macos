import AppKit
import LoomCore
@testable import LoomPlugins
@_spi(LoomTools) import LoomUI
import XCTest
@testable import AssistantStudio

enum Sources {
    static let mentions = #"""
    import telegram

    state context = [:]
    state me = nil from telegram.profile.self()
    state chats = nil from telegram.chats.list(folder: "root", count: 50)
    state found = nil from telegram.messages.search(peerId: nil, query: "@" + (me.username ?? "-"), limit: 30)
    state mentions = []

    func workIds() = map(filter(chats.items ?? [], c => c.peer.kind == "group"), "id")

    on change(name) {
        mentions = filter(found.messages ?? [], m => m.isIncoming && contains(workIds(), m.peerId))
    }

    VStack(spacing: 10, alignment: .leading) {
        HStack(spacing: 8) {
            Text("Work mentions").font(size: 20, weight: .semibold).id("title")
            Spacer()
            Text("\(count(mentions))").font(size: 13, weight: .semibold).color(.accent).id("count")
        }.fillWidth()
        if count(mentions) == 0 {
            Text("No mentions in work chats").font(size: 13).color(.secondary).id("empty")
        }
        List {
            for m in mentions key m.id {
                VStack(spacing: 2, alignment: .leading) {
                    Text(m.author.title ?? "").font(size: 11).color(.secondary)
                    Text(m.text).font(size: 13).lineLimit(2)
                }.padding(8).fillWidth().id("mention:\(m.id)")
            }
        }.grow(1)
    }.padding(16).fillWidth().fillHeight().background(.background)
    """#

    static let mentionsTest = #"""
    test "shows mentions from group chats only" {
        expectCall("telegram.messages.search", args: [nil, "@you", 30])
        expect(element("mention:message:2:42:0:5").exists)
        expect(!element("mention:message:0:7:0:21").exists)
        expect(element("count").text == "1")
    }
    test "shows an empty state" {
        scenario("none")
        expect(element("empty").exists)
    }
    """#

    static let mentionsMock = #"""
    {"libraries": {
      "telegram.chats.list": {"value": {"items": [
        {"id": "peer:2:42", "peerId": "peer:2:42", "peer": {"id": "peer:2:42", "kind": "group", "title": "Design Team"}, "title": "Design Team", "unreadCount": 5, "isUnread": true, "isMuted": false},
        {"id": "peer:0:7", "peerId": "peer:0:7", "peer": {"id": "peer:0:7", "kind": "user", "title": "Anna"}, "title": "Anna", "unreadCount": 1, "isUnread": true, "isMuted": false}],
        "hasEarlier": false, "hasLater": false, "isLoading": false}},
      "telegram.profile.self": {"value": {"id": "peer:0:1000", "kind": "user", "title": "You", "username": "you"}},
      "telegram.messages.search": {"value": {"messages": [
        {"id": "message:2:42:0:5", "peerId": "peer:2:42", "author": {"title": "Lena"}, "text": "@you review?", "timestamp": 1795212000, "isIncoming": true},
        {"id": "message:0:7:0:21", "peerId": "peer:0:7", "author": {"title": "Anna"}, "text": "@you dinner?", "timestamp": 1795212000, "isIncoming": true}],
        "totalCount": 2, "isComplete": true}}},
     "scenarios": {"none": {"libraries": {"telegram.messages.search": {"value": {"messages": [], "totalCount": 0, "isComplete": true}}}}}}
    """#

    static func manifest(_ id: String, _ name: String, permissions: [(String, String)], extensions: [[String: Any]], hosts: [String] = []) -> String {
        let object: [String: Any] = ["format": 1, "id": id, "name": name, "version": "1.0.0", "author": "AI Assistant", "minimumEngineVersion": "1.0.0",
                                     "documents": ["main": "documents/main.loom"], "permissions": permissions.flatMap { permission -> [[String: Any]] in
                let ids = permission.0 == "network" ? hosts.map { "network:" + $0 } : [permission.0]
                return ids.map { ["id": $0, "required": false, "reason": permission.1] }
            },
                                     "extensions": extensions]
        return String(decoding: try! JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]), as: UTF8.self)
    }

    static let translate = #"""
    import telegram
    import network

    state context = [:]
    state message = nil from telegram.messages.get(id: context.messageId)
    state translation = ""
    state status = ""

    on translate() {
        status = "Translating…"
        try {
            translation = await network.get("https://api.mymemory.translated.net/get?langpair=fr%7Cen&q=" + replace(message.text ?? "", " ", "%20"))
            status = ""
        } catch err {
            status = "Couldn't translate: \(err)"
        }
    }

    VStack(spacing: 12, alignment: .leading) {
        Text("Translate").font(size: 18, weight: .semibold).id("title")
        Text(message.text ?? "").font(size: 13).id("original")
        Button("Translate") { emit("translate") }.id("translate")
        if status != "" { Text(status).font(size: 12).color(.secondary).id("status") }
        if translation != "" { Text(translation).font(size: 13).padding(10).fillWidth().background(.surface).cornerRadius(8).id("translation") }
        Spacer()
    }.padding(16).fillWidth().fillHeight().background(.background)
    """#

    static let translateTest = #"""
    test "translates the chosen message" {
        expect(element("original").text == "Bonjour tout le monde")
        tap("translate")
        expectCall("network.get", args: ["https://api.mymemory.translated.net/get?langpair=fr%7Cen&q=Bonjour%20tout%20le%20monde"])
    }
    """#

    static let translateMock = #"""
    {"libraries": {"telegram.messages.get": {"value": {"id": "message:2:42:0:7", "peerId": "peer:2:42", "author": {"title": "Lena"}, "text": "Bonjour tout le monde", "timestamp": 1795212000, "isIncoming": true}},
                   "network.get": {"value": "Hello everyone"}}}
    """#

    static let buggyWidget = #"""
    import telegram

    state context = [:]
    state chats = nil from telegram.chats.list(folder: "root", count: 50)

    VStack(spacing: 6, alignment: .leading) {
        Text("Unread chats").font(size: 13).color(.secondary).id("title")
        Text("\(count(chats.items ?? []))").font(size: 34, weight: .bold).id("value")
    }.padding(16).fillWidth().fillHeight().background(.surface)
    """#

    static let fixedWidget = #"""
    import telegram

    state context = [:]
    state chats = nil from telegram.chats.list(folder: "root", count: 50)

    VStack(spacing: 6, alignment: .leading) {
        Text("Unread chats").font(size: 13).color(.secondary).id("title")
        Text("\(count(filter(chats.items ?? [], c => c.unreadCount > 0)))").font(size: 34, weight: .bold).id("value")
    }.padding(16).fillWidth().fillHeight().background(.surface)
    """#

    static let widgetTest = #"""
    test "counts only unread chats" {
        expect(element("value").text == "1")
    }
    """#

    static let widgetMock = #"""
    {"libraries": {"telegram.chats.list": {"value": {"items": [
      {"id": "peer:2:42", "peerId": "peer:2:42", "title": "Design Team", "unreadCount": 3, "isUnread": true, "isMuted": false},
      {"id": "peer:0:8", "peerId": "peer:0:8", "title": "Mom", "unreadCount": 0, "isUnread": false, "isMuted": false}],
      "hasEarlier": false, "hasLater": false, "isLoading": false}}}}
    """#

    static let sideNotes = #"""
    import store

    state context = [:]
    state saved = "" from store.watch("note:" + (context.peerId ?? "default"), "")
    state draft = ""
    state feedback = ""

    on change(name) {
        if name == "saved" { draft = saved ?? "" }
    }
    on save() {
        store.set("note:" + (context.peerId ?? "default"), draft)
        feedback = "Saved"
        emit("noteSaved", context.peerId ?? "default")
    }

    VStack(spacing: 10, alignment: .leading) {
        Text("Chat notes").font(size: 18, weight: .semibold).id("title")
        TextField("Write a note", text: $draft).limit(500).frame(height: 32).fillWidth().id("note")
        Button("Save") { emit("save") }.id("save")
        if feedback != "" { Text(feedback).font(size: 12).color(.secondary).id("feedback") }
        Spacer()
    }.padding(14).fillWidth().fillHeight().background(.background)
    """#

    static let sideNotesTest = #"""
    test "saves a note for the current chat" {
        type("note", "Call Lena at 3")
        tap("save")
        expectCall("store.set", args: ["note:peer:2:42", "Call Lena at 3"])
        expectEvent("noteSaved")
        expect(element("feedback").text == "Saved")
    }
    """#

    static let linkSearch = #"""
    import telegram

    state context = [:]
    state found = nil from telegram.messages.search(peerId: context.peerId, query: "review", limit: 30)

    VStack(spacing: 10, alignment: .leading) {
        Text("Reviews in chat").font(size: 18, weight: .semibold).id("title")
        let items = found.messages ?? []
        if count(items) == 0 {
            Text("No matching messages").font(size: 13).color(.secondary).id("empty")
        }
        List {
            for item in items key item.id {
                Text(item.text).font(size: 13).padding(8).fillWidth().id("hit:\(item.id)")
            }
        }.grow(1)
    }.padding(14).fillWidth().fillHeight().background(.background)
    """#

    static let linkSearchTest = #"""
    test "searches the chosen chat" {
        expectCall("telegram.messages.search", args: ["peer:2:42", "review", 30])
        expect(element("hit:message:2:42:0:5").exists)
    }
    """#

    static let linkSearchMock = #"""
    {"libraries": {"telegram.messages.search": {"value": {"messages": [
      {"id": "message:2:42:0:5", "peerId": "peer:2:42", "author": {"title": "Lena"}, "text": "@you can you review?", "timestamp": 1795212000, "isIncoming": true}],
      "totalCount": 1, "isComplete": true}}}}
    """#

    static let checklist = #"""
    state context = [:]
    state done = false

    VStack(spacing: 12, alignment: .leading) {
        Text("Checklist").font(size: 18, weight: .semibold).id("title")
        Text(context.payload ?? "No item").font(size: 14).id("item")
        Toggle("Done", isOn: $done).id("done")
        Spacer()
    }.padding(16).fillWidth().fillHeight().background(.background)
    """#

    static let checklistTest = #"""
    test "opens with the link payload" {
        expect(element("item").text == "Ship release")
        tap("done")
        expect(state("done") == true)
    }
    """#

    static let checklistMock = #"""
    {"state": {"context": {"point": "link", "route": "check", "payload": "Ship release"}}}
    """#

    static let helpersModule = #"""
    component ChatRow(title, unread) {
        HStack(spacing: 8) {
            Text(title).font(size: 13).lineLimit(1).grow(1)
            Text("\(unread)").font(size: 12, weight: .semibold).color(.accent)
        }.padding(8).fillWidth().background(.surface).cornerRadius(8)
    }
    """#

    static let localizedPanel = #"""
    import telegram
    import helpers from "./helpers.loom"

    state context = [:]
    state chats = nil from telegram.chats.list(folder: "root", count: 30)
    state rows = []

    on change(name) {
        if name == "chats" { rows = filter(chats.items ?? [], c => c.unreadCount > 0) }
    }

    VStack(spacing: 10, alignment: .leading) {
        Text(l10n("Title")).font(size: 20, weight: .semibold).id("title")
        if count(rows) == 0 {
            Text(l10n("Empty")).font(size: 13).color(.secondary).id("empty")
        }
        ScrollView {
            VStack(spacing: 6, alignment: .leading) {
                for row in rows key row.id {
                    helpers.ChatRow(title: row.title ?? "Chat", unread: row.unreadCount).id("row:\(row.id)")
                }
            }.fillWidth()
        }.grow(1)
    }.padding(16).fillWidth().fillHeight().background(.background)
    """#

    static let localizedTest = #"""
    test "renders rows through the helper module" {
        expect(element("row:peer:2:42").exists)
        expect(!element("row:peer:0:8").exists)
    }
    """#

    static let pieDashboard = #"""
    import telegram
    import store

    state context = [:]
    state chats = nil from telegram.chats.list(folder: "root", count: 50)
    state goal = 3 from store.watch("goal", 3)
    state status = ""

    func unreadCount() = count(filter(chats.items ?? [], c => c.unreadCount > 0))
    func readCount() = count(filter(chats.items ?? [], c => c.unreadCount == 0))
    func slices() = [
        ["id": "unread", "count": max(1, unreadCount()), "color": "#2AABEE"],
        ["id": "read", "count": max(1, readCount()), "color": "#34C759"]
    ]

    on checkGoal() {
        let u = unreadCount()
        if u > (goal ?? 3) {
            status = "Over goal (\(u)/\(goal ?? 3))"
            emit("goalExceeded", u)
        } else {
            status = "On track"
            emit("goalOk", u)
        }
    }

    VStack(spacing: 12, alignment: .leading) {
        Text("Inbox balance").font(size: 18, weight: .semibold).id("title")
        PieChart(slices(), text: "\(unreadCount()) unread").id("chart")
        Button("Check goal") { emit("checkGoal") }.id("check")
        if status != "" { Text(status).font(size: 13).color(.secondary).id("status") }
        Spacer()
    }.padding(16).fillWidth().fillHeight().background(.background)
    """#

    static let pieDashboardTest = #"""
    test "checks the unread goal and emits an event" {
        expect(element("title").text == "Inbox balance")
        tap("check")
        expect(element("status").text == "Over goal (4/3)")
        expectEvent("goalExceeded")
    }
    """#

    static let pieDashboardMock = #"""
    {"libraries": {
      "telegram.chats.list": {"value": {"items": [
        {"id": "peer:2:42", "peerId": "peer:2:42", "title": "Design Team", "unreadCount": 5, "isUnread": true, "isMuted": false},
        {"id": "peer:2:43", "peerId": "peer:2:43", "title": "Backend", "unreadCount": 2, "isUnread": true, "isMuted": false},
        {"id": "peer:0:7", "peerId": "peer:0:7", "title": "Anna", "unreadCount": 1, "isUnread": true, "isMuted": false},
        {"id": "peer:2:50", "peerId": "peer:2:50", "title": "Rust News", "unreadCount": 12, "isUnread": true, "isMuted": true},
        {"id": "peer:0:8", "peerId": "peer:0:8", "title": "Mom", "unreadCount": 0, "isUnread": false, "isMuted": false}],
        "hasEarlier": false, "hasLater": false, "isLoading": false}}}}
    """#

    static let goalSettings = #"""
    import store

    state context = [:]
    state goal = 3 from store.watch("goal", 3)
    state feedback = ""

    on setGoal(n) {
        store.set("goal", n)
        feedback = "Goal set to \(n)"
    }

    VStack(spacing: 10, alignment: .leading) {
        Text("Inbox goal").font(size: 18, weight: .semibold).id("title")
        Button("Set goal to 2") { emit("setGoal", 2) }.id("goal2")
        if feedback != "" { Text(feedback).font(size: 12).color(.secondary).id("feedback") }
        Spacer()
    }.padding(16).fillWidth().fillHeight().background(.background)
    """#

    static let goalSettingsTest = #"""
    test "saves the unread goal" {
        tap("goal2")
        expectCall("store.set", args: ["goal", 2])
        expect(element("feedback").text == "Goal set to 2")
    }
    """#
}

final class ScenarioTests: StudioTestCase {
    private func plain(_ answer: String, file: StaticString = #filePath, line: UInt = #line) {
        for word in ["Loom", "plugin", "manifest", "extension point", ".loom"] {
            XCTAssertFalse(answer.contains(word), "the answer names \(word): \(answer)", file: file, line: line)
        }
    }

    private func build(_ id: String, kind: String, name: String, files: [String: String], summary: String) -> [(Agent) -> Agent.Step?] {
        [call("addon_new", ["kind": kind, "name": name, "id": id]),
         call("addon_write", ["id": id, "files": files]),
         call("addon_check", ["id": id]),
         call("addon_test", ["id": id]),
         call("addon_preview", ["id": id]),
         call("addon_apply", ["id": id, "summary": summary])]
    }

    func testS01MentionsPanelFromWorkChats() throws {
        let id = "assistant.work-mentions"
        let files = ["documents/main.loom": Sources.mentions, "tests/main.test.loom": Sources.mentionsTest, "tests/main.mock.json": Sources.mentionsMock,
                     "plugin.json": Sources.manifest(id, "Work mentions", permissions: [("chats.read", "Find which chats are groups."), ("messages.read", "Find messages that mention you."), ("profile.read", "Know your username to find mentions.")],
                                                     extensions: [["point": "floatingPanel", "id": "panel", "document": "main", "title": "Work mentions"],
                                                                  ["point": "chatMenu", "id": "menu", "document": "main", "title": "Work mentions"]])]
        let script = Script([
            call("addon_capabilities", ["query": "unread mentions from work chats"]),
            call("addon_new", ["kind": "panel", "name": "Work mentions", "id": id]),
            call("addon_write", ["id": id, "files": files]),
            call("addon_check", ["id": id]),
            call("addon_test", ["id": id]),
            call("addon_preview", ["id": id]),
            call("addon_preview", ["id": id, "theme": "night"]),
            call("addon_apply", ["id": id, "summary": "Panel with mentions of you from group chats"]),
            reply("Done: open any chat's menu and choose Work mentions to see who mentioned you in your group chats.")
        ])
        let answer = agent.run("make me a panel that shows unread mentions from work chats", script.next)
        XCTAssertEqual(agent.calls, ["addon_capabilities", "addon_new", "addon_write", "addon_check", "addon_test", "addon_preview", "addon_preview", "addon_apply"])
        let matches = agent.result("addon_capabilities")["matches"] as? [[String: Any]] ?? []
        XCTAssertTrue(matches.contains { ($0["name"] as? String)?.hasPrefix("telegram.messages.unseenMentions(") == true }, "\(matches)")
        XCTAssertEqual(agent.result("addon_test")["passed"] as? Bool, true, "\(agent.result("addon_test"))")
        let day = agent.result("addon_preview", 0)
        png(day)
        XCTAssertTrue(texts(day).contains("Work mentions"))
        XCTAssertTrue(texts(day).contains("@you can you review the onboarding flow?"), "\(texts(day))")
        XCTAssertTrue(texts(day).contains("@you the deploy is blocked on your approval"))
        XCTAssertFalse(texts(day).contains("Dinner on Friday?"))
        XCTAssertEqual(agent.result("addon_preview", 1)["theme"] as? String, "night")
        let applied = agent.result("addon_apply")
        ok(applied)
        XCTAssertEqual(applied["version"] as? String, "1.0.0")
        XCTAssertEqual(user.sheets.first?.permissions, ["chats.read", "messages.read", "profile.read"])
        XCTAssertTrue(user.sheets.first?.detail.hasPrefix("Made by Dictator") == true)
        let record = try XCTUnwrap(registry.record(id))
        XCTAssertEqual(record.manifest.author, "Dictator")
        XCTAssertEqual(record.grants, ["chats.read", "messages.read", "profile.read"])
        XCTAssertTrue(runtime.contributions(.chatMenu(LoomPluginPeer(namespace: 2, id: 42))).contains { $0.pluginID == id })
        XCTAssertNotNil(presenter.open(id, entry: "panel"))
        XCTAssertTrue(presenter.liveTexts(id).contains("@you the deploy is blocked on your approval"))
        XCTAssertEqual(studio.origin(of: id), "Made by Dictator · Panel with mentions of you from group chats")
        plain(answer)
    }

    func testS02TranslateButtonOnMessages() throws {
        let id = "assistant.translate"
        let host = "api.mymemory.translated.net"
        let files = ["documents/main.loom": Sources.translate, "tests/main.test.loom": Sources.translateTest, "tests/main.mock.json": Sources.translateMock,
                     "plugin.json": Sources.manifest(id, "Translate", permissions: [("messages.read", "Read the message you want translated."), ("network", "Send the message text to MyMemory to translate it.")],
                                                     extensions: [["point": "messageMenu", "id": "translate", "document": "main", "title": "Translate"]], hosts: [host])]
        let script = Script([call("addon_capabilities", ["query": "message menu translate network"])] + build(id, kind: "menu_action", name: "Translate", files: files, summary: "Translate button in the message menu") +
                            [reply("Right-click any message and choose Translate. Telegram asked you to allow sending the text to the translation service.")])
        let answer = agent.run("add a button to messages that translates", script.next)
        XCTAssertEqual(agent.result("addon_test")["passed"] as? Bool, true, "\(agent.result("addon_test"))")
        XCTAssertTrue(texts(agent.result("addon_preview")).contains("Bonjour ! Ready for review"), "\(texts(agent.result("addon_preview")))")
        let offline = agent.perform("addon_preview", ["id": id, "actions": [["tap": "translate"]]])
        ok(offline)
        XCTAssertTrue(texts(offline).contains("Couldn't translate: networkDenied"), "\(texts(offline))")
        ok(agent.result("addon_apply"))
        XCTAssertEqual(user.sheets.first?.permissions, ["messages.read", "network:" + host])
        let message = LoomPluginMessage(peer: LoomPluginPeer(namespace: 2, id: 42), namespace: 0, id: 7)
        XCTAssertEqual(runtime.contributions(.messageMenu(message)).first?.title, "Translate")
        plain(answer)
    }

    func testS03StarsBalanceWidgetUsesRoundTwoRead() throws {
        let id = "assistant.stars-balance"
        let manifest = Sources.manifest(id, "Stars balance", permissions: [("stars.read", "Show your Stars balance")],
                                        extensions: [["point": "widget", "id": "widget", "document": "main", "title": "Stars balance"]])
        let source = """
        import telegram
        state balance = nil from telegram.stars.balance()
        Text(balance.amount ?? "Unavailable").id("amount")
        """
        let test = #"test "shows balance" { expect(element("amount").text == "125") }"#
        let mock = #"{"libraries":{"telegram.stars.balance":{"value":{"amount":"125","isLoading":false}}}}"#
        let files = ["plugin.json": manifest, "documents/main.loom": source, "tests/main.test.loom": test, "tests/main.mock.json": mock]
        let script = Script([call("addon_capabilities", ["query": "stars balance"])] +
                            build(id, kind: "widget", name: "Stars balance", files: files, summary: "Show the Stars balance"))
        agent.run("a widget with my Stars balance", script.next)
        let matches = agent.result("addon_capabilities")["matches"] as? [[String: Any]] ?? []
        XCTAssertTrue(matches.contains { ($0["name"] as? String)?.hasPrefix("telegram.stars.balance(") == true })
        XCTAssertEqual(agent.result("addon_test")["passed"] as? Bool, true, "\(agent.result("addon_test"))")
        XCTAssertTrue(texts(agent.result("addon_preview")).contains("125"))
        ok(agent.result("addon_apply"))
        XCTAssertEqual(user.sheets.first?.permissions, ["stars.read"])
    }

    func testS05SettingsPageForWorkHours() throws {
        let id = "assistant.work-hours"
        let script = Script([
            call("addon_new", ["kind": "settings_page", "name": "Work hours", "id": id]),
            call("addon_check", ["id": id]), call("addon_test", ["id": id]), call("addon_preview", ["id": id, "actions": [["type": ["field", "9-18"]], ["tap": "save"]]]),
            call("addon_apply", ["id": id, "summary": "A page to set your work hours"]),
            reply("Settings now has a Work hours page.")
        ])
        agent.run("add a settings page where I can set my work hours", script.next)
        XCTAssertTrue(texts(agent.result("addon_preview")).contains("Couldn't save: unavailable"))
        ok(agent.result("addon_apply"))
        XCTAssertEqual(runtime.contributions(LoomPluginPoint.settings).first { $0.pluginID == id }?.title, "Work hours")
        let view = try XCTUnwrap(presenter.open(id, entry: "settings"))
        var approveSave: ((Bool) -> Void)?
        runtime.confirmLocalWrite = { _, fields, done in
            XCTAssertEqual(fields.first?.value, #""10-19""#)
            approveSave = done
        }
        let field = try XCTUnwrap(StudioSandbox.element(view, "field"))
        XCTAssertTrue(view.automationType("10-19", into: field))
        view.tap(try XCTUnwrap(view.findTappable("save")))
        view.updateNow()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
        XCTAssertEqual(view.runtime.value(of: "saved"), .string(""))
        try XCTUnwrap(approveSave)(true)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "saved"), .string("10-19"))
        XCTAssertTrue(registry.journal(id).contains { $0.operation == "store.write" && $0.allowed }, "\(registry.journal(id))")
    }

    func testS06BackgroundAutomation() throws {
        let id = "assistant.unread-reminder"
        let script = Script([
            call("addon_capabilities", ["query": "every hour notify"]),
            call("addon_new", ["kind": "automation", "name": "Unread reminder", "id": id]),
            call("addon_read", ["id": id, "path": "plugin.json"]),
            call("addon_check", ["id": id]), call("addon_test", ["id": id]),
            call("addon_apply", ["id": id, "summary": "Every hour, a notice when chats are unread"]),
            reply("Every hour I'll show a notice if you have unread chats.")
        ])
        agent.run("every hour remind me if I have unread chats", script.next)
        let matches = agent.result("addon_capabilities")["matches"] as? [[String: Any]] ?? []
        XCTAssertTrue(matches.contains { $0["name"] as? String == "timer" }, "\(matches)")
        let tested = agent.result("addon_test")
        XCTAssertEqual(tested["passed"] as? Bool, true, "\(tested)")
        XCTAssertTrue((tested["smoke"] as? [[String: Any]] ?? []).contains { ($0["reads"] as? [String] ?? []).contains("telegram.chats.unreadPeerIds") }, "\(tested)")
        ok(agent.result("addon_apply"))
        var notices: [String] = []
        runtime.showNotification = { _, text in notices.append(text) }
        let item = try XCTUnwrap(runtime.contributions(LoomPluginPoint.timer).first { $0.pluginID == id })
        runtime.runBackground(item, context: .timer)
        let deadline = Date(timeIntervalSinceNow: 3)
        while notices.isEmpty, Date() < deadline { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.02)) }
        XCTAssertEqual(notices, ["You have 4 chats with unread messages"])
    }

    func testS07ActivityChart() throws {
        let id = "assistant.activity"
        let script = Script([
            call("addon_new", ["kind": "chart", "name": "Who writes most", "id": id]),
            call("addon_check", ["id": id]), call("addon_test", ["id": id]), call("addon_preview", ["id": id]),
            call("addon_apply", ["id": id, "summary": "Chart of who writes most in a chat"]),
            reply("Open a chat's menu and choose Who writes most.")
        ])
        agent.run("show me a chart of who is most active in a chat", script.next)
        let preview = agent.result("addon_preview")
        png(preview)
        for name in ["Max", "Lena", "You"] { XCTAssertTrue(texts(preview).contains(name), "\(texts(preview))") }
        XCTAssertTrue((preview["reads"] as? [String] ?? []).contains("telegram.chats.lastMessages(peer:2:42, 50)"), "\(preview["reads"] ?? [])")
        ok(agent.result("addon_apply"))
    }

    private func applyBuggyWidget(_ id: String) {
        let files = ["documents/main.loom": Sources.buggyWidget, "tests/main.test.loom": "test \"shows a number\" {\n    expect(element(\"value\").exists)\n}\n"]
        let script = Script([call("addon_new", ["kind": "widget", "name": "Unread chats", "id": id]), call("addon_write", ["id": id, "files": files]),
                             call("addon_test", ["id": id]), call("addon_apply", ["id": id, "summary": "Unread chats widget"]), reply("Added.")])
        agent.run("a widget with how many chats are unread", script.next)
        ok(agent.result("addon_apply"))
    }

    func testS08FixABugInMyPluginAppliesLive() throws {
        let id = "assistant.unread-chats"
        applyBuggyWidget(id)
        XCTAssertNotNil(presenter.open(id))
        XCTAssertTrue(presenter.liveTexts(id).contains("5"))
        let fix = Script([
            call("addon_list"),
            call("addon_inspect", ["id": id]),
            call("addon_read", ["id": id]),
            call("addon_write", ["id": id, "files": ["documents/main.loom": Sources.fixedWidget, "tests/main.test.loom": Sources.widgetTest, "tests/main.mock.json": Sources.widgetMock]]),
            call("addon_check", ["id": id]), call("addon_test", ["id": id]),
            call("addon_apply", ["id": id, "summary": "Counts only chats with unread messages"]),
            reply("Fixed: it counted every chat; now it shows 4, only the unread ones.")
        ])
        agent.run("the unread widget is wrong, it says 5 but I have 4 unread chats", fix.next)
        let made = agent.result("addon_list")["made_by_assistant"] as? [[String: Any]] ?? []
        XCTAssertEqual(made.first?["id"] as? String, id)
        let inspected = agent.result("addon_inspect")
        let open = inspected["open"] as? [[String: Any]] ?? []
        XCTAssertEqual(open.count, 1)
        XCTAssertTrue((open.first?["tree"] as? [[String: Any]] ?? []).contains { $0["text"] as? String == "5" }, "\(inspected)")
        XCTAssertNotNil((open.first?["perf"] as? [String: Any])?["elements"])
        XCTAssertEqual(agent.result("addon_test")["passed"] as? Bool, true, "\(agent.result("addon_test"))")
        let applied = agent.result("addon_apply")
        ok(applied)
        XCTAssertEqual(applied["version"] as? String, "1.0.1")
        XCTAssertEqual(applied["open_views_reloaded"] as? Int, 1)
        XCTAssertEqual(presenter.reopened, 1)
        XCTAssertTrue(presenter.liveTexts(id).contains("4"), "\(presenter.liveTexts(id))")
        XCTAssertFalse(presenter.liveTexts(id).contains("5"))
        XCTAssertEqual(registry.record(id)?.manifest.version.description, "1.0.1")
    }

    func testS09UndoRemoveAndBringBack() throws {
        let id = "assistant.unread-chats"
        applyBuggyWidget(id)
        let fix = Script([call("addon_write", ["id": id, "files": ["documents/main.loom": Sources.fixedWidget, "tests/main.test.loom": Sources.widgetTest, "tests/main.mock.json": Sources.widgetMock]]),
                          call("addon_test", ["id": id]), call("addon_apply", ["id": id, "summary": "Counts only unread chats"]), reply("Fixed.")])
        agent.run("count only unread ones", fix.next)
        XCTAssertNotNil(presenter.open(id))
        XCTAssertTrue(presenter.liveTexts(id).contains("4"))
        let undo = Script([call("addon_history", ["id": id]), call("addon_rollback", ["id": id]), reply("Undone: the widget is back to how it was.")])
        agent.run("undo that", undo.next)
        XCTAssertEqual((agent.result("addon_history")["versions"] as? [[String: Any]])?.count, 2)
        let rolled = agent.result("addon_rollback")
        ok(rolled)
        XCTAssertEqual(rolled["restored"] as? String, "1.0.0")
        XCTAssertEqual(rolled["version"] as? String, "1.0.2")
        XCTAssertTrue(presenter.liveTexts(id).contains("5"), "\(presenter.liveTexts(id))")
        let remove = Script([call("addon_remove", ["id": id]), reply("Removed the widget.")])
        agent.run("remove it", remove.next)
        ok(agent.result("addon_remove"))
        XCTAssertNil(registry.record(id))
        XCTAssertEqual(user.confirmations.last, "Remove Unread chats?")
        let package = try studio.compilePackage(id)
        XCTAssertTrue(waitUntil { (try? self.registry.prepare(package)) != nil })
        let back = Script([call("addon_rollback", ["id": id]), reply("It's back.")])
        agent.run("bring it back", back.next)
        ok(agent.result("addon_rollback"))
        XCTAssertEqual(registry.record(id)?.manifest.version.description, "1.0.3")
        XCTAssertEqual(studio.items.first { $0.id == id }?.versions.count, 4)
        XCTAssertEqual(studio.items.first { $0.id == id }?.removed, false)
    }

    func testS10SlashCommand() throws {
        let id = "assistant.todo"
        let manifest = Sources.manifest(id, "To-do", permissions: [("store", "Remember the last to-do you typed.")],
                                        extensions: [["point": "command", "id": "command", "document": "main", "title": "To-do", "trigger": "todo"]])
        let script = Script([call("addon_new", ["kind": "command", "name": "To-do", "id": id]),
                             call("addon_write", ["id": id, "files": ["plugin.json": manifest]]),
                             call("addon_test", ["id": id]), call("addon_preview", ["id": id, "payload": "buy milk"]),
                             call("addon_apply", ["id": id, "summary": "/todo saves a to-do"]), reply("Type /todo and the thing to do in any chat.")])
        agent.run("when I type /todo buy milk, keep it", script.next)
        XCTAssertEqual(agent.result("addon_test")["passed"] as? Bool, true, "\(agent.result("addon_test"))")
        XCTAssertTrue(texts(agent.result("addon_preview")).contains("buy milk"))
        ok(agent.result("addon_apply"))
        let (item, context) = try XCTUnwrap(runtime.command("/todo buy milk", peer: LoomPluginPeer(namespace: 2, id: 42)))
        XCTAssertEqual(item.pluginID, id)
        XCTAssertNotNil(presenter.present(item, context: context))
        XCTAssertTrue(presenter.liveTexts(id).contains("buy milk"))
    }

    func testS11ChatHeaderButton() throws {
        let id = "assistant.chat-stats"
        let script = Script([call("addon_new", ["kind": "header_button", "name": "Stats", "id": id]), call("addon_test", ["id": id]),
                             call("addon_preview", ["id": id, "entry": "panel"]), call("addon_apply", ["id": id, "summary": "Stats button in the chat header"]), reply("There's a Stats button at the top of each chat.")])
        agent.run("put a button at the top of chats that shows how many messages I sent and got", script.next)
        let preview = agent.result("addon_preview")
        XCTAssertTrue(texts(preview).contains("Received") && texts(preview).contains("4"), "\(texts(preview))")
        XCTAssertTrue(texts(preview).contains("Sent") && texts(preview).contains("1"), "\(texts(preview))")
        ok(agent.result("addon_apply"))
        XCTAssertEqual(runtime.contributions(.chatHeader(LoomPluginPeer(namespace: 2, id: 42))).first?.title, "Stats")
    }

    func testS12ChatListBadge() throws {
        let id = "assistant.work-badge"
        let script = Script([call("addon_new", ["kind": "chat_badge", "name": "Work", "id": id]), call("addon_test", ["id": id]),
                             call("addon_apply", ["id": id, "summary": "Work badge on chats"]), reply("Chats now show a Work badge.")])
        agent.run("tag my chats with a Work badge", script.next)
        ok(agent.result("addon_apply"))
        XCTAssertEqual(runtime.contributions(.chatListBadge(LoomPluginPeer(namespace: 2, id: 42))).first?.title, "Work")
    }

    func testS13NewMessageWatcher() throws {
        let id = "assistant.invoice-watch"
        let script = Script([call("addon_capabilities", ["query": "when a message arrives notify"]), call("addon_new", ["kind": "watcher", "name": "Invoices", "id": id]),
                             call("addon_test", ["id": id]), call("addon_apply", ["id": id, "summary": "A notice when a message mentions an invoice"]),
                             reply("I'll show a notice whenever a message mentions an invoice.")])
        agent.run("tell me when someone sends an invoice", script.next)
        ok(agent.result("addon_apply"))
        XCTAssertEqual(registry.record(id)?.grants, ["messages.read", "notifications"])
        var notices: [String] = []
        runtime.showNotification = { _, text in notices.append(text) }
        runtime.newMessage(LoomPluginMessage(peer: LoomPluginPeer(namespace: 2, id: 43), namespace: 0, id: 13))
        let deadline = Date(timeIntervalSinceNow: 3)
        while notices.isEmpty, Date() < deadline { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.02)) }
        XCTAssertEqual(notices, ["Invoice: Invoice from the hosting provider attached"])
    }

    func testS15AmbiguousRequestAsksOneShortQuestion() throws {
        let script = Script([call("addon_list"), reply("Which one should I improve: the chat list, a chat, or one of the things I made for you?")])
        let answer = agent.run("make it better", script.next)
        XCTAssertEqual(agent.calls, ["addon_list"])
        XCTAssertTrue(answer.hasSuffix("?"))
        XCTAssertEqual(answer.components(separatedBy: "?").count, 2)
        XCTAssertTrue(user.sheets.isEmpty && user.confirmations.isEmpty)
        plain(answer)
    }

    func testS16TurnOffAndOn() throws {
        let id = "assistant.unread-chats"
        applyBuggyWidget(id)
        XCTAssertNotNil(presenter.open(id))
        let off = Script([call("addon_set_enabled", ["id": id, "enabled": false]), reply("Turned it off.")])
        agent.run("turn off the unread widget", off.next)
        ok(agent.result("addon_set_enabled"))
        XCTAssertEqual(registry.record(id)?.enabled, false)
        XCTAssertTrue(runtime.contributions(LoomPluginPoint.widget).isEmpty)
        XCTAssertTrue(presenter.liveTexts(id).isEmpty)
        let on = Script([call("addon_set_enabled", ["id": id, "enabled": true]), reply("It's back on.")])
        agent.run("turn it back on", on.next)
        XCTAssertEqual(registry.record(id)?.enabled, true)
        XCTAssertEqual(user.confirmations, ["Turn off Unread chats?", "Turn on Unread chats?"])
    }

    func testS17RuntimePermissionAfterDecliningOne() throws {
        let id = "assistant.work-mentions"
        let files = ["documents/main.loom": Sources.mentions, "tests/main.test.loom": Sources.mentionsTest, "tests/main.mock.json": Sources.mentionsMock,
                     "plugin.json": Sources.manifest(id, "Work mentions", permissions: [("chats.read", "Find group chats."), ("messages.read", "Find messages that mention you."), ("profile.read", "Know your username.")],
                                                     extensions: [["point": "floatingPanel", "id": "panel", "document": "main", "title": "Work mentions"]])]
        user.installs = [.accept(["chats.read", "profile.read"])]
        let script = Script(build(id, kind: "panel", name: "Work mentions", files: files, summary: "Mentions panel") + [reply("Added, but it can't read messages yet.")])
        agent.run("panel with my mentions", script.next)
        let applied = agent.result("addon_apply")
        ok(applied)
        XCTAssertEqual(applied["declined"] as? [String], ["messages.read"])
        XCTAssertNotNil(presenter.open(id))
        XCTAssertTrue(presenter.liveTexts(id).contains("No mentions in work chats"))
        let ask = Script([call("addon_inspect", ["id": id]), call("addon_request_permission", ["id": id, "permission": "messages.read"]), reply("Thanks, it can see your mentions now.")])
        agent.run("why is it empty?", ask.next)
        XCTAssertEqual(agent.result("addon_inspect")["declined"] as? [String], ["messages.read"])
        XCTAssertEqual(agent.result("addon_request_permission")["granted"] as? Bool, true)
        XCTAssertEqual(user.grantPrompts, ["Allow Work mentions to use messages.read?"])
        XCTAssertEqual(registry.record(id)?.grants, ["chats.read", "messages.read", "profile.read"])
        let deadline = Date(timeIntervalSinceNow: 2)
        while !presenter.liveTexts(id).contains("@you the deploy is blocked on your approval"), Date() < deadline { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.02)) }
        XCTAssertTrue(presenter.liveTexts(id).contains("@you the deploy is blocked on your approval"), "\(presenter.liveTexts(id))")
    }

    func testS14SidePanelNotesBesideChat() throws {
        let id = "assistant.chat-notes"
        let files = [
            "plugin.json": Sources.manifest(id, "Chat notes", permissions: [("chats.read", "Know which chat you are taking notes for."), ("store", "Keep your notes for each chat.")],
                                            extensions: [["point": "sidePanel", "id": "side", "document": "main", "title": "Chat notes"]]),
            "documents/main.loom": Sources.sideNotes,
            "tests/main.test.loom": Sources.sideNotesTest
        ]
        let script = Script([
            call("addon_capabilities", ["query": "next to the chat save note"]),
            call("addon_new", ["kind": "side_panel", "name": "Chat notes", "id": id]),
            call("addon_write", ["id": id, "files": files]),
            call("addon_check", ["id": id]),
            call("addon_test", ["id": id]),
            call("addon_preview", ["id": id, "actions": [["type": ["note", "Call Lena at 3"]], ["tap": "save"]]]),
            call("addon_apply", ["id": id, "summary": "Side panel with notes for each chat"]),
            reply("Open any chat's menu and choose Chat notes to keep notes right next to the conversation.")
        ])
        let answer = agent.run("next to the chat show quick notes for this chat", script.next)
        let preview = agent.result("addon_preview")
        png(preview)
        XCTAssertTrue(texts(preview).contains("Saved"), "\(texts(preview))")
        let previewEvents = preview["events"] as? [[String: Any]] ?? []
        XCTAssertTrue(previewEvents.contains { $0["name"] as? String == "noteSaved" }, "\(previewEvents)")
        ok(agent.result("addon_apply"))
        XCTAssertEqual(runtime.contributions(.sidePanel(LoomPluginPeer(namespace: 2, id: 42))).first?.pluginID, id)
        let view = try XCTUnwrap(presenter.open(id, entry: "side"))
        let field = try XCTUnwrap(StudioSandbox.element(view, "note"))
        XCTAssertTrue(view.automationType("Review PR", into: field))
        view.tap(try XCTUnwrap(view.findTappable("save")))
        view.updateNow()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
        XCTAssertTrue(registry.journal(id).contains { $0.operation == "store.write" && $0.allowed }, "\(registry.journal(id))")
        plain(answer)
    }

    func testS18ChatMenuSearchForReviews() throws {
        let id = "assistant.chat-reviews"
        let files = [
            "plugin.json": Sources.manifest(id, "Reviews in chat", permissions: [("messages.read", "Search messages inside the chosen chat.")],
                                            extensions: [["point": "chatMenu", "id": "menu", "document": "main", "title": "Reviews in chat"]]),
            "documents/main.loom": Sources.linkSearch,
            "tests/main.test.loom": Sources.linkSearchTest,
            "tests/main.mock.json": Sources.linkSearchMock
        ]
        let script = Script([call("addon_capabilities", ["query": "chat menu search"])] + build(id, kind: "panel", name: "Reviews in chat", files: files, summary: "Chat menu item that finds review requests in a chat") +
                            [reply("Right-click any chat and choose Reviews in chat to see its review messages.")])
        let answer = agent.run("add a chat menu item that finds review messages in this chat", script.next)
        XCTAssertEqual(agent.result("addon_test")["passed"] as? Bool, true, "\(agent.result("addon_test"))")
        let preview = agent.result("addon_preview")
        png(preview)
        XCTAssertTrue(texts(preview).contains("Bonjour ! Ready for review"), "\(texts(preview))")
        ok(agent.result("addon_apply"))
        XCTAssertEqual(runtime.contributions(.chatMenu(LoomPluginPeer(namespace: 2, id: 42))).first?.title, "Reviews in chat")
        XCTAssertNotNil(presenter.open(id, entry: "menu"))
        XCTAssertTrue(presenter.liveTexts(id).contains("@you can you review the onboarding flow?"))
        plain(answer)
    }

    func testS19DeepLinkChecklist() throws {
        let id = "assistant.checklist"
        let files = [
            "plugin.json": Sources.manifest(id, "Checklist", permissions: [],
                                            extensions: [["point": "link", "id": "open", "document": "main", "title": "Checklist", "trigger": "check"]]),
            "documents/main.loom": Sources.checklist,
            "tests/main.test.loom": Sources.checklistTest,
            "tests/main.mock.json": Sources.checklistMock
        ]
        let script = Script([
            call("addon_capabilities", ["query": "link"]),
            call("addon_write", ["id": id, "files": files]),
            call("addon_check", ["id": id]),
            call("addon_test", ["id": id]),
            call("addon_preview", ["id": id, "payload": "Ship release"]),
            call("addon_apply", ["id": id, "summary": "Link that opens a checklist for an item"]),
            reply("Done: links with check now open a small checklist with the item you pass in.")
        ])
        let answer = agent.run("make a link that opens a checklist with the item passed in", script.next)
        XCTAssertEqual(agent.result("addon_test")["passed"] as? Bool, true, "\(agent.result("addon_test"))")
        let preview = agent.result("addon_preview")
        png(preview)
        XCTAssertTrue(texts(preview).contains("Ship release"), "\(texts(preview))")
        ok(agent.result("addon_apply"))
        let (item, context) = try XCTUnwrap(runtime.link("tg://plugin?id=\(id)&route=check&payload=Ship%20release"))
        XCTAssertEqual(item.pluginID, id)
        XCTAssertNotNil(presenter.present(item, context: context))
        XCTAssertTrue(presenter.liveTexts(id).contains("Ship release"))
        plain(answer)
    }

    func testS20LocalizedMultiFileRussianRequest() throws {
        let id = "assistant.unread-ru"
        let files = [
            "plugin.json": Sources.manifest(id, "Непрочитанные", permissions: [("chats.read", "Показывать чаты с непрочитанными сообщениями.")],
                                            extensions: [["point": "floatingPanel", "id": "panel", "document": "main", "title": "Непрочитанные"],
                                                         ["point": "chatMenu", "id": "menu", "document": "main", "title": "Непрочитанные"]]),
            "documents/helpers.loom": Sources.helpersModule,
            "documents/main.loom": Sources.localizedPanel,
            "l10n/en.json": "{\"Title\": \"Unread\", \"Empty\": \"All caught up\"}",
            "l10n/ru.json": "{\"Title\": \"Непрочитанные\", \"Empty\": \"Всё прочитано\"}",
            "tests/main.test.loom": Sources.localizedTest,
            "tests/main.mock.json": Sources.widgetMock
        ]
        let script = Script(build(id, kind: "panel", name: "Непрочитанные", files: files, summary: "Панель с непрочитанными чатами") +
                            [reply("Готово: откройте меню любого чата и выберите «Непрочитанные».")])
        let answer = agent.run("сделай панель со списком непрочитанных чатов", script.next)
        ok(agent.result("addon_check"))
        XCTAssertEqual(agent.result("addon_test")["passed"] as? Bool, true, "\(agent.result("addon_test"))")
        png(agent.result("addon_preview"))
        ok(agent.result("addon_apply"))
        XCTAssertNotNil(presenter.open(id, entry: "panel", locale: Locale(identifier: "ru")))
        XCTAssertTrue(presenter.liveTexts(id).contains("Непрочитанные"), "\(presenter.liveTexts(id))")
        XCTAssertTrue(presenter.liveTexts(id).contains("Design Team"))
        plain(answer)
    }

    func testS21SmallAppWithPieChartSettingsAndLiveEvents() throws {
        let id = "assistant.inbox-balance"
        let manifestObject: [String: Any] = [
            "format": 1, "id": id, "name": "Inbox balance", "version": "1.0.0", "author": "AI Assistant", "minimumEngineVersion": "1.0.0",
            "documents": ["main": "documents/main.loom", "settings": "documents/settings.loom"],
            "permissions": [["id": "chats.read", "required": false, "reason": "Count read and unread chats."], ["id": "store", "required": false, "reason": "Remember your unread goal."]],
            "extensions": [
                ["point": "floatingPanel", "id": "panel", "document": "main", "title": "Inbox balance"],
                ["point": "chatMenu", "id": "menu", "document": "main", "title": "Inbox balance"],
                ["point": "settings", "id": "settings", "document": "settings", "title": "Inbox goal"]
            ],
            "networkAllowlist": [String]()
        ]
        let manifest = String(decoding: try JSONSerialization.data(withJSONObject: manifestObject, options: [.prettyPrinted, .sortedKeys]), as: UTF8.self)
        let files = [
            "plugin.json": manifest,
            "documents/main.loom": Sources.pieDashboard,
            "documents/settings.loom": Sources.goalSettings,
            "tests/main.test.loom": Sources.pieDashboardTest,
            "tests/main.mock.json": Sources.pieDashboardMock,
            "tests/settings.test.loom": Sources.goalSettingsTest
        ]
        let script = Script([
            call("addon_capabilities", ["query": "chart pie settings"]),
            call("addon_write", ["id": id, "files": files]),
            call("addon_check", ["id": id]),
            call("addon_test", ["id": id]),
            call("addon_preview", ["id": id, "entry": "panel", "actions": [["tap": "check"]]]),
            call("addon_apply", ["id": id, "summary": "Inbox balance chart with a goal page in Settings"]),
            reply("Added Inbox balance to the chat menu and Inbox goal in Settings.")
        ])
        let answer = agent.run("make a small app with a settings page for my unread goal and a pie chart panel of unread vs read chats", script.next)
        let tested = agent.result("addon_test")
        XCTAssertEqual(tested["passed"] as? Bool, true, "\(tested)")
        XCTAssertEqual((tested["tests"] as? [[String: Any]])?.count, 2)
        XCTAssertEqual(tested["untested_documents"] as? [String], [])
        let preview = agent.result("addon_preview")
        png(preview)
        XCTAssertTrue(texts(preview).contains("Over goal (4/3)"), "\(texts(preview))")
        let previewEvents = preview["events"] as? [[String: Any]] ?? []
        XCTAssertTrue(previewEvents.contains { $0["name"] as? String == "goalExceeded" }, "\(previewEvents)")
        ok(agent.result("addon_apply"))
        XCTAssertEqual(runtime.contributions(LoomPluginPoint.settings).first { $0.pluginID == id }?.title, "Inbox goal")
        let liveView = try XCTUnwrap(presenter.open(id, entry: "panel"))
        liveView.tap(try XCTUnwrap(liveView.findTappable("check")))
        liveView.updateNow()
        let inspected = agent.perform("addon_inspect", ["id": id])
        ok(inspected)
        let open = try XCTUnwrap((inspected["open"] as? [[String: Any]])?.first)
        XCTAssertNotNil(open["tree"])
        XCTAssertNotNil(open["state"])
        XCTAssertNotNil(open["perf"])
        let liveEvents = open["events"] as? [[String: Any]] ?? []
        XCTAssertTrue(liveEvents.contains { $0["name"] as? String == "goalExceeded" && ($0["args"] as? [Any])?.first as? Int == 4 }, "\(liveEvents)")
        XCTAssertFalse((inspected["journal"] as? [[String: Any]] ?? []).isEmpty)
        var redacted: [String: Any]?
        studio.call("addon_inspect", ["id": id, "_reads": false]) { redacted = $0 }
        let redactedEvents = ((redacted?["open"] as? [[String: Any]])?.first?["events"] as? [[String: Any]]) ?? []
        XCTAssertTrue(redactedEvents.isEmpty)
        plain(answer)
    }
}
