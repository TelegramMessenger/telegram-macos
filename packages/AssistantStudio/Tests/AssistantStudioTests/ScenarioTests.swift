import Foundation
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
    on change(name) { mentions = filter(found.messages ?? [], m => m.isIncoming && contains(workIds(), m.peerId)) }
    VStack(spacing: 8) {
        Text("Work mentions").id("title")
        Text("\(count(mentions))").id("count")
        if count(mentions) == 0 { Text("No mentions in work chats").id("empty") }
        List { for m in mentions key m.id { Text(m.text).id("mention:\(m.id)") } }.grow(1)
    }.fillWidth().fillHeight()
    """#

    static let mentionsTest = #"test "group mentions" { expectCall("telegram.messages.search", args: [nil, "@you", 30]); expect(element("mention:message:2:42:0:5").exists); expect(!element("mention:message:0:7:0:21").exists); expect(element("count").text == "1") }"# + "\n" + #"test "empty" { scenario("none"); expect(element("empty").exists) }"#

    static let mentionsMock = #"{"libraries":{"telegram.chats.list":{"value":{"items":[{"id":"peer:2:42","peerId":"peer:2:42","peer":{"id":"peer:2:42","kind":"group","title":"Design Team"},"title":"Design Team","unreadCount":5,"isUnread":true,"isMuted":false},{"id":"peer:0:7","peerId":"peer:0:7","peer":{"id":"peer:0:7","kind":"user","title":"Anna"},"title":"Anna","unreadCount":1,"isUnread":true,"isMuted":false}],"hasEarlier":false,"hasLater":false,"isLoading":false}},"telegram.profile.self":{"value":{"id":"peer:0:1000","kind":"user","title":"You","username":"you"}},"telegram.messages.search":{"value":{"messages":[{"id":"message:2:42:0:5","peerId":"peer:2:42","author":{"title":"Lena"},"text":"@you review?","timestamp":1795212000,"isIncoming":true},{"id":"message:0:7:0:21","peerId":"peer:0:7","author":{"title":"Anna"},"text":"@you dinner?","timestamp":1795212000,"isIncoming":true}],"totalCount":2,"isComplete":true}}},"scenarios":{"none":{"libraries":{"telegram.messages.search":{"value":{"messages":[],"totalCount":0,"isComplete":true}}}}}}"#

    static func manifest(_ id: String, _ name: String, permissions: [(String, String)], extensions: [[String: Any]], hosts: [String] = [], documents: [String: String] = ["main": "documents/main.loom"]) -> String {
        let object: [String: Any] = ["format": 1, "id": id, "name": name, "version": "1.0.0", "author": "AI Assistant", "minimumEngineVersion": "1.0.0",
                                     "documents": documents, "permissions": permissions.flatMap { p -> [[String: Any]] in
                                         (p.0 == "network" ? hosts.map { "network:" + $0 } : [p.0]).map { ["id": $0, "required": false, "reason": p.1] }
                                     }, "extensions": extensions]
        return String(decoding: try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]), as: UTF8.self)
    }

    static let translate = #"""
    import telegram
    import network
    state context = [:]
    state message = nil from telegram.messages.get(id: context.messageId)
    state translation = ""
    state status = ""
    on translate() {
        try { translation = await network.get("https://api.mymemory.translated.net/get?langpair=fr%7Cen&q=" + replace(message.text ?? "", " ", "%20")); status = "" }
        catch err { status = "Couldn't translate: \(err)" }
    }
    VStack { Text(message.text ?? "").id("original"); Button("Translate") { emit("translate") }.id("translate"); if status != "" { Text(status).id("status") }; if translation != "" { Text(translation).id("translation") } }.fillWidth().fillHeight()
    """#

    static let translateTest = #"test "translates" { expect(element("original").text == "Bonjour tout le monde"); tap("translate"); expectCall("network.get", args: ["https://api.mymemory.translated.net/get?langpair=fr%7Cen&q=Bonjour%20tout%20le%20monde"]) }"#
    static let translateMock = #"{"libraries":{"telegram.messages.get":{"value":{"id":"message:2:42:0:7","peerId":"peer:2:42","author":{"title":"Lena"},"text":"Bonjour tout le monde","timestamp":1795212000,"isIncoming":true}},"network.get":{"value":"Hello everyone"}}}"#

    static let buggyWidget = #"import telegram"# + "\nstate context = [:]\nstate chats = nil from telegram.chats.list(folder: \"root\", count: 50)\n" + #"Text("\(count(chats.items ?? []))").id("value")"#
    static let fixedWidget = #"import telegram"# + "\nstate context = [:]\nstate chats = nil from telegram.chats.list(folder: \"root\", count: 50)\n" + #"Text("\(count(filter(chats.items ?? [], c => c.unreadCount > 0)))").id("value")"#
    static let widgetTest = #"test "counts unread" { expect(element("value").text == "1") }"#
    static let widgetMock = #"{"libraries":{"telegram.chats.list":{"value":{"items":[{"id":"peer:2:42","peerId":"peer:2:42","title":"Design Team","unreadCount":3,"isUnread":true,"isMuted":false},{"id":"peer:0:8","peerId":"peer:0:8","title":"Mom","unreadCount":0,"isUnread":false,"isMuted":false}],"hasEarlier":false,"hasLater":false,"isLoading":false}}}}"#
}

final class ScenarioTests: StudioTestCase {
    private func build(_ id: String, kind: String, name: String, files: [String: String], summary: String) -> [(Agent) -> Agent.Step?] {
        [call("addon_new", ["kind": kind, "name": name, "id": id]), call("addon_write", ["id": id, "files": files]),
         call("addon_check", ["id": id]), call("addon_test", ["id": id]), call("addon_preview", ["id": id]),
         call("addon_apply", ["id": id, "summary": summary])]
    }

    func testMentionsPanelPreviewAndRuntimePermissionGrant() throws {
        try XCTSkipUnless(StudioCaptureSupport.hasSoftwareSnapshot, "LoomView.snapshotPNG returns nil without a software rasterizer")
        let id = "assistant.work-mentions"
        let files = ["documents/main.loom": Sources.mentions, "tests/main.test.loom": Sources.mentionsTest, "tests/main.mock.json": Sources.mentionsMock,
                     "plugin.json": Sources.manifest(id, "Work mentions", permissions: [("chats.read", "Find groups."), ("messages.read", "Find mentions."), ("profile.read", "Know username.")],
                                                     extensions: [["point": "floatingPanel", "id": "panel", "document": "main", "title": "Work mentions"], ["point": "chatMenu", "id": "menu", "document": "main", "title": "Work mentions"]])]
        user.installs = [.accept(["chats.read", "profile.read"])]
        let script = Script([call("addon_capabilities", ["query": "unread mentions from work chats"]),
                             call("addon_new", ["kind": "panel", "name": "Work mentions", "id": id]),
                             call("addon_write", ["id": id, "files": files]), call("addon_check", ["id": id]), call("addon_test", ["id": id]),
                             call("addon_preview", ["id": id]), call("addon_preview", ["id": id, "theme": "night"]),
                             call("addon_apply", ["id": id, "summary": "Panel with mentions of you from group chats"])])
        agent.run("mentions panel", script.next)
        let matches = agent.result("addon_capabilities")["matches"] as? [[String: Any]] ?? []
        XCTAssertTrue(matches.contains { ($0["name"] as? String)?.hasPrefix("telegram.messages.unseenMentions(") == true })
        XCTAssertEqual(agent.result("addon_test")["passed"] as? Bool, true)
        let day = agent.result("addon_preview", 0)
        png(day)
        XCTAssertTrue(texts(day).contains("@you the deploy is blocked on your approval"))
        XCTAssertFalse(texts(day).contains("Dinner on Friday?"))
        XCTAssertEqual(agent.result("addon_preview", 1)["theme"] as? String, "night")
        let applied = agent.result("addon_apply")
        ok(applied)
        XCTAssertEqual(applied["version"] as? String, "1.0.0")
        XCTAssertEqual(applied["declined"] as? [String], ["messages.read"])
        XCTAssertEqual(user.sheets.first?.permissions, ["chats.read", "messages.read", "profile.read"])
        XCTAssertTrue(user.sheets.first?.detail.hasPrefix("Made by Dictator") == true)
        XCTAssertEqual(registry.record(id)?.manifest.author, "Dictator")
        XCTAssertTrue(runtime.contributions(.chatMenu(LoomPluginPeer(namespace: 2, id: 42))).contains { $0.pluginID == id })
        XCTAssertEqual(studio.origin(of: id), "Made by Dictator · Panel with mentions of you from group chats")
        XCTAssertNotNil(presenter.open(id, entry: "panel"))
        XCTAssertTrue(presenter.liveTexts(id).contains("No mentions in work chats"))
        agent.run("why empty?", Script([call("addon_inspect", ["id": id]), call("addon_request_permission", ["id": id, "permission": "messages.read"])]).next)
        XCTAssertEqual(agent.result("addon_inspect")["declined"] as? [String], ["messages.read"])
        XCTAssertEqual(agent.result("addon_request_permission")["granted"] as? Bool, true)
        XCTAssertEqual(user.grantPrompts, ["Allow Work mentions to use messages.read?"])
        XCTAssertEqual(registry.record(id)?.grants, ["chats.read", "messages.read", "profile.read"])
        XCTAssertTrue(waitUntil(2) { self.presenter.liveTexts(id).contains("@you the deploy is blocked on your approval") })
    }

    func testMessageMenuStarsWidgetAndSlashCommand() throws {
        try XCTSkipUnless(StudioCaptureSupport.hasSoftwareSnapshot, "LoomView.snapshotPNG returns nil without a software rasterizer")
        let host = "api.mymemory.translated.net"
        let translateFiles = ["documents/main.loom": Sources.translate, "tests/main.test.loom": Sources.translateTest, "tests/main.mock.json": Sources.translateMock,
                              "plugin.json": Sources.manifest("assistant.translate", "Translate", permissions: [("messages.read", "Read message."), ("network", "Send text.")],
                                                              extensions: [["point": "messageMenu", "id": "translate", "document": "main", "title": "Translate"]], hosts: [host])]
        agent.run("translate", Script(build("assistant.translate", kind: "menu_action", name: "Translate", files: translateFiles, summary: "Translate")).next)
        XCTAssertEqual(agent.result("addon_test")["passed"] as? Bool, true)
        XCTAssertTrue(texts(agent.result("addon_preview")).contains("Bonjour ! Ready for review"))
        let offline = agent.perform("addon_preview", ["id": "assistant.translate", "actions": [["tap": "translate"]]])
        XCTAssertTrue(texts(offline).contains("Couldn't translate: networkDenied"))
        ok(agent.result("addon_apply"))
        XCTAssertEqual(user.sheets.first?.permissions, ["messages.read", "network:" + host])
        XCTAssertEqual(runtime.contributions(.messageMenu(LoomPluginMessage(peer: LoomPluginPeer(namespace: 2, id: 42), namespace: 0, id: 7))).first?.title, "Translate")

        let starsFiles = [
            "plugin.json": Sources.manifest("assistant.stars-balance", "Stars", permissions: [("stars.read", "Show Stars")], extensions: [["point": "widget", "id": "widget", "document": "main", "title": "Stars"]]),
            "documents/main.loom": "import telegram\nstate balance = nil from telegram.stars.balance()\nText(balance.amount ?? \"Unavailable\").id(\"amount\")",
            "tests/main.test.loom": #"test "balance" { expect(element("amount").text == "125") }"#,
            "tests/main.mock.json": #"{"libraries":{"telegram.stars.balance":{"value":{"amount":"125","isLoading":false}}}}"#
        ]
        agent.run("stars", Script([call("addon_capabilities", ["query": "stars balance"])] + build("assistant.stars-balance", kind: "widget", name: "Stars", files: starsFiles, summary: "Stars")).next)
        XCTAssertTrue(texts(agent.result("addon_preview")).contains("125"))
        ok(agent.result("addon_apply"))
        XCTAssertEqual(user.sheets.last?.permissions, ["stars.read"])

        let todoManifest = Sources.manifest("assistant.todo", "To-do", permissions: [("store", "Remember to-do.")],
                                            extensions: [["point": "command", "id": "command", "document": "main", "title": "To-do", "trigger": "todo"]])
        agent.run("todo", Script([call("addon_new", ["kind": "command", "name": "To-do", "id": "assistant.todo"]),
                                  call("addon_write", ["id": "assistant.todo", "files": ["plugin.json": todoManifest]]),
                                  call("addon_test", ["id": "assistant.todo"]), call("addon_preview", ["id": "assistant.todo", "payload": "buy milk"]),
                                  call("addon_apply", ["id": "assistant.todo", "summary": "/todo"])]).next)
        XCTAssertTrue(texts(agent.result("addon_preview")).contains("buy milk"))
        ok(agent.result("addon_apply"))
        let (item, context) = try XCTUnwrap(runtime.command("/todo buy milk", peer: LoomPluginPeer(namespace: 2, id: 42)))
        XCTAssertNotNil(presenter.present(item, context: context))
        XCTAssertTrue(presenter.liveTexts("assistant.todo").contains("buy milk"))
    }

    func testS05SettingsPageForWorkHours() throws {
        try XCTSkipUnless(StudioCaptureSupport.hasSoftwareSnapshot, "LoomView.snapshotPNG returns nil without a software rasterizer")
        let id = "assistant.work-hours"
        agent.run("work hours", Script([call("addon_new", ["kind": "settings_page", "name": "Work hours", "id": id]),
                                        call("addon_check", ["id": id]), call("addon_test", ["id": id]),
                                        call("addon_preview", ["id": id, "actions": [["type": ["field", "9-18"]], ["tap": "save"]]]),
                                        call("addon_apply", ["id": id, "summary": "Work hours"])]).next)
        XCTAssertTrue(texts(agent.result("addon_preview")).contains("Couldn't save: unavailable"))
        ok(agent.result("addon_apply"))
        XCTAssertEqual(runtime.contributions(LoomPluginPoint.settings).first { $0.pluginID == id }?.title, "Work hours")
        let view = try XCTUnwrap(presenter.open(id, entry: "settings"))
        var approveSave: ((Bool) -> Void)?
        runtime.confirmLocalWrite = { _, fields, done in
            XCTAssertEqual(fields.first?.value, #""10-19""#)
            approveSave = done
        }
        XCTAssertTrue(view.automationType("10-19", into: try XCTUnwrap(StudioSandbox.element(view, "field"))))
        view.tap(try XCTUnwrap(view.findTappable("save")))
        view.updateNow()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
        XCTAssertEqual(view.runtime.value(of: "saved"), .string(""))
        try XCTUnwrap(approveSave)(true)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "saved"), .string("10-19"))
        XCTAssertTrue(registry.journal(id).contains { $0.operation == "store.write" && $0.allowed })
    }

    func testS06BackgroundAutomation() throws {
        let id = "assistant.unread-reminder"
        agent.run("remind unread", Script([call("addon_capabilities", ["query": "every hour notify"]),
                                           call("addon_new", ["kind": "automation", "name": "Unread reminder", "id": id]),
                                           call("addon_check", ["id": id]), call("addon_test", ["id": id]),
                                           call("addon_apply", ["id": id, "summary": "Hourly unread notice"])]).next)
        let matches = agent.result("addon_capabilities")["matches"] as? [[String: Any]] ?? []
        XCTAssertTrue(matches.contains { $0["name"] as? String == "timer" })
        let tested = agent.result("addon_test")
        XCTAssertEqual(tested["passed"] as? Bool, true)
        XCTAssertTrue((tested["smoke"] as? [[String: Any]] ?? []).contains { ($0["reads"] as? [String] ?? []).contains("telegram.chats.unreadPeerIds") })
        ok(agent.result("addon_apply"))
        var notices: [String] = []
        runtime.showNotification = { _, text in notices.append(text) }
        runtime.runBackground(try XCTUnwrap(runtime.contributions(LoomPluginPoint.timer).first { $0.pluginID == id }), context: .timer)
        XCTAssertTrue(waitUntil(3) { !notices.isEmpty })
        XCTAssertEqual(notices, ["You have 4 chats with unread messages"])
    }

    func testFixLiveReloadRollbackRemoveAndRestore() throws {
        let id = "assistant.unread-chats"
        let buggyFiles = ["documents/main.loom": Sources.buggyWidget, "tests/main.test.loom": #"test "n" { expect(element("value").exists) }"#]
        agent.run("buggy", Script([call("addon_new", ["kind": "widget", "name": "Unread chats", "id": id]), call("addon_write", ["id": id, "files": buggyFiles]),
                                   call("addon_test", ["id": id]), call("addon_apply", ["id": id, "summary": "Unread"])]).next)
        XCTAssertNotNil(presenter.open(id))
        XCTAssertTrue(presenter.liveTexts(id).contains("5"))
        agent.run("fix", Script([call("addon_list"), call("addon_inspect", ["id": id]), call("addon_read", ["id": id]),
                                 call("addon_write", ["id": id, "files": ["documents/main.loom": Sources.fixedWidget, "tests/main.test.loom": Sources.widgetTest, "tests/main.mock.json": Sources.widgetMock]]),
                                 call("addon_check", ["id": id]), call("addon_test", ["id": id]),
                                 call("addon_apply", ["id": id, "summary": "Only unread"])]).next)
        XCTAssertEqual((agent.result("addon_list")["made_by_assistant"] as? [[String: Any]])?.first?["id"] as? String, id)
        let open = agent.result("addon_inspect")["open"] as? [[String: Any]] ?? []
        XCTAssertTrue((open.first?["tree"] as? [[String: Any]] ?? []).contains { $0["text"] as? String == "5" })
        XCTAssertNotNil((open.first?["perf"] as? [String: Any])?["elements"])
        XCTAssertEqual(agent.result("addon_apply")["version"] as? String, "1.0.1")
        XCTAssertEqual(presenter.reopened, 1)
        XCTAssertTrue(presenter.liveTexts(id).contains("4"))

        agent.run("undo", Script([call("addon_history", ["id": id]), call("addon_rollback", ["id": id])]).next)
        XCTAssertEqual((agent.result("addon_history")["versions"] as? [[String: Any]])?.count, 2)
        XCTAssertEqual(agent.result("addon_rollback")["restored"] as? String, "1.0.0")
        XCTAssertEqual(agent.result("addon_rollback")["version"] as? String, "1.0.2")
        XCTAssertTrue(presenter.liveTexts(id).contains("5"))

        agent.run("remove", Script([call("addon_remove", ["id": id])]).next)
        ok(agent.result("addon_remove"))
        XCTAssertNil(registry.record(id))
        XCTAssertEqual(user.confirmations.last, "Remove Unread chats?")
        let package = try studio.package(id, files: try studio.drafts.files(id)).0
        XCTAssertTrue(waitUntil { (try? self.registry.prepare(package)) != nil })
        agent.run("restore", Script([call("addon_rollback", ["id": id])]).next)
        XCTAssertEqual(registry.record(id)?.manifest.version.description, "1.0.3")
        XCTAssertEqual(studio.ledger.items.first { $0.id == id }?.removed, false)
    }

    func testS20LocalizedMultiFileRussianRequest() throws {
        try XCTSkipUnless(StudioCaptureSupport.hasSoftwareSnapshot, "LoomView.snapshotPNG returns nil without a software rasterizer")
        let id = "assistant.unread-ru"
        let helper = "component ChatRow(title, unread) { HStack { Text(title); Text(\"\\(unread)\") } }"
        let main = "import telegram\nimport helpers from \"./helpers.loom\"\nstate context = [:]\nstate chats = nil from telegram.chats.list(folder: \"root\", count: 30)\nstate rows = []\non change(name) { if name == \"chats\" { rows = filter(chats.items ?? [], c => c.unreadCount > 0) } }\nVStack { Text(l10n(\"Title\")).id(\"title\"); for row in rows key row.id { helpers.ChatRow(title: row.title ?? \"Chat\", unread: row.unreadCount).id(\"row:\\(row.id)\") } }.fillWidth().fillHeight()"
        let files = [
            "plugin.json": Sources.manifest(id, "Непрочитанные", permissions: [("chats.read", "Показывать чаты.")], extensions: [["point": "floatingPanel", "id": "panel", "document": "main", "title": "Непрочитанные"]]),
            "documents/helpers.loom": helper, "documents/main.loom": main,
            "l10n/en.json": #"{"Title":"Unread"}"#, "l10n/ru.json": #"{"Title":"Непрочитанные"}"#,
            "tests/main.test.loom": #"test "rows" { expect(element("row:peer:2:42").exists); expect(!element("row:peer:0:8").exists) }"#,
            "tests/main.mock.json": Sources.widgetMock
        ]
        agent.run("ru", Script(build(id, kind: "panel", name: "Непрочитанные", files: files, summary: "Панель")).next)
        XCTAssertEqual(agent.result("addon_test")["passed"] as? Bool, true)
        png(agent.result("addon_preview"))
        ok(agent.result("addon_apply"))
        XCTAssertNotNil(presenter.open(id, entry: "panel", locale: Locale(identifier: "ru")))
        XCTAssertTrue(presenter.liveTexts(id).contains("Непрочитанные"))
        XCTAssertTrue(presenter.liveTexts(id).contains("Design Team"))
    }

    func testS21SmallAppWithPieChartSettingsAndLiveEvents() throws {
        try XCTSkipUnless(StudioCaptureSupport.hasSoftwareSnapshot, "LoomView.snapshotPNG returns nil without a software rasterizer")
        let id = "assistant.inbox-balance"
        let manifest = Sources.manifest(id, "Inbox balance", permissions: [("chats.read", "Count chats."), ("store", "Save goal.")],
                                        extensions: [["point": "floatingPanel", "id": "panel", "document": "main", "title": "Inbox balance"], ["point": "settings", "id": "settings", "document": "settings", "title": "Inbox goal"]],
                                        documents: ["main": "documents/main.loom", "settings": "documents/settings.loom"])
        let mainDoc = """
        import telegram
        import store
        state context = [:]
        state chats = nil from telegram.chats.list(folder: "root", count: 50)
        state goal = 3 from store.watch("goal", 3)
        state status = ""
        func unreadCount() = count(filter(chats.items ?? [], c => c.unreadCount > 0))
        on checkGoal() {
            let u = unreadCount()
            status = u > (goal ?? 3) ? "Over goal (\\(u)/\\(goal ?? 3))" : "On track"
            if u > (goal ?? 3) { emit("goalExceeded", u) } else { emit("goalOk", u) }
        }
        VStack {
            Text("Inbox balance").id("title")
            PieChart([["id": "u", "count": max(1, unreadCount()), "color": "#2AABEE"]], text: "\\(unreadCount())")
            Button("Check") { emit("checkGoal") }.id("check")
            if status != "" { Text(status).id("status") }
        }.fillWidth().fillHeight()
        """
        let settingsDoc = """
        import store
        state context = [:]
        state feedback = ""
        on setGoal(n) {
            store.set("goal", n)
            feedback = "Goal set to \\(n)"
        }
        VStack {
            Button("Set") { emit("setGoal", 2) }.id("goal2")
            if feedback != "" { Text(feedback).id("feedback") }
        }
        """
        let files = [
            "plugin.json": manifest, "documents/main.loom": mainDoc, "documents/settings.loom": settingsDoc,
            "tests/main.test.loom": "test \"goal\" {\n tap(\"check\")\n expect(element(\"status\").text == \"Over goal (4/3)\")\n expectEvent(\"goalExceeded\")\n}",
            "tests/main.mock.json": #"{"libraries":{"telegram.chats.list":{"value":{"items":[{"id":"p1","unreadCount":5},{"id":"p2","unreadCount":2},{"id":"p3","unreadCount":1},{"id":"p4","unreadCount":12},{"id":"p5","unreadCount":0}]}}}}"#,
            "tests/settings.test.loom": "test \"save\" {\n tap(\"goal2\")\n expectCall(\"store.set\", args: [\"goal\", 2])\n expect(element(\"feedback\").text == \"Goal set to 2\")\n}"
        ]
        agent.run("dashboard", Script([call("addon_write", ["id": id, "files": files]), call("addon_check", ["id": id]), call("addon_test", ["id": id]),
                                       call("addon_preview", ["id": id, "entry": "panel", "actions": [["tap": "check"]]]),
                                       call("addon_apply", ["id": id, "summary": "Inbox balance"])]).next)
        let tested = agent.result("addon_test")
        XCTAssertEqual(tested["passed"] as? Bool, true)
        XCTAssertEqual((tested["tests"] as? [[String: Any]])?.count, 2)
        XCTAssertEqual(tested["untested_documents"] as? [String], [])
        let preview = agent.result("addon_preview")
        png(preview)
        XCTAssertTrue(texts(preview).contains("Over goal (4/3)"))
        XCTAssertTrue((preview["events"] as? [[String: Any]] ?? []).contains { $0["name"] as? String == "goalExceeded" })
        ok(agent.result("addon_apply"))
        let liveView = try XCTUnwrap(presenter.open(id, entry: "panel"))
        liveView.tap(try XCTUnwrap(liveView.findTappable("check")))
        liveView.updateNow()
        let open = try XCTUnwrap((agent.perform("addon_inspect", ["id": id])["open"] as? [[String: Any]])?.first)
        XCTAssertTrue((open["events"] as? [[String: Any]] ?? []).contains { $0["name"] as? String == "goalExceeded" && ($0["args"] as? [Any])?.first as? Int == 4 })
        var redacted: [String: Any]?
        studio.call("addon_inspect", ["id": id, "_reads": false]) { redacted = $0 }
        XCTAssertTrue((((redacted?["open"] as? [[String: Any]])?.first?["events"] as? [[String: Any]]) ?? []).isEmpty)
    }
}
