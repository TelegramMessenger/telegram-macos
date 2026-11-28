import Foundation

public enum ActionBrokerError: Error, Equatable, CustomStringConvertible {
    case appNotConnected
    case appStopped
    case timedOut
    case unconfirmed
    case unknownAction(String)

    public var description: String {
        switch self {
        case .appNotConnected: return "Telegram for macOS is not connected to the harness"
        case .appStopped: return "Telegram for macOS stopped answering while doing this (it quit or crashed); the action may not have finished, so check before trying again"
        case .timedOut: return "Telegram did not answer in time"
        case .unconfirmed: return "Telegram took this but didn't confirm it in time; it is most likely done, so check before trying again"
        case let .unknownAction(action): return "unknown Telegram action \(action)"
        }
    }
}

public enum ActionOutcome: Equatable {
    case success(Data)
    case failure(String)
}

public struct ActionCaller: Equatable {
    public var account: String?
    public var hook: Bool
    public var agent: Int?
    public var agentChat: String?
    public var failure: String?

    public init(account: String? = nil, hook: Bool = false, agent: Int? = nil, agentChat: String? = nil, failure: String? = nil) {
        self.account = account
        self.hook = hook
        self.agent = agent
        self.agentChat = agentChat
        self.failure = failure
    }
}

public struct ActionRequest: Equatable {
    public let id: String
    public let action: String
    public let paramsJSON: Data
    public var transferFiles: [String] = []

    public var json: [String: Any] {
        let params = (try? JSONSerialization.jsonObject(with: paramsJSON)) ?? [:]
        return ["id": id, "action": action, "params": params]
    }
}

public final class ActionBroker {
    static let slow: [String: TimeInterval] = ["create_app_theme": 200, "set_app_appearance": 120]

    public static let actions: [String: TimeInterval] = TelegramPermissions.defaultActions.reduce(into: [:]) { result, item in
        result[item.key] = ["send_file", "download_media"].contains(item.key) ? 300 : ActionBroker.slow[item.key] ?? (item.value == "allow" ? 60 : 180)
    }

    private let condition = NSCondition()
    private var queue: [ActionRequest] = []
    private var results: [String: ActionOutcome] = [:]
    private var pending: Set<String> = []
    private var pendingNames: [String: String] = [:]
    private var takenAt: [String: Date] = [:]
    private var lastPoll: Date?
    private var poller: Int32?
    private var features: Set<String> = []
    private let connectionGrace: TimeInterval
    private let reconnectWait: TimeInterval
    private let laterReconnectWait: TimeInterval
    private let restartWindow: TimeInterval
    private var reconnectDeadline: Date?
    private var generation = 0
    private let timeouts: [String: TimeInterval]
    private let journal: Journal
    public var policy: (() -> [String: Any])?
    public var account: ((String) -> String?)?
    public var caller: ((String) -> ActionCaller)?
    public var transfer: FileTransfer?
    public let sentFiles = SentFiles()
    public static let accountParameter = "_account"
    public static let hookParameter = "_hook"
    public static let agentParameter = "_agent"

    public init(journal: Journal, connectionGrace: TimeInterval = 40, reconnectWait: TimeInterval = 90, laterReconnectWait: TimeInterval = 5, restartWindow: TimeInterval = 300, timeouts: [String: TimeInterval] = ActionBroker.actions) {
        self.journal = journal
        self.connectionGrace = connectionGrace
        self.reconnectWait = reconnectWait
        self.laterReconnectWait = laterReconnectWait
        self.restartWindow = restartWindow
        self.timeouts = timeouts
    }

    private func awaitReconnectLocked(firstConnection: Bool = false) {
        guard !isConnectedLocked, reconnectWait > 0, firstConnection || lastPoll != nil else {
            return
        }
        let now = Date()
        let short = now.addingTimeInterval(min(reconnectWait, laterReconnectWait))
        let until: Date
        if let deadline = reconnectDeadline {
            until = max(deadline, short)
        } else if let lastPoll, now.timeIntervalSince(lastPoll) > connectionGrace + restartWindow {
            reconnectDeadline = now
            until = short
        } else {
            until = now.addingTimeInterval(reconnectWait)
            reconnectDeadline = until
        }
        while !isConnectedLocked, condition.wait(until: until) {}
    }

    public func waitForReconnect() -> Bool {
        condition.lock()
        defer { condition.unlock() }
        awaitReconnectLocked(firstConnection: true)
        return isConnectedLocked
    }

    public var isAppConnected: Bool {
        condition.lock()
        defer { condition.unlock() }
        return isConnectedLocked
    }

    public var appProcess: Int32? {
        condition.lock()
        defer { condition.unlock() }
        return isConnectedLocked ? poller : nil
    }

    public static let refusedReference = "parameters can't name transferred files; pass the file's data"
    public static let agentMessagesFeature = "agent_messages"
    public static let chatLinksFeature = "chat_links"

    public var appLacksChatLinks: Bool {
        condition.lock()
        defer { condition.unlock() }
        return isConnectedLocked && !features.contains(ActionBroker.chatLinksFeature)
    }

    public var appFeatures: Set<String> {
        condition.lock()
        defer { condition.unlock() }
        return isConnectedLocked ? features : []
    }

    public static func features(query: String?) -> Set<String> {
        let value = query.flatMap { URLComponents(string: "?" + $0)?.queryItems?.first(where: { $0.name == "features" })?.value } ?? ""
        return Set(value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && $0.count <= 40 }.prefix(32))
    }

    public func waitForApp(timeout: TimeInterval) -> Bool {
        condition.lock()
        defer { condition.unlock() }
        let until = Date().addingTimeInterval(timeout)
        while !isConnectedLocked, condition.wait(until: until) {}
        return isConnectedLocked
    }

    private var isConnectedLocked: Bool {
        guard let lastPoll else { return false }
        return Date().timeIntervalSince(lastPoll) < connectionGrace
    }

    public static let approveAction = "harness_approve"

    public enum ApprovalAnswer: Equatable {
        case allowed
        case declined
        case unanswered
        case unavailable
    }

    public func approve(title: String, text: String, account: String?) -> ApprovalAnswer {
        guard isAppConnected else {
            return .unavailable
        }
        var params: [String: Any] = ["title": title, "text": text, "_host": true]
        if let account {
            params[ActionBroker.accountParameter] = account
        }
        guard let data = try? JSONSerialization.data(withJSONObject: params) else {
            return .unavailable
        }
        switch send(action: ActionBroker.approveAction, paramsJSON: data, timeout: 185) {
        case let .success(body):
            switch ((try? JSONSerialization.jsonObject(with: body)) as? [String: Any])?["approved"] as? Bool {
            case true?:
                return .allowed
            case false?:
                return .declined
            case nil:
                return .unavailable
            }
        case let .failure(message):
            if message.lowercased().contains("declin") {
                return .declined
            }
            return message == ActionBrokerError.timedOut.description ? .unanswered : .unavailable
        }
    }

    public func call(action: String, paramsJSON: Data, fromAgent: Bool = false, account explicitAccount: String? = nil) -> ActionOutcome {
        guard let timeout = timeouts[action] else {
            return .failure(ActionBrokerError.unknownAction(action).description)
        }
        guard var params = (try? JSONSerialization.jsonObject(with: paramsJSON)) as? [String: Any] else {
            return .failure("parameters must be a json object")
        }
        params.removeValue(forKey: ActionBroker.accountParameter)
        params.removeValue(forKey: ActionBroker.hookParameter)
        params.removeValue(forKey: ActionBroker.agentParameter)
        params.removeValue(forKey: "_host")
        if FileTransfer.containsReference(params) {
            journal.log("actions", "\(action): refused parameters that name a transferred file")
            return .failure(ActionBroker.refusedReference)
        }
        if fromAgent {
            let caller = self.caller?(action) ?? ActionCaller(account: explicitAccount == nil ? account?(action) : nil)
            if let failure = caller.failure {
                journal.log("actions", "\(action): \(failure)")
                return .failure(failure)
            }
            if caller.hook {
                params[ActionBroker.hookParameter] = true
            }
            if explicitAccount == nil, let account = caller.account {
                if EvalChats.contains(account), !EvalChats.allows(action, params: params) {
                    return .failure("Evaluation chats are read-only: \(action) is not allowed here.")
                }
                params[ActionBroker.accountParameter] = account
                if let agent = caller.agent, caller.agentChat == account {
                    params[ActionBroker.agentParameter] = agent
                }
            }
        }
        if let explicitAccount {
            params[ActionBroker.accountParameter] = explicitAccount
        }
        let sent = fromAgent ? ActionBroker.sentFile(action: action, params: params) : nil
        if let file = sent, let earlier = sentFiles.earlier(chat: file.chat, digest: file.digest, target: file.target) {
            journal.log("actions", "\(action): the same file went to \(file.target) \(Int(Date().timeIntervalSince(earlier.at)))s ago; not sending it again")
            return .success((try? JSONSerialization.data(withJSONObject: ["already_sent": true, "note": earlier.note])) ?? Data())
        }
        let transferFiles = offload(&params)
        guard let data = try? JSONSerialization.data(withJSONObject: params) else {
            transferFiles.forEach { transfer?.remove($0) }
            return .failure("parameters must be a json object")
        }
        guard let file = sent else {
            return send(action: action, paramsJSON: data, timeout: timeout, transferFiles: transferFiles)
        }
        let outcome = send(action: action, paramsJSON: data, timeout: timeout, transferFiles: transferFiles)
        if case let .success(body) = outcome {
            sentFiles.note(chat: file.chat, digest: file.digest, target: file.target, text: SentFiles.telegramNote(body))
        }
        return outcome
    }

    static func sentFile(action: String, params: [String: Any]) -> (chat: String, digest: String, target: String)? {
        guard action == "send_file", let chat = params[ActionBroker.accountParameter] as? String, let encoded = params["data"] as? String, let data = Data(base64Encoded: encoded), !data.isEmpty else {
            return nil
        }
        let target = (params["chat"] as? String) ?? (params["chat"] as? NSNumber)?.stringValue ?? ""
        let topic = (params["topic"] as? NSNumber)?.stringValue ?? (params["topic"] as? String) ?? ""
        return (chat, SentFiles.digest(data), target.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() + (topic.isEmpty ? "" : "#" + topic))
    }

    static let quietActions: Set<String> = ["vm_stats"]

    public func pendingAction(id: String) -> String? {
        condition.lock()
        defer { condition.unlock() }
        guard pending.contains(id), results[id] == nil else {
            return nil
        }
        return pendingNames[id]
    }

    public func notify(event: String, params: [String: Any], timeout: TimeInterval = 30) -> ActionOutcome {
        if FileTransfer.containsReference(params) {
            journal.log("actions", "\(event): refused parameters that name a transferred file")
            return .failure(ActionBroker.refusedReference)
        }
        var params = params
        let transferFiles = offload(&params)
        guard let data = try? JSONSerialization.data(withJSONObject: params) else {
            transferFiles.forEach { transfer?.remove($0) }
            return .failure("parameters must be a json object")
        }
        return send(action: event, paramsJSON: data, timeout: timeout, transferFiles: transferFiles)
    }

    public func notifyOnce(event: String, params: [String: Any], timeout: TimeInterval = 30) -> ActionOutcome {
        if FileTransfer.containsReference(params) {
            journal.log("actions", "\(event): refused parameters that name a transferred file")
            return .failure(ActionBroker.refusedReference)
        }
        var params = params
        let transferFiles = offload(&params)
        guard let data = try? JSONSerialization.data(withJSONObject: params) else {
            transferFiles.forEach { transfer?.remove($0) }
            return .failure("parameters must be a json object")
        }
        return send(action: event, paramsJSON: data, timeout: timeout, once: true, transferFiles: transferFiles)
    }

    private func offload(_ params: inout [String: Any]) -> [String] {
        guard let transfer, appFeatures.contains(FileTransfer.feature) else {
            return []
        }
        return transfer.offloadParams(&params)
    }

    private func send(action: String, paramsJSON: Data, timeout: TimeInterval, once: Bool = false, transferFiles: [String] = []) -> ActionOutcome {
        defer {
            if let transfer {
                transferFiles.forEach { transfer.remove($0) }
            }
        }
        let request = ActionRequest(id: UUID().uuidString.lowercased(), action: action, paramsJSON: paramsJSON, transferFiles: transferFiles)
        condition.lock()
        if !isConnectedLocked, lastPoll != nil, reconnectWait > 0 {
            journal.log("actions", "\(action): waiting for Telegram to reconnect")
            awaitReconnectLocked()
        }
        guard isConnectedLocked else {
            condition.unlock()
            journal.log("actions", "\(action): app not connected")
            return .failure(ActionBrokerError.appNotConnected.description)
        }
        queue.append(request)
        pending.insert(request.id)
        pendingNames[request.id] = action
        condition.broadcast()
        if !ActionBroker.quietActions.contains(action) {
            journal.log("actions", "\(action) #\(request.id.prefix(8)) → app")
        }
        let deadline = Date().addingTimeInterval(timeout)
        while results[request.id] == nil {
            let check = Date().addingTimeInterval(max(connectionGrace / 4, 0.05))
            _ = condition.wait(until: Date() >= deadline ? check : min(deadline, check))
            if results[request.id] == nil {
                if Date() >= deadline || !isConnectedLocked {
                    let taken = !queue.contains { $0.id == request.id }
                    let handled = taken && (lastPoll ?? .distantPast) > (takenAt[request.id] ?? .distantFuture)
                    if once, taken, !handled, isConnectedLocked {
                        continue
                    }
                    let timedOut = Date() >= deadline && isConnectedLocked
                    queue.removeAll(where: { $0.id == request.id })
                    pending.remove(request.id)
                    pendingNames.removeValue(forKey: request.id)
                    takenAt.removeValue(forKey: request.id)
                    condition.unlock()
                    if once, handled {
                        journal.log("actions", "\(action) #\(request.id.prefix(8)) taken by Telegram but not confirmed; not sending it again")
                        return .failure(ActionBrokerError.unconfirmed.description)
                    }
                    journal.log("actions", "\(action) #\(request.id.prefix(8)) \(timedOut ? "timed out" : "dropped: Telegram stopped answering")")
                    return .failure((timedOut ? ActionBrokerError.timedOut : ActionBrokerError.appStopped).description)
                }
            }
        }
        let result = results.removeValue(forKey: request.id)!
        pending.remove(request.id)
        pendingNames.removeValue(forKey: request.id)
        takenAt.removeValue(forKey: request.id)
        condition.unlock()
        switch result {
        case .success:
            if !ActionBroker.quietActions.contains(action) {
                journal.log("actions", "\(action) #\(request.id.prefix(8)) ← ok")
            }
        case let .failure(message):
            journal.log("actions", "\(action) #\(request.id.prefix(8)) ← \(message)")
        }
        return result
    }

    public func disconnect(because reason: String) {
        condition.lock()
        defer { condition.unlock() }
        generation += 1
        if lastPoll != nil {
            lastPoll = Date().addingTimeInterval(-connectionGrace)
        }
        reconnectDeadline = nil
        for (id, _) in takenAt where pending.contains(id) && results[id] == nil {
            results[id] = .failure(reason)
        }
        condition.broadcast()
    }

    public func next(wait: TimeInterval, peer: Int32? = nil, features: Set<String> = []) -> ActionRequest? {
        condition.lock()
        defer { condition.unlock() }
        if let peer, peer > 0 {
            poller = peer
        }
        self.features = features
        lastPoll = Date()
        reconnectDeadline = nil
        condition.broadcast()
        let entered = generation
        let deadline = Date().addingTimeInterval(wait)
        while queue.isEmpty || generation != entered {
            if generation != entered {
                return nil
            }
            if !condition.wait(until: deadline) {
                if generation == entered {
                    lastPoll = Date()
                }
                return nil
            }
        }
        lastPoll = Date()
        let request = queue.removeFirst()
        takenAt[request.id] = Date()
        return request
    }

    public func requeue(_ action: ActionRequest) {
        condition.lock()
        defer { condition.unlock() }
        guard pending.contains(action.id), results[action.id] == nil else {
            return
        }
        queue.insert(action, at: 0)
        condition.broadcast()
    }

    public func complete(id: String, result: ActionOutcome) -> Bool {
        condition.lock()
        defer { condition.unlock() }
        guard pending.contains(id), results[id] == nil else {
            return false
        }
        results[id] = result
        condition.broadcast()
        return true
    }
}
