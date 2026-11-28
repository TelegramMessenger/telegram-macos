import Foundation

public struct PhoneCallRequest: Equatable {
    public var to: String
    public var task: String
    public var firstSentence: String
    public var language: String?
    public var voice: String?
    public var maxMinutes: Int
    public var from: String?

    public init(to: String, task: String, firstSentence: String, language: String? = nil, voice: String? = nil, maxMinutes: Int, from: String? = nil) {
        self.to = to
        self.task = task
        self.firstSentence = firstSentence
        self.language = language
        self.voice = voice
        self.maxMinutes = maxMinutes
        self.from = from
    }
}

public struct PhoneCallLine: Equatable {
    public let speaker: String
    public let text: String
}

public struct PhoneCallState: Equatable {
    public var id: String
    public var status: String
    public var completed: Bool
    public var minutes: Double?
    public var lines: [PhoneCallLine]
    public var transcript: String
    public var summary: String?
    public var price: Double?
    public var answeredBy: String?
    public var error: String?

    public init(id: String, status: String, completed: Bool, minutes: Double? = nil, lines: [PhoneCallLine] = [], transcript: String = "", summary: String? = nil, price: Double? = nil, answeredBy: String? = nil, error: String? = nil) {
        self.id = id
        self.status = status
        self.completed = completed
        self.minutes = minutes
        self.lines = lines
        self.transcript = transcript
        self.summary = summary
        self.price = price
        self.answeredBy = answeredBy
        self.error = error
    }

    public static let finalStatuses: Set<String> = ["completed", "failed", "busy", "no-answer", "canceled", "cancelled", "ended", "error"]

    public var isFinal: Bool {
        return completed || PhoneCallState.finalStatuses.contains(status.lowercased())
    }
}

public protocol PhoneCallProvider {
    var id: String { get }
    var title: String { get }
    var keyPage: String { get }
    var numbersPage: String { get }
    var priceNote: String { get }
    func validate(key: String) -> Result<String, HarnessFailure>
    func start(_ request: PhoneCallRequest, key: String) -> Result<String, HarnessFailure>
    func state(id: String, key: String) -> Result<PhoneCallState, HarnessFailure>
    func stop(id: String, key: String) -> Result<Void, HarnessFailure>
}

public struct BlandProvider: PhoneCallProvider {
    public typealias Fetch = (URLRequest) -> (status: Int, body: Data)?

    public let id = "bland"
    public let title = "Bland AI"
    public let keyPage = "https://app.bland.ai/dashboard/settings"
    public let numbersPage = "https://app.bland.ai/dashboard/phone-numbers"
    public var priceNote: String { CoreL10n.tr("phone.price") } //TODOLANG

    static let base = "https://api.bland.ai/v1"

    private let fetch: Fetch

    public init(fetch: Fetch? = nil) {
        self.fetch = fetch ?? LLMKeyValidator.urlSessionFetch
    }

    func request(_ method: String, _ path: String, key: String, body: [String: Any]? = nil) -> URLRequest? {
        guard let url = URL(string: BlandProvider.base + path) else {
            return nil
        }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = method
        request.setValue(key, forHTTPHeaderField: "authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        }
        return request
    }

    static func startBody(_ request: PhoneCallRequest) -> [String: Any] {
        var body: [String: Any] = [
            "phone_number": request.to,
            "task": request.task,
            "first_sentence": request.firstSentence,
            "max_duration": request.maxMinutes,
            "wait_for_greeting": true,
            "record": false
        ]
        if let language = request.language, !language.isEmpty {
            body["language"] = language
        }
        if let voice = request.voice, !voice.isEmpty {
            body["voice"] = voice
        }
        if let from = request.from, !from.isEmpty {
            body["from"] = from
        }
        return body
    }

    private func send(_ request: URLRequest?) -> Result<[String: Any], HarnessFailure> {
        guard let request else {
            return .failure(HarnessFailure("bad Bland request"))
        }
        guard let response = fetch(request) else {
            return .failure(HarnessFailure(CoreL10n.message("phone.unreachable"))) //TODOLANG
        }
        let object = (try? JSONSerialization.jsonObject(with: response.body)) as? [String: Any] ?? [:]
        guard response.status == 200 || response.status == 201 else {
            if response.status == 401 || response.status == 403 {
                return .failure(HarnessFailure(CoreL10n.message("phone.keyRejected"))) //TODOLANG
            }
            return .failure(HarnessFailure(CoreL10n.message("phone.response", response.status, BlandProvider.errorText(object)))) //TODOLANG
        }
        if (object["status"] as? String)?.lowercased() == "error" {
            return .failure(HarnessFailure("Bland AI: \(BlandProvider.errorText(object))"))
        }
        return .success(object)
    }

    static func errorText(_ object: [String: Any]) -> String {
        if let message = object["message"] as? String, !message.isEmpty {
            return message
        }
        if let errors = object["errors"] as? [Any], !errors.isEmpty {
            return errors.map { item -> String in
                if let text = item as? String {
                    return text
                }
                if let item = item as? [String: Any] {
                    return item["message"] as? String ?? item["error"] as? String ?? "\(item)"
                }
                return "\(item)"
            }.joined(separator: "; ")
        }
        return "unknown error"
    }

    public func validate(key: String) -> Result<String, HarnessFailure> {
        return send(request("GET", "/me", key: key)).map { object in
            let balance = ((object["billing"] as? [String: Any])?["current_balance"] as? NSNumber)?.doubleValue
            return balance.map { CoreL10n.tr("phone.balance", $0) } ?? CoreL10n.tr("phone.active") //TODOLANG
        }
    }

    public func start(_ call: PhoneCallRequest, key: String) -> Result<String, HarnessFailure> {
        return send(request("POST", "/calls", key: key, body: BlandProvider.startBody(call))).flatMap { object in
            guard let id = object["call_id"] as? String, !id.isEmpty else {
                return .failure(HarnessFailure("Bland AI didn't return a call id: \(BlandProvider.errorText(object))"))
            }
            return .success(id)
        }
    }

    public func state(id: String, key: String) -> Result<PhoneCallState, HarnessFailure> {
        guard let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            return .failure(HarnessFailure("bad call id"))
        }
        return send(request("GET", "/calls/" + encoded, key: key)).map { BlandProvider.parseState($0, id: id) }
    }

    static func parseState(_ object: [String: Any], id: String) -> PhoneCallState {
        let lines = (object["transcripts"] as? [[String: Any]] ?? []).compactMap { item -> PhoneCallLine? in
            guard let text = (item["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
                return nil
            }
            let user = item["user"] as? String ?? ""
            guard user != "agent-action" && user != "robot" else {
                return nil
            }
            return PhoneCallLine(speaker: user == "assistant" ? CoreL10n.tr("phone.speaker.ai") : CoreL10n.tr("phone.speaker.other"), text: text) //TODOLANG
        }
        let transcript = (object["concatenated_transcript"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return PhoneCallState(
            id: object["call_id"] as? String ?? id,
            status: (object["status"] as? String) ?? (object["queue_status"] as? String) ?? "unknown",
            completed: object["completed"] as? Bool ?? false,
            minutes: (object["call_length"] as? NSNumber)?.doubleValue,
            lines: lines,
            transcript: transcript.isEmpty ? lines.map { "\($0.speaker): \($0.text)" }.joined(separator: "\n") : transcript,
            summary: (object["summary"] as? String).flatMap { $0.isEmpty ? nil : $0 },
            price: (object["price"] as? NSNumber)?.doubleValue,
            answeredBy: object["answered_by"] as? String,
            error: (object["error_message"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        )
    }

    public func stop(id: String, key: String) -> Result<Void, HarnessFailure> {
        guard let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            return .failure(HarnessFailure("bad call id"))
        }
        return send(request("POST", "/calls/\(encoded)/stop", key: key)).map { _ in () }
    }
}
