import Foundation

public struct MiniAppControls {
    public var access: () -> TelegramBotMiniAppAccess? = { nil }
    public var consent: TelegramBotServerlessConsent?
    public var pollingHealthy: () -> Bool = { false }
    public var retryPolling: () -> Void = {}
    public var pollingVerified: (Date) -> Bool = { _ in false }
    public var verifyTimeout: TimeInterval = 15
    public var serverlessToken: () -> String? = { nil }
    public var botEnabled: () -> Bool = { false }

    public var serverlessApp: String? {
        return serverlessToken().flatMap(ServerlessDeployProxy.appId(token:))
    }

    public init() {}
}

enum MiniAppTools {
    static let tools: [[String: Any]] = [
        ToolCatalog.tool("bot_mini_app", "The user's Dictator bot for Mini Apps: its username, the paired owner's Telegram id (tgapp bakes it into the app), the menu button in the owner's chat, whether Dictator gets the bot's updates by polling, and whether the owner confirmed Telegram Serverless.", [:]),
        ToolCatalog.tool("mini_app_files", "Dictator writes all of a Mini App's server code: give it the project's tables.json text and it returns every file under tgcloud/ (endpoints, lib, schema.js generated from the tables), web/ and tgcloud.jsonc. tgapp writes them right before each push; the agent only edits ui/ and tables.json.", ["spec_json": ["type": "string", "description": "The text of tables.json."]], required: ["spec_json"]),
        ToolCatalog.tool("set_bot_menu_app", "Make the bot's menu button open a Mini App in the owner's own chat with the bot; nobody else's chat changes, and the bot's default button and Main Mini App are never touched. url is the deployed https://app<digits>.tgcloud.ai/ address tgapp printed (another https site needs the user's explicit trust). The user approves it on the Mac or in the bot unless the button already opens that address.", ["url": ["type": "string"], "text": ["type": "string", "description": "Button label, up to 32 characters; Open by default."]], required: ["url"]),
        ToolCatalog.tool("reset_bot_menu_app", "Give the owner's chat with the bot its usual menu button back, removing the Mini App from it.", [:]),
        ToolCatalog.tool("confirm_serverless_ready", "Before the first Mini App deploy, after the user turned Telegram Serverless on for the bot in @BotFather: Dictator checks it can still get the bot's updates and asks the user once to let it take them back from Serverless after every deploy. tgapp deploy refuses until this is done.", [:]),
        ToolCatalog.tool("restore_bot_polling", "Take the bot's updates back from a webhook so Dictator's bot hears the user again, and check that polling works. A Telegram Serverless webhook (every deploy sets one) is removed without asking once the user confirmed Serverless; any other webhook asks the user first. tgapp deploy calls it after every push.", [:])
    ]

    static let names: Set<String> = Set(tools.compactMap { $0["name"] as? String })

    static func notPaired() -> ToolReply {
        return .fail("The Telegram bot isn't connected and paired in Dictator. Ask the user to add their bot token in Dictator → Telegram bot and pair it from their Telegram account first.")
    }

    static func verify(_ controls: MiniAppControls, since: Date) -> Bool {
        controls.retryPolling()
        let deadline = Date().addingTimeInterval(controls.verifyTimeout)
        while !controls.pollingVerified(since) {
            guard Date() < deadline else {
                return false
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return true
    }

    static func reclaim(_ access: TelegramBotMiniAppAccess, host: String, controls: MiniAppControls, journal: Journal, asked: Bool) -> ToolReply {
        let started = Date()
        if case let .failure(error) = access.api.deleteWebhook() {
            return .fail(error.description)
        }
        journal.log("telegram-bot", "the webhook at \(host) was removed \(asked ? "at the owner's request" : "after a Mini App deploy, as the owner allowed"); updates come to Dictator by polling again")
        let remaining: String?
        if case let .success(info) = access.api.getWebhookInfo() {
            remaining = info.host
        } else {
            remaining = nil
        }
        let verified = remaining == nil && verify(controls, since: started)
        var result: [String: Any] = ["updates": remaining == nil ? "polling" : "webhook", "changed": true, "asked": asked, "verified": verified]
        if let remaining {
            result["webhook_host"] = remaining
            result["message"] = "A webhook at \(remaining) is set again; Dictator's bot still gets nothing. Tell the user."
        } else {
            result["message"] = verified ? "Dictator polls the bot again. Messages sent to the bot in the seconds before this may be lost." : "The webhook is gone, but Dictator's bot hasn't polled successfully yet. Tell the user to check that the bot answers."
        }
        return .ok(result)
    }

    static func call(_ tool: String, arguments: ToolArguments, controls: MiniAppControls, journal: Journal, approve: (String, String) -> Bool) -> ToolReply {
        guard let access = controls.access() else {
            return notPaired()
        }
        let chat = access.owner.userId
        guard let botName = access.botName else {
            return .fail("Dictator's bot isn't connected to Telegram right now. Ask the user to turn it on in Dictator → Telegram bot and try again.")
        }
        let key = TelegramBotServerlessConsent.key(access)
        let confirmed = controls.consent?.isConfirmed(key) == true
        switch tool {
        case "bot_mini_app":
            var result: [String: Any] = ["bot": botName, "owner_id": NSNumber(value: access.owner.userId), "paired": true, "serverless_confirmed": confirmed, "serverless_token": controls.serverlessApp != nil, "serverless_app": controls.serverlessApp ?? NSNull(), "deploy_url": ServerlessDeployProxy.vmBaseURL]
            switch access.api.chatMenuButton(chat: chat) {
            case let .success(button):
                result["menu_button"] = button.json
            case let .failure(error):
                result["menu_button_error"] = error.description
            }
            switch access.api.getWebhookInfo() {
            case let .success(info):
                result.merge(TelegramBotMiniApp.deliveryJSON(info)) { $1 }
            case let .failure(error):
                result["updates"] = "unknown"
                result["delivery_error"] = error.description
            }
            return .ok(result)
        case "mini_app_files":
            guard MiniAppTemplate.guardSource != nil else {
                return .fail("Dictator couldn't read its Mini App template")
            }
            switch MiniAppSpec.parse(arguments.string("spec_json")) {
            case let .success(spec):
                return .ok(["files": MiniAppTemplate.projectFiles(owner: access.owner.userId, spec: spec), "tables": spec.json])
            case let .failure(refusal):
                return .fail(refusal.message + ". See the tables.json format in ~/.harness/MINIAPPS.md.")
            }
        case "confirm_serverless_ready":
            guard let consent = controls.consent else {
                return .fail("Mini App deploys can't be confirmed in this mode.")
            }
            let host: String?
            switch access.api.getWebhookInfo() {
            case let .success(info):
                host = info.host
            case let .failure(error):
                return .fail(error.description)
            }
            if let host, !TelegramBotMiniApp.isServerless(host: host) {
                return .fail("A webhook at \(host), not Telegram Serverless, gets this bot's updates. Call restore_bot_polling (the user approves it), then confirm again.")
            }
            if host == nil, !controls.pollingHealthy() {
                return .fail("Dictator's bot isn't getting updates right now. Ask the user to check it is on in Dictator → Telegram bot and answers a message, then try again.")
            }
            if !confirmed {
                guard approve(CoreL10n.tr("miniApp.serverless.title", CoreL10n.argument(botName)), CoreL10n.tr("miniApp.serverless.text", CoreL10n.argument(botName))) else {
                    return .fail("The user didn't confirm. Don't deploy; tell them what to check in @BotFather.")
                }
                consent.confirm(key)
            }
            if let host {
                let reply = reclaim(access, host: host, controls: controls, journal: journal, asked: !confirmed)
                guard reply.body["ok"] as? Bool == true, var result = reply.body["result"] as? [String: Any] else {
                    return reply
                }
                result["confirmed"] = true
                return .ok(result)
            }
            return .ok(["confirmed": true, "changed": !confirmed, "updates": "polling", "message": "Confirmed. Deploy with tgapp deploy; it takes the updates back after every push."])
        case "set_bot_menu_app":
            let address: TelegramBotMiniApp.Address
            switch TelegramBotMiniApp.address(arguments.string("url")) {
            case let .success(value):
                address = value
            case let .failure(error):
                return .fail(error.message)
            }
            let text: String
            switch TelegramBotMiniApp.buttonText(arguments.optionalString("text")) {
            case let .success(value):
                text = value
            case let .failure(error):
                return .fail(error.message)
            }
            if case let .serverless(_, app) = address {
                guard let own = controls.serverlessApp else {
                    return .fail("Dictator doesn't hold this bot's Serverless token yet, so it can't tell which app is the bot's own. Ask the user for it with request_secret TGCLOUD_TOKEN.")
                }
                guard app == own else {
                    return .fail("\(app).tgcloud.ai is not this bot's Serverless app (\(own).tgcloud.ai). Only the bot's own app goes on its menu button.")
                }
            }
            let url = address.url.absoluteString
            if case let .success(current) = access.api.chatMenuButton(chat: chat), current.type == "web_app", current.url == url, current.text == text {
                return .ok(["menu_button": current.json, "changed": false, "message": "The menu button already opens it in the owner's chat."])
            }
            var detail = CoreL10n.tr("miniApp.menu.text", CoreL10n.argument(botName), CoreL10n.argument(text), CoreL10n.argument(url))
            if case let .other(_, host) = address {
                detail += "\n" + CoreL10n.tr("miniApp.menu.other", CoreL10n.argument(host))
            }
            guard approve(CoreL10n.tr("miniApp.menu.title", CoreL10n.argument(botName)), detail) else {
                return .fail("The user didn't allow changing the bot's menu button. Don't retry; tell them the app's address instead.")
            }
            switch access.api.setChatMenuButton(chat: chat, webApp: (text, address.url)) {
            case .success:
                journal.log("telegram-bot", "the menu button in the owner's chat now opens a Mini App at \(address.url.host ?? "?")")
                return .ok(["menu_button": TelegramBotMenuButton(type: "web_app", text: text, url: url).json, "changed": true, "message": "Done. The user opens their chat with the bot and taps \(text) next to the message field."])
            case let .failure(error):
                return .fail(error.description)
            }
        case "reset_bot_menu_app":
            switch access.api.setChatMenuButton(chat: chat, webApp: nil) {
            case .success:
                journal.log("telegram-bot", "the menu button in the owner's chat is the bot's usual one again")
                return .ok(["menu_button": TelegramBotMenuButton(type: "default").json, "changed": true])
            case let .failure(error):
                return .fail(error.description)
            }
        case "restore_bot_polling":
            let info: TelegramBotWebhookInfo
            switch access.api.getWebhookInfo() {
            case let .success(value):
                info = value
            case let .failure(error):
                return .fail(error.description)
            }
            guard let host = info.host else {
                let verified = verify(controls, since: Date())
                return .ok(["updates": "polling", "changed": false, "asked": false, "verified": verified, "message": verified ? "No webhook is set; Dictator polls the bot." : "No webhook is set, but Dictator's bot hasn't polled successfully yet. Tell the user to check that the bot answers."])
            }
            if TelegramBotMiniApp.isServerless(host: host), confirmed, controls.botEnabled() {
                return reclaim(access, host: host, controls: controls, journal: journal, asked: false)
            }
            guard approve(CoreL10n.tr("miniApp.webhook.title", CoreL10n.argument(botName)), CoreL10n.tr("miniApp.webhook.text", CoreL10n.argument(host))) else {
                return .fail("The user kept the webhook. Dictator's bot doesn't get the bot's updates until it is turned off.")
            }
            return reclaim(access, host: host, controls: controls, journal: journal, asked: true)
        default:
            return .fail("unknown tool \(tool)")
        }
    }
}
