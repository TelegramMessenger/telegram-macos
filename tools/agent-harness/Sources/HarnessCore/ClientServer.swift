import Foundation

extension ClientServer {
    static let interruptedReply = CoreL10n.tr("clientServer.the.agent.couldn.t.take.this.message.just") //TODOLANG
    static let updatingReply = CoreL10n.tr("clientServer.updating.the.agent") //TODOLANG

    static func modelWaitReply(_ health: LocalModelHealth) -> String {
        return CoreL10n.tr("clientServer.the.agent.couldn.t.take.this.message.it", CoreL10n.argument(health.message ?? "the model isn't ready."), CoreL10n.argument(LocalModelHealth.name(health.provider))) //TODOLANG
    }
}

public struct ClientHooks {
    public var link: () -> AgentLink?
    public var status: () -> [String: Any]
    public var pair: ([String: Any]) -> (Int, [String: Any])
    public var credentials: ([String: Any]) -> (Int, [String: Any])
    public var disconnect: () -> (Int, [String: Any])
    public var transcribe: (Data, [String]) -> Result<HarnessTranscript, HarnessFailure>
    public var widgetRequest: (String, String) -> Result<String?, HarnessFailure> = { _, _ in .failure(HarnessFailure("widgets are not available")) }
    public var pending: PendingRequests?
    public var confirmDesk: TelegramBotConfirmDesk?
    public var telegramBot: () -> [String: Any]? = { nil }
    public var postReply: (_ chat: String, _ text: String) -> Void = { _, _ in }
    public var replayPending: (_ delay: TimeInterval) -> Void = { _ in }
    public var installPlugin: (String) -> Result<Void, HarnessFailure> = { _ in .failure(HarnessFailure("plugins are not available")) }
    public var modelInfo: () -> [String: Any] = { [:] }
    public var localModel: () -> LocalModelHealth? = { nil }
    public var updating: () -> Bool = { false }
    public var models: () -> Result<[String], HarnessFailure> = { .failure(HarnessFailure("models are not available")) }
    public var setModel: (String?, String?, String?) -> Result<(model: String, effort: String), HarnessFailure> = { _, _, _ in .failure(HarnessFailure("models are not available")) }
    public var callTool: (String, String, [String: Any]) -> [String: Any]? = { _, _, _ in nil }
    public var vm: () -> [String: Any] = { [:] }
    public var changeVM: (Int?, Int?, Bool?) -> Result<String, HarnessFailure> = { _, _, _ in .failure(HarnessFailure("VM settings are not available")) }
    public var restart: () -> Result<String, HarnessFailure> = { .failure(HarnessFailure("the agent can't be restarted from here")) }
    public var chatGPT: (String, String?) -> String = { _, _ in "ChatGPT sign-in is not available here." }
    public var complete: (String, String) -> Result<String, HarnessFailure> = { _, _ in .failure(HarnessFailure("the model is not available")) }
    public var compose: (String, String, ((String) -> Void)?) -> Result<String, HarnessFailure> = { _, _, _ in .failure(HarnessFailure("the model is not available")) }
    public var small: ((String, String, String, String, (String) -> String?) -> Result<String, HarnessFailure>)?
    public var transform: (_ system: String, _ user: String, _ maxTokens: Int, _ timeout: Int) -> Result<String, HarnessFailure> = { _, _, _, _ in .failure(HarnessFailure("the model is not available")) }
    public var onDeviceTransform: ((_ system: String, _ user: String) -> Result<String, HarnessFailure>)?
    public var lane: (String, CustomAgent?) -> AgentLane? = { _, agent in agent?.lane }
    public var telegramFastPath: () -> Bool = { false }
    public var telegramRouterAvailable: () -> Bool = { true }
    public var telegramRoute: ((_ system: String, _ user: String, _ text: String, _ model: String?, _ accept: (String) -> Bool) -> (raw: String?, model: String))?
    public var noteTitle: (_ chat: String, _ title: String) -> Void = { _, _ in }
    public var messageArriving: () -> Void = {}
    public var lockdown: () -> Bool = { false }
    public var setLockdown: (Bool) -> Result<Bool, HarnessFailure> = { _ in .failure(HarnessFailure("Lockdown Mode can't be changed in this mode")) }
    public var permissionFiles: () -> PermissionFiles? = { nil }
    public var confirm: (MacConfirmation) -> Bool = { _ in false }

    public init(
        link: @escaping () -> AgentLink?,
        status: @escaping () -> [String: Any] = { [:] },
        pair: @escaping ([String: Any]) -> (Int, [String: Any]) = { _ in (404, ["error": "pairing is not available"]) },
        credentials: @escaping ([String: Any]) -> (Int, [String: Any]) = { _ in (404, ["error": "credentials are not available"]) },
        disconnect: @escaping () -> (Int, [String: Any]) = { (404, ["error": "not available"]) },
        transcribe: @escaping (Data, [String]) -> Result<HarnessTranscript, HarnessFailure> = { _, _ in .failure(HarnessFailure("Voice messages need the Whisper plugin.")) }
    ) {
        self.link = link
        self.status = status
        self.pair = pair
        self.credentials = credentials
        self.disconnect = disconnect
        self.transcribe = transcribe
    }
}

public final class ClientServer {
    private let socketURL: URL
    let hooks: ClientHooks
    let journal: Journal
    private let broker: ActionBroker?
    let uploads: UploadStore?
    let tasks: BackgroundTasks?
    let automations: Automations?
    let agents: CustomAgents?
    let integrations: Integrations?
    let memory: UserMemory?
    let deepMemory: DeepMemory?
    let appUsage: UsageLog?
    let groups: AgentGroups?
    public var appHooks: AppHooks?
    public var loops: ChatLoops?
    public var toolLearning: ToolLearning?
    public var goals: ChatGoals?
    public var updates: AppUpdates?
    public let liveTurns = LiveTurns()
    public var dictation: DictationRouteHook?
    public var setup: SetupRouteHook?
    public var transfer: FileTransfer?
    public var peerRefusal: (_ fd: Int32, _ method: String, _ path: String) -> String? = { fd, method, path in
        ClientPeer.refusal(fd: fd, method: method, path: path)
    }
    public var diagnostics: (() -> Result<URL, HarnessFailure>)?
    public var modelProbe: ((_ system: String, _ user: String, _ model: String?, _ repeats: Int) -> [String: Any])?
    public var idleProbe: ((_ system: String, _ user: String, _ idle: TimeInterval, _ pings: Bool) -> [String: Any])?
    let groupTurns = GroupTurns()
    let chatNames: TelegramChatNames?
    private let routingLock = NSLock()
    private var routing: [String: DispatchGroup] = [:]
    private var listenFd: Int32 = -1
    let queue = DispatchQueue(label: "agent-harness.client", attributes: .concurrent)

    public init(socketURL: URL, hooks: ClientHooks, journal: Journal, broker: ActionBroker? = nil, uploads: UploadStore? = nil, tasks: BackgroundTasks? = nil, automations: Automations? = nil, agents: CustomAgents? = nil, integrations: Integrations? = nil, memory: UserMemory? = nil, deepMemory: DeepMemory? = nil, appUsage: UsageLog? = nil, groups: AgentGroups? = nil) {
        self.socketURL = socketURL
        self.groups = groups
        self.memory = memory
        self.deepMemory = deepMemory
        self.appUsage = appUsage
        self.automations = automations
        self.agents = agents
        self.integrations = integrations
        self.uploads = uploads
        self.tasks = tasks
        self.hooks = hooks
        self.broker = broker
        self.journal = journal
        self.chatNames = broker.map { broker in
            TelegramChatNames(journal: journal, connected: { broker.isAppConnected }) { action, params, account in
                guard let data = try? JSONSerialization.data(withJSONObject: params) else {
                    return .failure("parameters must be a json object")
                }
                return broker.call(action: action, paramsJSON: data, account: account)
            }
        }
    }

    public convenience init(socketURL: URL, link: AgentLink, model: String, journal: Journal, broker: ActionBroker? = nil) {
        self.init(socketURL: socketURL, hooks: ClientHooks(link: { link }, status: { ["model": model] }), journal: journal, broker: broker)
    }

    public func start() throws {
        let path = socketURL.path
        unlink(path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw HarnessError.virtualMachine("socket() failed: \(errno)") }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard path.utf8.count < capacity else {
            close(fd)
            throw HarnessError.invalidArgument("socket path is too long: \(path)")
        }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: path.utf8)
            raw[path.utf8.count] = 0
        }
        let previousMask = umask(0o177)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        umask(previousMask)
        guard bound == 0, listen(fd, 16) == 0 else {
            close(fd)
            throw HarnessError.virtualMachine("cannot listen on \(path): \(String(cString: strerror(errno)))")
        }
        chmod(path, 0o600)
        listenFd = fd
        Thread.detachNewThread { [weak self] in
            self?.acceptLoop(fd)
        }
        journal.log("client", "listening on \(path)")
    }

    public func stop() {
        if listenFd >= 0 {
            close(listenFd)
            listenFd = -1
        }
        unlink(socketURL.path)
    }

    static let requestWait = 30
    static let replyWait = 120

    static func limitWaits(_ fd: Int32) {
        var receive = timeval(tv_sec: ClientServer.requestWait, tv_usec: 0)
        var send = timeval(tv_sec: ClientServer.replyWait, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &receive, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &send, socklen_t(MemoryLayout<timeval>.size))
    }

    static func acceptKeepsListening(_ code: Int32) -> Bool {
        return [EINTR, ECONNABORTED, EMFILE, ENFILE, ENOBUFS, ENOMEM, EAGAIN, EPROTO].contains(code)
    }

    private func acceptLoop(_ fd: Int32) {
        while true {
            let client = accept(fd, nil, nil)
            if client < 0 {
                let code = errno
                if ClientServer.acceptKeepsListening(code) {
                    if code != EINTR && code != ECONNABORTED {
                        journal.log("client", "couldn't take a connection (\(String(cString: strerror(code)))); still listening")
                        usleep(100_000)
                    }
                    continue
                }
                return
            }
            ClientServer.limitWaits(client)
            queue.async { [weak self] in
                self?.serve(client)
                close(client)
            }
        }
    }

    func serve(_ fd: Int32) {
        let writer = SocketWriter(fd: fd)
        do {
            guard let request = try HTTPRequestReader(source: FileDescriptorSource(fd: fd)).readRequest() else { return }
            if let refusal = peerRefusal(fd, request.method, request.path) {
                let pid = ClientPeer.pid(fd)
                if ClientPeer.shouldLogRefusal(pid: pid) {
                    journal.log("client", "refused \(request.method) \(request.path) from pid \(pid): \(refusal)")
                }
                writer.respondJSON(status: 403, ["error": refusal == ClientPeerVerdict.setup.refusal ? ClientServer.setupRefusal : "Dictator only answers Telegram and its own apps on this socket"])
                return
            }
            handle(request, writer: writer)
        } catch {
            writer.respondJSON(status: 400, ["error": "bad request"])
        }
    }

    static func resolveTransfers(_ declared: Any, result: Any, action: String, transfer: FileTransfer?) -> Result<Data, HarnessFailure> {
        guard let transfer else {
            return .failure(HarnessFailure("this Dictator has no shared transfer folder"))
        }
        guard FileTransfer.fileActions.contains(action) else {
            return .failure(HarnessFailure("\(action) doesn't return files"))
        }
        return TransferDeclaration.parse(declared).flatMap { transfer.resolveResult(result, declarations: $0) }
    }

    public func handle(_ request: HTTPRequest, writer: SocketWriter) {
        if handleSetup(request, writer: writer) || handlePermissionChange(request, writer: writer) || handleGroupTurn(request, writer: writer) || handleGroups(request, writer: writer) || handleWorkspace(request, writer: writer) || handleAppHooks(request, writer: writer) || handleDictation(request, writer: writer) {
            return
        }
        switch (request.method, request.path) {
        case ("GET", "/v1/status"):
            var status = hooks.status()
            if let appHooks {
                status["hooks"] = hooks.lockdown() ? 0 : appHooks.activeCount
                status["hooksVersion"] = appHooks.stamp
            }
            let phaseReady = (status["phase"] as? String).map { $0 == HarnessPhase.ready.rawValue } ?? true
            status["ready"] = phaseReady && (hooks.link()?.isReady ?? false)
            status["appConnected"] = broker?.isAppConnected ?? false
            let features = (groups != nil ? ClientServer.features : []) + (transfer != nil ? [FileTransfer.feature] : [])
            if !features.isEmpty {
                status["features"] = features
            }
            if let updates {
                status["appUpdate"] = updates.status
            }
            status["lockdown"] = hooks.lockdown()
            writer.respondJSON(status: 200, status)
        case ("POST", "/v1/lockdown"):
            guard let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any], let enabled = object["enabled"] as? Bool else {
                writer.respondJSON(status: 400, ["error": "expected {\"enabled\": true|false}"])
                return
            }
            switch hooks.setLockdown(enabled) {
            case let .success(changed):
                writer.respondJSON(status: 200, ["ok": true, "lockdown": enabled, "changed": changed])
            case let .failure(error):
                writer.respondJSON(status: 500, ["ok": false, "error": error.message])
            }
        case ("GET", "/v1/permissions"):
            guard let files = hooks.permissionFiles() else {
                writer.respondJSON(status: 404, ["error": "permissions are not available"])
                return
            }
            writer.respondJSON(status: 200, ["permissions": TelegramPermissions.policy(from: files.telegram), "version": TelegramPermissions.policyVersion(from: files.telegram)])
        case ("GET", "/v1/providers"):
            writer.respondJSON(status: 200, ["providers": LLMProviders.all.map(\.json)])
        case ("POST", "/v1/pair"), ("POST", "/v1/credentials"):
            guard let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any] else {
                writer.respondJSON(status: 400, ["error": "expected a json object"])
                return
            }
            let (status, body) = request.path == "/v1/pair" ? hooks.pair(object) : hooks.credentials(object)
            writer.respondJSON(status: status, body)
        case ("POST", "/v1/disconnect"):
            let (status, body) = hooks.disconnect()
            writer.respondJSON(status: status, body)
        case ("GET", "/v1/actions/next"):
            guard let broker else {
                writer.respondJSON(status: 404, ["error": "actions are not available"])
                return
            }
            let wait = request.query.flatMap { query in
                URLComponents(string: "?" + query)?.queryItems?.first(where: { $0.name == "wait" })?.value
            }.flatMap(Double.init) ?? 25
            let features = ActionBroker.features(query: request.query)
            if let action = broker.next(wait: min(max(wait, 0), 55), peer: writer.peer, features: features) {
                var json = action.json
                if !action.transferFiles.isEmpty, !features.contains(FileTransfer.feature) {
                    guard let inlined = transfer?.inlineParams(action.paramsJSON), let params = try? JSONSerialization.jsonObject(with: inlined) else {
                        _ = broker.complete(id: action.id, result: .failure("the file couldn't be handed to this Telegram build"))
                        writer.respond(status: 204, contentType: "application/json", body: Data())
                        return
                    }
                    json["params"] = params
                }
                if transfer != nil {
                    json["features"] = [FileTransfer.feature]
                }
                if let policy = broker.policy?() {
                    json["permissions"] = policy
                }
                writer.respondJSON(status: 200, json)
                if writer.failed {
                    broker.requeue(action)
                }
            } else {
                writer.respond(status: 204, contentType: "application/json", body: Data())
            }
        case ("POST", "/v1/actions/result"):
            guard let broker,
                  let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any],
                  let id = object["id"] as? String else {
                writer.respondJSON(status: 400, ["error": "expected {\"id\": ..., \"ok\": ..., \"result\"|\"error\": ...}"])
                return
            }
            let outcome: ActionOutcome
            if object["ok"] as? Bool == true {
                let result = object["result"] ?? NSNull()
                if let declared = object["transfers"], !(declared is NSNull) {
                    guard let action = broker.pendingAction(id: id) else {
                        writer.respondJSON(status: 404, ["ok": true])
                        return
                    }
                    switch ClientServer.resolveTransfers(declared, result: result, action: action, transfer: transfer) {
                    case let .success(data):
                        outcome = .success(data)
                    case let .failure(failure):
                        journal.log("client", "\(action) result: \(failure.message)")
                        outcome = .failure(failure.message)
                    }
                } else {
                    outcome = .success((try? JSONSerialization.data(withJSONObject: result, options: [.fragmentsAllowed])) ?? Data("null".utf8))
                }
            } else {
                outcome = .failure(object["error"] as? String ?? "the action failed")
            }
            writer.respondJSON(status: broker.complete(id: id, result: outcome) ? 200 : 404, ["ok": true])
        case ("POST", "/v1/message"):
            guard let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any],
                  let chat = ClientServer.chatId(object["chat"]) else {
                writer.respondJSON(status: 400, ["error": "expected {\"chat\": <id>, \"text\": <message>} or an \"audio\" field"])
                return
            }
            hooks.messageArriving()
            let temporary = object["temporary"] as? Bool == true
            if !temporary, let title = (object["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
                hooks.noteTitle(chat, String(title.prefix(80)))
            }
            var text = (object["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            var transcript: String?
            if object["audio"] is String || object["audio"] is [String: Any] {
                guard case let .success(found) = FileTransfer.payload(object["audio"], transfer: transfer), let audio = found else {
                    writer.respondJSON(status: 400, ["error": "audio must be base64 or a transferred file"])
                    return
                }
                switch hooks.transcribe(audio, object["languages"] as? [String] ?? []) {
                case let .success(value):
                    transcript = value.text
                    journal.log("client", "chat \(chat): voice message transcribed (\(value.text.count) chars, \(value.language ?? "unknown language"))")
                case let .failure(error):
                    writer.respondJSON(status: 422, ["error": error.message])
                    return
                }
                let spoken = transcript ?? ""
                guard !spoken.isEmpty else {
                    writer.respondJSON(status: 422, ["error": "No speech was recognised in the voice message.", "transcript": ""])
                    return
                }
                text = text.isEmpty ? spoken : "\(spoken)\n\n\(text)"
            }
            let words = ClientServer.guardWords(object["own"], typed: text, transcript: transcript)
            var attached = false
            switch UploadStore.parse(object["files"], transfer: transfer) {
            case let .success(files) where !files.isEmpty:
                attached = true
                guard let uploads else {
                    writer.respondJSON(status: 422, ["error": "This version of Dictator can't receive files."])
                    return
                }
                let stored = files.map { uploads.add(name: $0.name, mimeType: $0.mimeType, data: $0.data) }
                journal.log("client", "chat \(chat): \(stored.count) attachment(s), \(stored.reduce(0) { $0 + $1.data.count }) bytes")
                let fromOthers = object["files_from"] as? String == UploadStore.fromOthers
                let briefs = fromOthers ? [:] : MediaAnalyzer.briefs(stored)
                if !briefs.isEmpty {
                    journal.log("client", "chat \(chat): Mac Vision summarized \(briefs.count) attachment(s)")
                }
                let note = fromOthers ? UploadStore.othersNote(stored) : UploadStore.note(stored, briefs: briefs)
                text = text.isEmpty ? note : "\(text)\n\n\(note)"
            case .success:
                break
            case let .failure(error):
                writer.respondJSON(status: 413, ["error": error.message])
                return
            }
            guard !text.isEmpty else {
                writer.respondJSON(status: 400, ["error": "expected {\"chat\": <id>, \"text\": <message>} or an \"audio\" field"])
                return
            }
            let goalCommand = GoalCommand.parse(text)
            let goalContext = GoalCommand.context(text)
            var settingGoal: (condition: String, turns: Int, seconds: Int)?
            switch goalCommand {
            case let .set(condition, turns, seconds)? where !temporary && goals != nil:
                settingGoal = (condition, turns, seconds)
            case .some:
                let reply = temporary ? ChatGoals.temporaryRefusal : goalReply(goalCommand!, chat: chat)
                if object["stream"] as? Bool == true {
                    writer.writeHead(status: 200, headers: [("Content-Type", "application/x-ndjson")], contentLength: nil)
                    writer.writeLine(["reply": reply])
                } else {
                    writer.respondJSON(status: 200, ["reply": reply])
                }
                return
            case nil:
                break
            }
            waitForRouting(chat)
            let plain = !attached && settingGoal == nil && object["plan"] as? Bool != true && (object["agent"] == nil || object["agent"] is NSNull) && !EvalChats.contains(chat)
            var gate: RouteGate?
            if plain, let broker, hooks.telegramFastPath(), goals?.goal(chat: chat) == nil {
                if let intent = TelegramFastPath.intent(text) ?? TelegramVocabulary.instantUnread(text) {
                    if !(intent.isBare && mayAnswer(.answer(intent), text: text, names: []) == nil), answerFromTelegram(intent, chat: chat, broker: broker, transcript: transcript, stream: object["stream"] as? Bool == true, writer: writer, temporary: temporary) {
                        return
                    }
                } else if object["stream"] as? Bool == true, PlanMode.task(text) == nil {
                    if let names = routeCandidate(text, chat: chat) {
                        gate = routeAlongside(text, names: names, chat: chat, broker: broker)
                    }
                } else if let routed = routedDecision(text, chat: chat), case let .answer(intent) = routed.decision, answerFromTelegram(intent, chat: chat, broker: broker, transcript: transcript, stream: object["stream"] as? Bool == true, writer: writer, sortedBy: routed.model, temporary: temporary) {
                    return
                }
            }
            let ownText = PlanMode.task(text) ?? settingGoal?.condition ?? ClientServer.commandPayload(text) ?? text
            var planning = object["plan"] as? Bool == true
            if let task = PlanMode.task(text) {
                planning = true
                text = task
            }
            if planning {
                journal.log("client", "chat \(chat): plan request")
                text = PlanMode.prompt(text)
            } else if let expanded = pluginPrompt(text) {
                journal.log("client", "chat \(chat): plugin command \(text.split(separator: " ").first ?? "")")
                text = expanded
            }
            var agentChat: String?
            var goalAgent: Int?
            var lane = hooks.lane(text, nil)
            if let reference = object["agent"], !(reference is NSNull) {
                guard let agent = agents?.find(reference) else {
                    writer.respondJSON(status: 404, ["error": "This agent was removed."])
                    return
                }
                lane = hooks.lane(text, agent)
                text = agent.prompt(text)
                agentChat = agent.chatKey
                goalAgent = agent.id
                agents?.noteConversation(chat, for: agent.id)
            }
            if let settingGoal, let goals, !temporary {
                let goal = goals.set(chat: chat, key: agentChat ?? chat, agent: goalAgent, condition: settingGoal.condition, turns: settingGoal.turns, seconds: settingGoal.seconds)
                goals.userMessage(chat: chat, text: settingGoal.condition)
                text = ChatGoals.directive(goal) + goalContext
            } else if !temporary, goals?.goal(chat: chat) != nil {
                goals?.userMessage(chat: chat, text: text)
            }
            guard let link = hooks.link() else {
                var body: [String: Any] = ["error": "The agent isn't running. Start it in Dictator."]
                if let transcript {
                    body["transcript"] = transcript
                }
                writer.respondJSON(status: 503, body)
                return
            }
            journal.log("client", "chat \(chat): \(temporary ? "temporary " : "")message (\(text.count) chars)")
            let modelHealth = hooks.localModel()
            if let modelHealth, !modelHealth.reachable, object["stream"] as? Bool != true {
                journal.log("client", "chat \(chat): \(LocalModelHealth.name(modelHealth.provider)) isn't ready (\(modelHealth.kind.rawValue))")
                var body: [String: Any] = ["error": modelHealth.message ?? "The model isn't ready.", "model": modelHealth.json]
                if let transcript {
                    body["transcript"] = transcript
                }
                writer.respondJSON(status: 503, body)
                return
            }
            if object["stream"] as? Bool == true {
                writer.writeHead(status: 200, headers: [("Content-Type", "application/x-ndjson")], contentLength: nil)
                let key = agentChat ?? chat
                let turn = liveTurns.begin(chat: chat, key: key, clientTurn: object["client_turn"] as? String, stream: writer)
                writer.writeLine(turn.header)
                if let transcript {
                    turn.emit(["transcript": transcript])
                }
                if hooks.updating(), agentChat == nil, !EvalChats.contains(chat), !temporary, let pending = hooks.pending {
                    journal.log("client", "chat \(chat): Dictator is updating the agent; the message waits for it")
                    _ = pending.add(chat: chat, key: key, text: text, memoryText: ownText, words: words, remember: true, history: ChatTurn.list(object["history"]), turn: turn.id)
                    turn.finish(["reply": ClientServer.updatingReply], state: .saved)
                    return
                }
                if let modelHealth, !modelHealth.reachable {
                    let saved = agentChat == nil && !EvalChats.contains(chat) && !temporary && hooks.pending != nil
                    journal.log("client", "chat \(chat): \(LocalModelHealth.name(modelHealth.provider)) isn't ready (\(modelHealth.kind.rawValue))\(saved ? "; the message waits for it" : "")")
                    if saved {
                        _ = hooks.pending?.add(chat: chat, key: key, text: text, memoryText: ownText, words: words, remember: true, history: ChatTurn.list(object["history"]), turn: turn.id)
                        turn.finish(["reply": ClientServer.modelWaitReply(modelHealth)], state: .saved)
                    } else {
                        turn.finish(["error": modelHealth.message ?? "The model isn't ready."], state: .failed)
                    }
                    return
                }
                let send: ([String: Any]) -> Void
                if let gate {
                    gate.attach { line in turn.emit(line) }
                    send = { line in gate.send(line) }
                } else {
                    send = { line in turn.emit(line) }
                }
                let evaluating = EvalChats.contains(chat)
                let pendingId = agentChat == nil && !evaluating && !temporary ? hooks.pending?.add(chat: chat, key: key, text: text, memoryText: ownText, words: words, remember: true, history: ChatTurn.list(object["history"]), turn: turn.id, answering: true) : nil
                let asked = Date()
                var firstText = true
                let toolsUsed = ChatGoalTools()
                link.noteUserWords(chat: key, words)
                do {
                    let reply = try link.message(chat: key, text: text, memoryText: ownText, remember: agentChat == nil && !evaluating, record: object["record"] as? Bool ?? true, history: ChatTurn.list(object["history"]), lane: lane, temporary: temporary, onDelta: { delta in
                        if firstText {
                            firstText = false
                            self.journal.log("client", "chat \(chat): first text after \(String(format: "%.1f", Date().timeIntervalSince(asked)))s")
                        }
                        send(["delta": delta])
                    }, onProgress: { progress in
                        toolsUsed.note(progress)
                        send(["progress": progress])
                    }, onQueued: { position in
                        self.journal.log("client", "chat \(chat): waits behind \(position == 1 ? "the running turn" : "\(position - 1) other messages")")
                        send(["queued": true, "position": position])
                    }, onStarted: {
                        send(["started": true])
                    }, begins: gate.map { gate in { gate.begins() } })
                    pendingId.map { hooks.pending?.remove($0) }
                    if let gate, let answer = gate.agentDone() {
                        finishDirect(answer, chat: chat, turn: turn, temporary: temporary)
                        return
                    }
                    let text = LLMProviders.explain(reply.text, provider: LLMProviders.provider(id: hooks.modelInfo()["provider"] as? String ?? ""))
                    let delivery = turn.finish(["reply": CoreL10n.diagnostic(text)], state: .done)
                    if !temporary {
                        goals?.turnFinished(chat: chat, reply: text, tools: toolsUsed.names)
                    }
                    if delivery == .attach {
                        journal.log("client", "chat \(chat): the reply went to Telegram after it reattached")
                    } else if delivery == .none, temporary {
                        journal.log("client", "chat \(chat): Telegram left the temporary chat before the reply; it is dropped")
                    } else if delivery == .none, !evaluating {
                        journal.log("client", "chat \(chat): Telegram left before the reply; it goes to the chat when Telegram is back")
                        turn.markPosted()
                        hooks.postReply(chat, CoreL10n.diagnostic(text))
                    }
                } catch AgentLinkError.cancelled {
                    pendingId.map { hooks.pending?.remove($0) }
                    if let gate, let answer = gate.agentDone() {
                        finishDirect(answer, chat: chat, turn: turn, temporary: temporary)
                        return
                    }
                    turn.finish(["stopped": true], state: .stopped)
                    goals?.turnFailed(chat: chat, error: AgentLinkError.cancelled)
                } catch {
                    if let gate, PendingRequests.isInterruption(error) {
                        gate.waitForDecision(timeout: TelegramRouter.deadline)
                    }
                    if let gate, let answer = gate.agentDone() {
                        pendingId.map { hooks.pending?.remove($0) }
                        finishDirect(answer, chat: chat, turn: turn, temporary: temporary)
                        return
                    }
                    journal.log("client", "chat \(chat): \(error)")
                    if !(pendingId != nil && PendingRequests.isInterruption(error)) {
                        goals?.turnFailed(chat: chat, error: error)
                    }
                    if let pendingId, PendingRequests.isInterruption(error) {
                        journal.log("client", "chat \(chat): kept the message; it is answered when the agent is back")
                        var reachedAgent = false
                        if case AgentLinkError.transport? = error as? AgentLinkError {
                            reachedAgent = true
                        }
                        hooks.pending?.release(pendingId, link: reachedAgent ? link.identity : nil)
                        if let health = hooks.localModel(), !health.reachable {
                            turn.finish(["reply": ClientServer.modelWaitReply(health)], state: .saved)
                        } else {
                            turn.finish(["reply": ClientServer.interruptedReply], state: .saved)
                        }
                        hooks.replayPending(PendingRequests.retryDelay)
                    } else {
                        pendingId.map { hooks.pending?.remove($0) }
                        turn.finish(["error": HarnessMessage.text(error)], state: .failed)
                    }
                }
                return
            }
            link.noteUserWords(chat: agentChat ?? chat, words)
            do {
                let reply = try link.message(chat: agentChat ?? chat, text: text, memoryText: ownText, remember: agentChat == nil, record: object["record"] as? Bool ?? true, history: ChatTurn.list(object["history"]), lane: lane, temporary: temporary)
                var body: [String: Any] = ["reply": CoreL10n.diagnostic(LLMProviders.explain(reply.text, provider: LLMProviders.provider(id: hooks.modelInfo()["provider"] as? String ?? "")))]
                if let transcript {
                    body["transcript"] = transcript
                }
                writer.respondJSON(status: 200, body)
            } catch let error as AgentLinkError {
                journal.log("client", "chat \(chat): \(error)")
                let status: Int
                switch error {
                case .notConnected, .agentNotReady: status = 503
                case .transport: status = 502
                case .agent: status = 502
                case .cancelled: status = 499
                }
                writer.respondJSON(status: status, ["error": HarnessMessage.text(error)])
            } catch {
                writer.respondJSON(status: 500, ["error": HarnessMessage.text(error)])
            }
        case ("GET", "/v1/turns"):
            let chat = request.query.flatMap { URLComponents(string: "?" + $0)?.queryItems?.first(where: { $0.name == "chat" })?.value }
            writer.respondJSON(status: 200, ["turns": liveTurns.turns(chat: chat).map(\.json)])
        case ("POST", "/v1/turns/attach"):
            guard let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any], let id = object["turn"] as? String, !id.isEmpty else {
                writer.respondJSON(status: 400, ["error": "expected {\"turn\": <id>}"])
                return
            }
            if let turn = liveTurns.turn(id) {
                writer.writeHead(status: 200, headers: [("Content-Type", "application/x-ndjson")], contentLength: nil)
                journal.log("client", "chat \(turn.chat): Telegram reattached to its \(turn.state.rawValue) turn")
                turn.attach(writer, afterText: (object["after_text"] as? NSNumber)?.intValue ?? 0, afterEvents: (object["after_events"] as? NSNumber)?.intValue ?? 0)
            } else if hooks.pending?.entry(turn: id) != nil {
                writer.writeHead(status: 200, headers: [("Content-Type", "application/x-ndjson")], contentLength: nil)
                writer.writeLine(["turn": id, "state": LiveTurn.State.saved.rawValue])
                writer.writeLine(["reply": ClientServer.interruptedReply])
            } else {
                writer.respondJSON(status: 404, ["error": "unknown turn", "turn": id])
            }
        case ("GET", "/v1/telegram-bot"):
            guard let identity = hooks.telegramBot() else {
                writer.respondJSON(status: 404, ["error": "the remote control bot is not available"])
                return
            }
            writer.respondJSON(status: 200, ClientServer.botIdentity(identity))
        case ("POST", "/v1/confirm"), ("POST", "/v1/confirm/resolve"):
            guard let desk = hooks.confirmDesk else {
                writer.respondJSON(status: 200, ["answer": "none", "ok": false])
                return
            }
            let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any] ?? [:]
            let (status, body) = request.path == "/v1/confirm" ? desk.confirm(object) : desk.resolve(object)
            writer.respondJSON(status: status, body)
        case ("POST", "/v1/cancel"):
            guard let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any],
                  let chat = ClientServer.chatId(object["chat"]) else {
                writer.respondJSON(status: 400, ["error": "expected {\"chat\": <id>}"])
                return
            }
            var key = chat
            if let reference = object["agent"], !(reference is NSNull), let agent = agents?.find(reference) {
                key = agent.chatKey
            }
            loops?.stopRunning(session: key)
            let stopped = hooks.link()?.cancel(chat: key, dropQueued: true) ?? false
            let asks = agents?.stopAsks(by: key) ?? 0
            writer.respondJSON(status: 200, ["stopped": stopped || asks > 0])
        case ("POST", "/v1/widget"):
            guard let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any],
                  let name = object["name"] as? String, GuestWidgets.isValidName(name),
                  let data = object["data"] as? String, (1 ... GuestWidgets.maxRequestBytes).contains(data.utf8.count) else {
                writer.respondJSON(status: 400, ["error": "expected {\"name\": <widget>, \"data\": <1-64 bytes>}"])
                return
            }
            switch hooks.widgetRequest(name, data) {
            case let .success(result):
                journal.log("widgets", "\(name) \(data.prefix(20)): answered (\(result?.utf8.count ?? 0) bytes)")
                writer.respondJSON(status: 200, ["result": result ?? NSNull()])
            case let .failure(error):
                journal.log("widgets", "\(name) \(data.prefix(20)): \(error.message)")
                writer.respondJSON(status: 502, ["error": error.message])
            }
        case ("POST", "/v1/telegram-route"):
            guard let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any], let text = object["text"] as? String else {
                writer.respondJSON(status: 400, ["error": "expected {\"text\": <message>, \"chats\": [names]?, \"chat\": <id>?}"])
                return
            }
            if object["chats"] != nil, object["chats"] as? [String] == nil {
                writer.respondJSON(status: 400, ["error": "chats must be a list of names"])
                return
            }
            if TelegramFastPath.intent(text) == nil, goals?.goal(chat: ClientServer.chatId(object["chat"]) ?? "") == nil, let instant = TelegramVocabulary.instantUnread(text) {
                writer.respondJSON(status: 200, ["intent": ClientServer.json(mayAnswer(.answer(instant), text: text, names: [])), "chats": [String](), "model": "instant", "ms": 0])
                return
            }
            guard TelegramRouter.considers(text) else {
                writer.respondJSON(status: 200, ["intent": NSNull(), "chats": [String](), "reason": "too long, several lines or a command"])
                return
            }
            let chat = ClientServer.chatId(object["chat"]) ?? ""
            let names = (object["chats"] as? [String]).map { TelegramChatNames.mentions(of: $0, in: text) } ?? chatNames?.mentioned(in: text, account: Automations.account(chat)) ?? []
            guard !names.isEmpty || TelegramVocabulary.mentionsTelegram(text) else {
                writer.respondJSON(status: 200, ["intent": NSNull(), "chats": names, "reason": "names none of the chats and no Telegram words"])
                return
            }
            let routed = route(text, chats: names, model: (object["model"] as? String).flatMap { $0.isEmpty ? nil : $0 })
            writer.respondJSON(status: 200, ["intent": ClientServer.json(mayAnswer(routed.decision, text: text, names: names)), "chats": names, "model": routed.model, "ms": routed.milliseconds, "raw": routed.raw ?? NSNull()])
        case ("POST", let path) where path.hasPrefix("/v1/telegram/"):
            let action = String(path.dropFirst("/v1/telegram/".count))
            guard let broker, TelegramCatalog.tool(action) != nil else {
                writer.respondJSON(status: 404, ["ok": false, "error": "unknown Telegram action"])
                return
            }
            switch broker.call(action: action, paramsJSON: request.body.isEmpty ? Data("{}".utf8) : request.body) {
            case let .success(data):
                let result = (try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) ?? NSNull()
                writer.respondJSON(status: 200, ["ok": true, "result": result])
            case let .failure(message):
                writer.respondJSON(status: 200, ["ok": false, "error": message])
            }
        case ("POST", "/v1/transcribe"):
            guard let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any],
                  object["audio"] is String || object["audio"] is [String: Any],
                  case let .success(found) = FileTransfer.payload(object["audio"], transfer: transfer), let audio = found else {
                writer.respondJSON(status: 400, ["error": "expected {\"audio\": <base64>}"])
                return
            }
            switch hooks.transcribe(audio, object["languages"] as? [String] ?? []) {
            case let .success(value):
                journal.log("client", "transcribed \(audio.count) bytes (\(value.text.count) chars, \(value.language ?? "unknown language"))")
                writer.respondJSON(status: 200, ["text": value.text, "language": value.language ?? ""])
            case let .failure(error):
                writer.respondJSON(status: 422, ["error": error.message])
            }
        case ("POST", "/v1/shortcut"):
            handleShortcut(request, writer: writer)
        case ("POST", "/v1/write"):
            handleWrite(request, writer: writer)
        case ("POST", "/v1/title"):
            guard let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any], let text = (object["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
                writer.respondJSON(status: 400, ["error": "expected {\"text\": <first message>, \"reply\": <optional answer>}"])
                return
            }
            let request = ClientServer.titleRequest(text: text, reply: object["reply"] as? String)
            let result = hooks.small?("chat title", ClientServer.titlePrompt, request, text, ClientServer.cleanTitle) ?? hooks.complete(ClientServer.titlePrompt, request).flatMap { raw in
                ClientServer.cleanTitle(raw).map { .success($0) } ?? .failure(HarnessFailure("the model didn't give a title"))
            }
            switch result {
            case let .success(title):
                writer.respondJSON(status: 200, ["title": title])
            case let .failure(error):
                writer.respondJSON(status: 502, ["error": error.message])
            }
        case ("POST", "/v1/compact"):
            guard let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any], let chat = ClientServer.chatId(object["chat"]) else {
                writer.respondJSON(status: 400, ["error": "expected {\"chat\": <id>, \"history\": [...]}"])
                return
            }
            guard let link = hooks.link() else {
                writer.respondJSON(status: 503, ["error": "The agent isn't running. Start it in Dictator."])
                return
            }
            var key = chat
            if let reference = object["agent"], !(reference is NSNull), let agent = agents?.find(reference) {
                key = agent.chatKey
            }
            do {
                writer.respondJSON(status: 200, ["summary": try link.compact(chat: key, history: ChatTurn.list(object["history"]))])
            } catch {
                writer.respondJSON(status: 502, ["error": (error as? AgentLinkError)?.description ?? "\(error)"])
            }
        case ("POST", "/v1/command"):
            handleCommand(request, writer: writer)
        case ("GET", "/v1/loops"), ("POST", "/v1/loops/stop"):
            handleLoops(request, writer: writer)
        case ("GET", "/v1/commands"):
            writer.respondJSON(status: 200, ["commands": availableCommands()])
        case ("POST", "/v1/model-probe"):
            guard let modelProbe else {
                writer.respondJSON(status: 404, ["error": "the model probe is only available on the agent socket"])
                return
            }
            let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any] ?? [:]
            let text = object["text"] as? String ?? "zeig mir die letzten 50 Nachrichten aus Work"
            let system = object["system"] as? String ?? (object["big"] as? Bool == true ? (0 ..< 30).map { "Section \($0 + 1)\n" + TelegramRouter.system }.joined(separator: "\n") : TelegramRouter.system)
            let user = object["user"] as? String ?? TelegramRouter.prompt(text: text, chats: ["Work", "Anna Petrova"])
            let repeats = min(max((object["repeat"] as? NSNumber)?.intValue ?? 3, 1), 10)
            if let idle = (object["idle"] as? NSNumber)?.doubleValue, let idleProbe {
                writer.respondJSON(status: 200, idleProbe(system, user, min(max(idle, 1), 900), object["pings"] as? Bool ?? false))
                return
            }
            writer.respondJSON(status: 200, modelProbe(system, user, (object["model"] as? String).flatMap { $0.isEmpty ? nil : $0 }, repeats))
        case ("POST", "/v1/diagnostics/bundle"):
            guard let diagnostics else {
                writer.respondJSON(status: 404, ["error": "diagnostics are only available on the agent socket"])
                return
            }
            switch diagnostics() {
            case let .success(url):
                writer.respondJSON(status: 200, ["path": url.path])
            case let .failure(error):
                writer.respondJSON(status: 500, ["error": error.message])
            }
        case ("POST", "/v1/pending/replay"):
            let ready = hooks.link()?.isReady ?? false
            let waiting = hooks.pending?.all.count ?? 0
            if ready, waiting > 0 {
                hooks.replayPending(0)
            }
            writer.respondJSON(status: 200, ["ready": ready, "pending": waiting])
        case ("POST", "/v1/reset"):
            guard let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any], let chat = ClientServer.chatId(object["chat"]) else {
                writer.respondJSON(status: 400, ["error": "expected {\"chat\": <id>}"])
                return
            }
            if let reference = object["agent"], !(reference is NSNull), let agent = agents?.find(reference) {
                hooks.link()?.reset(chat: agent.chatKey)
            } else {
                hooks.link()?.reset(chat: chat)
            }
            goals?.forget(chat: chat)
            loops?.stopAll(chat: chat)
            writer.respondJSON(status: 200, ["ok": true])
        case ("GET", "/v1/goals"), ("POST", "/v1/goals"):
            handleGoals(request, writer: writer)
        case (_, let path) where path.hasPrefix("/v1/update/"):
            handleUpdate(request, path: path, writer: writer)
        default:
            writer.respondJSON(status: 404, ["error": "unknown route"])
        }
    }

    static func botIdentity(_ identity: [String: Any]) -> [String: Any] {
        let username = (identity["username"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let id = (identity["user_id"] as? NSNumber)?.int64Value
        let running = identity["running"] as? Bool ?? false
        return ["username": username ?? NSNull(), "user_id": id.map { NSNumber(value: $0) } ?? NSNull(), "inline": running && identity["inline"] as? Bool == true, "guest": running && identity["guest"] as? Bool == true, "paired": identity["paired"] as? Bool ?? false, "running": running]
    }

    public func warmWhenTelegramConnects(ready: @escaping () -> Bool, warm: @escaping () -> Void, poll: TimeInterval = 5, patience: TimeInterval = 900) {
        guard let broker else {
            return
        }
        DispatchQueue.global(qos: .utility).async {
            let started = Date()
            while !(broker.isAppConnected && ready()), Date().timeIntervalSince(started) < patience {
                Thread.sleep(forTimeInterval: poll)
            }
            if broker.isAppConnected, ready() {
                warm()
            }
        }
    }

    func routeCandidate(_ text: String, chat: String) -> [String]? {
        guard TelegramRouter.considers(text), hooks.telegramRoute != nil, hooks.telegramRouterAvailable(), let chatNames else {
            return nil
        }
        if goals?.goal(chat: chat) != nil {
            return nil
        }
        if let link = hooks.link(), link.isBusy(chat: chat) || link.askedTheUser(chat: chat) {
            return nil
        }
        let names = chatNames.mentioned(in: text, account: Automations.account(chat))
        guard !names.isEmpty || TelegramVocabulary.mentionsTelegram(text) else {
            return nil
        }
        return names
    }

    func beginRouting(_ chat: String) -> () -> Void {
        let group = DispatchGroup()
        group.enter()
        routingLock.lock()
        routing[chat] = group
        routingLock.unlock()
        return { [weak self] in
            if let self {
                self.routingLock.lock()
                if self.routing[chat] === group {
                    self.routing[chat] = nil
                }
                self.routingLock.unlock()
            }
            group.leave()
        }
    }

    func routedDecision(_ text: String, chat: String) -> (decision: TelegramRouter.Decision, model: String)? {
        let finish = beginRouting(chat)
        defer { finish() }
        guard let names = routeCandidate(text, chat: chat) else {
            return nil
        }
        let routed = route(text, chats: names)
        let decision = mayAnswer(routed.decision, text: text, names: names)
        journal.log("client", "chat \(chat): the \(routed.model) sorted a message naming \(names.count) chat\(names.count == 1 ? "" : "s") in \(routed.milliseconds) ms: \(ClientServer.label(decision, raw: routed.raw))")
        return decision.map { ($0, routed.model) }
    }

    func mayAnswer(_ decision: TelegramRouter.Decision?, text: String, names: [String]) -> TelegramRouter.Decision? {
        guard names.isEmpty, case .answer? = decision, let integrations, !TelegramVocabulary.namesTelegram(text), integrations.all.contains(where: { integrations.installedAt($0.id) != nil && (ClientServer.inboxIntegrations.contains($0.id) || $0.custom) }) else {
            return decision
        }
        return nil
    }

    static let inboxIntegrations: Set<String> = ["gmail", "slack", "discord", "x", "mastodon", "bluesky", "reddit", "github", "linear", "mac-apps"]

    func telegramCall(chat: String, broker: ActionBroker, quiet: Bool = false) -> TelegramFastPath.Call {
        let account = Automations.account(chat)
        return { action, params in
            var params = params
            if quiet {
                params["_quiet"] = true
            }
            guard let data = try? JSONSerialization.data(withJSONObject: params) else {
                return .failure("parameters must be a json object")
            }
            return broker.call(action: action, paramsJSON: data, account: account)
        }
    }

    func routeAlongside(_ text: String, names: [String], chat: String, broker: ActionBroker) -> RouteGate {
        let gate = RouteGate()
        let finish = beginRouting(chat)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else {
                finish()
                _ = gate.decide(nil)
                return
            }
            let routed = self.route(text, chats: names)
            finish()
            let decision = self.mayAnswer(routed.decision, text: text, names: names)
            var answer: (reply: TelegramFastReply, model: String)?
            var outcome = ClientServer.label(decision, raw: routed.raw)
            if gate.isFinished {
                outcome += ", after the agent had answered"
            } else if case let .answer(intent)? = decision {
                switch TelegramFastPath.run(intent, call: self.telegramCall(chat: chat, broker: broker, quiet: true)) {
                case let .answered(reply):
                    answer = (reply, routed.model)
                case let .declined(reason):
                    outcome += " but reading Telegram didn't work (\(reason))"
                }
            }
            self.journal.log("client", "chat \(chat): the \(routed.model) sorted a message naming \(names.count) chat\(names.count == 1 ? "" : "s") in \(routed.milliseconds) ms while the agent started: \(outcome)")
            if gate.decide(answer).stopAgent {
                _ = self.hooks.link()?.cancel(chat: chat, because: "because Telegram answered it directly")
            }
        }
        return gate
    }

    static func guardWords(_ own: Any?, typed: String, transcript: String?) -> String {
        guard let own = own as? String else {
            return InjectionGuard.ownWords(typed)
        }
        return [transcript ?? "", own].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    static func commandPayload(_ text: String) -> String? {
        guard text.hasPrefix("/"), let space = text.firstIndex(where: \.isWhitespace) else {
            return nil
        }
        let rest = text[space...].trimmingCharacters(in: .whitespacesAndNewlines)
        return rest.isEmpty ? nil : rest
    }

    func finishDirect(_ answer: (reply: TelegramFastReply, model: String), chat: String, turn: LiveTurn, temporary: Bool) {
        journal.log("client", "chat \(chat): answered from Telegram directly (\(answer.reply.actions) Telegram call\(answer.reply.actions == 1 ? "" : "s"), sorted by the \(answer.model) while the agent started)")
        hooks.link()?.addNote(answer.reply.note, for: chat)
        let delivery = turn.finish(["reply": answer.reply.text, "direct": true], state: .done)
        if delivery == .none, !temporary {
            journal.log("client", "chat \(chat): Telegram left before the reply; it goes to the chat when Telegram is back")
            turn.markPosted()
            hooks.postReply(chat, answer.reply.text)
        }
    }

    static func label(_ decision: TelegramRouter.Decision?, raw: String?) -> String {
        switch decision {
        case let .answer(intent)?:
            return intent.json["action"] as? String ?? "read"
        case .context?:
            return "about a chat, for the agent"
        case nil:
            return raw == nil ? "no answer" : "none"
        }
    }

    static func json(_ decision: TelegramRouter.Decision?) -> Any {
        switch decision {
        case let .answer(intent)?:
            return intent.json
        case let .context(chat, count)?:
            return ["action": "about", "chat": chat, "count": count]
        case nil:
            return NSNull()
        }
    }

    func waitForRouting(_ chat: String) {
        routingLock.lock()
        let group = routing[chat]
        routingLock.unlock()
        _ = group?.wait(timeout: .now() + TelegramRouter.deadline + TelegramChatNames.wait + 1)
    }

    func route(_ text: String, chats: [String], model: String? = nil) -> (decision: TelegramRouter.Decision?, model: String, raw: String?, milliseconds: Int) {
        guard let telegramRoute = hooks.telegramRoute else {
            return (nil, "no model", nil, 0)
        }
        let started = Date()
        let answer = telegramRoute(TelegramRouter.system, TelegramRouter.prompt(text: text, chats: chats), text, model) { TelegramRouter.isAnswer($0) }
        let decision = answer.raw.flatMap { TelegramRouter.decision(from: $0, text: text, chats: chats) }
        return (decision, answer.model, answer.raw, Int(Date().timeIntervalSince(started) * 1000))
    }

    func answerFromTelegram(_ intent: TelegramIntent, chat: String, broker: ActionBroker, transcript: String?, stream: Bool, writer: SocketWriter, sortedBy model: String? = nil, temporary: Bool = false) -> Bool {
        if let link = hooks.link(), link.isBusy(chat: chat) || (intent.isBare && link.askedTheUser(chat: chat)) {
            journal.log("client", "chat \(chat): left to the agent, which is busy in this chat or asked the user a question")
            return false
        }
        let started = Date()
        let account = Automations.account(chat)
        var headWritten = false
        func head() {
            guard stream, !headWritten else { return }
            headWritten = true
            writer.writeHead(status: 200, headers: [("Content-Type", "application/x-ndjson")], contentLength: nil)
            if let transcript {
                writer.writeLine(["transcript": transcript])
            }
        }
        let outcome = TelegramFastPath.run(intent, call: { action, params in
            guard let data = try? JSONSerialization.data(withJSONObject: params) else {
                return .failure("parameters must be a json object")
            }
            return broker.call(action: action, paramsJSON: data, account: account)
        }, page: { status in
            guard stream else { return }
            head()
            writer.writeLine(["progress": ["type": "status", "kind": "telegram", "text": status]])
        })
        let milliseconds = Int(Date().timeIntervalSince(started) * 1000)
        switch outcome {
        case let .declined(reason) where headWritten:
            journal.log("client", "chat \(chat): reading from Telegram directly stopped (\(reason)) after \(milliseconds) ms")
            writer.writeLine(["reply": CoreL10n.tr("clientServer.couldn.t.finish.reading.from.telegram", CoreL10n.argument(reason)), "direct": true]) //TODOLANG
            return true
        case let .declined(reason):
            journal.log("client", "chat \(chat): answering from Telegram directly didn't work (\(reason)) after \(milliseconds) ms; the agent answers")
            return false
        case let .answered(reply):
            journal.log("client", "chat \(chat): answered from Telegram directly (\(reply.actions) Telegram call\(reply.actions == 1 ? "" : "s"), \(milliseconds) ms, \(model.map { "sorted by the \($0)" } ?? "no model"))")
            hooks.link()?.addNote(reply.note, for: chat)
            if stream {
                head()
                writer.writeLine(["reply": reply.text, "direct": true])
            } else {
                var body: [String: Any] = ["reply": reply.text, "direct": true]
                if let transcript {
                    body["transcript"] = transcript
                }
                writer.respondJSON(status: 200, body)
            }
            if writer.failed, !temporary {
                journal.log("client", "chat \(chat): Telegram left before the reply; it goes to the chat when Telegram is back")
                hooks.postReply(chat, reply.text)
            }
            return true
        }
    }

    static func chatId(_ value: Any?) -> String? {
        if let string = value as? String {
            return string.allSatisfy({ $0.isNumber || $0 == "-" }) && !string.isEmpty && string.count <= 32 ? string : nil
        }
        if let number = value as? NSNumber {
            return number.stringValue
        }
        return nil
    }
}
