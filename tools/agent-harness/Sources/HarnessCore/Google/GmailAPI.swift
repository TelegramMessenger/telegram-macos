import Foundation

public enum GmailMIME {
    public struct Message: Equatable {
        public var from: String?
        public var to: [String]
        public var cc: [String] = []
        public var bcc: [String] = []
        public var subject: String
        public var body: String
        public var inReplyTo: String?
        public var references: String?

        public init(from: String? = nil, to: [String], cc: [String] = [], bcc: [String] = [], subject: String, body: String, inReplyTo: String? = nil, references: String? = nil) {
            self.from = from
            self.to = to
            self.cc = cc
            self.bcc = bcc
            self.subject = subject
            self.body = body
            self.inReplyTo = inReplyTo
            self.references = references
        }
    }

    public static func encodedWord(_ text: String) -> String {
        let clean = text.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ")
        guard clean.unicodeScalars.contains(where: { !$0.isASCII }) else {
            return clean
        }
        return "=?UTF-8?B?" + Data(clean.utf8).base64EncodedString() + "?="
    }

    static func header(_ value: String) -> String {
        return value.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ")
    }

    public static func build(_ message: Message) -> String {
        var lines: [String] = []
        if let from = message.from, !from.isEmpty {
            lines.append("From: " + header(from))
        }
        if !message.to.isEmpty {
            lines.append("To: " + header(message.to.joined(separator: ", ")))
        }
        if !message.cc.isEmpty {
            lines.append("Cc: " + header(message.cc.joined(separator: ", ")))
        }
        if !message.bcc.isEmpty {
            lines.append("Bcc: " + header(message.bcc.joined(separator: ", ")))
        }
        lines.append("Subject: " + encodedWord(message.subject))
        if let inReplyTo = message.inReplyTo, !inReplyTo.isEmpty {
            lines.append("In-Reply-To: " + header(inReplyTo))
            lines.append("References: " + header([message.references, inReplyTo].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")))
        }
        lines.append("MIME-Version: 1.0")
        lines.append("Content-Type: text/plain; charset=UTF-8")
        lines.append("Content-Transfer-Encoding: base64")
        let encoded = Data(message.body.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: "\r\n").utf8).base64EncodedString()
        var wrapped: [String] = []
        var index = encoded.startIndex
        while index < encoded.endIndex {
            let end = encoded.index(index, offsetBy: 76, limitedBy: encoded.endIndex) ?? encoded.endIndex
            wrapped.append(String(encoded[index..<end]))
            index = end
        }
        return lines.joined(separator: "\r\n") + "\r\n\r\n" + wrapped.joined(separator: "\r\n") + "\r\n"
    }

    public static func raw(_ message: Message) -> String {
        return ChatGPTAccount.base64URL(Data(build(message).utf8))
    }

    public static func replySubject(_ subject: String) -> String {
        return subject.lowercased().hasPrefix("re:") ? subject : "Re: " + subject
    }
}

public final class GmailAPI {
    public typealias Fetch = (URLRequest) -> (status: Int, body: Data)?

    public static let base = "https://gmail.googleapis.com/gmail/v1/users/me"
    public static let scopes = [
        "https://www.googleapis.com/auth/gmail.readonly",
        "https://www.googleapis.com/auth/gmail.send",
        "https://www.googleapis.com/auth/gmail.compose",
        "https://www.googleapis.com/auth/gmail.modify"
    ]

    private let token: () -> Result<String, HarnessFailure>
    private let expire: () -> Void
    private let fetch: Fetch

    public init(token: @escaping () -> Result<String, HarnessFailure>, expire: @escaping () -> Void = {}, fetch: Fetch? = nil) {
        self.token = token
        self.expire = expire
        self.fetch = fetch ?? LLMKeyValidator.urlSessionFetch
    }

    public convenience init(account: GoogleAccount, fetch: Fetch? = nil) {
        self.init(token: { account.accessToken() }, expire: { account.expireAccessToken() }, fetch: fetch)
    }

    func call(_ method: String, _ path: String, query: [URLQueryItem] = [], json: [String: Any]? = nil) -> Result<[String: Any], HarnessFailure> {
        var components = URLComponents(string: GmailAPI.base + path)!
        if !query.isEmpty {
            components.queryItems = query
        }
        for attempt in 0 ..< 2 {
            let access: String
            switch token() {
            case let .failure(error):
                return .failure(error)
            case let .success(value):
                access = value
            }
            var request = URLRequest(url: components.url!, timeoutInterval: 30)
            request.httpMethod = method
            request.setValue("Bearer " + access, forHTTPHeaderField: "Authorization")
            if let json {
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = try? JSONSerialization.data(withJSONObject: json)
            }
            guard let response = fetch(request) else {
                return .failure(HarnessFailure(CoreL10n.message("google.couldn.t.reach.gmail.check.the.internet.connection"))) //TODOLANG
            }
            if response.status == 401, attempt == 0 {
                expire()
                continue
            }
            let object = (try? JSONSerialization.jsonObject(with: response.body)) as? [String: Any] ?? [:]
            guard (200 ..< 300).contains(response.status) else {
                let message = (object["error"] as? [String: Any])?["message"] as? String ?? "HTTP \(response.status)"
                return .failure(HarnessFailure(CoreL10n.message("google.gmail.answered", message))) //TODOLANG
            }
            return .success(object)
        }
        return .failure(HarnessFailure(CoreL10n.message("google.gmail.didn.t.accept.the.sign.in.sign.in"))) //TODOLANG
    }

    static func headers(_ payload: [String: Any]?) -> [String: String] {
        var result: [String: String] = [:]
        for item in payload?["headers"] as? [[String: Any]] ?? [] {
            if let name = item["name"] as? String, let value = item["value"] as? String, result[name.lowercased()] == nil {
                result[name.lowercased()] = value
            }
        }
        return result
    }

    static func decode(_ data: String?) -> String {
        guard let data, let bytes = ChatGPTAccount.base64URLDecode(data) else {
            return ""
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    static func plainText(html: String) -> String {
        var text = html
        for pattern in ["(?is)<(script|style)[^>]*>.*?</\\1>", "(?i)<br\\s*/?>", "(?i)</(p|div|tr|li|h[1-6])>"] {
            text = text.replacingOccurrences(of: pattern, with: pattern.contains("script") ? "" : "\n", options: .regularExpression)
        }
        text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        for (entity, value) in ["&nbsp;": " ", "&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'"] {
            text = text.replacingOccurrences(of: entity, with: value)
        }
        text = text.replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: "\\n\\s*\\n\\s*\\n+", with: "\n\n", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func content(_ payload: [String: Any]?) -> (text: String, attachments: [[String: Any]]) {
        var plain: String?
        var html: String?
        var attachments: [[String: Any]] = []
        func walk(_ part: [String: Any]) {
            let type = (part["mimeType"] as? String ?? "").lowercased()
            let body = part["body"] as? [String: Any]
            if let name = part["filename"] as? String, !name.isEmpty {
                attachments.append(["name": name, "size": (body?["size"] as? NSNumber)?.intValue ?? 0, "type": type])
            } else if type == "text/plain", plain == nil {
                plain = decode(body?["data"] as? String)
            } else if type == "text/html", html == nil {
                html = decode(body?["data"] as? String)
            }
            for child in part["parts"] as? [[String: Any]] ?? [] {
                walk(child)
            }
        }
        if let payload {
            walk(payload)
        }
        let text = plain.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 } ?? html.map(plainText(html:)) ?? ""
        return (text, attachments)
    }

    static func summary(_ message: [String: Any]) -> [String: Any] {
        let headers = headers(message["payload"] as? [String: Any])
        var item: [String: Any] = ["id": message["id"] as? String ?? "", "thread_id": message["threadId"] as? String ?? ""]
        item["from"] = headers["from"] ?? ""
        item["to"] = headers["to"] ?? ""
        item["subject"] = headers["subject"] ?? ""
        item["date"] = headers["date"] ?? ""
        item["snippet"] = message["snippet"] as? String ?? ""
        let labels = message["labelIds"] as? [String] ?? []
        item["unread"] = labels.contains("UNREAD")
        return item
    }

    public static let textLimit = 20_000

    public func search(query: String, limit: Int) -> Result<[[String: Any]], HarnessFailure> {
        let count = min(max(limit, 1), 25)
        var items = [URLQueryItem(name: "maxResults", value: String(count))]
        if !query.isEmpty {
            items.append(URLQueryItem(name: "q", value: query))
        }
        return call("GET", "/messages", query: items).flatMap { object in
            let ids = (object["messages"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
            let fields = [URLQueryItem(name: "format", value: "metadata")] + ["From", "To", "Subject", "Date"].map { URLQueryItem(name: "metadataHeaders", value: $0) }
            return GmailAPI.inOrder(ids, atOnce: GmailAPI.fetchesAtOnce) { id in
                self.call("GET", "/messages/\(id)", query: fields)
            }.map { $0.map(GmailAPI.summary) }
        }
    }

    static let fetchesAtOnce = 6

    static func inOrder<Input, Output>(_ inputs: [Input], atOnce: Int, _ body: @escaping (Input) -> Result<Output, HarnessFailure>) -> Result<[Output], HarnessFailure> {
        let lock = NSLock()
        var results = [Result<Output, HarnessFailure>?](repeating: nil, count: inputs.count)
        var next = 0
        var failed = false
        func work() {
            while true {
                lock.lock()
                let index = next
                next += 1
                let stop = failed || index >= inputs.count
                lock.unlock()
                if stop {
                    return
                }
                let result = body(inputs[index])
                lock.lock()
                results[index] = result
                if case .failure = result {
                    failed = true
                }
                lock.unlock()
            }
        }
        let helpers = min(atOnce, inputs.count) - 1
        let finished = DispatchGroup()
        for _ in 0 ..< max(helpers, 0) {
            finished.enter()
            Thread.detachNewThread {
                work()
                finished.leave()
            }
        }
        work()
        finished.wait()
        var outputs: [Output] = []
        for result in results {
            switch result {
            case let .success(output)?:
                outputs.append(output)
            case let .failure(error)?:
                return .failure(error)
            case nil:
                continue
            }
        }
        return .success(outputs)
    }

    public func read(id: String, thread: Bool) -> Result<[String: Any], HarnessFailure> {
        if thread {
            return call("GET", "/threads/\(id)", query: [URLQueryItem(name: "format", value: "full")]).map { object in
                let messages = (object["messages"] as? [[String: Any]] ?? []).map(GmailAPI.full)
                return ["thread_id": id, "messages": messages]
            }
        }
        return call("GET", "/messages/\(id)", query: [URLQueryItem(name: "format", value: "full")]).map(GmailAPI.full)
    }

    static func full(_ message: [String: Any]) -> [String: Any] {
        var item = summary(message)
        let content = content(message["payload"] as? [String: Any])
        item["body"] = content.text.count > textLimit ? String(content.text.prefix(textLimit)) + "\n…" : content.text
        item["attachments"] = content.attachments
        let headers = headers(message["payload"] as? [String: Any])
        item["cc"] = headers["cc"] ?? ""
        return item
    }

    public struct ReplyContext: Equatable {
        public let threadId: String
        public let messageId: String
        public let references: String?
        public let subject: String
        public let replyTo: String
    }

    public func replyContext(to id: String) -> Result<ReplyContext, HarnessFailure> {
        return call("GET", "/messages/\(id)", query: [URLQueryItem(name: "format", value: "metadata")] + ["Message-ID", "References", "Subject", "From", "Reply-To"].map { URLQueryItem(name: "metadataHeaders", value: $0) }).map { object in
            let headers = GmailAPI.headers(object["payload"] as? [String: Any])
            return ReplyContext(threadId: object["threadId"] as? String ?? "", messageId: headers["message-id"] ?? "", references: headers["references"], subject: headers["subject"] ?? "", replyTo: headers["reply-to"] ?? headers["from"] ?? "")
        }
    }

    public func saveDraft(_ message: GmailMIME.Message, threadId: String?, draftId: String?) -> Result<[String: Any], HarnessFailure> {
        var inner: [String: Any] = ["raw": GmailMIME.raw(message)]
        if let threadId, !threadId.isEmpty {
            inner["threadId"] = threadId
        }
        let body: [String: Any] = ["message": inner]
        let result = draftId.map { call("PUT", "/drafts/\($0)", json: body) } ?? call("POST", "/drafts", json: body)
        return result.map { object in
            ["draft_id": object["id"] as? String ?? "", "message_id": (object["message"] as? [String: Any])?["id"] as? String ?? ""]
        }
    }

    public func send(_ message: GmailMIME.Message, threadId: String?) -> Result<[String: Any], HarnessFailure> {
        var body: [String: Any] = ["raw": GmailMIME.raw(message)]
        if let threadId, !threadId.isEmpty {
            body["threadId"] = threadId
        }
        return call("POST", "/messages/send", json: body).map { object in
            ["sent": true, "id": object["id"] as? String ?? "", "thread_id": object["threadId"] as? String ?? ""]
        }
    }

    public func modify(id: String, add: [String], remove: [String]) -> Result<[String: Any], HarnessFailure> {
        return call("POST", "/messages/\(id)/modify", json: ["addLabelIds": add, "removeLabelIds": remove]).map { object in
            ["id": id, "labels": object["labelIds"] as? [String] ?? []]
        }
    }

    public func trash(id: String) -> Result<[String: Any], HarnessFailure> {
        return call("POST", "/messages/\(id)/trash").map { _ in ["id": id, "trashed": true] }
    }

    public func labels() -> Result<[[String: String]], HarnessFailure> {
        return call("GET", "/labels").map { object in
            (object["labels"] as? [[String: Any]] ?? []).compactMap { label in
                guard let id = label["id"] as? String, let name = label["name"] as? String else { return nil }
                return ["id": id, "name": name]
            }
        }
    }
}
