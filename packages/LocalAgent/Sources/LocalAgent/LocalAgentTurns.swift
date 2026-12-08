import Foundation

public enum LocalAgentTurnEvent: Equatable {
    case turn(String)
    case queued(Int)
    case started
}

public final class LocalAgentTurnSink {
    public let clientTurn: String
    public let onEvent: (LocalAgentTurnEvent) -> Void

    public init(clientTurn: String = UUID().uuidString.lowercased(), onEvent: @escaping (LocalAgentTurnEvent) -> Void) {
        self.clientTurn = clientTurn
        self.onEvent = onEvent
    }
}

public struct LocalAgentTurnInfo: Equatable {
    public let id: String
    public let clientTurn: String?
    public let state: String
    public let delivered: String?

    public init(id: String, clientTurn: String? = nil, state: String, delivered: String? = nil) {
        self.id = id
        self.clientTurn = clientTurn
        self.state = state
        self.delivered = delivered
    }

    public init?(_ object: [String: Any]) {
        guard let id = object["turn"] as? String, let state = object["state"] as? String else {
            return nil
        }
        self.init(id: id, clientTurn: object["client_turn"] as? String, state: state, delivered: object["delivered"] as? String)
    }
}

public enum LocalAgentTurnRecovery: Equatable {
    case reattach
    case settleDone
    case interrupted

    public static func decide(turn: String?, listed: [LocalAgentTurnInfo]?) -> LocalAgentTurnRecovery {
        guard let turn, let listed else {
            return .interrupted
        }
        if let info = listed.first(where: { $0.id == turn }), info.delivered == "message" {
            return .settleDone
        }
        return .reattach
    }
}

final class LocalAgentTurnStream {
    private let lines = LocalAgentLineReader()
    private(set) var final: [String: Any]?
    private(set) var turn: String?
    private(set) var textBytes = 0
    private(set) var events = 0
    private let sink: LocalAgentTurnSink?
    private let onTranscript: (String) -> Void
    private let onProgress: ([String: Any]) -> Void
    private let onDelta: (String) -> Void

    init(turn: String? = nil, textBytes: Int = 0, sink: LocalAgentTurnSink?, onTranscript: @escaping (String) -> Void, onProgress: @escaping ([String: Any]) -> Void, onDelta: @escaping (String) -> Void) {
        self.turn = turn
        self.textBytes = textBytes
        self.sink = sink
        self.onTranscript = onTranscript
        self.onProgress = onProgress
        self.onDelta = onDelta
    }

    func feed(_ chunk: Data) {
        lines.feed(chunk) { handle($0) }
    }

    func beginAttach() {
        lines.reset()
    }

    var progress: Int {
        return textBytes + events
    }

    func handle(_ event: [String: Any]) {
        if let delta = event["delta"] as? String {
            textBytes += delta.utf8.count
            onDelta(delta)
        } else if let progress = event["progress"] as? [String: Any] {
            events += 1
            onProgress(progress)
        } else if let transcript = event["transcript"] as? String {
            events += 1
            onTranscript(transcript)
        } else if let id = event["turn"] as? String {
            turn = id
            sink?.onEvent(.turn(id))
        } else if event["queued"] as? Bool == true {
            sink?.onEvent(.queued((event["position"] as? NSNumber)?.intValue ?? 1))
        } else if event["started"] as? Bool == true {
            sink?.onEvent(.started)
        } else {
            final = event
        }
    }

    var attachBody: [String: Any]? {
        guard let turn else {
            return nil
        }
        return ["turn": turn, "after_text": textBytes, "after_events": events]
    }
}

extension LocalAgentClient {
    public static let unknownTurn = "unknown turn"
    static let reattachDelays: [TimeInterval] = [0.5, 1.5, 3]

    static func dropped(_ result: Result<(Int, [String: Any]), LocalAgentError>, final: [String: Any]?) -> Bool {
        guard final == nil else {
            return false
        }
        switch result {
        case let .success((status, _)):
            return status == 200
        case .failure(.transport), .failure(.unavailable):
            return true
        case .failure:
            return false
        }
    }

    func follow(_ first: Result<(Int, [String: Any]), LocalAgentError>, stream: LocalAgentTurnStream, onTranscript: (String) -> Void, sleep: (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }) -> Result<String, LocalAgentError> {
        var result = first
        var attempt = 0
        while LocalAgentClient.dropped(result, final: stream.final), let body = stream.attachBody, attempt < LocalAgentClient.reattachDelays.count {
            sleep(LocalAgentClient.reattachDelays[attempt])
            attempt += 1
            stream.beginAttach()
            let before = stream.progress
            result = request(method: "POST", path: "/v1/turns/attach", json: body, timeout: 600) { chunk in
                stream.feed(chunk)
            }
            if case let .success((status, _)) = result, status == 404 {
                break
            }
            if stream.progress > before {
                attempt = 0
            }
        }
        return LocalAgentClient.outcome(result, final: stream.final, onTranscript: onTranscript)
    }

    static func outcome(_ result: Result<(Int, [String: Any]), LocalAgentError>, final: [String: Any]?, onTranscript: (String) -> Void) -> Result<String, LocalAgentError> {
        switch result {
        case let .success((status, object)):
            let event = final ?? object
            if status == 200, let reply = event["reply"] as? String {
                return .success(reply)
            }
            if status == 200, event["delivered"] is String {
                return .success("")
            }
            if event["stopped"] as? Bool == true {
                return .failure(.stopped)
            }
            if status == 404, event["error"] as? String == LocalAgentClient.unknownTurn {
                return .failure(.agent(LocalAgentClient.unknownTurn))
            }
            if status != 200, let transcript = event["transcript"] as? String {
                onTranscript(transcript)
            }
            return .failure(.agent(event["error"] as? String ?? "HTTP \(status)"))
        case let .failure(error):
            return .failure(error)
        }
    }

    public func attach(turn: String, afterText: Int = 0, onTranscript: @escaping (String) -> Void = { _ in }, onProgress: @escaping ([String: Any]) -> Void = { _ in }, onDelta: @escaping (String) -> Void) -> Result<String, LocalAgentError> {
        let stream = LocalAgentTurnStream(turn: turn, textBytes: afterText, sink: turnSink, onTranscript: onTranscript, onProgress: onProgress, onDelta: onDelta)
        let first = request(method: "POST", path: "/v1/turns/attach", json: ["turn": turn, "after_text": afterText], timeout: 600) { chunk in
            stream.feed(chunk)
        }
        return follow(first, stream: stream, onTranscript: onTranscript)
    }

    public func queueTurn(chat: String, after: String, clientTurn: String, text: String, own: String, prefix: String, suffix: String, agent: Int?, history: [(role: String, text: String)], title: String?) -> Result<LocalAgentTurnInfo?, LocalAgentError> {
        var input: [String: Any] = ["chat": chat, "after": after, "client_turn": clientTurn, "stream": true, "text": prefix + text + suffix, "own": own, "prefix": prefix, "suffix": suffix]
        input["agent"] = agent
        input["title"] = title
        input["temporary"] = AIAssistantConversation.isTemporary(chatKey: chat)
        input["history"] = history.map { ["role": $0.role, "text": $0.text] }
        return request(method: "POST", path: "/v1/turns/queue", json: input, timeout: 10).flatMap { status, object in
            switch status {
            case 200:
                guard let turn = LocalAgentTurnInfo(object) else { return .failure(.transport("Missing turn receipt")) }
                return .success(turn)
            case 400, 404, 409, 413:
                return .success(nil)
            default:
                return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
            }
        }
    }

    public enum QueueChange {
        case applied
        case started
        case missing
    }

    public func changeQueuedTurn(chat: String, turn: String, revision: String, text: String?) -> Result<QueueChange, LocalAgentError> {
        var input: [String: Any] = ["chat": chat, "turn": turn, "revision": revision, "remove": text == nil]
        input["text"] = text
        return request(method: "POST", path: "/v1/turns/change", json: input, timeout: 10).flatMap { status, object in
            if status == 404 { return .success(.missing) }
            guard status == 200, let changed = object["changed"] as? Bool else { return .failure(.agent(object["error"] as? String ?? "HTTP \(status)")) }
            return .success(changed ? .applied : .started)
        }
    }

    public func acknowledgeQueuedTurn(chat: String, turn: String) -> Result<Void, LocalAgentError> {
        return request(method: "POST", path: "/v1/turns/ack", json: ["chat": chat, "turn": turn], timeout: 5).map { _ in () }
    }

    public func turns(chat: String) -> Result<[LocalAgentTurnInfo], LocalAgentError> {
        let query = chat.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? chat
        return request(method: "GET", path: "/v1/turns?chat=\(query)", json: nil, timeout: 5).flatMap { status, object in
            if status == 404 { return .success([]) }
            guard status == 200 else {
                return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
            }
            return .success((object["turns"] as? [[String: Any]] ?? []).compactMap(LocalAgentTurnInfo.init))
        }
    }
}
