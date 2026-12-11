import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class NotificationPreferencesFlowTests: XCTestCase {
    private func sourceURL() -> URL {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return root.appendingPathComponent("SettingsUI/Sources/SettingsUI/Loom/settings.notifications.loom")
    }

    private func find(_ runtime: LoomRuntime, _ match: (Element) -> Bool) -> [Element] {
        var found: [Element] = []
        func visit(_ e: Element) { if match(e) { found.append(e) }; e.children.forEach(visit) }
        visit(runtime.root)
        return found
    }

    private func element(_ runtime: LoomRuntime, _ id: String) -> Element? {
        find(runtime) { $0.style.id == id }.first
    }

    private func texts(_ runtime: LoomRuntime) -> [String] {
        find(runtime) { $0.kind == .text }.map { $0.style.text }
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let row = try XCTUnwrap(element(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(row.style.onTap, id), on: row)
        _ = runtime.flush()
    }

    private func preferences(denied: Bool = false, accounts: Bool = false, badge: Bool = true, session: Bool = true, privateExceptions: Int = 0, storiesMute: String = "default", reactions: Bool = true, inFocus: Bool = true, allAccounts: Bool = true) -> Value {
        let exception = Value.record(["kind": "user", "mute": "unmuted", "sound": "default", "storyMute": "default", "storyHideSender": "default"])
        return .record([
            "loaded": true, "authorization": denied ? "denied" : "authorized", "accountCount": accounts ? 2 : 1, "allAccounts": .bool(allAccounts),
            "enabled": true, "previews": true, "tone": "modern.0", "attention": false, "showNotificationsOutOfFocus": .bool(!inFocus),
            "inAppSounds": true, "badge": .bool(badge), "unreadTags": .list(["channel"]), "unreadCountCategory": "messages",
            "contactsJoined": true, "session": session ? .record(["acceptsSecretChats": true, "acceptsIncomingCalls": false]) : .null,
            "privateChatsEnabled": true, "groupChatsEnabled": false, "channelsEnabled": true, "storiesMute": .string(storiesMute),
            "reactionMessages": reactions ? "contacts" : "nobody", "exceptions": .list(Array(repeating: exception, count: privateExceptions)),
        ])
    }

    private func make(focus: String = "", _ calls: @escaping (String) -> Void) throws -> (LoomRuntime, (Value) -> Void) {
        let libraries = LoomTelegramLibraries.registry()
        var push: ((Value) -> Void)?
        libraries.implementSource("notifications.preferences") { _, _, update in
            push = update
            return {}
        }
        libraries.implementAction("notifications.toggle") { args, _ in calls("toggle:" + args[0].text) }
        libraries.implementAction("notifications.tone") { _, _ in calls("tone") }
        libraries.implementAction("notifications.openCategory") { args, _ in calls("category:" + args[0].text) }
        libraries.implementAction("notifications.openReactions") { _, _ in calls("reactions") }
        libraries.implementAction("notifications.resetAll") { _, _ in calls("reset") }
        libraries.implementAction("notifications.openSystemSettings") { _, _ in calls("system") }
        libraries.implementAction("ui.reveal") { args, _ in calls("reveal:" + args[0].text) }
        libraries.implementAction("ui.confirm") { args, call in
            calls("confirm:" + args[1].text + "|" + args[2].text)
            call.send(args[0].text, [])
        }
        let url = sourceURL()
        let source = try String(contentsOf: url, encoding: .utf8)
        let modules = LoomScreenBuild.moduleFiles(root: url.deletingLastPathComponent())
        XCTAssertThrowsError(try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .user, modules: modules), "notifications.preferences needs app trust")
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: modules).encoded())
        XCTAssertEqual(doc.meta["analytics"]?.asString, "settings.notifications")
        XCTAssertEqual(doc.meta["ready"]?.asString, "prefs")
        XCTAssertTrue(doc.meta["readyWithoutTimeout"]?.isTruthy == true)
        let environment = DefaultEnvironment(strings: [
            "NotificationSettings.On": "On",
            "NotificationSettings.Off": "Off",
            "NotificationSettings.TopChats": "Top 5",
            "NotificationSettings.Exceptions_other": "%d exceptions",
            "NotificationSettings.PrivateChats": "Private Chats",
            "NotificationSettings.Stories": "Stories",
            "NotificationSettings.Snoof.On": "snoof on",
            "NotificationSettings.Snoof.Off": "snoof off",
            "NotificationSettings.ShowNotificationsFrom.On": "all on",
            "NotificationSettings.ShowNotificationsFrom.Off": "all off",
            "NotificationSettings.Confirm.Reset": "Reset notifications",
            "NotificationsSound.Note": "Note",
            "Chat.Confirm.ActionUndonable": "This action can't be undone",
        ])
        let runtime = LoomRuntime(document: doc, environment: environment, libraries: libraries, trust: .app)
        runtime.set("focus", .string(focus))
        runtime.activateSources()
        _ = runtime.flush()
        return (runtime, { push?($0); _ = runtime.flush() })
    }

    func testRowsAndActionsWaitForLoadedPreferences() throws {
        let (runtime, push) = try make { _ in }
        XCTAssertTrue(texts(runtime).isEmpty)
        for id in ["privateChats", "tone", "enabled", "reset"] {
            XCTAssertNil(element(runtime, id))
        }
        push(preferences(privateExceptions: 3, storiesMute: "default", reactions: false))
        let all = texts(runtime)
        XCTAssertTrue(all.contains("3 exceptions"))
        XCTAssertTrue(all.contains("Top 5"))
        XCTAssertTrue(all.contains("Note"))
        XCTAssertEqual(all.filter { $0 == "Off" }.count, 2, "group chats and reactions")
        XCTAssertNil(element(runtime, "turnOn"))
        XCTAssertNil(element(runtime, "allAccounts"))
        XCTAssertNotNil(element(runtime, "secretChats"))
        XCTAssertTrue(all.contains("snoof on"))

        push(preferences(denied: true, accounts: true, session: false, storiesMute: "muted", inFocus: false, allAccounts: false))
        XCTAssertNotNil(element(runtime, "turnOn"))
        XCTAssertNotNil(element(runtime, "allAccounts"))
        XCTAssertNil(element(runtime, "secretChats"))
        XCTAssertFalse(texts(runtime).contains("Top 5"))
        XCTAssertFalse(texts(runtime).contains("3 exceptions"))
        XCTAssertTrue(texts(runtime).contains("snoof off"))
        XCTAssertTrue(texts(runtime).contains("all off"))
    }

    func testRowsRunTheirActions() throws {
        var calls: [String] = []
        let (runtime, push) = try make { calls.append($0) }
        push(preferences(denied: true, accounts: true))
        for id in ["allAccounts", "enabled", "messagePreviews", "bounce", "snoof", "secretChats", "calls", "messageEffect", "badgeEnabled", "includeGroups", "includeChannels", "unreadCountCategory", "joinedNotifications"] {
            try tap(runtime, id)
        }
        XCTAssertEqual(calls, ["toggle:allAccounts", "toggle:enabled", "toggle:previews", "toggle:attention", "toggle:inFocus", "toggle:secretChats", "toggle:calls", "toggle:inAppSounds", "toggle:badge", "toggle:groups", "toggle:channels", "toggle:countMessages", "toggle:contactsJoined"])
        calls = []
        for id in ["privateChats", "groupChats", "channels", "stories", "reactions", "tone", "turnOn"] {
            try tap(runtime, id)
        }
        XCTAssertEqual(calls, ["category:privateChats", "category:groupChats", "category:channels", "category:stories", "reactions", "tone", "system"])
    }

    func testBadgeOffDisablesItsOptions() throws {
        var calls: [String] = []
        let (runtime, push) = try make { calls.append($0) }
        push(preferences(badge: false))
        for id in ["includeGroups", "includeChannels", "unreadCountCategory"] {
            XCTAssertTrue(try XCTUnwrap(element(runtime, id)).style.disabled, id)
            try tap(runtime, id)
        }
        XCTAssertEqual(calls, [])
    }

    func testResetAsksFirst() throws {
        var calls: [String] = []
        let (runtime, push) = try make { calls.append($0) }
        push(preferences())
        try tap(runtime, "reset")
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(calls, ["confirm:Reset notifications|This action can't be undone", "reset"])
    }

    func testSettingsSearchRevealsTheRow() throws {
        var calls: [String] = []
        let (runtime, push) = try make(focus: "includeChannels") { calls.append($0) }
        push(preferences())
        XCTAssertTrue(runtime.handle("appear"))
        _ = runtime.flush()
        XCTAssertEqual(calls, ["reveal:includeChannels"])
        XCTAssertNotNil(element(runtime, "includeChannels"))
    }
}
