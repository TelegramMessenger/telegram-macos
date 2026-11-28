import Foundation

public struct TelegramBotMiniAppAccess {
    public let api: TelegramBotAPI
    public let owner: TelegramBotOwner
    public let username: String?

    public init(api: TelegramBotAPI, owner: TelegramBotOwner, username: String?) {
        self.api = api
        self.owner = owner
        self.username = username
    }

    public var botName: String? {
        if let username, !username.isEmpty {
            return "@" + username
        }
        if case let .success(user) = api.getMe(), let name = user.username, !name.isEmpty {
            return "@" + name
        }
        return nil
    }
}

public final class TelegramBotServerlessConsent {
    private struct Stored: Codable {
        var confirmed: [String: Date] = [:]
    }

    private static let lock = NSLock()
    private let url: URL?
    private let journal: Journal

    public init(url: URL?, journal: Journal) {
        self.url = url
        self.journal = journal
    }

    public static let fileName = "miniapp.json"

    public static func key(_ access: TelegramBotMiniAppAccess) -> String {
        return key(token: access.api.token, owner: access.owner.userId)
    }

    public static func key(token: String, owner: Int64) -> String {
        return (token.split(separator: ":").first.map(String.init) ?? "?") + ":" + String(owner)
    }

    private func load() -> Stored {
        return StateFile.load(Stored.self, from: url, dates: true, journal: journal) ?? Stored()
    }

    private func save(_ stored: Stored) {
        guard let url else {
            return
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? encoder.encode(stored).write(to: url, options: .atomic)
    }

    public func isConfirmed(_ key: String) -> Bool {
        TelegramBotServerlessConsent.lock.lock()
        defer { TelegramBotServerlessConsent.lock.unlock() }
        return load().confirmed[key] != nil
    }

    public func confirm(_ key: String) {
        TelegramBotServerlessConsent.lock.lock()
        var stored = load()
        stored.confirmed[key] = Date()
        save(stored)
        TelegramBotServerlessConsent.lock.unlock()
        journal.log("telegram-bot", "the owner confirmed Telegram Serverless; Dictator takes the bot's updates back after every Mini App deploy")
    }
}

public struct TelegramBotMiniAppRefusal: Error, Equatable {
    public let message: String

    public init(_ message: String) {
        self.message = message
    }
}

public struct TelegramBotMenuButton: Equatable {
    public var type: String
    public var text: String?
    public var url: String?

    public init(type: String, text: String? = nil, url: String? = nil) {
        self.type = type
        self.text = text
        self.url = url
    }

    init?(json: Any) {
        guard let object = json as? [String: Any], let type = object["type"] as? String else {
            return nil
        }
        self.type = type
        text = object["text"] as? String
        url = (object["web_app"] as? [String: Any])?["url"] as? String
    }

    public var json: [String: Any] {
        var json: [String: Any] = ["type": type]
        if let text {
            json["text"] = text
        }
        if let url {
            json["url"] = url
        }
        return json
    }
}

public enum TelegramBotMiniApp {
    public static let serverlessDomain = "tgcloud.ai"
    public static let serverlessAPIHost = "cloud.telegram.org"
    public static let defaultButtonText = "Open"
    public static let buttonTextLimit = 32
    public static let urlLimit = 2048
    public static let pollAccepted: TimeInterval = 2

    public enum Address: Equatable {
        case serverless(URL, app: String)
        case other(URL, host: String)

        public var url: URL {
            switch self {
            case let .serverless(url, _), let .other(url, _):
                return url
            }
        }
    }

    public static func address(_ raw: String) -> Result<Address, TelegramBotMiniAppRefusal> {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf8.count <= urlLimit, text.unicodeScalars.allSatisfy({ $0.value > 0x20 && $0.value != 0x7F && $0.isASCII }) else {
            return .failure(TelegramBotMiniAppRefusal("url must be one https address without spaces, up to 2048 characters"))
        }
        guard let components = URLComponents(string: text), let url = components.url, components.scheme?.lowercased() == "https" else {
            return .failure(TelegramBotMiniAppRefusal("a Mini App must be served over https"))
        }
        guard components.user == nil, components.password == nil else {
            return .failure(TelegramBotMiniAppRefusal("the address can't carry a user name or password"))
        }
        guard let rawHost = components.host, !rawHost.isEmpty, components.port == nil || components.port == 443 else {
            return .failure(TelegramBotMiniAppRefusal("the address needs a host name on the standard https port"))
        }
        let host = rawHost.lowercased()
        guard host.range(of: "^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$", options: .regularExpression) != nil, host.range(of: "^[0-9.]+$", options: .regularExpression) == nil else {
            return .failure(TelegramBotMiniAppRefusal("the address needs a public host name"))
        }
        if host == serverlessDomain || host.hasSuffix("." + serverlessDomain) {
            guard let app = host.range(of: "^app[0-9]{1,20}\\.tgcloud\\.ai$", options: .regularExpression).map({ String(host[$0].prefix { $0 != "." }) }) else {
                return .failure(TelegramBotMiniAppRefusal("that is not a Telegram Serverless app address; those look like https://app<digits>.tgcloud.ai/"))
            }
            return .success(.serverless(url, app: app))
        }
        return .success(.other(url, host: host))
    }

    public static func buttonText(_ raw: String?) -> Result<String, TelegramBotMiniAppRefusal> {
        let text = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            return .success(defaultButtonText)
        }
        guard text.count <= buttonTextLimit, !text.contains(where: { $0.isNewline }) else {
            return .failure(TelegramBotMiniAppRefusal("text is one line of up to 32 characters"))
        }
        return .success(text)
    }

    public static func isServerless(host: String?) -> Bool {
        guard let host = host?.lowercased() else {
            return false
        }
        return host == serverlessAPIHost || host == serverlessDomain || host.hasSuffix("." + serverlessDomain)
    }

    public static func conflictNote(_ info: TelegramBotWebhookInfo) -> String {
        guard let host = info.host else {
            return "updates stopped arriving: Telegram says another program is reading this bot with getUpdates (a second Dictator, or another app with the same token)"
        }
        if isServerless(host: host) {
            return "updates stopped arriving: Telegram Serverless now receives this bot's updates (a webhook at \(host), \(info.pending) waiting), as it does after every Mini App deploy, so Dictator's bot gets none; Dictator takes them back on its own only once the owner confirmed Serverless (the agent's confirm_serverless_ready), otherwise the agent's restore_bot_polling asks you first"
        }
        return "updates stopped arriving: a webhook is set to \(host) (\(info.pending) waiting), so Dictator's bot gets none; turn it off (the agent's restore_bot_polling asks you first) or give that program its own bot"
    }

    public static func reclaimNote(_ info: TelegramBotWebhookInfo) -> String {
        return "Telegram Serverless took this bot's webhook (a Mini App deploy) at \(info.host ?? "?"); the owner allowed Dictator to take it back, so it was removed and updates come by polling again; \(info.pending) waiting updates were kept, updates delivered to Serverless meanwhile are lost"
    }

    public static func deliveryJSON(_ info: TelegramBotWebhookInfo) -> [String: Any] {
        var json: [String: Any] = ["updates": info.host == nil ? "polling" : "webhook", "pending_updates": info.pending]
        if let host = info.host {
            json["webhook_host"] = host
            json["webhook_is_serverless"] = isServerless(host: host)
        }
        return json
    }
}

extension TelegramBotAPI {
    public func setChatMenuButton(chat: Int64, webApp: (text: String, url: URL)?) -> Result<Void, TelegramBotAPIError> {
        let button: [String: Any]
        if let webApp {
            button = ["type": "web_app", "text": webApp.text, "web_app": ["url": webApp.url.absoluteString]]
        } else {
            button = ["type": "default"]
        }
        return transport.call(token: token, method: "setChatMenuButton", parameters: ["chat_id": chat, "menu_button": button], timeout: 20).map { _ in () }
    }

    public func chatMenuButton(chat: Int64) -> Result<TelegramBotMenuButton, TelegramBotAPIError> {
        return transport.call(token: token, method: "getChatMenuButton", parameters: ["chat_id": chat], timeout: 20).flatMap { result in
            guard let button = TelegramBotMenuButton(json: result) else {
                return .failure(.malformed)
            }
            return .success(button)
        }
    }

    public func deleteWebhook() -> Result<Void, TelegramBotAPIError> {
        return transport.call(token: token, method: "deleteWebhook", parameters: ["drop_pending_updates": false], timeout: 20).map { _ in () }
    }
}
