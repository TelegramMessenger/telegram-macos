import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

// Legacy PrivacyAndSecurityViewController behaviour, each item asserted below:
// 1. the screen paints static cards and shimmer value placeholders immediately before data arrives (no meta ready)
// 2. security card: Two-Step Verification (On, Off, empty while unknown) opens the 2FA flow
// 3. Passkey only when offered, On or Off, opens the passkeys modal
// 4. Passcode Lock On or Off opens passcode settings; Hidden Chats opens the hidden chats hook
// 5. Blocked Users shows the count only when above zero and opens the blocked list
// 6. Auto-Delete Messages shows its text and opens the global timer page (the library waits for the privacy settings)
// 7. Login Email only when offered; with a confirmed email it asks first (title: the email, Change Email) and then opens the setup, without one it opens the setup at once; its footer is the change or the setup text
// 8. every privacy kind row opens its page through openPrivacy(kind); Messages only once the privacy settings arrived
// 9. If Away For shows the timeout and, once the privacy settings arrived, a menu of 1, 3, 6, 12, 18 and 24 months whose pick sets the timeout; before that a tap does nothing
// 10. Disable filtering (sensitive content) only when offered, toggles to the opposite value
// 11. Suggest Frequent Contacts: turning it off asks first (app name header), turning it on doesn't ask
// 12. Delete All Cloud Drafts asks first, then deletes
// 13. Logged In with Telegram only with web sessions, opens them
// 14. secret chat Link Previews only when offered, toggles to the opposite value
// 15. Lockdown Mode opens Lockdown settings
// 16. the 2FA state is fetched again on every appearance; a settings search focus is revealed on appear
// 17. app trust only
// Implemented in SettingsUI PrivacySecurityLoomLibrary (needs TelegramCore, so not asserted here):
// 18. the screen keeps its own privacy settings (the caller's initial value, then the server's) and every page folds its result back: the kind's setting and the global settings for all, voiceCallsP2P for calls, bio, birthday, voice messages, gifts and saved music, phoneDiscoveryEnabled for the phone number, noPaidMessages and the global settings for Messages
// 19. If Away For and Auto-Delete show the picked value at once, call updateAccountRemovalTimeout / updateGlobalMessageRemovalTimeout (0 sends nil) and then fold it into the settings
// 20. the privacy pages and the global timer open only once the settings arrived and only while this screen is on top with no modal
// 21. the 2FA flow pops back to this screen (removeUntilPrivacyAndSecurity) for a root page and inserts without animation when asked
// 22. passkeys and the login email setup open as modals from their rows; Hidden Chats runs AppActions .hiddenChatsOpen
// 23. the sensitive content and secret chat preview switches show the new value at once (the content settings request is one-shot); suggestions follow the recent peers signal
final class PrivacySecurityFlowTests: XCTestCase {
    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("SettingsUI/Sources/SettingsUI/Loom/settings.privacy.loom"), encoding: .utf8)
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

    private func texts(_ runtime: LoomRuntime, in id: String) throws -> [String] {
        var found: [String] = []
        func visit(_ e: Element) { if e.kind == .text { found.append(e.style.text) }; e.children.forEach(visit) }
        visit(try XCTUnwrap(element(runtime, id), id))
        return found
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let row = try XCTUnwrap(element(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(row.style.onTap, id), on: row)
        _ = runtime.flush()
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        _ = runtime.flush()
    }

    private static let kinds = ["phoneNumber", "presence", "groupInvitations", "voiceCalls", "profilePhoto", "bio", "gifts", "birthday", "savedMusic", "forwards", "voiceMessages", "messages"]

    private func state(twoStep: String = "on", passkeys: Bool = true, passkeysOn: Bool = false, passcode: Bool = true, blocked: Int = 3, loginEmail: Bool = true, hasEmail: Bool = true, privacyLoaded: Bool = true, sensitive: Bool = true, sensitiveOn: Bool = false, suggestions: Bool = true, webSessions: Bool = true, secretPreview: Bool = true, secretPreviewOn: Bool = true) -> Value {
        var privacy: [String: Value] = ["messageAutoremoveTimeout": 604800, "accountRemovalTimeout": 15552000]
        for (index, kind) in Self.kinds.enumerated() {
            privacy[kind] = kind == "messages" ? .record(["mode": "paid", "price": .int(index)]) : .record(["mode": "everybody", "denied": .int(index)])
        }
        return .record([
            "loaded": true, "twoStepSet": twoStep.isEmpty ? .null : .bool(twoStep == "on"),
            "appStore": .bool(passkeys), "passkeyOptions": .record(["settingsDisplayPasskeys": true, "iosDisplayPasskeys": true]),
            "passkeyCount": .int(passkeysOn ? 1 : 0), "passcode": .bool(passcode), "blocked": .int(blocked),
            "debug": .bool(loginEmail), "emailPattern": loginEmail && hasEmail ? "a***@mail.com" : .null,
            "privacy": privacyLoaded ? .record(privacy) : .null, "canAdjustSensitiveContent": .bool(sensitive),
            "sensitiveOverride": .bool(sensitiveOn), "suggestions": .bool(suggestions), "webSessions": .bool(webSessions),
            "secretPreview": secretPreview ? .bool(secretPreviewOn) : .null,
        ])
    }

    private final class Calls {
        var list: [String] = []
        var menuEvent = ""
        var menu: [Value] = []
    }

    private func make(focus: String = "", confirm: Bool = true) throws -> (LoomRuntime, Calls, (Value) -> Void) {
        let calls = Calls()
        let libraries = LoomTelegramLibraries.registry()
        var push: ((Value) -> Void)?
        libraries.implementSource("privacySecurity.state") { _, _, update in
            push = update
            return {}
        }
        libraries.implementAction("privacySecurity.refreshTwoStep") { _, _ in calls.list.append("refreshTwoStep") }
        libraries.implementAction("privacySecurity.open") { args, _ in calls.list.append("open:" + args[0].text) }
        libraries.implementAction("privacySecurity.openPrivacy") { args, _ in calls.list.append("privacy:" + args[0].text) }
        libraries.implementAction("privacySecurity.setAccountTimeout") { args, _ in calls.list.append("timeout:\(args[0].asInt ?? -1)") }
        libraries.implementAction("privacySecurity.setSuggestions") { args, _ in calls.list.append("suggestions:\(args[0].isTruthy)") }
        libraries.implementAction("privacySecurity.clearDrafts") { _, _ in calls.list.append("clearDrafts") }
        libraries.implementAction("privacySecurity.setSensitive") { args, _ in calls.list.append("sensitive:\(args[0].isTruthy)") }
        libraries.implementAction("privacySecurity.setSecretPreview") { args, _ in calls.list.append("secretPreview:\(args[0].isTruthy)") }
        libraries.implementAction("ui.reveal") { args, _ in calls.list.append("reveal:" + args[0].text) }
        libraries.implementAction("ui.menu") { args, _ in
            calls.menuEvent = args[0].text
            if case let .list(items) = args[1] { calls.menu = items }
            calls.list.append("menu")
        }
        libraries.implementAction("ui.confirm") { args, call in
            let title = args[1] == .null ? "<app>" : args[1].text
            calls.list.append("confirm:" + title + "|" + args[2].text + (args.count > 3 ? "|" + args[3].text : ""))
            if confirm { call.send(args[0].text, []) }
        }
        let source = try source()
        XCTAssertThrowsError(try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .user), "privacySecurity needs app trust")
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["analytics"]?.asString, "settings.privacy")
        XCTAssertNil(doc.meta["ready"])
        let environment = DefaultEnvironment(strings: [
            "PrivacyAndSecurity.Item.On": "On",
            "PrivacyAndSecurity.Item.Off": "Off",
            "PrivacyAndSecurity.BlockedUsers": "%@",
            "Timer.Months_other": "%d months",
            "Timer.Weeks_other": "%d week",
            "PrivacySettings.LastSeenEverybodyMinus": "except %@",
            "Star.List.Item.Count_other": "%d stars",
            "PrivacySettings.LoginEmailInfo": "change email info",
            "PrivacySettings.LoginEmailSetupInfo": "setup email info",
            "PrivacySettings.LoginEmailAlertText": "email alert",
            "PrivacySettings.LoginEmailAlertChange": "Change Email",
            "Suggest.Frequent.Contacts.Alert": "suggest alert",
            "PrivacyAndSecurity.Confirm.ClearCloudDrafts": "drafts alert",
        ])
        let runtime = LoomRuntime(document: doc, environment: environment, libraries: libraries, trust: .app)
        runtime.set("focus", .string(focus))
        runtime.activateSources()
        _ = runtime.flush()
        return (runtime, calls, { push?($0); _ = runtime.flush() })
    }

    func testPaintsSkeletonBeforeDataThenShowsTheSecurityCard() throws {
        let (runtime, _, push) = try make()
        XCTAssertFalse(texts(runtime).isEmpty)
        XCTAssertNotNil(element(runtime, "twoStep"))
        XCTAssertNotNil(element(runtime, "phoneNumber"))
        XCTAssertNotNil(element(runtime, "accountTimeout"))
        XCTAssertNotNil(element(runtime, "lockdown"))
        XCTAssertTrue(try XCTUnwrap(element(runtime, "topPeers")).style.disabled)
        XCTAssertFalse(find(runtime) { if case let .record(r) = $0.style.gradient { return r["type"] == .string("shimmer") }; return false }.isEmpty)
        push(state(twoStep: "on", passkeys: true, passkeysOn: false, passcode: true, blocked: 3))
        XCTAssertTrue(try texts(runtime, in: "twoStep").contains("On"))
        XCTAssertTrue(try texts(runtime, in: "passkeys").contains("Off"))
        XCTAssertTrue(try texts(runtime, in: "passcode").contains("On"))
        XCTAssertTrue(try texts(runtime, in: "blocked").contains("3"))
        XCTAssertTrue(try texts(runtime, in: "globalTimer").contains("1 week"))
        XCTAssertTrue(try texts(runtime, in: "hiddenChats").contains("HiddenChats.Phrase.Title"))

        push(state(twoStep: "", passkeys: false, passcode: false, blocked: 0))
        XCTAssertNil(element(runtime, "passkeys"))
        XCTAssertFalse(try texts(runtime, in: "twoStep").contains("On"))
        XCTAssertFalse(try texts(runtime, in: "twoStep").contains("Off"))
        XCTAssertTrue(try texts(runtime, in: "passcode").contains("Off"))
        XCTAssertFalse(try texts(runtime, in: "blocked").contains("0"))
        push(state(twoStep: "off"))
        XCTAssertTrue(try texts(runtime, in: "twoStep").contains("Off"))
    }

    func testSecurityRowsOpenTheirPages() throws {
        let (runtime, calls, push) = try make()
        push(state())
        calls.list = []
        for id in ["twoStep", "passkeys", "passcode", "hiddenChats", "blocked", "globalTimer", "webSessions", "lockdown"] {
            try tap(runtime, id)
        }
        XCTAssertEqual(calls.list, ["open:twoStep", "open:passkeys", "open:passcode", "open:hiddenChats", "open:blocked", "open:globalTimer", "open:webSessions", "open:lockdown"])
    }

    func testLoginEmailAsksOnlyWithAConfirmedEmail() throws {
        let (runtime, calls, push) = try make()
        push(state(loginEmail: true, hasEmail: true))
        XCTAssertTrue(texts(runtime).contains("change email info"))
        calls.list = []
        try tap(runtime, "loginEmail")
        XCTAssertEqual(calls.list, ["confirm:a***@mail.com|email alert|Change Email", "open:loginEmail"])

        push(state(loginEmail: true, hasEmail: false))
        XCTAssertTrue(texts(runtime).contains("setup email info"))
        calls.list = []
        try tap(runtime, "loginEmail")
        XCTAssertEqual(calls.list, ["open:loginEmail"])

        push(state(loginEmail: false))
        XCTAssertNil(element(runtime, "loginEmail"))
    }

    func testDeclinedEmailConfirmationOpensNothing() throws {
        let (runtime, calls, push) = try make(confirm: false)
        push(state(hasEmail: true))
        calls.list = []
        try tap(runtime, "loginEmail")
        XCTAssertEqual(calls.list, ["confirm:a***@mail.com|email alert|Change Email"])
    }

    func testPrivacyRowsOpenTheirKinds() throws {
        let (runtime, calls, push) = try make()
        push(state(privacyLoaded: true))
        for (index, kind) in Self.kinds.enumerated() {
            let label = kind == "messages" ? "\(index) stars" : "except \(index)"
            XCTAssertTrue(try texts(runtime, in: kind).contains(label), kind)
        }
        calls.list = []
        for kind in Self.kinds { try tap(runtime, kind) }
        XCTAssertEqual(calls.list, Self.kinds.map { "privacy:" + $0 })

        push(state(privacyLoaded: false))
        let visibleKinds = find(runtime) { Self.kinds.contains($0.style.id) }.map { $0.style.id }
        XCTAssertEqual(visibleKinds, ["phoneNumber", "presence", "groupInvitations", "voiceCalls", "profilePhoto", "bio", "birthday", "gifts", "forwards", "voiceMessages"])
    }

    func testAccountTimeoutMenuOnlyOnceLoaded() throws {
        let (runtime, calls, push) = try make()
        push(state(privacyLoaded: false))
        calls.list = []
        try tap(runtime, "accountTimeout")
        XCTAssertEqual(calls.list, [])

        push(state(privacyLoaded: true))
        XCTAssertTrue(try texts(runtime, in: "accountTimeout").contains("6 months"))
        try tap(runtime, "accountTimeout")
        XCTAssertEqual(calls.list, ["menu"])
        XCTAssertEqual(calls.menuEvent, "accountTimeoutPicked")
        let titles = calls.menu.map { item -> String in if case let .record(r) = item { return r["title"]?.text ?? "" }; return "" }
        let ids = calls.menu.map { item -> Int in if case let .record(r) = item { return r["id"]?.asInt ?? 0 }; return 0 }
        XCTAssertEqual(titles, ["1 months", "3 months", "6 months", "12 months", "18 months", "24 months"])
        XCTAssertEqual(ids, [30 * 86400, 90 * 86400, 180 * 86400, 365 * 86400, 548 * 86400, 730 * 86400])
        calls.list = []
        for id in ids {
            XCTAssertTrue(runtime.handle("accountTimeoutPicked", [.int(id)]))
            _ = runtime.flush()
        }
        XCTAssertEqual(calls.list, ids.map { "timeout:\($0)" })
    }

    func testSwitchesAndConfirmations() throws {
        let (runtime, calls, push) = try make()
        push(state(passkeys: false, sensitiveOn: false, suggestions: true, secretPreviewOn: true))
        calls.list = []
        try tap(runtime, "sensitive")
        try tap(runtime, "secretPreview")
        try tap(runtime, "topPeers")
        try tap(runtime, "cloudDraft")
        XCTAssertEqual(calls.list, ["sensitive:true", "secretPreview:false", "confirm:<app>|suggest alert", "suggestions:false", "confirm:<app>|drafts alert", "clearDrafts"])

        push(state(passkeys: false, sensitiveOn: true, suggestions: false, secretPreviewOn: false))
        calls.list = []
        try tap(runtime, "sensitive")
        try tap(runtime, "secretPreview")
        try tap(runtime, "topPeers")
        XCTAssertEqual(calls.list, ["sensitive:false", "secretPreview:true", "suggestions:true"])
    }

    func testDeclinedConfirmationsChangeNothing() throws {
        let (runtime, calls, push) = try make(confirm: false)
        push(state(suggestions: true))
        calls.list = []
        try tap(runtime, "topPeers")
        try tap(runtime, "cloudDraft")
        XCTAssertEqual(calls.list, ["confirm:<app>|suggest alert", "confirm:<app>|drafts alert"])
    }

    func testOptionalSections() throws {
        let (runtime, _, push) = try make()
        push(state(sensitive: false, webSessions: false, secretPreview: false))
        XCTAssertNil(element(runtime, "sensitive"))
        XCTAssertNil(element(runtime, "webSessions"))
        XCTAssertNil(element(runtime, "secretPreview"))
        XCTAssertNotNil(element(runtime, "topPeers"))
        XCTAssertNotNil(element(runtime, "cloudDraft"))
        XCTAssertNotNil(element(runtime, "lockdown"))
        push(state(passkeys: false, sensitive: true, webSessions: true, secretPreview: false))
        XCTAssertNotNil(element(runtime, "sensitive"))
        XCTAssertNotNil(element(runtime, "webSessions"))
        XCTAssertNil(element(runtime, "secretPreview"))
    }

    func testTwoStepRefreshesOnEveryAppearanceAndFocusIsRevealed() throws {
        let (runtime, calls, push) = try make(focus: "lockdown")
        push(state())
        calls.list = []
        XCTAssertTrue(runtime.handle("appear"))
        _ = runtime.flush()
        XCTAssertEqual(calls.list, ["refreshTwoStep", "reveal:lockdown"])
        XCTAssertTrue(runtime.handle("reappear"))
        XCTAssertTrue(runtime.handle("reappear"))
        XCTAssertEqual(calls.list, ["refreshTwoStep", "reveal:lockdown", "refreshTwoStep", "refreshTwoStep"])
    }

    func testNoFocusRevealsNothing() throws {
        let (runtime, calls, push) = try make()
        push(state())
        calls.list = []
        XCTAssertTrue(runtime.handle("appear"))
        XCTAssertEqual(calls.list, ["refreshTwoStep"])
    }
}
