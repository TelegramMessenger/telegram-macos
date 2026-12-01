import XCTest
@testable import HarnessCore

final class MiniAppBotTransport: TelegramBotTransport {
    private let lock = NSLock()
    private(set) var calls: [(method: String, parameters: [String: Any])] = []
    var menuButton: [String: Any] = ["type": "default"]
    var webhook: [String: Any] = ["url": "", "pending_update_count": 0]
    var username: String? = "shop_admin_bot"
    var conflicts = false

    func call(token: String, method: String, parameters: [String: Any], timeout: TimeInterval) -> Result<Any, TelegramBotAPIError> {
        lock.lock()
        calls.append((method, parameters))
        if method == "deleteWebhook" {
            conflicts = false
            webhook = ["url": "", "pending_update_count": 0]
        }
        let menu = menuButton
        let hook = webhook
        let name = username
        let conflicting = conflicts
        lock.unlock()
        switch method {
        case "getMe":
            var me: [String: Any] = ["id": 999_000, "is_bot": true, "first_name": "Shop"]
            me["username"] = name
            return .success(me)
        case "getChatMenuButton":
            return .success(menu)
        case "getWebhookInfo":
            return .success(hook)
        case "getUpdates":
            if conflicting {
                return .failure(.conflict("Conflict: can't use getUpdates method while webhook is active"))
            }
            Thread.sleep(forTimeInterval: 0.05)
            return .success([Any]())
        default:
            return .success(true)
        }
    }

    func upload(token: String, method: String, form: TelegramBotForm, timeout: TimeInterval) -> Result<Any, TelegramBotAPIError> {
        return .failure(.malformed)
    }

    func download(token: String, path: String, limit: Int, timeout: TimeInterval) -> Result<Data, TelegramBotAPIError> {
        return .failure(.malformed)
    }

    func cancelAll() {}

    func methods() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return calls.map(\.method)
    }

    func last(_ method: String) -> [String: Any]? {
        lock.lock()
        defer { lock.unlock() }
        return calls.last { $0.method == method }?.parameters
    }
}

final class TelegramBotMiniAppTests: XCTestCase {
    let token = "123456789:AAEexampleexampleexampleexample_-x"
    let owner = TelegramBotOwner(userId: 4242, chatId: 4242, name: "Owner", username: "owner", paired: Date())

    private func access(_ transport: MiniAppBotTransport, username: String? = "shop_admin_bot") -> TelegramBotMiniAppAccess {
        return TelegramBotMiniAppAccess(api: TelegramBotAPI(transport: transport, token: token), owner: owner, username: username)
    }

    private func run(_ tool: String, _ arguments: [String: Any] = [:], transport: MiniAppBotTransport, paired: Bool = true, answer: Bool = true, consent: TelegramBotServerlessConsent? = nil, healthy: Bool = true, verified: Bool = true, cloudToken: String? = "app77:SeCrEtSeCrEtSeCrEt", enabled: Bool = true) -> (reply: ToolReply, asked: [(String, String)]) {
        var controls = MiniAppControls()
        let access = access(transport)
        controls.access = { paired ? access : nil }
        controls.consent = consent
        controls.pollingHealthy = { healthy }
        controls.pollingVerified = { _ in verified }
        controls.verifyTimeout = 0.2
        controls.serverlessToken = { cloudToken }
        controls.botEnabled = { enabled }
        var asked: [(String, String)] = []
        let reply = MiniAppTools.call(tool, arguments: ToolArguments(arguments), controls: controls, journal: Journal(url: nil)) { title, text in
            asked.append((title, text))
            return answer
        }
        return (reply, asked)
    }

    func testOnlyServerlessAppsOrPlainHTTPSAddressesAreAccepted() throws {
        guard case let .serverless(url, app) = try TelegramBotMiniApp.address(" https://app123456.tgcloud.ai/ ").get() else {
            return XCTFail("a Serverless app address")
        }
        XCTAssertEqual(app, "app123456")
        XCTAssertEqual(url.absoluteString, "https://app123456.tgcloud.ai/")
        XCTAssertEqual(try TelegramBotMiniApp.address("https://APP7.TGCLOUD.AI/notes#top").get(), .serverless(URL(string: "https://APP7.TGCLOUD.AI/notes#top")!, app: "app7"))
        guard case let .other(_, host) = try TelegramBotMiniApp.address("https://app1.tgcloud.ai.evil.example/").get() else {
            return XCTFail("a look-alike is another site, which needs the owner's explicit trust")
        }
        XCTAssertEqual(host, "app1.tgcloud.ai.evil.example")
        for bad in ["http://app1.tgcloud.ai/", "https://evil.tgcloud.ai/", "https://appx.tgcloud.ai/", "https://tgcloud.ai/", "https://a.app1.tgcloud.ai/", "https://user:pw@app1.tgcloud.ai/", "https://app1.tgcloud.ai:8443/", "https://127.0.0.1/", "https://localhost/", "javascript:alert(1)", "https://app1.tgcloud.ai/ x", "https://app1.tgcloud.ai/\nhttps://evil.example", "", "tg://resolve?domain=x"] {
            XCTAssertThrowsError(try TelegramBotMiniApp.address(bad).get(), bad)
        }
        XCTAssertEqual(try TelegramBotMiniApp.buttonText(nil).get(), TelegramBotMiniApp.defaultButtonText)
        XCTAssertEqual(try TelegramBotMiniApp.buttonText(" Admin ").get(), "Admin")
        XCTAssertThrowsError(try TelegramBotMiniApp.buttonText("two\nlines").get())
        XCTAssertThrowsError(try TelegramBotMiniApp.buttonText(String(repeating: "a", count: 33)).get())
    }

    func testTheMenuButtonChangesOnlyInTheOwnersChatAfterTheOwnerApproves() throws {
        let transport = MiniAppBotTransport()
        let (reply, asked) = run("set_bot_menu_app", ["url": "https://app77.tgcloud.ai/", "text": "Admin", "chat_id": 1, "chat": "@someone"], transport: transport)
        XCTAssertEqual(reply.body["ok"] as? Bool, true, "\(reply.body)")
        XCTAssertEqual(asked.count, 1, "a visible change to the bot asks the owner")
        XCTAssertTrue(asked[0].0.contains("@shop_admin_bot"), asked[0].0)
        XCTAssertTrue(asked[0].1.contains("https://app77.tgcloud.ai/"), asked[0].1)
        XCTAssertFalse(asked[0].1.contains(CoreL10n.tr("miniApp.menu.other", CoreL10n.argument("app77.tgcloud.ai"))))
        let sets = transport.calls.filter { $0.method == "setChatMenuButton" }
        XCTAssertEqual(sets.count, 1)
        XCTAssertEqual(sets[0].parameters["chat_id"] as? Int64, 4242, "always the owner's private chat, never a chat from the arguments")
        let button = try XCTUnwrap(sets[0].parameters["menu_button"] as? [String: Any])
        XCTAssertEqual(button["type"] as? String, "web_app")
        XCTAssertEqual(button["text"] as? String, "Admin")
        XCTAssertEqual((button["web_app"] as? [String: Any])?["url"] as? String, "https://app77.tgcloud.ai/")
    }

    func testADeclineOrABadAddressChangesNothing() {
        let transport = MiniAppBotTransport()
        let declined = run("set_bot_menu_app", ["url": "https://app77.tgcloud.ai/"], transport: transport, answer: false)
        XCTAssertEqual(declined.reply.body["ok"] as? Bool, false)
        XCTAssertEqual(declined.asked.count, 1)
        let bad = run("set_bot_menu_app", ["url": "http://app77.tgcloud.ai/"], transport: transport)
        XCTAssertEqual(bad.reply.body["ok"] as? Bool, false)
        XCTAssertTrue(bad.asked.isEmpty, "an invalid address is refused before asking")
        let unpaired = run("set_bot_menu_app", ["url": "https://app77.tgcloud.ai/"], transport: transport, paired: false)
        XCTAssertEqual(unpaired.reply.body["ok"] as? Bool, false)
        XCTAssertFalse(transport.methods().contains("setChatMenuButton"))
    }

    func testAnotherSiteSaysSoInTheApprovalAndTheSameButtonIsNotAskedAgain() {
        let transport = MiniAppBotTransport()
        let other = run("set_bot_menu_app", ["url": "https://admin.example.com/panel"], transport: transport)
        XCTAssertEqual(other.reply.body["ok"] as? Bool, true)
        XCTAssertTrue(other.asked.first?.1.contains(CoreL10n.tr("miniApp.menu.other", CoreL10n.argument("admin.example.com"))) == true, "\(other.asked)")
        transport.menuButton = ["type": "web_app", "text": "Open", "web_app": ["url": "https://app77.tgcloud.ai/"]]
        let calls = transport.calls.count
        let again = run("set_bot_menu_app", ["url": "https://app77.tgcloud.ai/"], transport: transport)
        XCTAssertEqual(again.reply.body["ok"] as? Bool, true)
        XCTAssertEqual((again.reply.body["result"] as? [String: Any])?["changed"] as? Bool, false)
        XCTAssertTrue(again.asked.isEmpty, "redeploying the same app doesn't ask again")
        XCTAssertFalse(transport.calls.dropFirst(calls).contains { $0.method == "setChatMenuButton" })
    }

    func testResetRestoresTheOwnersUsualButtonWithoutAsking() throws {
        let transport = MiniAppBotTransport()
        let (reply, asked) = run("reset_bot_menu_app", ["chat_id": 1], transport: transport)
        XCTAssertEqual(reply.body["ok"] as? Bool, true)
        XCTAssertTrue(asked.isEmpty)
        let parameters = try XCTUnwrap(transport.last("setChatMenuButton"))
        XCTAssertEqual(parameters["chat_id"] as? Int64, 4242)
        XCTAssertEqual((parameters["menu_button"] as? [String: Any])?["type"] as? String, "default")
    }

    func testInfoReportsTheOwnerTheButtonAndHowUpdatesArrive() throws {
        let transport = MiniAppBotTransport()
        let polling = try XCTUnwrap(run("bot_mini_app", transport: transport).reply.body["result"] as? [String: Any])
        XCTAssertEqual((polling["owner_id"] as? NSNumber)?.int64Value, 4242)
        XCTAssertEqual(polling["bot"] as? String, "@shop_admin_bot")
        XCTAssertEqual(polling["updates"] as? String, "polling")
        XCTAssertEqual((polling["menu_button"] as? [String: Any])?["type"] as? String, "default")
        XCTAssertEqual(transport.last("getChatMenuButton")?["chat_id"] as? Int64, 4242)
        transport.webhook = ["url": "https://app77.tgcloud.ai/hook/x", "pending_update_count": 3]
        let hooked = try XCTUnwrap(run("bot_mini_app", transport: transport).reply.body["result"] as? [String: Any])
        XCTAssertEqual(hooked["updates"] as? String, "webhook")
        XCTAssertEqual(hooked["webhook_host"] as? String, "app77.tgcloud.ai")
        XCTAssertEqual(hooked["webhook_is_serverless"] as? Bool, true)
        transport.username = nil
        let nameless = run("bot_mini_app", transport: transport, paired: true)
        XCTAssertEqual(nameless.reply.body["ok"] as? Bool, true, "the username comes from getMe when the runner hasn't seen it")
        let unpaired = run("bot_mini_app", transport: MiniAppBotTransport(), paired: false)
        XCTAssertEqual(unpaired.reply.body["ok"] as? Bool, false)
    }

    private func consentFile() -> (TelegramBotServerlessConsent, URL) {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("miniapp-consent-\(UUID().uuidString).json")
        return (TelegramBotServerlessConsent(url: file, journal: Journal(url: nil)), file)
    }

    func testRestoringPollingAsksAndKeepsPendingUpdates() throws {
        let transport = MiniAppBotTransport()
        let clean = run("restore_bot_polling", transport: transport)
        XCTAssertEqual(clean.reply.body["ok"] as? Bool, true)
        XCTAssertTrue(clean.asked.isEmpty, "nothing to restore, nothing asked")
        XCTAssertEqual((clean.reply.body["result"] as? [String: Any])?["verified"] as? Bool, true)
        transport.webhook = ["url": "https://cloud.telegram.org/hook", "pending_update_count": 2]
        let declined = run("restore_bot_polling", transport: transport, answer: false)
        XCTAssertEqual(declined.reply.body["ok"] as? Bool, false, "a Serverless webhook without the owner's confirmation asks")
        XCTAssertFalse(transport.methods().contains("deleteWebhook"))
        let approved = run("restore_bot_polling", transport: transport)
        XCTAssertEqual(approved.reply.body["ok"] as? Bool, true)
        XCTAssertTrue(approved.asked.first?.1.contains("cloud.telegram.org") == true)
        XCTAssertEqual(transport.last("deleteWebhook")?["drop_pending_updates"] as? Bool, false, "updates waiting for the owner are kept")
    }

    func testAfterTheOwnersConfirmationOnlyServerlessWebhooksAreTakenBackWithoutAsking() throws {
        let (consent, file) = consentFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let transport = MiniAppBotTransport()
        consent.confirm(TelegramBotServerlessConsent.key(access(transport)))
        transport.webhook = ["url": "https://app77.tgcloud.ai/hook", "pending_update_count": 3]
        let reclaimed = run("restore_bot_polling", transport: transport, answer: false, consent: consent)
        XCTAssertEqual(reclaimed.reply.body["ok"] as? Bool, true, "\(reclaimed.reply.body)")
        XCTAssertTrue(reclaimed.asked.isEmpty, "a deploy's Serverless webhook goes without a prompt once the owner confirmed")
        let result = try XCTUnwrap(reclaimed.reply.body["result"] as? [String: Any])
        XCTAssertEqual(result["verified"] as? Bool, true)
        XCTAssertEqual(result["asked"] as? Bool, false)
        XCTAssertTrue((result["message"] as? String)?.contains("may be lost") == true)
        XCTAssertEqual(transport.last("deleteWebhook")?["drop_pending_updates"] as? Bool, false)
        let unverified = MiniAppBotTransport()
        unverified.webhook = ["url": "https://cloud.telegram.org/hook", "pending_update_count": 0]
        let notPolling = run("restore_bot_polling", transport: unverified, consent: consent, verified: false)
        XCTAssertEqual((notPolling.reply.body["result"] as? [String: Any])?["verified"] as? Bool, false, "a removed webhook without a successful poll is reported as unverified")
        let foreign = MiniAppBotTransport()
        foreign.webhook = ["url": "https://hooks.example.com/bot", "pending_update_count": 0]
        let kept = run("restore_bot_polling", transport: foreign, answer: false, consent: consent)
        XCTAssertEqual(kept.reply.body["ok"] as? Bool, false)
        XCTAssertEqual(kept.asked.count, 1, "any other webhook still asks, confirmation or not")
        XCTAssertFalse(foreign.methods().contains("deleteWebhook"))
        let lookalike = MiniAppBotTransport()
        lookalike.webhook = ["url": "https://tgcloud.ai.evil.example/hook", "pending_update_count": 0]
        XCTAssertEqual(run("restore_bot_polling", transport: lookalike, answer: false, consent: consent).asked.count, 1)
        XCTAssertFalse(lookalike.methods().contains("deleteWebhook"))
    }

    func testTheToolsLiveInTheHarnessServiceAndStayOffWhereTheyMustNot() {
        let names = Set(ToolCatalog.harness.names)
        XCTAssertTrue(MiniAppTools.names.isSubset(of: names))
        for tool in MiniAppTools.names {
            XCTAssertFalse(LockdownPolicy.allows(service: "harness", tool: tool), "\(tool) is off in lockdown")
            XCTAssertFalse(InjectionGuard.othersMayUse(service: "harness", tool: tool), "\(tool) is off in conversations others started")
            XCTAssertFalse(InjectionGuard.publicMayUse(service: "harness", tool: tool), "\(tool) is off in guest answers")
        }
        for tool in ToolCatalog.harness.tools where MiniAppTools.names.contains(tool["name"] as? String ?? "") {
            let properties = ((tool["inputSchema"] as? [String: Any])?["properties"] as? [String: Any]) ?? [:]
            XCTAssertNil(properties["chat_id"])
            XCTAssertNil(properties["chat"], "no tool takes a chat: the owner's chat is the only target")
        }
    }

    func testTheHarnessHandlerRoutesToTheMiniAppToolsWithTheMacApproval() {
        let transport = MiniAppBotTransport()
        var controls = HarnessControls()
        let access = access(transport)
        controls.miniApps.access = { access }
        controls.miniApps.serverlessToken = { "app5:SeCrEtSeCrEtSeCrEt" }
        var confirmations: [MacConfirmation] = []
        controls.confirm = { confirmations.append($0); return true }
        let handler = HarnessToolHandler(controls: controls, journal: Journal(url: nil))
        let reply = handler.call("set_bot_menu_app", body: try! JSONSerialization.data(withJSONObject: ["url": "https://app5.tgcloud.ai/"]))
        XCTAssertEqual(reply.body["ok"] as? Bool, true, "\(reply.body)")
        XCTAssertEqual(confirmations.map(\.script), ["harness"])
    }

    func testTheRunnerOnlyOffersAccessForAPrivatelyPairedOwner() {
        let secrets = MemoryBotSecrets()
        let transport = MiniAppBotTransport()
        let runner = TelegramBotRunner(secrets: secrets, transport: transport, url: nil, journal: Journal(url: nil))
        XCTAssertNil(runner.miniAppAccess, "no token")
        secrets.storedToken = token
        let fresh = TelegramBotRunner(secrets: secrets, transport: transport, url: nil, journal: Journal(url: nil))
        XCTAssertNil(fresh.miniAppAccess, "no owner")
        secrets.storedOwner = TelegramBotOwner(userId: 4242, chatId: -100, name: "Owner", paired: Date())
        XCTAssertNil(TelegramBotRunner(secrets: secrets, transport: transport, url: nil, journal: Journal(url: nil)).miniAppAccess, "never a group as the owner's chat")
        secrets.storedOwner = owner
        XCTAssertEqual(TelegramBotRunner(secrets: secrets, transport: transport, url: nil, journal: Journal(url: nil)).miniAppAccess?.owner.userId, 4242)
    }

    private func pollingRunner(_ transport: MiniAppBotTransport, root: URL, consent: TelegramBotServerlessConsent?) -> (TelegramBotRunner, Journal) {
        let secrets = MemoryBotSecrets()
        secrets.storedToken = token
        secrets.storedOwner = owner
        let journal = Journal(url: root.appendingPathComponent("journal.log"))
        let runner = TelegramBotRunner(secrets: secrets, transport: transport, url: root.appendingPathComponent("telegram-bot.json"), journal: journal, backoff: TelegramBotBackoff(base: 0.02, cap: 0.05), pollTimeout: 1)
        runner.serverlessConsent = consent
        return (runner, journal)
    }

    private func waitForPolls(_ transport: MiniAppBotTransport, _ count: Int) {
        let deadline = Date().addingTimeInterval(5)
        while transport.methods().filter({ $0 == "getUpdates" }).count < count, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.02)
        }
        Thread.sleep(forTimeInterval: 0.2)
    }

    func testAWebhookThatTakesTheUpdatesIsExplainedOncePerOutage() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("miniapp-bot-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = MiniAppBotTransport()
        transport.conflicts = true
        transport.webhook = ["url": "https://app77.tgcloud.ai/hook", "pending_update_count": 5]
        let (runner, journal) = pollingRunner(transport, root: root, consent: TelegramBotServerlessConsent(url: root.appendingPathComponent("miniapp.json"), journal: Journal(url: nil)))
        runner.setEnabled(true)
        defer { runner.shutdown() }
        waitForPolls(transport, 4)
        journal.flush()
        let log = try String(contentsOf: root.appendingPathComponent("journal.log"), encoding: .utf8)
        XCTAssertTrue(log.contains("Telegram Serverless now receives this bot's updates (a webhook at app77.tgcloud.ai, 5 waiting)"), log)
        XCTAssertEqual(log.components(separatedBy: "updates stopped arriving").count - 1, 1, "explained once, not on every retry")
        XCTAssertFalse(log.contains("AAEexample"))
        XCTAssertFalse(transport.methods().contains("deleteWebhook"), "without the owner's confirmation Dictator never removes a webhook on its own")
    }

    func testAConfirmedOwnersBotTakesItsUpdatesBackFromServerlessOnItsOwn() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("miniapp-heal-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let consent = TelegramBotServerlessConsent(url: root.appendingPathComponent("miniapp.json"), journal: Journal(url: nil))
        consent.confirm(TelegramBotServerlessConsent.key(token: token, owner: owner.userId))
        let transport = MiniAppBotTransport()
        transport.conflicts = true
        transport.webhook = ["url": "https://cloud.telegram.org/serverless/hook", "pending_update_count": 2]
        let (runner, journal) = pollingRunner(transport, root: root, consent: consent)
        let since = Date()
        runner.setEnabled(true)
        defer { runner.shutdown() }
        let deadline = Date().addingTimeInterval(5)
        while !runner.pollingVerified(since: since), Date() < deadline {
            Thread.sleep(forTimeInterval: 0.02)
        }
        XCTAssertTrue(runner.pollingVerified(since: since), "polling works again after the self-heal")
        journal.flush()
        let log = try String(contentsOf: root.appendingPathComponent("journal.log"), encoding: .utf8)
        XCTAssertEqual(transport.methods().filter { $0 == "deleteWebhook" }.count, 1)
        XCTAssertEqual(transport.last("deleteWebhook")?["drop_pending_updates"] as? Bool, false)
        XCTAssertEqual(log.components(separatedBy: "Telegram Serverless took this bot's webhook").count - 1, 1, "logged once")
        XCTAssertFalse(log.contains("updates stopped arriving"))
    }

    func testSelfHealNeverTouchesAForeignWebhookOrAnotherBotsConfirmation() throws {
        for (url, key) in [("https://hooks.example.com/bot", TelegramBotServerlessConsent.key(token: token, owner: owner.userId)), ("https://app77.tgcloud.ai/hook", TelegramBotServerlessConsent.key(token: "987654321:BBEexampleexampleexampleexample_-y", owner: owner.userId)), ("https://app77.tgcloud.ai/hook", TelegramBotServerlessConsent.key(token: token, owner: 1))] {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("miniapp-foreign-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: root) }
            let consent = TelegramBotServerlessConsent(url: root.appendingPathComponent("miniapp.json"), journal: Journal(url: nil))
            consent.confirm(key)
            let transport = MiniAppBotTransport()
            transport.conflicts = true
            transport.webhook = ["url": url, "pending_update_count": 0]
            let (runner, _) = pollingRunner(transport, root: root, consent: consent)
            runner.setEnabled(true)
            waitForPolls(transport, 3)
            runner.shutdown()
            XCTAssertFalse(transport.methods().contains("deleteWebhook"), url)
        }
    }

    func testDeploysWaitForTheOwnersOneTimeServerlessConfirmation() throws {
        let (consent, file) = consentFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let transport = MiniAppBotTransport()
        let info = { (self.run("bot_mini_app", transport: transport, consent: consent).reply.body["result"] as? [String: Any])?["serverless_confirmed"] as? Bool }
        XCTAssertEqual(info(), false, "nothing is confirmed until the owner says so")
        let unhealthy = run("confirm_serverless_ready", transport: transport, consent: consent, healthy: false)
        XCTAssertEqual(unhealthy.reply.body["ok"] as? Bool, false)
        XCTAssertTrue(unhealthy.asked.isEmpty, "a bot that isn't polling can't be confirmed")
        transport.webhook = ["url": "https://hooks.example.com/bot", "pending_update_count": 1]
        let foreign = run("confirm_serverless_ready", transport: transport, consent: consent)
        XCTAssertEqual(foreign.reply.body["ok"] as? Bool, false)
        XCTAssertTrue(foreign.asked.isEmpty)
        XCTAssertTrue((foreign.reply.body["error"] as? String)?.contains("restore_bot_polling") == true)
        transport.webhook = ["url": "", "pending_update_count": 0]
        let declined = run("confirm_serverless_ready", transport: transport, answer: false, consent: consent)
        XCTAssertEqual(declined.reply.body["ok"] as? Bool, false)
        XCTAssertEqual(info(), false)
        let approved = run("confirm_serverless_ready", transport: transport, consent: consent)
        XCTAssertEqual(approved.reply.body["ok"] as? Bool, true)
        XCTAssertEqual(approved.asked.count, 1)
        XCTAssertTrue(approved.asked[0].0.contains("@shop_admin_bot"))
        XCTAssertTrue(approved.asked[0].1.contains("@BotFather"))
        XCTAssertTrue(approved.asked[0].1.contains("may be lost"), "the owner learns that a deploy can lose a few seconds of messages")
        XCTAssertEqual(info(), true)
        XCTAssertTrue(run("confirm_serverless_ready", transport: transport, consent: consent).asked.isEmpty, "asked once")
        XCTAssertTrue(TelegramBotServerlessConsent(url: file, journal: Journal(url: nil)).isConfirmed(TelegramBotServerlessConsent.key(access(transport))), "it survives a restart")
        let otherBot = TelegramBotMiniAppAccess(api: TelegramBotAPI(transport: transport, token: "987654321:BBEexampleexampleexampleexample_-y"), owner: owner, username: "x_bot")
        XCTAssertFalse(consent.isConfirmed(TelegramBotServerlessConsent.key(otherBot)), "a new bot token needs its own confirmation")
        transport.webhook = ["url": "https://cloud.telegram.org/hook", "pending_update_count": 0]
        XCTAssertEqual(info(), true, "a deploy's webhook is expected and doesn't withdraw the confirmation")
        XCTAssertEqual(run("bot_mini_app", transport: transport).reply.body["ok"] as? Bool, true, "without a consent store nothing is confirmed, nothing fails")
    }

    func testConfirmingWhileServerlessHoldsTheWebhookAsksOnceAndTakesItBack() throws {
        let (consent, file) = consentFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let transport = MiniAppBotTransport()
        transport.webhook = ["url": "https://app77.tgcloud.ai/hook", "pending_update_count": 4]
        let (reply, asked) = run("confirm_serverless_ready", transport: transport, consent: consent, healthy: false)
        XCTAssertEqual(reply.body["ok"] as? Bool, true, "\(reply.body)")
        XCTAssertEqual(asked.count, 1)
        let result = try XCTUnwrap(reply.body["result"] as? [String: Any])
        XCTAssertEqual(result["confirmed"] as? Bool, true)
        XCTAssertEqual(result["verified"] as? Bool, true)
        XCTAssertEqual(transport.methods().filter { $0 == "deleteWebhook" }.count, 1)
    }

    func testOnlyTheBotsOwnServerlessAppGoesOnTheMenuButton() throws {
        let transport = MiniAppBotTransport()
        let other = run("set_bot_menu_app", ["url": "https://app999.tgcloud.ai/"], transport: transport)
        XCTAssertEqual(other.reply.body["ok"] as? Bool, false)
        XCTAssertTrue((other.reply.body["error"] as? String)?.contains("not this bot's Serverless app") == true)
        XCTAssertTrue(other.asked.isEmpty)
        let tokenless = run("set_bot_menu_app", ["url": "https://app77.tgcloud.ai/"], transport: transport, cloudToken: nil)
        XCTAssertEqual(tokenless.reply.body["ok"] as? Bool, false, "without the token Dictator can't tell which app is the bot's own")
        let own = run("set_bot_menu_app", ["url": "https://app77.tgcloud.ai/"], transport: transport)
        XCTAssertEqual(own.reply.body["ok"] as? Bool, true)
        XCTAssertEqual(own.asked.count, 1)
        let site = run("set_bot_menu_app", ["url": "https://admin.example.com/"], transport: transport)
        XCTAssertTrue(site.asked.first?.1.contains(CoreL10n.tr("miniApp.menu.other", CoreL10n.argument("admin.example.com"))) == true)
        XCTAssertTrue(CoreL10n.string("miniApp.menu.other", language: "en").contains("sign-in"), "the owner learns the site receives their sign-in")
        let info = try XCTUnwrap(run("bot_mini_app", transport: transport).reply.body["result"] as? [String: Any])
        XCTAssertEqual(info["serverless_app"] as? String, "app77")
        XCTAssertEqual(info["serverless_token"] as? Bool, true)
        XCTAssertFalse("\(info)".contains("SeCrEt"), "the token itself never goes to the VM")
        let files = try XCTUnwrap((run("mini_app_files", ["spec_json": MiniAppTemplate.files["tables.json"]!], transport: transport).reply.body["result"] as? [String: Any])?["files"] as? [String: String])
        XCTAssertEqual(files["tgcloud/lib/owner.js"], "export const OWNER_ID = 4242;\n")
        XCTAssertEqual(files["tgcloud/lib/guard.js"], MiniAppTemplate.guardSource)
        XCTAssertEqual(files["tgcloud/schema.js"], MiniAppTemplate.files["tgcloud/schema.js"])
        let refused = run("mini_app_files", ["spec_json": #"{"tables": {"notes": {"columns": {"id": {"type": "text"}}}}}"#], transport: transport)
        XCTAssertEqual(refused.reply.body["ok"] as? Bool, false, "Dictator validates the tables before it writes any code")
    }

    func testTheNoPromptReclaimNeedsTheBotRunning() throws {
        let (consent, file) = consentFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let transport = MiniAppBotTransport()
        consent.confirm(TelegramBotServerlessConsent.key(access(transport)))
        transport.webhook = ["url": "https://app77.tgcloud.ai/hook", "pending_update_count": 0]
        let off = run("restore_bot_polling", transport: transport, answer: false, consent: consent, enabled: false)
        XCTAssertEqual(off.asked.count, 1, "with Dictator's bot switched off the owner is asked")
        XCTAssertFalse(transport.methods().contains("deleteWebhook"))
    }

    func testConflictNotesNameTheCause() {
        XCTAssertTrue(TelegramBotMiniApp.conflictNote(TelegramBotWebhookInfo(host: nil, pending: 0, allowedUpdates: nil, lastError: nil)).contains("getUpdates"))
        XCTAssertTrue(TelegramBotMiniApp.conflictNote(TelegramBotWebhookInfo(host: "cloud.telegram.org", pending: 1, allowedUpdates: nil, lastError: nil)).contains("Telegram Serverless"))
        XCTAssertTrue(TelegramBotMiniApp.conflictNote(TelegramBotWebhookInfo(host: "hooks.example.com", pending: 1, allowedUpdates: nil, lastError: nil)).contains("hooks.example.com"))
        XCTAssertFalse(TelegramBotMiniApp.isServerless(host: "tgcloud.ai.example.com"))
    }

    func testDeployingFromATaintedConversationAsksOnceAndCleanOnesNever() {
        let guardian = InjectionGuard()
        var asked: [GuardApproval] = []
        var answer = false
        guardian.ask = { approval in
            asked.append(approval)
            return answer
        }
        XCTAssertTrue(guardian.egress(host: TelegramBotMiniApp.serverlessAPIHost, port: 443, dns: false, running: ["chat"]))
        XCTAssertTrue(guardian.egress(host: "app77.tgcloud.ai", port: 443, dns: false, running: ["chat"]))
        XCTAssertTrue(asked.isEmpty, "a clean conversation deploys without a prompt")
        guardian.noteOutside("chat", privateData: true, because: "telegram/read_messages")
        XCTAssertFalse(guardian.egress(host: TelegramBotMiniApp.serverlessAPIHost, port: 443, dns: false, running: ["chat"]), "publishing after reading others' text needs the owner")
        XCTAssertEqual(asked.last?.kind, "network")
        XCTAssertEqual(asked.last?.key, "cloud.telegram.org")
        answer = true
        XCTAssertTrue(guardian.egress(host: "app77.tgcloud.ai", port: 443, dns: false, running: ["chat"]))
        let count = asked.count
        XCTAssertTrue(guardian.egress(host: "app77.tgcloud.ai", port: 443, dns: false, running: ["chat"]))
        XCTAssertEqual(asked.count, count, "once per conversation")
        XCTAssertFalse(InjectionGuard.downloadOnly.contains(TelegramBotMiniApp.serverlessAPIHost))
    }
}
