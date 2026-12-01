import Foundation

public enum TelegramBotAPIError: Error, Equatable, CustomStringConvertible {
    case unauthorized
    case conflict(String)
    case rateLimited(retryAfter: TimeInterval)
    case refused(code: Int, description: String)
    case server(Int)
    case network(String)
    case cancelled
    case malformed
    case tooBig

    public var isTransient: Bool {
        switch self {
        case .conflict, .rateLimited, .server, .network, .malformed:
            return true
        case .unauthorized, .refused, .cancelled, .tooBig:
            return false
        }
    }

    public var retryAfter: TimeInterval? {
        if case let .rateLimited(seconds) = self {
            return seconds
        }
        return nil
    }

    public var isRejectedFormatting: Bool {
        if case let .refused(400, description) = self {
            let lower = description.lowercased()
            return lower.contains("entit") || lower.contains("can't parse") || lower.contains("rich message") || lower.contains("markdown")
        }
        return false
    }

    public var isNotModified: Bool {
        if case let .refused(400, description) = self {
            return description.lowercased().contains("message is not modified")
        }
        return false
    }

    public var description: String {
        switch self {
        case .unauthorized:
            return "Telegram refused the token. Check it in @BotFather and paste it again." //TODOLANG
        case .conflict:
            return "Another program is reading this bot's messages (a second Dictator or a webhook). Stop it, or use a separate bot." //TODOLANG
        case let .rateLimited(seconds):
            return "Telegram asked to slow down for \(Int(seconds)) s." //TODOLANG
        case let .refused(code, description):
            return "Telegram refused the request (\(code)): \(TelegramBotRedaction.redact(description))" //TODOLANG
        case let .server(code):
            return "Telegram's servers answered \(code)." //TODOLANG
        case let .network(message):
            return "Can't reach Telegram: \(TelegramBotRedaction.redact(message))" //TODOLANG
        case .cancelled:
            return "Stopped." //TODOLANG
        case .malformed:
            return "Telegram sent an answer Dictator couldn't read." //TODOLANG
        case .tooBig:
            return "The file is bigger than a bot can download or send." //TODOLANG
        }
    }

    public var localizedDescription: String {
        switch self {
        case .unauthorized:
            return CoreL10n.tr("telegramBotAPI.telegram.refused.the.token.check.it.in.botfather") //TODOLANG
        case .conflict:
            return CoreL10n.tr("telegramBotAPI.another.program.is.reading.this.bot.s.messages") //TODOLANG
        case let .rateLimited(seconds):
            return CoreL10n.tr("telegramBotAPI.telegram.asked.to.slow.down.for.s", CoreL10n.argument(Int(seconds))) //TODOLANG
        case let .refused(code, description):
            return CoreL10n.tr("telegramBotAPI.telegram.refused.the.request", CoreL10n.argument(code), CoreL10n.argument(TelegramBotRedaction.redact(description))) //TODOLANG
        case let .server(code):
            return CoreL10n.tr("telegramBotAPI.telegram.s.servers.answered", CoreL10n.argument(code)) //TODOLANG
        case let .network(message):
            return CoreL10n.tr("telegramBotAPI.can.t.reach.telegram", CoreL10n.argument(TelegramBotRedaction.redact(message))) //TODOLANG
        case .cancelled:
            return CoreL10n.tr("harness.TelegramBot.stopped") //TODOLANG
        case .malformed:
            return CoreL10n.tr("telegramBotAPI.telegram.sent.an.answer.dictator.couldn.t.read") //TODOLANG
        case .tooBig:
            return CoreL10n.tr("telegramBotAPI.the.file.is.bigger.than.a.bot.can") //TODOLANG
        }
    }

    static func result(status: Int, body: Data) -> Result<Any, TelegramBotAPIError> {
        if let failure = from(status: status, body: body) {
            return .failure(failure)
        }
        guard let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any], let result = object["result"] else {
            return .failure(.malformed)
        }
        return .success(result)
    }

    static func from(status: Int, body: Data) -> TelegramBotAPIError? {
        let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        if status == 200, object?["ok"] as? Bool == true {
            return nil
        }
        let code = (object?["error_code"] as? NSNumber)?.intValue ?? status
        let description = object?["description"] as? String ?? "HTTP \(status)"
        if code == 413 || (code == 400 && description.lowercased().contains("file is too big")) {
            return .tooBig
        }
        if code == 404, description.lowercased().contains("method not found") {
            return .refused(code: code, description: description)
        }
        switch code {
        case 401, 404:
            return .unauthorized
        case 409:
            return .conflict(description)
        case 429:
            let parameters = object?["parameters"] as? [String: Any]
            return .rateLimited(retryAfter: (parameters?["retry_after"] as? NSNumber)?.doubleValue ?? 5)
        case 500...:
            return .server(code)
        default:
            return object == nil && status == 200 ? .malformed : .refused(code: code, description: description)
        }
    }
}

public protocol TelegramBotTransport: AnyObject {
    func call(token: String, method: String, parameters: [String: Any], timeout: TimeInterval) -> Result<Any, TelegramBotAPIError>
    func upload(token: String, method: String, form: TelegramBotForm, timeout: TimeInterval) -> Result<Any, TelegramBotAPIError>
    func download(token: String, path: String, limit: Int, timeout: TimeInterval) -> Result<Data, TelegramBotAPIError>
    func cancelAll()
}

public final class URLSessionTelegramBotTransport: TelegramBotTransport {
    public static let host = "https://api.telegram.org"
    private let session: URLSession
    private let lock = NSLock()
    private var tasks: [Int: URLSessionTask] = [:]
    private var nextTask = 0

    public init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.waitsForConnectivity = false
        configuration.httpMaximumConnectionsPerHost = 4
        session = URLSession(configuration: configuration)
    }

    public func call(token: String, method: String, parameters: [String: Any], timeout: TimeInterval) -> Result<Any, TelegramBotAPIError> {
        guard TelegramBotToken.isPlausible(token), let url = URL(string: "\(URLSessionTelegramBotTransport.host)/bot\(token)/\(method)") else {
            return .failure(.unauthorized)
        }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        guard let body = try? JSONSerialization.data(withJSONObject: parameters) else {
            return .failure(.malformed)
        }
        request.httpBody = body
        return perform(request).flatMap { TelegramBotAPIError.result(status: $0.status, body: $0.body) }
    }

    public func upload(token: String, method: String, form: TelegramBotForm, timeout: TimeInterval) -> Result<Any, TelegramBotAPIError> {
        guard TelegramBotToken.isPlausible(token), let url = URL(string: "\(URLSessionTelegramBotTransport.host)/bot\(token)/\(method)") else {
            return .failure(.unauthorized)
        }
        let boundary = TelegramBotForm.boundary()
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = form.body(boundary: boundary)
        return perform(request).flatMap { TelegramBotAPIError.result(status: $0.status, body: $0.body) }
    }

    public func download(token: String, path: String, limit: Int, timeout: TimeInterval) -> Result<Data, TelegramBotAPIError> {
        guard TelegramBotToken.isPlausible(token) else {
            return .failure(.unauthorized)
        }
        guard TelegramBotRemoteFile.isSafe(path), let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed), let url = URL(string: "\(URLSessionTelegramBotTransport.host)/file/bot\(token)/\(encoded)") else {
            return .failure(.malformed)
        }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "GET"
        return perform(request).flatMap { response in
            guard response.status == 200 else {
                return .failure(response.status >= 500 ? .server(response.status) : .refused(code: response.status, description: "HTTP \(response.status)"))
            }
            return response.body.count > limit ? .failure(.tooBig) : .success(response.body)
        }
    }

    private func perform(_ request: URLRequest) -> Result<(status: Int, body: Data), TelegramBotAPIError> {
        let done = DispatchSemaphore(value: 0)
        var outcome: Result<(status: Int, body: Data), TelegramBotAPIError> = .failure(.cancelled)
        let task = session.dataTask(with: request) { data, response, error in
            defer { done.signal() }
            if let error = error as NSError? {
                outcome = .failure(error.code == NSURLErrorCancelled ? .cancelled : .network(error.localizedDescription))
                return
            }
            outcome = .success(((response as? HTTPURLResponse)?.statusCode ?? 0, data ?? Data()))
        }
        lock.lock()
        nextTask += 1
        let id = nextTask
        tasks[id] = task
        lock.unlock()
        task.resume()
        done.wait()
        lock.lock()
        tasks.removeValue(forKey: id)
        lock.unlock()
        return outcome
    }

    public func cancelAll() {
        lock.lock()
        let running = Array(tasks.values)
        lock.unlock()
        running.forEach { $0.cancel() }
    }
}

public struct TelegramBotUser: Equatable, Codable {
    public var id: Int64
    public var isBot: Bool
    public var firstName: String
    public var lastName: String?
    public var username: String?
    public var supportsInline: Bool?
    public var supportsGuest: Bool?
    public var canJoinGroups: Bool?

    public init(id: Int64, isBot: Bool = false, firstName: String, lastName: String? = nil, username: String? = nil, supportsInline: Bool? = nil, supportsGuest: Bool? = nil) {
        self.id = id
        self.isBot = isBot
        self.firstName = firstName
        self.lastName = lastName
        self.username = username
        self.supportsInline = supportsInline
        self.supportsGuest = supportsGuest
    }

    init?(json: Any?) {
        guard let object = json as? [String: Any], let id = (object["id"] as? NSNumber)?.int64Value else {
            return nil
        }
        self.id = id
        isBot = object["is_bot"] as? Bool ?? false
        firstName = object["first_name"] as? String ?? ""
        lastName = object["last_name"] as? String
        username = object["username"] as? String
        supportsInline = object["supports_inline_queries"] as? Bool
        supportsGuest = object["supports_guest_queries"] as? Bool
        canJoinGroups = object["can_join_groups"] as? Bool
    }

    public var name: String {
        let full = [firstName, lastName ?? ""].filter { !$0.isEmpty }.joined(separator: " ")
        return full.isEmpty ? (username.map { "@\($0)" } ?? String(id)) : full
    }
}

public struct TelegramBotAPI {
    public static let allowedUpdates = ["message", "callback_query", "inline_query", "chosen_inline_result", "guest_message"]
    public let transport: TelegramBotTransport
    public let token: String

    public init(transport: TelegramBotTransport, token: String) {
        self.transport = transport
        self.token = token
    }

    public func getWebhookInfo(timeout: TimeInterval = 20) -> Result<TelegramBotWebhookInfo, TelegramBotAPIError> {
        return transport.call(token: token, method: "getWebhookInfo", parameters: [:], timeout: timeout).flatMap { result in
            guard let info = TelegramBotWebhookInfo(json: result) else {
                return .failure(.malformed)
            }
            return .success(info)
        }
    }

    public func getMe(timeout: TimeInterval = 20) -> Result<TelegramBotUser, TelegramBotAPIError> {
        return transport.call(token: token, method: "getMe", parameters: [:], timeout: timeout).flatMap { result in
            guard let user = TelegramBotUser(json: result), user.isBot else {
                return .failure(.malformed)
            }
            return .success(user)
        }
    }

    public func getUpdates(offset: Int64?, timeout: Int) -> Result<[[String: Any]], TelegramBotAPIError> {
        var parameters: [String: Any] = ["timeout": timeout, "allowed_updates": TelegramBotAPI.allowedUpdates]
        if let offset {
            parameters["offset"] = offset
        }
        return transport.call(token: token, method: "getUpdates", parameters: parameters, timeout: TimeInterval(timeout) + 15).flatMap { result in
            guard let updates = result as? [[String: Any]] else {
                return .failure(.malformed)
            }
            return .success(updates)
        }
    }

    @discardableResult
    public func sendMessage(chat: Int64, text: String) -> Result<Int64, TelegramBotAPIError> {
        return sendMessage(chat: chat, formatted: TelegramBotFormatted(text))
    }

    @discardableResult
    public func sendMessage(chat: Int64, formatted: TelegramBotFormatted) -> Result<Int64, TelegramBotAPIError> {
        return withPlainFallback(formatted) { content in
            transport.call(token: token, method: "sendMessage", parameters: TelegramBotAPI.parameters(["chat_id": chat, "link_preview_options": ["is_disabled": true]], content), timeout: 20).flatMap(TelegramBotAPI.messageId)
        }
    }

    @discardableResult
    public func sendMessage(chat: Int64, formatted: TelegramBotFormatted, markup: [String: Any], replyTo: Int64? = nil) -> Result<Int64, TelegramBotAPIError> {
        return withPlainFallback(formatted) { content in
            var parameters = TelegramBotAPI.parameters(["chat_id": chat, "link_preview_options": ["is_disabled": true]], content)
            parameters["reply_markup"] = markup
            if let replyTo {
                parameters["reply_parameters"] = ["message_id": replyTo, "allow_sending_without_reply": true]
            }
            return transport.call(token: token, method: "sendMessage", parameters: parameters, timeout: 20).flatMap(TelegramBotAPI.messageId)
        }
    }

    @discardableResult
    public func editMessageText(chat: Int64, message: Int64, formatted: TelegramBotFormatted, markup: [String: Any]) -> Result<Void, TelegramBotAPIError> {
        return withPlainFallback(formatted) { content in
            var parameters = TelegramBotAPI.parameters(["chat_id": chat, "message_id": message, "link_preview_options": ["is_disabled": true]], content)
            parameters["reply_markup"] = markup
            switch transport.call(token: token, method: "editMessageText", parameters: parameters, timeout: 20) {
            case let .failure(error) where !error.isNotModified:
                return .failure(error)
            default:
                return .success(())
            }
        }
    }

    @discardableResult
    public func answerCallbackQuery(_ id: String, text: String?, alert: Bool = false) -> Result<Void, TelegramBotAPIError> {
        var parameters: [String: Any] = ["callback_query_id": id]
        if let text {
            parameters["text"] = text
        }
        if alert {
            parameters["show_alert"] = true
        }
        return transport.call(token: token, method: "answerCallbackQuery", parameters: parameters, timeout: 10).map { _ in () }
    }

    @discardableResult
    public func sendMessageDraft(chat: Int64, draft: Int64, formatted: TelegramBotFormatted) -> Result<Void, TelegramBotAPIError> {
        return transport.call(token: token, method: "sendMessageDraft", parameters: TelegramBotAPI.parameters(["chat_id": chat, "draft_id": draft], formatted), timeout: 10).map { _ in () }
    }

    @discardableResult
    public func sendRichMessageDraft(chat: Int64, draft: Int64, blocks: [[String: Any]]) -> Result<Void, TelegramBotAPIError> {
        return transport.call(token: token, method: "sendRichMessageDraft", parameters: ["chat_id": chat, "draft_id": draft, "rich_message": ["blocks": blocks]], timeout: 10).map { _ in () }
    }

    @discardableResult
    public func sendRichMessage(chat: Int64, markdown: String, previews: Bool = true) -> Result<Int64, TelegramBotAPIError> {
        var parameters: [String: Any] = ["chat_id": chat, "rich_message": ["markdown": markdown]]
        if !previews {
            parameters["link_preview_options"] = ["is_disabled": true]
        }
        return transport.call(token: token, method: "sendRichMessage", parameters: parameters, timeout: 30).flatMap(TelegramBotAPI.messageId)
    }

    static func parameters(_ base: [String: Any], _ content: TelegramBotFormatted) -> [String: Any] {
        var parameters = base
        parameters["text"] = content.text
        if !content.entities.isEmpty {
            parameters["entities"] = content.entities.map(\.json)
        }
        return parameters
    }

    func withPlainFallback<Value>(_ content: TelegramBotFormatted, _ call: (TelegramBotFormatted) -> Result<Value, TelegramBotAPIError>) -> Result<Value, TelegramBotAPIError> {
        let result = call(content)
        if case let .failure(error) = result, error.isRejectedFormatting, !content.entities.isEmpty {
            return call(content.plain)
        }
        return result
    }

    @discardableResult
    public func upload(_ method: String, form: TelegramBotForm) -> Result<Int64, TelegramBotAPIError> {
        return transport.upload(token: token, method: method, form: form, timeout: 300).flatMap(TelegramBotAPI.messageId)
    }

    public func getFile(_ id: String) -> Result<TelegramBotRemoteFile, TelegramBotAPIError> {
        return transport.call(token: token, method: "getFile", parameters: ["file_id": id], timeout: 30).flatMap { result in
            guard let object = result as? [String: Any], let path = object["file_path"] as? String, !path.isEmpty else {
                return .failure(.malformed)
            }
            return .success(TelegramBotRemoteFile(path: path, size: (object["file_size"] as? NSNumber)?.intValue))
        }
    }

    public func download(_ file: TelegramBotRemoteFile, limit: Int) -> Result<Data, TelegramBotAPIError> {
        return transport.download(token: token, path: file.path, limit: limit, timeout: 120)
    }

    static func messageId(_ result: Any) -> Result<Int64, TelegramBotAPIError> {
        guard let id = ((result as? [String: Any])?["message_id"] as? NSNumber)?.int64Value else {
            return .failure(.malformed)
        }
        return .success(id)
    }

    @discardableResult
    public func editMessageText(chat: Int64, message: Int64, text: String) -> Result<Void, TelegramBotAPIError> {
        return editMessageText(chat: chat, message: message, formatted: TelegramBotFormatted(text))
    }

    @discardableResult
    public func editMessageText(chat: Int64, message: Int64, formatted: TelegramBotFormatted) -> Result<Void, TelegramBotAPIError> {
        return withPlainFallback(formatted) { content in
            edit(chat: chat, message: message, content)
        }
    }

    private func edit(chat: Int64, message: Int64, _ content: TelegramBotFormatted) -> Result<Void, TelegramBotAPIError> {
        switch transport.call(token: token, method: "editMessageText", parameters: TelegramBotAPI.parameters(["chat_id": chat, "message_id": message, "link_preview_options": ["is_disabled": true]], content), timeout: 20) {
        case .success:
            return .success(())
        case let .failure(error) where error.isNotModified:
            return .success(())
        case let .failure(error):
            return .failure(error)
        }
    }

    @discardableResult
    public func deleteMessage(chat: Int64, message: Int64) -> Result<Void, TelegramBotAPIError> {
        return transport.call(token: token, method: "deleteMessage", parameters: ["chat_id": chat, "message_id": message], timeout: 20).map { _ in () }
    }

    @discardableResult
    public func sendTyping(chat: Int64) -> Result<Void, TelegramBotAPIError> {
        return transport.call(token: token, method: "sendChatAction", parameters: ["chat_id": chat, "action": "typing"], timeout: 10).map { _ in () }
    }
}

public struct TelegramBotRemoteFile: Equatable {
    public var path: String
    public var size: Int?

    public init(path: String, size: Int?) {
        self.path = path
        self.size = size
    }

    public static func isSafe(_ path: String) -> Bool {
        return !path.isEmpty && path.count <= 256 && !path.hasPrefix("/") && !path.split(separator: "/").contains("..") && path.unicodeScalars.allSatisfy { $0.value > 0x20 && $0.value < 0x7F && $0 != "?" && $0 != "#" && $0 != "\\" }
    }
}

public enum TelegramBotToken {
    public static func normalize(_ raw: String) -> String {
        return raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func isPlausible(_ token: String) -> Bool {
        let parts = token.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, (5 ... 16).contains(parts[0].count), parts[0].allSatisfy(\.isASCII), parts[0].allSatisfy(\.isNumber), (30 ... 64).contains(parts[1].count) else {
            return false
        }
        return parts[1].unicodeScalars.allSatisfy { ("a" ... "z").contains($0) || ("A" ... "Z").contains($0) || ("0" ... "9").contains($0) || $0 == "_" || $0 == "-" }
    }
}

public enum TelegramBotRedaction {
    private static let pattern = try? NSRegularExpression(pattern: "[0-9]{5,16}:[A-Za-z0-9_-]{30,64}")

    public static func redact(_ text: String) -> String {
        guard let pattern else {
            return text
        }
        let range = NSRange(text.startIndex..., in: text)
        return pattern.stringByReplacingMatches(in: text, range: range, withTemplate: "[bot token]")
    }
}

public struct TelegramBotWebhookInfo: Equatable {
    public let host: String?
    public let pending: Int
    public let allowedUpdates: [String]?
    public let lastError: String?

    public init(host: String?, pending: Int, allowedUpdates: [String]?, lastError: String?) {
        self.host = host
        self.pending = pending
        self.allowedUpdates = allowedUpdates
        self.lastError = lastError
    }

    init?(json: Any) {
        guard let object = json as? [String: Any], let url = object["url"] as? String else {
            return nil
        }
        self.host = url.isEmpty ? nil : (URL(string: url)?.host ?? "an unreadable address")
        self.pending = (object["pending_update_count"] as? NSNumber)?.intValue ?? 0
        self.allowedUpdates = object["allowed_updates"] as? [String]
        self.lastError = object["last_error_message"] as? String
    }

    public func summary(wanted: [String]) -> String {
        var parts: [String] = []
        if let host {
            parts.append("a webhook is set to \(host), so polling gets no updates")
        } else {
            parts.append("no webhook, updates come by polling")
        }
        parts.append("\(pending) waiting")
        if let allowedUpdates {
            let missing = wanted.filter { !allowedUpdates.contains($0) }
            parts.append(missing.isEmpty ? "Telegram sends every update type Dictator asks for" : "Telegram doesn't send \(missing.joined(separator: ", ")) yet")
        }
        if let lastError, !lastError.isEmpty {
            parts.append("last delivery error: \(lastError)")
        }
        return parts.joined(separator: "; ")
    }
}
