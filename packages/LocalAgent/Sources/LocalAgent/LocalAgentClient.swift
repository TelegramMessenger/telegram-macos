import Foundation
import Localization

public enum LocalAgentError: Error, Equatable {
    case unavailable
    case transport(String)
    case agent(String)
    case stopped

    public var text: String {
        switch self {
        case .stopped:
            return L.localAgent.clientStopped
        case .unavailable:
            return L.localAgent.clientLocalAgentIsNotRunningOpenDictatorOn
        case let .transport(message):
            return L.localAgent.clientCouldNotReachTheLocalAgent(message)
        case let .agent(message):
            return L.localAgent.clientLocalAgentFailed(message)
        }
    }
}

extension LocalAgentError {
    public var isPasscodeLocked: Bool {
        return self == .agent(LocalAgentActionError.passcodeLocked.text)
    }
}

public struct LocalAgentActionRequest {
    public let id: String
    public let action: String
    public let params: [String: Any]
    public let permissions: LocalAgentPermissions?
}

public struct LocalAgentGroupResult: Equatable {
    public let answered: [Int]
    public let silent: [Int]
    public let stopped: Bool

    public init(answered: [Int], silent: [Int], stopped: Bool = false) {
        self.answered = answered
        self.silent = silent
        self.stopped = stopped
    }
}

public enum LocalAgentGroupEvent: Equatable {
    case transcript(String)
    case start(agent: Int, round: Int?, summary: Bool)
    case delta(agent: Int, text: String)
    case progress(agent: Int, [String: Any])
    case reply(agent: Int, text: String, round: Int?, summary: Bool)
    case silent(agent: Int, round: Int?, summary: Bool)
    case error(agent: Int?, text: String)
    case stopped(agent: Int?)
    case round(Int)
    case done(LocalAgentGroupResult)

    public init?(_ object: [String: Any]) {
        let round = (object["round"] as? NSNumber)?.intValue
        let summary = object["summary"] as? Bool ?? false
        if object["done"] as? Bool == true {
            self = .done(LocalAgentGroupResult(answered: (object["answered"] as? [NSNumber])?.map(\.intValue) ?? [], silent: (object["silent"] as? [NSNumber])?.map(\.intValue) ?? [], stopped: object["stopped"] as? Bool ?? false))
            return
        }
        guard let agent = (object["agent"] as? NSNumber)?.intValue else {
            if let transcript = object["transcript"] as? String {
                self = .transcript(transcript)
            } else if let error = object["error"] as? String {
                self = .error(agent: nil, text: error)
            } else if object["stopped"] as? Bool == true {
                self = .stopped(agent: nil)
            } else if let round {
                self = .round(round)
            } else {
                return nil
            }
            return
        }
        if let delta = object["delta"] as? String {
            self = .delta(agent: agent, text: delta)
        } else if let progress = object["progress"] as? [String: Any] {
            self = .progress(agent: agent, progress)
        } else if let reply = object["reply"] as? String {
            self = .reply(agent: agent, text: reply, round: round, summary: summary)
        } else if object["silent"] as? Bool == true {
            self = .silent(agent: agent, round: round, summary: summary)
        } else if object["start"] as? Bool == true {
            self = .start(agent: agent, round: round, summary: summary)
        } else if let error = object["error"] as? String {
            self = .error(agent: agent, text: error)
        } else if object["stopped"] as? Bool == true {
            self = .stopped(agent: agent)
        } else {
            return nil
        }
    }

    var isFinal: Bool {
        switch self {
        case .done, .error(agent: nil, _), .stopped(agent: nil):
            return true
        default:
            return false
        }
    }

    public static func == (lhs: LocalAgentGroupEvent, rhs: LocalAgentGroupEvent) -> Bool {
        switch (lhs, rhs) {
        case let (.transcript(a), .transcript(b)):
            return a == b
        case let (.start(a, x, p), .start(b, y, q)):
            return a == b && x == y && p == q
        case let (.delta(a, x), .delta(b, y)):
            return a == b && x == y
        case let (.progress(a, x), .progress(b, y)):
            return a == b && NSDictionary(dictionary: x).isEqual(to: y)
        case let (.reply(a, x, m, p), .reply(b, y, n, q)):
            return a == b && x == y && m == n && p == q
        case let (.silent(a, x, p), .silent(b, y, q)):
            return a == b && x == y && p == q
        case let (.error(a, x), .error(b, y)):
            return a == b && x == y
        case let (.stopped(a), .stopped(b)):
            return a == b
        case let (.round(a), .round(b)):
            return a == b
        case let (.done(a), .done(b)):
            return a == b
        default:
            return false
        }
    }
}

public struct LocalAgentClient {
    public static let appGroup = "6N38VWS5BX.ru.keepcoder.Telegram"
    public static let groupTurnEndedEarly = L.localAgent.clientTheGroupTurnEndedBeforeEveryAgentFinished
    public static let sandboxedSocketName = "agent-harness.sock"
    public static var serverRequirement: String?

    public let socketPath: String
    public let requirement: String?
    public var turnSink: LocalAgentTurnSink?

    public static var isSandboxed: Bool {
        ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil
    }

    public static var harnessHomeOverride: String? {
        #if DEBUG
        if let home = ProcessInfo.processInfo.environment["AGENT_HARNESS_HOME"], !home.isEmpty {
            return home
        }
        #endif
        return nil
    }

    public static var socketCandidates: [String] {
        if let home = harnessHomeOverride {
            return [(home as NSString).appendingPathComponent("agent.sock")]
        }
        let shared = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?.appendingPathComponent(sandboxedSocketName).path
        if isSandboxed {
            return shared.map { [$0] } ?? []
        }
        let home = getpwuid(getuid()).flatMap { String(validatingUTF8: $0.pointee.pw_dir) } ?? NSHomeDirectory()
        let support = (home as NSString).appendingPathComponent("Library/Application Support/AgentHarness/agent.sock")
        return [support] + (shared.map { [$0] } ?? [])
    }

    public static var defaultSocketPath: String {
        let candidates = socketCandidates
        return candidates.first(where: isSocket) ?? candidates.first ?? ""
    }

    static func isSocket(_ path: String) -> Bool {
        var info = stat()
        return stat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFSOCK
    }

    public init(socketPath: String = LocalAgentClient.defaultSocketPath, requirement: String? = LocalAgentClient.serverRequirement) {
        self.socketPath = socketPath
        self.requirement = requirement
    }

    public var isAvailable: Bool {
        LocalAgentClient.isSocket(socketPath)
    }

    static func peer(of fd: Int32, satisfies requirement: String) -> Bool {
        return LocalAgentPeerTrust.shared.peer(of: fd, satisfies: requirement)
    }

    public func send(chat: Int64, text: String) -> Result<String, LocalAgentError> {
        switch request(method: "POST", path: "/v1/message", json: ["chat": String(chat), "text": text]) {
        case let .success((status, object)):
            if status == 200, let reply = object["reply"] as? String {
                return .success(reply)
            }
            return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
        case let .failure(error):
            return .failure(error)
        }
    }

    public func send(chat: Int64, voice: Data, text: String = "") -> Result<(reply: String, transcript: String?), LocalAgentError> {
        switch request(method: "POST", path: "/v1/message", json: ["chat": String(chat), "text": text, "audio": LocalAgentPayload(data: voice), "languages": LocalAgentLanguages.candidates()]) {
        case let .success((status, object)):
            if status == 200, let reply = object["reply"] as? String {
                return .success((reply, object["transcript"] as? String))
            }
            return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
        case let .failure(error):
            return .failure(error)
        }
    }

    public func stream(chat: Int64, text: String, voice: Data? = nil, files: [LocalAgentUpload] = [], onTranscript: @escaping (String) -> Void = { _ in }, onProgress: @escaping ([String: Any]) -> Void = { _ in }, onDelta: @escaping (String) -> Void) -> Result<String, LocalAgentError> {
        return stream(chatKey: String(chat), text: text, voice: voice, files: files, onTranscript: onTranscript, onProgress: onProgress, onDelta: onDelta)
    }

    public func stream(chatKey: String, text: String, own: String? = nil, voice: Data? = nil, files: [LocalAgentUpload] = [], agent: Int? = nil, history: [(role: String, text: String)] = [], title: String? = nil, plan: Bool = false, onTranscript: @escaping (String) -> Void = { _ in }, onProgress: @escaping ([String: Any]) -> Void = { _ in }, onDelta: @escaping (String) -> Void) -> Result<String, LocalAgentError> {
        var json: [String: Any] = ["chat": chatKey, "text": text, "stream": true]
        if let own {
            json["own"] = own
        }
        if plan {
            json["plan"] = true
        }
        if AIAssistantConversation.isTemporary(chatKey: chatKey) {
            json["temporary"] = true
        } else if let title, !title.isEmpty {
            json["title"] = title
        }
        if !history.isEmpty {
            json["history"] = history.map { ["role": $0.role, "text": $0.text] }
        }
        if let voice {
            json["audio"] = LocalAgentPayload(data: voice)
            json["languages"] = LocalAgentLanguages.candidates()
        }
        if let agent {
            json["agent"] = agent
        }
        if !files.isEmpty {
            json["files"] = files.map { ["name": $0.name, "mime_type": $0.mimeType, "data": LocalAgentPayload(data: $0.data)] }
        }
        if let turnSink {
            json["client_turn"] = turnSink.clientTurn
        }
        let stream = LocalAgentTurnStream(sink: turnSink, onTranscript: onTranscript, onProgress: onProgress, onDelta: onDelta)
        let first = request(method: "POST", path: "/v1/message", json: json) { chunk in
            stream.feed(chunk)
        }
        return follow(first, stream: stream, onTranscript: onTranscript)
    }

    public func streamGroup(chatKey: String, group: Int, text: String, own: String? = nil, history: [AIAssistantGroupTurn] = [], to: [Int] = [], replyTo: Int? = nil, files: [LocalAgentUpload] = [], voice: Data? = nil, title: String? = nil, onEvent: @escaping (LocalAgentGroupEvent) -> Void) -> Result<LocalAgentGroupResult, LocalAgentError> {
        var json: [String: Any] = ["chat": chatKey, "group": group, "text": text]
        if let own {
            json["own"] = own
        }
        if !history.isEmpty {
            json["history"] = history.map(\.json)
        }
        if !to.isEmpty {
            json["to"] = to
        }
        if let replyTo {
            json["reply_to"] = replyTo
        }
        if let title, !title.isEmpty {
            json["title"] = title
        }
        if let voice {
            json["audio"] = LocalAgentPayload(data: voice)
            json["languages"] = LocalAgentLanguages.candidates()
        }
        if !files.isEmpty {
            json["files"] = files.map { ["name": $0.name, "mime_type": $0.mimeType, "data": LocalAgentPayload(data: $0.data)] }
        }
        let lines = LocalAgentLineReader()
        var final: [String: Any]?
        let result = request(method: "POST", path: "/v1/groups/message", json: json) { chunk in
            lines.feed(chunk) { object in
                guard let event = LocalAgentGroupEvent(object) else {
                    return
                }
                if event.isFinal {
                    final = object
                } else {
                    onEvent(event)
                }
            }
        }
        switch result {
        case let .success((status, object)):
            let event = final ?? object
            if status == 200, case let .done(done)? = LocalAgentGroupEvent(event) {
                return done.stopped ? .failure(.stopped) : .success(done)
            }
            if event["stopped"] as? Bool == true {
                return .failure(.stopped)
            }
            if status == 200, event["error"] == nil {
                return .failure(.agent(LocalAgentClient.groupTurnEndedEarly))
            }
            if status != 200, let transcript = event["transcript"] as? String {
                onEvent(.transcript(transcript))
            }
            return .failure(.agent(event["error"] as? String ?? "HTTP \(status)"))
        case let .failure(error):
            return .failure(error)
        }
    }

    public func cancelGroup(chatKey: String, group: Int, agent: Int? = nil) -> Result<Int, LocalAgentError> {
        var json: [String: Any] = ["chat": chatKey, "group": group]
        if let agent {
            json["agent"] = agent
        }
        return request(method: "POST", path: "/v1/groups/cancel", json: json, timeout: 10).flatMap { status, object in
            guard status == 200 else {
                return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
            }
            return .success((object["stopped"] as? NSNumber)?.intValue ?? 0)
        }
    }

    public func resetGroup(chatKey: String, group: Int) -> Result<Void, LocalAgentError> {
        return command("/v1/groups/reset", ["chat": chatKey, "group": group])
    }

    public func compactGroup(chatKey: String, group: Int, history: [AIAssistantGroupTurn]) -> Result<String, LocalAgentError> {
        return request(method: "POST", path: "/v1/groups/compact", json: ["chat": chatKey, "group": group, "history": history.map(\.json)], timeout: 600).flatMap { status, object in
            guard status == 200, let summary = object["summary"] as? String else {
                return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
            }
            return .success(summary)
        }
    }

    public func groups() -> Result<[LocalAgentGroup], LocalAgentError> {
        return request(method: "GET", path: "/v1/groups", json: nil, timeout: 10).flatMap { status, object in
            guard status == 200, let list = object["groups"] as? [[String: Any]] else {
                return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
            }
            return .success(list.compactMap(LocalAgentGroup.init))
        }
    }

    public func saveGroup(id: Int? = nil, name: String? = nil, members: [Int]? = nil, discuss: Bool? = nil, summary: Bool? = nil, avatar: LocalAgentAvatar? = nil) -> Result<LocalAgentGroup, LocalAgentError> {
        var json: [String: Any] = [:]
        if let id {
            json["id"] = id
        }
        if let name {
            json["name"] = name
        }
        if let members {
            json["members"] = members
        }
        if let discuss {
            json["discuss"] = discuss
        }
        if let summary {
            json["summary"] = summary
        }
        if let avatar {
            json["avatar"] = avatar.json
        }
        return request(method: "POST", path: "/v1/groups", json: json, timeout: 10).flatMap { status, object in
            guard status == 200, let group = (object["group"] as? [String: Any]).flatMap(LocalAgentGroup.init) else {
                return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
            }
            return .success(group)
        }
    }

    public func removeGroup(id: Int) -> Result<Void, LocalAgentError> {
        return command("/v1/groups/remove", ["id": id])
    }

    public func remoteConfirm(id: String, kind: String, title: String, text: String, action: String) -> Result<String, LocalAgentError> {
        let json: [String: Any] = ["id": id, "kind": kind, "title": title, "text": text, "action": action]
        return request(method: "POST", path: "/v1/confirm", json: json, timeout: 185).flatMap { status, object in
            guard status == 200 else {
                return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
            }
            return .success(object["answer"] as? String ?? "none")
        }
    }

    public func remoteConfirm(id: String, kind: String, title: String, text: String, action: String, lifetime: TimeInterval, resume: Bool) -> Result<String, LocalAgentError> {
        let json: [String: Any] = ["id": id, "kind": kind, "title": title, "text": text, "action": action, "lifetime": Int(max(0, lifetime)), "resume": resume]
        return request(method: "POST", path: "/v1/confirm", json: json, timeout: 185).flatMap { status, object in
            guard status == 200 else {
                return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
            }
            return .success(object["answer"] as? String ?? "none")
        }
    }

    public func resolveRemoteConfirm(id: String, outcome: LocalAgentPendingConfirmation.Outcome) -> Result<Bool, LocalAgentError> {
        return request(method: "POST", path: "/v1/confirm/resolve", json: ["id": id, "approved": outcome == .approved, "outcome": outcome.rawValue], timeout: 10).flatMap { status, object in
            guard status == 200 else {
                return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
            }
            return .success(object["ok"] as? Bool ?? false)
        }
    }

    public func cancel(chatKey: String, agent: Int? = nil) -> Result<Bool, LocalAgentError> {
        var json: [String: Any] = ["chat": chatKey]
        if let agent {
            json["agent"] = agent
        }
        return request(method: "POST", path: "/v1/cancel", json: json, timeout: 10).flatMap { status, object in
            guard status == 200 else {
                return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
            }
            return .success(object["stopped"] as? Bool ?? false)
        }
    }

    public func status(timeout: Int = 5) -> Result<LocalAgentStatus, LocalAgentError> {
        return request(method: "GET", path: "/v1/status", json: nil, timeout: timeout).flatMap { status, object in
            guard status == 200 else {
                return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
            }
            return .success(LocalAgentStatus(object))
        }
    }

    public func telegramBot(timeout: Int = 3) -> LocalAgentTelegramBotFetch {
        switch request(method: "GET", path: "/v1/telegram-bot", json: nil, timeout: timeout) {
        case let .success((status, object)):
            return LocalAgentTelegramBotFetch(status: status, object: object)
        case .failure(.unavailable):
            return .bot(nil)
        case .failure:
            return .failed
        }
    }

    public func providers() -> Result<[LocalAgentProvider], LocalAgentError> {
        return request(method: "GET", path: "/v1/providers", json: nil, timeout: 10).flatMap { status, object in
            guard status == 200, let list = object["providers"] as? [[String: Any]] else {
                return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
            }
            return .success(list.compactMap(LocalAgentProvider.init))
        }
    }

    public func permissions() -> Result<LocalAgentPermissions, LocalAgentError> {
        return request(method: "GET", path: "/v1/permissions", json: nil, timeout: 5).flatMap { status, object in
            guard status == 200, let policy = object["permissions"] else {
                return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
            }
            return .success(LocalAgentPermissions.decode(policy))
        }
    }

    public func modelInfo() -> Result<LocalAgentModelInfo, LocalAgentError> {
        return request(method: "GET", path: "/v1/model", json: nil, timeout: 10).flatMap { status, object in
            guard status == 200, let info = LocalAgentModelInfo(object) else {
                return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
            }
            return .success(info)
        }
    }

    public func models() -> Result<[String], LocalAgentError> {
        return request(method: "GET", path: "/v1/models", json: nil, timeout: 30).flatMap { status, object in
            guard status == 200, let models = object["models"] as? [String] else {
                return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
            }
            return .success(models)
        }
    }

    public func setModel(_ model: String? = nil, effort: String? = nil, provider: String? = nil) -> Result<LocalAgentModelInfo, LocalAgentError> {
        var json: [String: Any] = [:]
        if let model {
            json["model"] = model
        }
        if let effort {
            json["effort"] = effort
        }
        if let provider {
            json["provider"] = provider
        }
        return request(method: "POST", path: "/v1/model", json: json, timeout: 10).flatMap { status, object in
            guard status == 200, let info = LocalAgentModelInfo(object) else {
                return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
            }
            return .success(info)
        }
    }

    public func pair() -> Result<Void, LocalAgentError> {
        return command("/v1/pair", ["accept": true])
    }

    public func declinePairing() -> Result<Void, LocalAgentError> {
        return command("/v1/pair", ["accept": false])
    }

    public func updateCredentials(provider: String, apiKey: String) -> Result<Void, LocalAgentError> {
        return command("/v1/credentials", ["provider": provider, "apiKey": apiKey], timeout: LocalAgentClient.signInTimeout)
    }

    public func disconnect() -> Result<Void, LocalAgentError> {
        return command("/v1/disconnect", [:])
    }

    public func recordUsage(_ events: [[String: Any]], timeout: Int = 10) -> Result<Bool, LocalAgentError> {
        return request(method: "POST", path: "/v1/usage", json: ["events": events], timeout: timeout).flatMap { status, object in
            guard status == 200 else {
                return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
            }
            return .success(object["learnUsage"] as? Bool ?? false)
        }
    }

    public func setMemorySettings(learnUsage: Bool? = nil, deep: Bool? = nil) -> Result<(learnUsage: Bool, deep: Bool), LocalAgentError> {
        var json: [String: Any] = [:]
        if let learnUsage {
            json["learnUsage"] = learnUsage
        }
        if let deep {
            json["deep"] = deep
        }
        return request(method: "POST", path: "/v1/memory/settings", json: json, timeout: 10).flatMap { status, object in
            guard status == 200 else {
                return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
            }
            return .success((learnUsage: object["learnUsage"] as? Bool ?? false, deep: object["deep"] as? Bool ?? false))
        }
    }

    public func offerAppUpdate(appcast xml: String) -> Result<(build: Int, internalUrl: String)?, LocalAgentError> {
        return request(method: "POST", path: "/v1/update/appcast", json: ["xml": xml], timeout: 10).flatMap { status, object in
            guard status == 200 else {
                return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
            }
            guard let wanted = object["wanted"] as? [String: Any], let build = (wanted["build"] as? NSNumber)?.intValue, let internalUrl = wanted["internalUrl"] as? String else {
                return .success(nil)
            }
            return .success((build: build, internalUrl: internalUrl))
        }
    }

    public func handAppUpdate(path: String, build: Int) -> Result<Void, LocalAgentError> {
        return request(method: "POST", path: "/v1/update/archive", json: ["path": path, "build": build], timeout: 10).flatMap { status, object in
            guard status == 202 || status == 200 else {
                return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
            }
            return .success(())
        }
    }

    public func reportAppUpdateProgress(build: Int, current: Int, total: Int) -> Result<Void, LocalAgentError> {
        return command("/v1/update/progress", ["build": build, "current": current, "total": total], timeout: 5)
    }

    public func reportAppUpdateFailure(build: Int, error: String) -> Result<Void, LocalAgentError> {
        return command("/v1/update/failed", ["build": build, "error": error], timeout: 5)
    }

    public func reportAsset(_ progress: [String: Any]) -> Result<Void, LocalAgentError> {
        return command("/v1/assets/progress", progress, timeout: 5)
    }

    public static let signInTimeout = 330

    private func command(_ path: String, _ json: [String: Any], timeout: Int = 60) -> Result<Void, LocalAgentError> {
        return request(method: "POST", path: path, json: json, timeout: timeout).flatMap { status, object in
            guard status == 200 else {
                return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
            }
            return .success(())
        }
    }

    public func widgetRequest(name: String, data: String) -> Result<String?, LocalAgentError> {
        return request(method: "POST", path: "/v1/widget", json: ["name": name, "data": data], timeout: 40).flatMap { status, object in
            guard status == 200 else {
                return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
            }
            return .success(object["result"] as? String)
        }
    }

    public func command(_ text: String, chatKey: String? = nil, agent: Int? = nil) -> Result<String?, LocalAgentError> {
        var json: [String: Any] = ["text": text]
        json["chat"] = chatKey
        json["agent"] = agent
        return request(method: "POST", path: "/v1/command", json: json, timeout: 330).flatMap { status, object in
            guard status == 200 else {
                return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
            }
            return .success(object["handled"] as? Bool == true ? object["reply"] as? String : nil)
        }
    }

    public func loops(chatKey: String) -> Result<[LocalAgentLoop], LocalAgentError> {
        let chat = chatKey.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? chatKey
        return request(method: "GET", path: "/v1/loops?chat=\(chat)", json: nil, timeout: 10).flatMap { status, object in
            if status == 404 {
                return .success([])
            }
            guard status == 200 else {
                return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
            }
            return .success((object["loops"] as? [[String: Any]] ?? []).compactMap(LocalAgentLoop.init))
        }
    }

    public func stopLoop(chatKey: String, id: Int) -> Result<Bool, LocalAgentError> {
        return request(method: "POST", path: "/v1/loops/stop", json: ["chat": chatKey, "id": id], timeout: 10).flatMap { status, object in
            guard status == 200 else {
                return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
            }
            return .success(!((object["stopped"] as? [Int]) ?? []).isEmpty)
        }
    }

    public func commands() -> Result<[(command: String, description: String)], LocalAgentError> {
        return request(method: "GET", path: "/v1/commands", json: nil, timeout: 10).flatMap { status, object in
            guard status == 200, let list = object["commands"] as? [[String: Any]] else {
                return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
            }
            return .success(list.compactMap { item in
                guard let command = item["command"] as? String, !command.isEmpty else {
                    return nil
                }
                return (command, item["description"] as? String ?? "")
            })
        }
    }

    public func compact(chatKey: String, agent: Int? = nil, history: [(role: String, text: String)]) -> Result<String, LocalAgentError> {
        var json: [String: Any] = ["chat": chatKey, "history": history.map { ["role": $0.role, "text": $0.text] }]
        if let agent {
            json["agent"] = agent
        }
        return request(method: "POST", path: "/v1/compact", json: json, timeout: 600).flatMap { status, object in
            guard status == 200, let summary = object["summary"] as? String else {
                return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
            }
            return .success(summary)
        }
    }

    public static let queuedReplyPrefix = "⏳ The agent couldn't take this message"

    public func replayPending() -> Result<Bool, LocalAgentError> {
        return request(method: "POST", path: "/v1/pending/replay", json: [:], timeout: 10).flatMap { status, object in
            guard status == 200 else {
                return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
            }
            return .success(object["ready"] as? Bool ?? false)
        }
    }

    public func reset(chat: Int64) -> Result<Void, LocalAgentError> {
        return reset(chatKey: String(chat))
    }

    public func reset(chatKey: String, agent: Int? = nil) -> Result<Void, LocalAgentError> {
        var json: [String: Any] = ["chat": chatKey]
        if let agent {
            json["agent"] = agent
        }
        return request(method: "POST", path: "/v1/reset", json: json).map { _ in () }
    }

    public func startTask(title: String, prompt: String, chat: String) -> Result<Int, LocalAgentError> {
        return request(method: "POST", path: "/v1/tasks/start", json: ["title": title, "prompt": prompt, "chat": chat], timeout: 10).flatMap { status, object in
            guard status == 200, let id = (object["task"] as? [String: Any])?["id"] as? NSNumber else {
                return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
            }
            return .success(id.intValue)
        }
    }

    public func tasks() -> Result<[LocalAgentTask], LocalAgentError> {
        return request(method: "GET", path: "/v1/tasks", json: nil, timeout: 10).flatMap { status, object in
            guard status == 200, let list = object["tasks"] as? [[String: Any]] else {
                return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
            }
            return .success(list.compactMap(LocalAgentTask.init))
        }
    }

    public func chatTitle(text: String, reply: String? = nil) -> Result<String, LocalAgentError> {
        var json: [String: Any] = ["text": text]
        if let reply {
            json["reply"] = reply
        }
        return request(method: "POST", path: "/v1/title", json: json, timeout: 30).flatMap { status, object in
            guard status == 200, let title = (object["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else {
                return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
            }
            return .success(title)
        }
    }

    @discardableResult
    public func reportDictationDuck(shown: Bool, open: Bool, mouth: CGPoint, screen: CGRect, tint: [Double]? = nil) -> Bool {
        var json: [String: Any] = ["pid": Int(ProcessInfo.processInfo.processIdentifier), "shown": shown, "open": open]
        if shown {
            json["mouth"] = [Double(mouth.x), Double(mouth.y)]
            json["screen"] = [Double(screen.minX), Double(screen.minY), Double(screen.width), Double(screen.height)]
            if let tint {
                json["tint"] = tint
            }
        }
        guard case let .success((status, _)) = request(method: "POST", path: "/v1/dictation/duck", json: json, timeout: 2) else {
            return false
        }
        return status == 200
    }

    public func dictationDuckCues(after: Int, wait: Int) -> Result<(sequence: Int, cues: [[String: Any]]), LocalAgentError> {
        return request(method: "POST", path: "/v1/dictation/duck/cues", json: ["after": after, "wait": wait], timeout: wait + 10).flatMap { status, object in
            guard status == 200, let sequence = object["sequence"] as? Int else {
                return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
            }
            return .success((sequence, object["cues"] as? [[String: Any]] ?? []))
        }
    }

    public func shortcut(description: String, current: String? = nil, actions: [String]) -> Result<AIShortcut, LocalAgentError> {
        var json: [String: Any] = ["description": description, "reference": AIShortcutScript.reference, "actions": actions]
        if let current {
            json["current"] = current
        }
        return request(method: "POST", path: "/v1/shortcut", json: json, timeout: 90).flatMap { status, object in
            guard status == 200, let script = object["script"] as? String, !script.isEmpty else {
                return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
            }
            return .success(AIShortcut(title: object["title"] as? String ?? "", icon: object["icon"] as? String ?? "", script: script))
        }
    }

    public func completeLoomDraft(_ prompt: String, isAuthorized: @escaping () -> Bool) -> Result<String, LocalAgentError> {
        request(method: "POST", path: "/v1/loom/draft", json: ["prompt": prompt], timeout: 100, isAuthorized: isAuthorized).flatMap { status, object in
            guard status == 200, let reply = object["reply"] as? String else {
                let message = status == 404 ? "Update Dictator to use the Loom developer assistant." : (object["error"] as? String ?? "HTTP \(status)")
                return .failure(.agent(message))
            }
            return .success(reply)
        }
    }

    public func compose(_ text: String, onDelta: ((String) -> Void)? = nil) -> Result<String, LocalAgentError> {
        guard let onDelta else {
            return request(method: "POST", path: "/v1/write", json: ["text": text], timeout: 120).flatMap { status, object in
                guard status == 200, let reply = object["reply"] as? String else {
                    return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
                }
                return .success(reply)
            }
        }
        let lines = LocalAgentLineReader()
        var final: [String: Any]?
        let result = request(method: "POST", path: "/v1/write", json: ["text": text, "stream": true], timeout: 120) { chunk in
            lines.feed(chunk) { event in
                if let delta = event["delta"] as? String {
                    onDelta(delta)
                } else {
                    final = event
                }
            }
        }
        return result.flatMap { status, object in
            let event = final ?? object
            guard status == 200, let reply = event["reply"] as? String else {
                return .failure(.agent(event["error"] as? String ?? "HTTP \(status)"))
            }
            return .success(reply)
        }
    }

    public func taskDetail(id: Int) -> Result<LocalAgentTaskDetail, LocalAgentError> {
        return request(method: "POST", path: "/v1/tasks/detail", json: ["id": id], timeout: 10).flatMap { status, object in
            guard status == 200, let task = (object["task"] as? [String: Any]).flatMap(LocalAgentTaskDetail.init) else {
                return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
            }
            return .success(task)
        }
    }

    public func stopTask(id: Int) -> Result<Void, LocalAgentError> {
        return command("/v1/tasks/stop", ["id": id])
    }

    public func clearGoal(chatKey: String) -> Result<Void, LocalAgentError> {
        return command("/v1/goals", ["chat": chatKey, "action": "clear"])
    }

    public func retryTask(id: Int) -> Result<Void, LocalAgentError> {
        return command("/v1/tasks/retry", ["id": id])
    }

    public func removeTask(id: Int) -> Result<Void, LocalAgentError> {
        return command("/v1/tasks/remove", ["id": id])
    }

    public func automations() -> Result<[LocalAgentAutomation], LocalAgentError> {
        return request(method: "GET", path: "/v1/automations", json: nil, timeout: 10).flatMap { status, object in
            guard status == 200, let list = object["automations"] as? [[String: Any]] else {
                return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
            }
            return .success(list.compactMap(LocalAgentAutomation.init))
        }
    }

    public func removeAutomation(id: Int) -> Result<Void, LocalAgentError> {
        return command("/v1/automations/remove", ["id": id])
    }

    public func pauseAutomation(id: Int, paused: Bool) -> Result<Void, LocalAgentError> {
        return command("/v1/automations/pause", ["id": id, "paused": paused])
    }

    public func updateAutomation(id: Int, title: String? = nil, instructions: String? = nil, everyMinutes: Int? = nil, at: Date? = nil, chat: String? = nil) -> Result<LocalAgentAutomation, LocalAgentError> {
        var json: [String: Any] = ["id": id]
        if let title {
            json["title"] = title
        }
        if let instructions {
            json["instructions"] = instructions
        }
        if let everyMinutes {
            json["every_minutes"] = everyMinutes
        }
        if let at {
            json["at"] = ISO8601DateFormatter().string(from: at)
        }
        if let chat {
            json["chat"] = chat
        }
        return request(method: "POST", path: "/v1/automations/update", json: json, timeout: 10).flatMap { status, object in
            guard status == 200, let automation = (object["automation"] as? [String: Any]).flatMap(LocalAgentAutomation.init) else {
                return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
            }
            return .success(automation)
        }
    }

    public func hooks() -> Result<[LocalAgentHook], LocalAgentError> {
        return request(method: "GET", path: "/v1/hooks?all=1", json: nil, timeout: 10).flatMap { status, object in
            guard status == 200, let list = object["hooks"] as? [[String: Any]] else {
                return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
            }
            return .success(list.compactMap(LocalAgentHook.init))
        }
    }

    public func updateHook(id: Int, title: String? = nil, instructions: String? = nil, chats: [Int64]?? = nil) -> Result<LocalAgentHook, LocalAgentError> {
        var json: [String: Any] = ["id": id]
        if let title {
            json["title"] = title
        }
        if let instructions {
            json["instructions"] = instructions
        }
        if let chats {
            if let chats {
                json["chats"] = chats.map { String($0) }
            } else {
                json["chats"] = NSNull()
            }
        }
        return request(method: "POST", path: "/v1/hooks/update", json: json, timeout: 10).flatMap { status, object in
            guard status == 200, let hook = (object["hook"] as? [String: Any]).flatMap(LocalAgentHook.init) else {
                return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
            }
            return .success(hook)
        }
    }

    public func pauseHook(id: Int, paused: Bool) -> Result<Void, LocalAgentError> {
        return command("/v1/hooks/pause", ["id": id, "paused": paused])
    }

    public func removeHook(id: Int) -> Result<Void, LocalAgentError> {
        return command("/v1/hooks/remove", ["id": id])
    }

    public func addAgentToChat(agent: Int, chat: Int64, reportTo: String) -> Result<Bool, LocalAgentError> {
        return request(method: "POST", path: "/v1/hooks/chat-agent", json: ["agent": agent, "chat": String(chat), "report_to": reportTo], timeout: 10).flatMap { status, object in
            guard status == 200 else {
                return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
            }
            return .success(object["added"] as? Bool ?? true)
        }
    }

    public func transcribe(audio: Data, languages: [String] = LocalAgentLanguages.candidates(), gate: LocalAgentPasscodeGate) -> Result<(text: String, language: String?), LocalAgentError> {
        guard !gate.isLocked else {
            return .failure(.agent(LocalAgentActionError.passcodeLocked.text))
        }
        return LocalAgentOperationAccess(gates: [gate]).perform {
            transcribe(audio: audio, languages: languages)
        }
    }

    public func transcribe(audio: Data, languages: [String] = LocalAgentLanguages.candidates()) -> Result<(text: String, language: String?), LocalAgentError> {
        return request(method: "POST", path: "/v1/transcribe", json: ["audio": LocalAgentPayload(data: audio), "languages": languages], timeout: 300).flatMap { status, object in
            guard status == 200, let text = object["text"] as? String else {
                return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
            }
            let language = (object["language"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            return .success((text, language))
        }
    }

    public func appHooks() -> Result<(hooks: [LocalAgentAppHook], version: Int), LocalAgentError> {
        return request(method: "GET", path: "/v1/hooks", json: nil, timeout: 5).flatMap { status, object in
            guard status == 200, let list = object["hooks"] as? [[String: Any]] else {
                return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
            }
            return .success((list.compactMap(LocalAgentAppHook.init), (object["version"] as? NSNumber)?.intValue ?? 0))
        }
    }

    public func setLockdown(_ enabled: Bool) -> Result<Bool, LocalAgentError> {
        return request(method: "POST", path: "/v1/lockdown", json: ["enabled": enabled], timeout: 5).flatMap { status, object in
            guard status == 200 else {
                return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
            }
            return .success(object["lockdown"] as? Bool ?? enabled)
        }
    }

    public func postAppHookEvent(event: LocalAgentAppHook.Event, chat: Int64, kind: String, title: String, messages: [[String: Any]], delivery: String? = nil) -> Result<Int, LocalAgentError> {
        var body: [String: Any] = ["event": event.rawValue, "chat": String(chat), "kind": kind, "title": title, "messages": messages]
        if let delivery {
            body["delivery"] = delivery
        }
        return request(method: "POST", path: "/v1/hooks/event", json: body, timeout: 5).flatMap { status, object in
            guard status == 202 else {
                return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
            }
            return .success((object["matched"] as? NSNumber)?.intValue ?? 0)
        }
    }

    public func runAppHooks(event: LocalAgentAppHook.Event, chat: Int64, text: String) -> Result<LocalAgentAppHookResult, LocalAgentError> {
        return request(method: "POST", path: "/v1/hooks/run", json: ["event": event.rawValue, "chat": String(chat), "text": text], timeout: LocalAgentAppHook.timeout).flatMap { status, object in
            guard status == 200, let result = object["text"] as? String else {
                return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
            }
            return .success(LocalAgentAppHookResult(text: result, changed: object["changed"] as? Bool ?? false, hooks: (object["hooks"] as? [NSNumber])?.map(\.intValue) ?? []))
        }
    }

    public func agents() -> Result<[LocalAgentCustomAgent], LocalAgentError> {
        return request(method: "GET", path: "/v1/agents", json: nil, timeout: 10).flatMap { status, object in
            guard status == 200, let list = object["agents"] as? [[String: Any]] else {
                return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
            }
            return .success(list.compactMap(LocalAgentCustomAgent.init))
        }
    }

    public func agentProfile(id: Int) -> Result<(agent: LocalAgentCustomAgent, routines: [LocalAgentRoutine], groups: [LocalAgentGroup]), LocalAgentError> {
        return request(method: "POST", path: "/v1/agents/profile", json: ["id": id], timeout: 10).flatMap { status, object in
            guard status == 200, let agent = (object["agent"] as? [String: Any]).flatMap(LocalAgentCustomAgent.init) else {
                return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
            }
            return .success((agent, (object["routines"] as? [[String: Any]] ?? []).compactMap(LocalAgentRoutine.init), (object["groups"] as? [[String: Any]] ?? []).compactMap(LocalAgentGroup.init)))
        }
    }

    public func saveAgent(id: Int? = nil, name: String, instructions: String, avatar: LocalAgentAvatar? = nil, speed: String? = nil) -> Result<LocalAgentCustomAgent, LocalAgentError> {
        var json: [String: Any] = ["name": name, "instructions": instructions]
        if let id {
            json["id"] = id
        }
        if let avatar {
            json["avatar"] = avatar.json
        }
        if let speed {
            json["speed"] = speed
        }
        return request(method: "POST", path: "/v1/agents", json: json, timeout: 10).flatMap { status, object in
            guard status == 200, let agent = (object["agent"] as? [String: Any]).flatMap(LocalAgentCustomAgent.init) else {
                return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
            }
            return .success(agent)
        }
    }

    public func removeAgent(id: Int) -> Result<LocalAgentRemovedAgent, LocalAgentError> {
        return request(method: "POST", path: "/v1/agents/remove", json: ["id": id], timeout: 60).flatMap { status, object in
            guard status == 200 else {
                return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
            }
            return .success(LocalAgentRemovedAgent(object["removed"] as? [String: Any]))
        }
    }

    public static let features = ["agent_messages", "chat_links", LocalAgentFileTransfer.feature]

    public func reportTools(_ names: [String]) -> Result<Void, LocalAgentError> {
        return request(method: "POST", path: "/v1/telegram-tools", json: ["tools": names], timeout: 5).flatMap { status, object in
            guard status == 200 else {
                return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
            }
            return .success(())
        }
    }

    static func nextActionPath(wait: Int) -> String {
        return "/v1/actions/next?wait=\(wait)&features=" + features.joined(separator: ",")
    }

    public func nextAction(wait: Int) -> Result<LocalAgentActionRequest?, LocalAgentError> {
        return request(method: "GET", path: LocalAgentClient.nextActionPath(wait: wait), json: nil, timeout: wait + 15).flatMap { status, object in
            if status == 204 {
                return .success(nil)
            }
            guard status == 200, let id = object["id"] as? String, let action = object["action"] as? String else {
                return .failure(.agent(object["error"] as? String ?? "HTTP \(status)"))
            }
            return .success(LocalAgentActionRequest(id: id, action: action, params: object["params"] as? [String: Any] ?? [:], permissions: object["permissions"].map(LocalAgentPermissions.decode)))
        }
    }

    public func completeAction(id: String, result: Result<Any, LocalAgentActionError>, isAuthorized: (() -> Bool)? = nil) -> Result<Void, LocalAgentError> {
        if isAuthorized?() == false {
            return completeAction(id: id, result: .failure(.passcodeLocked))
        }
        let body: [String: Any]
        switch result {
        case let .success(value):
            body = ["id": id, "ok": true, "result": LocalAgentFileTransfer.isValidJSON(value) ? value : String(describing: value)]
        case let .failure(error):
            body = ["id": id, "ok": false, "error": error.text]
        }
        var attempt = 0
        while true {
            var sent = false
            switch transmit(method: "POST", path: "/v1/actions/result", json: body, timeout: LocalAgentClient.resultTimeout, isAuthorized: isAuthorized, onStream: nil, onSent: { sent = true }) {
            case .success:
                return .success(())
            case let .failure(error):
                if case let .agent(text) = error, text == LocalAgentFileTransfer.unreadable, case .success = result {
                    return completeAction(id: id, result: .failure(.failed(text)), isAuthorized: isAuthorized)
                }
                if sent, !LocalAgentClient.isTransportFailure(error) {
                    return .failure(error)
                }
                if isAuthorized?() == false {
                    return completeAction(id: id, result: .failure(.passcodeLocked))
                }
                guard LocalAgentClient.isTransportFailure(error), attempt < LocalAgentClient.resultRetryPauses.count else {
                    return .failure(error)
                }
                Thread.sleep(forTimeInterval: LocalAgentClient.resultRetryPauses[attempt])
                attempt += 1
            }
        }
    }

    static let resultTimeout = 15
    static let resultRetryPauses: [TimeInterval] = [0.1, 0.3]

    static func isTransportFailure(_ error: LocalAgentError) -> Bool {
        switch error {
        case .unavailable, .transport:
            return true
        case .agent, .stopped:
            return false
        }
    }

    func request(method: String, path: String, json: [String: Any]?, timeout seconds: Int = 600, isAuthorized: (() -> Bool)? = nil, onStream: ((Data) -> Void)? = nil) -> Result<(Int, [String: Any]), LocalAgentError> {
        return transmit(method: method, path: path, json: json, timeout: seconds, isAuthorized: isAuthorized, onStream: onStream, onSent: nil)
    }

    func transmit(method: String, path: String, json: [String: Any]?, timeout seconds: Int, isAuthorized: (() -> Bool)?, onStream: ((Data) -> Void)?, onSent: (() -> Void)?) -> Result<(Int, [String: Any]), LocalAgentError> {
        let operationAccess = LocalAgentOperationAccess.current
        var allowed = { (isAuthorized?() ?? true) && (operationAccess?.isValid ?? true) }
        guard allowed() else {
            return .failure(.agent(LocalAgentActionError.passcodeLocked.text))
        }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return .failure(.transport("socket() failed")) }
        defer { close(fd) }
        var noSignal: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(socketPath.utf8)
        guard pathBytes.count < MemoryLayout.size(ofValue: address.sun_path) else {
            return .failure(.transport("socket path is too long"))
        }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: pathBytes)
            raw[pathBytes.count] = 0
        }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard connected == 0 else { return .failure(.unavailable) }
        if let requirement, !LocalAgentClient.peer(of: fd, satisfies: requirement) {
            return .failure(.transport("the agent socket is not served by Dictator"))
        }
        var timeout = timeval(tv_sec: seconds, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        let peer = LocalAgentPeerIdentity(socket: fd)
        let transferFolder = LocalAgentFileTransfer.accepts(peer: peer) ? LocalAgentFileTransfer.folder : nil
        var transferred = LocalAgentFileTransfer.Materialized()
        var responseBytes = 0
        defer {
            for name in transferred.files {
                transferFolder?.remove(name)
            }
            LocalAgentFileTransfer.relieve(after: max(transferred.bytes, responseBytes))
        }

        var body = Data()
        if let json {
            guard let encoded = LocalAgentFileTransfer.encode(json, folder: transferFolder, declaringUnder: path == "/v1/actions/result" ? "result" : nil) else {
                return .failure(LocalAgentFileTransfer.containsPayload(json) ? .agent(LocalAgentFileTransfer.unreadable) : .transport("bad request"))
            }
            transferred = encoded.materialized
            body = encoded.body
        }
        let head = Data("\(method) \(path) HTTP/1.1\r\nHost: agent-harness\r\nConnection: close\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\n\r\n".utf8)
        let send = { (message: Data) -> Bool in
            message.withUnsafeBytes { raw -> Bool in
                var offset = 0
                while offset < raw.count {
                    guard allowed() else {
                        return false
                    }
                    let count = write(fd, raw.baseAddress!.advanced(by: offset), raw.count - offset)
                    if count < 0 && errno == EINTR { continue }
                    if count <= 0 { return false }
                    offset += count
                }
                return true
            }
        }
        let written = send(head) && send(body)
        guard written else {
            return .failure(allowed() ? .transport("write failed") : .agent(LocalAgentActionError.passcodeLocked.text))
        }
        if let onSent {
            onSent()
            allowed = { true }
        }

        var response = Data()
        var streamedHead: Data?
        var buffer = [UInt8](repeating: 0, count: 16384)
        while true {
            guard allowed() else {
                return .failure(.agent(LocalAgentActionError.passcodeLocked.text))
            }
            if operationAccess != nil || isAuthorized != nil {
                let deadline = DispatchTime.now() + .seconds(seconds)
                while allowed() {
                    var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                    let ready = poll(&descriptor, 1, 100)
                    if ready > 0 {
                        break
                    }
                    if ready < 0 && errno != EINTR {
                        return .failure(.transport("read failed"))
                    }
                    if DispatchTime.now() >= deadline {
                        return .failure(.transport("timed out"))
                    }
                }
                guard allowed() else {
                    return .failure(.agent(LocalAgentActionError.passcodeLocked.text))
                }
            }
            let count = read(fd, &buffer, buffer.count)
            guard allowed() else {
                return .failure(.agent(LocalAgentActionError.passcodeLocked.text))
            }
            if count < 0 && errno == EINTR { continue }
            if count < 0 { return .failure(.transport("timed out")) }
            if count == 0 { break }
            if streamedHead != nil {
                onStream?(Data(buffer.prefix(count)))
                continue
            }
            response.append(buffer, count: count)
            if let onStream, let separator = response.range(of: Data("\r\n\r\n".utf8)) {
                let head = response[response.startIndex..<separator.upperBound]
                if String(decoding: head, as: UTF8.self).lowercased().contains("content-type: application/x-ndjson") {
                    streamedHead = Data(head)
                    let rest = response[separator.upperBound...]
                    if !rest.isEmpty {
                        onStream(Data(rest))
                    }
                }
            }
        }
        responseBytes = response.count
        if let streamedHead {
            return LocalAgentClient.parse(streamedHead)
        }
        let parsed = LocalAgentClient.parse(response)
        if path == "/v1/status" || path.hasPrefix("/v1/actions/next"), case let .success((200, object)) = parsed {
            LocalAgentFileTransfer.note(peer: peer, features: object["features"])
        }
        return parsed
    }

    static func parse(_ response: Data) -> Result<(Int, [String: Any]), LocalAgentError> {
        guard let separator = response.range(of: Data("\r\n\r\n".utf8)),
              let head = String(data: response[response.startIndex..<separator.lowerBound], encoding: .utf8) else {
            return .failure(.transport("malformed response"))
        }
        let statusParts = head.split(separator: "\r\n").first?.split(separator: " ") ?? []
        guard statusParts.count >= 2, let status = Int(statusParts[1]) else {
            return .failure(.transport("malformed status line"))
        }
        let body = response[separator.upperBound...]
        let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
        return .success((status, object))
    }
}

final class LocalAgentLineReader {
    private var pending = Data()

    func reset() {
        pending.removeAll()
    }

    func feed(_ data: Data, onEvent: ([String: Any]) -> Void) {
        pending.append(data)
        while let newline = pending.firstIndex(of: 10) {
            let line = pending[pending.startIndex..<newline]
            pending.removeSubrange(pending.startIndex...newline)
            if let event = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] {
                onEvent(event)
            }
        }
    }
}
