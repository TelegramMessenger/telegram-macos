import CryptoKit
import Foundation

public final class ProxyServer {
    private let config: HarnessConfig
    private let llmKey: String?
    private let journal: Journal
    public let chatGPTSockets: ChatGPTSockets
    let chatGPTModels = ChatGPTModelList()
    let loopCuts = LoopCuts()
    public var webSocketsEnabled: () -> Bool = { true }

    func log(_ line: String) {
        journal.log("llm", line)
    }

    public func keepChatGPTWarm(while active: @escaping () -> Bool) {
        guard config.provider == "chatgpt" else {
            return
        }
        chatGPTSockets.keepWarm { [weak self] in
            guard let self, active(), UpstreamFetcher.protocolClasses == nil, self.webSocketsEnabled(), let chatGPT = self.chatGPT, case let .success(token) = chatGPT.accessToken() else {
                return nil
            }
            return (ProxyServer.chatGPTBase, token, self.llm.defaultModel)
        }
    }

    public func prewarmChatGPTSocket() {
        guard config.provider == "chatgpt", UpstreamFetcher.protocolClasses == nil, let chatGPT, case let .success(token) = chatGPT.accessToken() else {
            return
        }
        if chatGPTModels.cached()?.stale ?? true {
            refreshChatGPTModels(base: ProxyServer.chatGPTBase, token: token)
        }
        guard webSocketsEnabled() else {
            return
        }
        chatGPTSockets.noteActivity()
        chatGPTSockets.prewarm(base: ProxyServer.chatGPTBase, token: token, count: ChatGPTSockets.warmOnMessage)
    }
    private var llmValue: LLMPolicy
    private let llmLock = NSLock()
    private var llm: LLMPolicy {
        llmLock.lock()
        defer { llmLock.unlock() }
        return llmValue
    }
    private let usage: UsageCounter
    private let bootstrap: String
    private let broker: ActionBroker?
    private let macScripts: MacScriptBroker?
    private let secrets: SecretVault?
    public var onToolResults: (([ToolIO]) -> Void)?
    public var onCompletionRequest: ((Data) -> Void)?
    public var modelEfforts: (String, String) -> ModelEfforts? = { provider, model in ModelEffortCatalog.table(provider: provider, model: model) }
    public static let memoryCallsPerHour = 240
    let memoryCalls = RateWindow(limit: ProxyServer.memoryCallsPerHour, window: 3600)

    static func isBackgroundMemoryCall(_ body: Data) -> Bool {
        guard SecretVault.contains(body, Data(AgentLane.fast.route.utf8)), let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else {
            return false
        }
        return object["model"] as? String == AgentLane.fast.route && object["tools"] == nil
    }
    private let tasks: BackgroundTasks?
    private let widgets: WidgetLibrary?
    private let widgetRunner: ActionBroker?
    private let uploads: UploadStore?
    private let automations: Automations?
    private let agents: CustomAgents?
    private let integrations: Integrations?
    private let connectionQueue = DispatchQueue(label: "agent-harness.proxy", attributes: .concurrent)
    private let harnessLock = NSLock()
    private var harnessCalls = 0
    public var onGuestEvent: ((String) -> Void)?
    public var serverless: ServerlessDeployProxy?
    public var maintenanceScript: String?
    public var guardianRunner: ActionBroker?
    public var openURL: ((URL) -> Void)?
    public var chatGPT: ChatGPTAccount?
    public var gmailConnector: GmailConnector?
    public var loops: ChatLoops? {
        didSet {
            (tools.handler("tasks") as? TaskToolHandler)?.loops = loops
        }
    }
    private let optionsLock = NSLock()
    private var responseOptionsValue: [String: Any] = [:]
    public var responseOptions: [String: Any] {
        get {
            optionsLock.lock()
            defer { optionsLock.unlock() }
            return responseOptionsValue
        }
        set {
            optionsLock.lock()
            responseOptionsValue = newValue
            optionsLock.unlock()
        }
    }

    func dropServiceTier() -> Bool {
        optionsLock.lock()
        defer { optionsLock.unlock() }
        return responseOptionsValue.removeValue(forKey: "service_tier") != nil
    }
    let chatGPTGiveUps = ChatGPTGiveUps()
    public let tools = ToolRouter()
    public var localModel: LocalModelMonitor?

    static func localModelError(_ health: LocalModelHealth) -> [String: Any] {
        return ["ok": false, "error": ["message": health.message ?? "The local model isn't ready.", "type": "local_model_unavailable", "code": health.kind.rawValue]]
    }

    public var macMCP: MacMCPServers? {
        didSet {
            tools.register("macmcp", macMCP.map { MacMCPToolHandler(servers: $0) })
        }
    }

    static let turnStateHeader = "x-codex-turn-state"
    static let turnStateLifetime: TimeInterval = 900
    private let turnStatesLock = NSLock()
    private var turnStates: [String: (value: String, date: Date)] = [:]

    func turnState(for conversation: String, startsTurn: Bool) -> String? {
        turnStatesLock.lock()
        defer { turnStatesLock.unlock() }
        if startsTurn {
            turnStates[conversation] = nil
            return nil
        }
        guard let stored = turnStates[conversation], Date().timeIntervalSince(stored.date) < ProxyServer.turnStateLifetime else {
            return nil
        }
        return stored.value
    }

    func keepTurnState(_ value: String?, for conversation: String) {
        guard let value, !value.isEmpty, value.count <= 4096 else {
            return
        }
        turnStatesLock.lock()
        if turnStates[conversation] == nil {
            turnStates[conversation] = (value, Date())
        }
        if turnStates.count > 200, let oldest = turnStates.min(by: { $0.value.date < $1.value.date })?.key {
            turnStates[oldest] = nil
        }
        turnStatesLock.unlock()
    }

    static var chatGPTFirstByteTimeout: TimeInterval = 45
    static var chatGPTIdleTimeout: TimeInterval = 240
    static let chatGPTAttempts = 3
    static var chatGPTBase: String {
        return chatGPTBase(environment: ProcessInfo.processInfo.environment)
    }

    static func chatGPTBase(environment: [String: String]) -> String {
        #if DEBUG
        guard let value = environment["AGENT_HARNESS_CHATGPT_BASE"], let url = URL(string: value), url.host == "127.0.0.1" else {
            return ChatGPTAccount.resource
        }
        return value
        #else
        return ChatGPTAccount.resource
        #endif
    }

    static func respondNotAnswering(_ writer: SocketWriter) {
        let body = ResponsesStreamTranslator.errorJSON(message: "ChatGPT is not answering right now. Try again in a minute.", code: "timeout") //TODOLANG
        writer.writeHead(status: 504, headers: [("Content-Type", "application/json"), ("x-should-retry", "false")], contentLength: body.count)
        writer.write(body)
    }

    static func timing(_ result: UpstreamFetcher.Result, _ translator: ResponsesStreamTranslator?) -> String {
        var parts: [String] = []
        if let first = result.firstByte {
            parts.append(String(format: "first byte %.1fs", first))
        }
        if let output = translator?.firstOutput {
            parts.append(String(format: "first output %.1fs", output))
        }
        if let translator, let runaway = translator.runaway {
            parts.append("cut off after \(ResponsesStreamTranslator.idleLimit / 1_000_000) MB of \(runaway) events without output")
        } else if let translator, translator.looping {
            parts.append("cut off a loop: \(translator.lastOutput) kept repeating itself")
        } else if let translator, translator.capped {
            parts.append("cut off at \(translator.outputLimit / 1000) KB of output")
        }
        if let translator, translator.promptTokens > 0 {
            parts.append("cached \(translator.cachedTokens)/\(translator.promptTokens) tokens")
            parts.append("out \(translator.outputTokens) tokens, \(translator.reasoningTokens) reasoning")
        }
        return parts.isEmpty ? "" : " (" + parts.joined(separator: ", ") + ")"
    }

    public init(config: HarnessConfig, llmKey: String?, agentAPIKey: String, journal: Journal, usageURL: URL?, broker: ActionBroker? = nil, macScripts: MacScriptBroker? = nil, secrets: SecretVault? = nil, tasks: BackgroundTasks? = nil, widgets: WidgetLibrary? = nil, widgetRunner: ActionBroker? = nil, uploads: UploadStore? = nil, automations: Automations? = nil, agents: CustomAgents? = nil, integrations: Integrations? = nil, missions: Missions? = nil, timers: ChatTimers? = nil, appHooks: AppHooks? = nil, groups: AgentGroups? = nil) {
        self.config = config
        self.automations = automations
        self.agents = agents
        self.integrations = integrations
        self.uploads = uploads
        self.widgetRunner = widgetRunner
        self.tasks = tasks
        self.widgets = widgets
        self.secrets = secrets
        self.broker = broker
        self.macScripts = macScripts
        self.llmKey = llmKey
        self.journal = journal
        self.chatGPTSockets = ChatGPTSockets(journal: journal)
        self.responseOptionsValue = config.responseOptions
        self.llmValue = LLMPolicy(defaultModel: config.model, allowedModels: config.allowedModels, maxTokens: config.maxTokens, effort: config.effort, provider: config.provider, lanes: LLMPolicy.lanes(config))
        self.usage = UsageCounter(url: usageURL, limit: config.dailyRequestLimit)
        self.bootstrap = GuestScripts.bootstrap(config: config, agentAPIKey: agentAPIKey)
        tools.register("telegram", broker.map { TelegramToolHandler(broker: $0) })
        tools.register("mac", macScripts.map { MacScriptToolHandler(scripts: $0) })
        tools.register("secrets", secrets.map { SecretToolHandler(secrets: $0, journal: journal) })
        tools.register("widgets", tasks.map { WidgetToolHandler(tasks: $0, library: widgets, journal: journal) })
        tools.register("plugins", integrations.map { [weak self] in PluginToolHandler(integrations: $0, secrets: secrets, macMCP: { self?.macMCP }, journal: journal, openURL: { url in self?.openURL?(url) }, gmail: { self?.gmailConnector }) })
        tools.register("media", MediaToolHandler(journal: journal))
        if config.internet {
            tools.register("web", WebToolHandler(journal: journal, images: ProxyServer.imageEndpoint(config: config, llmKey: llmKey, secrets: secrets)))
        }
        if tasks != nil || automations != nil || agents != nil {
            tools.register("tasks", TaskToolHandler(tasks: tasks, automations: automations, agents: agents, missions: missions, timers: timers, appHooks: appHooks, groups: groups, account: { [weak broker] tool in broker?.account?(tool) }))
        }
    }

    static func guestLogLine(_ line: String) -> String? {
        if line.contains(PluginInstallProgress.marker) {
            return nil
        }
        guard line.hasPrefix("hermes: ") else {
            return line
        }
        let text = line.dropFirst("hermes: ".count)
        if text.hasPrefix("tar: Ignoring unknown extended header") || text.first.map({ "┌├│└".contains($0) }) == true {
            return nil
        }
        return "agent: " + text
    }

    static func dropsServiceTier(status: Int, error: String?) -> String? {
        let text = (error ?? "").lowercased()
        if status == 429 {
            return "rate or usage limit"
        }
        if status == 400 || status == 403, text.contains("service_tier") || text.contains("priority") || text.contains("unsupported") {
            return "tier not supported"
        }
        return nil
    }

    static let imageKeyName = "OPENAI_API_KEY"

    static func imageEndpoint(config: HarnessConfig, llmKey: String?, secrets: SecretVault?) -> (() -> Result<(url: URL, token: String, model: String), HarnessFailure>)? {
        let model = config.model
        let responses = URL(string: ChatGPTAccount.resource + "/responses")!
        if let llmKey, let base = URL(string: config.llmBaseURL), base.host == "api.openai.com", config.provider != "chatgpt" {
            return { .success((base.appendingPathComponent("responses"), llmKey, model)) }
        }
        return {
            guard let key = secrets?.values[ProxyServer.imageKeyName], !key.isEmpty else {
                return .failure(HarnessFailure("Image generation needs an OpenAI API key (a ChatGPT plan sign-in doesn't include it). Ask the user for one with mcp__secrets__request_secret named \(ProxyServer.imageKeyName) (from platform.openai.com/api-keys), then call generate_image again."))
            }
            return .success((responses, key, config.provider == "chatgpt" || config.provider == "openai" ? model : "gpt-5"))
        }
    }

    public func quickCompletion(system: String, user: String, maxTokens: Int = 60, timeout: Int = 25, effort: String = "low", model: String? = nil, cacheKey: String? = nil, onDelta: ((String) -> Void)? = nil) -> Result<String, HarnessFailure> {
        var pair: [Int32] = [0, 0]
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0 else {
            return .failure(HarnessFailure("could not reach the model", retryable: true))
        }
        let fd = pair[0]
        defer { close(fd) }
        accept(fd: pair[1])
        var wait = timeval(tv_sec: timeout, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        var payload: [String: Any] = ["model": model ?? config.model, "stream": onDelta != nil, "max_tokens": maxTokens, "reasoning_effort": effort, "messages": [["role": "system", "content": system], ["role": "user", "content": user]]]
        if let cacheKey {
            payload["prompt_cache_key"] = cacheKey
        }
        guard let body = try? JSONSerialization.data(withJSONObject: payload) else {
            return .failure(HarnessFailure("could not encode the request"))
        }
        let head = "POST /llm/v1/chat/completions HTTP/1.1\r\nHost: harness\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        let request = Data(head.utf8) + body
        let sent = request.withUnsafeBytes { buffer -> Bool in
            var offset = 0
            while offset < buffer.count {
                let written = write(fd, buffer.baseAddress!.advanced(by: offset), buffer.count - offset)
                if written <= 0 {
                    return false
                }
                offset += written
            }
            return true
        }
        guard sent else {
            return .failure(HarnessFailure("the model didn't answer", retryable: true))
        }
        let source = FileDescriptorSource(fd: fd)
        let reader = HTTPRequestReader(source: source)
        let sse = SSEReply()
        var status = 0
        let read: HTTPResponse?
        if let onDelta {
            read = try? reader.readResponse(streaming: { chunk in
                if status == 200 {
                    sse.feed(chunk, onDelta: onDelta)
                }
            }, head: { head in
                status = head.status
            })
        } else {
            read = try? reader.readResponse()
        }
        guard let response = read, !source.stalled else {
            return .failure(HarnessFailure("the model didn't answer", retryable: true))
        }
        guard response.status == 200 else {
            return .failure(HarnessFailure(AgentLink.errorMessage(response.body), retryable: response.status >= 500))
        }
        if let failure = sse.error {
            return .failure(HarnessFailure(failure, retryable: true))
        }
        let text = (onDelta == nil ? AgentLink.replyText(response.body) : sse.text).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? .failure(HarnessFailure("the model returned nothing", retryable: true)) : .success(text)
    }

    static let requestWait = 60
    static let replyWait = 60
    static let apiIdleTimeout: TimeInterval = 300

    public func accept(fd: Int32, privileged: Bool = false) {
        var receive = timeval(tv_sec: ProxyServer.requestWait, tv_usec: 0)
        var send = timeval(tv_sec: ProxyServer.replyWait, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &receive, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &send, socklen_t(MemoryLayout<timeval>.size))
        connectionQueue.async { [self] in
            serve(fd: fd, privileged: privileged)
            close(fd)
        }
    }

    func serve(fd: Int32) {
        serve(fd: fd, privileged: false)
    }

    func serve(fd: Int32, privileged: Bool) {
        let reader = HTTPRequestReader(source: FileDescriptorSource(fd: fd))
        let writer = SocketWriter(fd: fd)
        do {
            guard var request = try reader.readRequest() else { return }
            request.privileged = privileged
            handle(request, writer: writer)
        } catch {
            journal.log("proxy", "bad request: \(error)")
            writer.respondJSON(status: 400, ["error": "bad request"])
        }
    }

    static var maxHarnessCalls = 32

    private func enterHarness() -> Bool {
        harnessLock.lock()
        defer { harnessLock.unlock() }
        guard harnessCalls < ProxyServer.maxHarnessCalls else {
            return false
        }
        harnessCalls += 1
        return true
    }

    private func leaveHarness() {
        harnessLock.lock()
        harnessCalls -= 1
        harnessLock.unlock()
    }

    public func handle(_ request: HTTPRequest, writer: SocketWriter) {
        let path = request.path
        if path.hasPrefix("/harness/") {
            let light = (request.method != "POST" && path != "/harness/widgets/next") || path == "/harness/log"
            if !light {
                guard enterHarness() else {
                    journal.log("proxy", "busy: \(ProxyServer.maxHarnessCalls) tool calls already waiting; refused \(request.method) \(path)")
                    writer.respondJSON(status: 503, ["ok": false, "error": "Dictator is busy with \(ProxyServer.maxHarnessCalls) other tool calls; try again in a moment"])
                    return
                }
            }
            defer {
                if !light {
                    leaveHarness()
                }
            }
            handleHarness(request, writer: writer)
        } else if path.hasPrefix("/llm/") {
            guard let llmKey else {
                journal.log("proxy", "no model key in this mode, refusing \(request.method) \(path)")
                writer.respondJSON(status: 403, ["error": ["message": "the harness has no model key in this mode", "type": "harness_policy"]])
                return
            }
            handleLLM(request, key: llmKey, writer: writer)
        } else {
            journal.log("proxy", "blocked unknown route \(request.method) \(path)")
            writer.respondJSON(status: 404, ["error": "unknown route"])
        }
    }

    static let rootOnly: Set<String> = ["/harness/egress", "/harness/guardian/next", "/harness/guardian/result", "/harness/guardian/claim"]
    private var rootSeen = Set<String>()

    private func handleHarness(_ request: HTTPRequest, writer: SocketWriter) {
        if ProxyServer.rootOnly.contains(request.path) {
            guard request.privileged else {
                journal.log("guard", "refused \(request.method) \(request.path) from an unprivileged VM connection: only root's reserved vsock ports may call it")
                writer.respondJSON(status: 403, ["error": "only Dictator's root services may call this"])
                return
            }
            let who = request.path == "/harness/egress" ? "egress relay" : "guardian"
            harnessLock.lock()
            let first = rootSeen.insert(who).inserted
            harnessLock.unlock()
            if first {
                journal.log("guard", "the root \(who) reached Dictator from a reserved vsock port")
            }
        }
        switch (request.method, request.path) {
        case (_, let path) where path.hasPrefix(ServerlessDeployProxy.routePrefix + "/"):
            guard let serverless, !tools.lockdown() else {
                writer.respondJSON(status: 403, ["ok": false, "description": "Telegram Serverless deploys aren't available in this mode"])
                return
            }
            let running = tools.running()
            let tainted = tools.guardian.map { guardian in running.contains { guardian.isTainted($0) } || guardian.outsideRecently() || guardian.taintedAnywhere() } ?? false
            let reply = serverless.handle(method: request.method, path: path, query: request.query, contentType: request.header("Content-Type"), body: request.body, tainted: tainted)
            writer.respond(status: reply.status, contentType: "application/json", body: reply.body)
        case ("GET", "/harness/bootstrap.sh"):
            writer.respond(status: 200, contentType: "text/x-shellscript", body: Data(bootstrap.utf8))
        case ("POST", "/harness/log"):
            let text = String(data: request.body, encoding: .utf8) ?? ""
            for line in text.split(whereSeparator: \.isNewline) where !line.isEmpty {
                onGuestEvent?(String(line))
                if let shown = ProxyServer.guestLogLine(String(line)) {
                    journal.log("guest", shown)
                }
            }
            writer.respond(status: 204, contentType: "text/plain", body: Data())
        case ("GET", let path) where path.hasPrefix("/harness/uploads/"):
            guard let upload = uploads?.upload(id: String(path.dropFirst("/harness/uploads/".count))) else {
                writer.respondJSON(status: 404, ["ok": false, "error": "no attachment with that id; it may have expired"])
                return
            }
            journal.log("proxy", "attachment \(upload.name) opened in the VM")
            if let guardian = tools.guardian {
                let caller = tools.attribute("open_attachment")
                let session = caller.ambiguous ? guardian.strictest(tools.running()) : (caller.session ?? caller.chat)
                let scoped = guardian.scopedAttachment(session: session ?? InjectionGuard.unattributed, data: upload.data)
                if let session {
                    guardian.noteOutside(session, privateData: !scoped, because: "telegram/open_attachment")
                }
            }
            writer.respondJSON(status: 200, ["ok": true, "result": upload.json])
        case ("GET", let path) where path.hasPrefix("/harness/files/"):
            guard let content = GuestFiles.file(named: String(path.dropFirst("/harness/files/".count)), config: config) else {
                writer.respondJSON(status: 404, ["error": "unknown file"])
                return
            }
            writer.respond(status: 200, contentType: "text/plain; charset=utf-8", body: Data(content.utf8))
        case ("GET", let path) where path.hasPrefix("/harness/tools/"):
            guard let service = ToolCatalog.service(String(path.dropFirst("/harness/tools/".count))) else {
                writer.respondJSON(status: 404, ["error": "unknown tool service"])
                return
            }
            writer.respondJSON(status: 200, tools.lockdown() ? LockdownPolicy.json(service) : service.json)
        case ("GET", "/harness/maintenance.sh"):
            guard let maintenanceScript else {
                writer.respondJSON(status: 404, ["error": "no maintenance task"])
                return
            }
            writer.respond(status: 200, contentType: "text/x-shellscript", body: Data(maintenanceScript.utf8))
        case ("GET", "/harness/secrets.env"):
            writer.respond(status: 200, contentType: "text/plain", body: Data((tools.lockdown() ? "" : secrets?.envFile() ?? "").utf8))
        case ("GET", "/harness/widgets/next"):
            guard let widgetRunner else {
                writer.respondJSON(status: 404, ["error": "widget callbacks are not available"])
                return
            }
            let wait = request.query.flatMap { URLComponents(string: "?" + $0)?.queryItems?.first(where: { $0.name == "wait" })?.value }.flatMap(Double.init) ?? 25
            if let job = widgetRunner.next(wait: min(max(wait, 0), 55)) {
                writer.respondJSON(status: 200, job.json)
            } else {
                writer.respond(status: 204, contentType: "application/json", body: Data())
            }
        case ("POST", "/harness/widgets/result"):
            guard let widgetRunner, let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any], let id = object["id"] as? String else {
                writer.respondJSON(status: 400, ["error": "expected {\"id\", \"ok\", \"result\"|\"error\"}"])
                return
            }
            let outcome: ActionOutcome
            if object["ok"] as? Bool == true {
                outcome = .success((try? JSONSerialization.data(withJSONObject: object["result"] as? String ?? "", options: [.fragmentsAllowed])) ?? Data("\"\"".utf8))
            } else {
                outcome = .failure(object["error"] as? String ?? "the handler failed")
            }
            writer.respondJSON(status: widgetRunner.complete(id: id, result: outcome) ? 200 : 404, ["ok": true])
        case ("GET", "/harness/widget-docs.tar.gz"):
            guard let archive = GuestWidgets.docsArchive, let data = try? Data(contentsOf: archive) else {
                writer.respondJSON(status: 404, ["error": "widget docs are not bundled with this build"])
                return
            }
            writer.respond(status: 200, contentType: "application/gzip", body: data)
        case ("GET", "/harness/widgets/names"):
            writer.respond(status: 200, contentType: "text/plain", body: Data((widgets?.names ?? []).map { $0 + "\n" }.joined().utf8))
        case ("GET", let path) where path.hasPrefix("/harness/widgets/bundle/"):
            guard let bundle = widgets?.bundle(String(path.dropFirst("/harness/widgets/bundle/".count))) else {
                writer.respondJSON(status: 404, ["error": "unknown widget"])
                return
            }
            writer.respond(status: 200, contentType: "application/gzip", body: bundle)
        case ("POST", "/harness/egress"):
            guard let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any], let host = object["host"] as? String else {
                writer.respondJSON(status: 400, ["error": "expected {\"host\": ..., \"port\": ...}"])
                return
            }
            if ServerlessDeployProxy.blocksEgress(host) {
                writer.respondJSON(status: 200, ["allow": false])
                return
            }
            let allow = tools.guardian?.egress(host: host, port: (object["port"] as? NSNumber)?.intValue ?? 443, dns: object["dns"] as? Bool ?? false, running: tools.running(), process: ProxyServer.egressProcess(object["process"])) ?? true
            writer.respondJSON(status: 200, ["allow": allow])
        case ("GET", "/harness/guardian/next"):
            guard let guardianRunner else {
                writer.respondJSON(status: 403, ["error": "not the guardian"])
                return
            }
            let wait = request.query.flatMap { URLComponents(string: "?" + $0)?.queryItems?.first(where: { $0.name == "wait" })?.value }.flatMap(Double.init) ?? 25
            if let job = guardianRunner.next(wait: min(max(wait, 0), 55)) {
                writer.respondJSON(status: 200, job.json)
            } else {
                writer.respond(status: 204, contentType: "application/json", body: Data())
            }
        case ("POST", "/harness/guardian/result"):
            guard let guardianRunner, let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any], let id = object["id"] as? String else {
                writer.respondJSON(status: 403, ["error": "not the guardian"])
                return
            }
            let outcome: ActionOutcome
            if object["ok"] as? Bool == true {
                outcome = .success((try? JSONSerialization.data(withJSONObject: object["result"] as? String ?? "", options: [.fragmentsAllowed])) ?? Data("\"\"".utf8))
            } else {
                outcome = .failure(object["error"] as? String ?? "the check failed")
            }
            writer.respondJSON(status: guardianRunner.complete(id: id, result: outcome) ? 200 : 404, ["ok": true])
        case ("POST", "/harness/builtin"):
            guard let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any], let tool = object["tool"] as? String, !tool.isEmpty else {
                writer.respondJSON(status: 400, ["error": "expected {\"tool\": ..., \"args\": {...}}"])
                return
            }
            guard let guardian = tools.guardian else {
                writer.respondJSON(status: 200, ["allow": true])
                return
            }
            let caller = tools.builtinCaller(agentSession: object["session_id"] as? String ?? "", conversation: object["conversation_id"] as? String ?? "", running: tools.running())
            let refusal = guardian.builtin(session: caller.session, scope: caller.scope, tool: tool, arguments: object["args"] as? [String: Any] ?? [:], callId: object["tool_call_id"] as? String ?? "")
            writer.respondJSON(status: 200, refusal.map { ["allow": false, "message": $0] } ?? ["allow": true])
        case ("GET", "/harness/ping"):
            writer.respond(status: 200, contentType: "text/plain", body: Data("pong\n".utf8))
        case ("POST", let path) where path.hasPrefix("/harness/"):
            let parts = path.dropFirst("/harness/".count).split(separator: "/", maxSplits: 1).map(String.init)
            guard parts.count == 2, let reply = ToolCallScope.run({ tools.call(service: parts[0], tool: parts[1], body: request.body) }) else {
                writer.respondJSON(status: 404, ["error": "unknown harness route"])
                return
            }
            if parts[0] != "telegram" {
                journal.log("tools", ProxyServer.toolLine(service: parts[0], tool: parts[1], reply: reply))
            }
            writer.respondJSON(status: 200, reply.body)
        default:
            writer.respondJSON(status: 404, ["error": "unknown harness route"])
        }
    }

    public static let secretWait: TimeInterval = 170

    static func egressProcess(_ value: Any?) -> EgressProcess? {
        guard let object = value as? [String: Any] else {
            return nil
        }
        let window = (object["window"] as? String ?? "").filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        return EgressProcess(window: String(window.prefix(32)), known: object["known"] as? Bool ?? false, label: String((object["label"] as? String ?? "").prefix(160)), live: object["live"] as? Bool ?? true, fetchOnly: object["fetch"] as? Bool ?? false)
    }

    static func toolLine(service: String, tool: String, reply: ToolReply) -> String {
        if reply.body["ok"] as? Bool == false {
            let error = (reply.body["error"] as? String ?? "failed").replacingOccurrences(of: "\n", with: " ")
            return "\(service)/\(tool) ← error: \(error.prefix(160))"
        }
        return "\(service)/\(tool) ← ok"
    }

    public static let clientHeader = "X-Harness-Client"

    static func previousToolCalls(_ body: Data) -> String? {
        return ((try? JSONSerialization.jsonObject(with: body)) as? [String: Any]).flatMap(previousToolCalls)
    }

    static func previousToolCalls(_ chat: [String: Any]) -> String? {
        guard let messages = chat["messages"] as? [[String: Any]], let last = messages.lastIndex(where: { $0["role"] as? String == "assistant" }), messages[last...].dropFirst().allSatisfy({ $0["role"] as? String == "tool" }) else {
            return nil
        }
        let names = (messages[last]["tool_calls"] as? [[String: Any]] ?? []).compactMap { call -> String? in
            guard let function = call["function"] as? [String: Any], let name = function["name"] as? String else {
                return nil
            }
            return String(name.prefix(60)) + target(of: name, function["arguments"])
        }
        return names.isEmpty ? nil : names.joined(separator: ", ")
    }

    static let targetedTools: Set<String> = ["skill_view", "tool_call", "call_tool", "tool_describe"]

    static func target(of name: String, _ arguments: Any?) -> String {
        guard targetedTools.contains(name), let raw = arguments as? String, let object = (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? [String: Any] else {
            return ""
        }
        let entries = (object["calls"] as? [Any])?.compactMap { entry -> String? in
            let call = entry as? [String: Any] ?? (entry as? String).flatMap { (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any] }
            return call?["name"] as? String
        } ?? [(object["name"] ?? object["tool"] ?? object["tool_name"]) as? String].compactMap { $0 }
        let clean = entries.prefix(4).map { String($0.filter { $0.isASCII && ($0.isLetter || $0.isNumber || "._/-".contains($0)) }.prefix(48)) }.filter { !$0.isEmpty }
        return clean.isEmpty ? "" : "(\(clean.joined(separator: "+")))"
    }

    static func clientLabel(_ request: HTTPRequest) -> String {
        let name = String((request.header(clientHeader) ?? "").filter { $0.isLetter || $0.isNumber || $0 == "-" }.prefix(24))
        return name.isEmpty ? "" : " from \(name)"
    }

    public func updateDailyLimit(_ value: Int) {
        usage.updateLimit(value)
        journal.log("llm", "daily limit is now \(value) requests")
    }

    public func updateModel(_ model: String, effort: String, lanes: [AgentLane: LLMPolicy.LaneRoute] = [:]) {
        llmLock.lock()
        llmValue = LLMPolicy(defaultModel: model, allowedModels: [], maxTokens: llmValue.maxTokens, effort: effort, provider: llmValue.provider, lanes: lanes)
        llmLock.unlock()
        journal.log("llm", "now using \(model)\(effort.isEmpty ? "" : " with \(effort) effort")")
    }

    private func handleLLM(_ request: HTTPRequest, key: String, writer: SocketWriter) {
        let llm = self.llm
        let provider = llm.provider
        switch llm.decide(path: request.path, method: request.method, body: request.body, efforts: { [weak self] model in self?.modelEfforts(provider, model) }) {
        case let .reject(status, message):
            if status != 404 {
                journal.log("llm", "rejected \(request.method) \(request.path): \(message)")
            }
            writer.respondJSON(status: status, ["error": ["message": message, "type": "harness_policy"]])
        case let .forward(upstreamPath, body, rewrittenModel):
            let isCompletion = upstreamPath == "chat/completions"
            if isCompletion, ProxyServer.isBackgroundMemoryCall(request.body), !memoryCalls.allow() {
                if memoryCalls.shouldReport() {
                    journal.log("llm", "deep memory made \(ProxyServer.memoryCallsPerHour) model requests this hour; holding the rest until the hour passes so chats keep their budget")
                }
                writer.respondJSON(status: 429, ["error": ["message": "deep memory's hourly model budget is used up; try again later", "type": "rate_limit_exceeded"]])
                return
            }
            if isCompletion {
                let (allowed, count) = usage.consume()
                guard allowed else {
                    let limit = usage.currentLimit
                    journal.log("llm", "daily limit of \(limit) requests reached")
                    writer.respondJSON(status: 429, ["error": ["message": "Dictator daily limit of \(limit) AI requests is used up. Raise it in Dictator → Model, or it resets at midnight.", "type": "harness_policy"]])
                    return
                }
                if let rewrittenModel {
                    if rewrittenModel != config.model {
                        journal.log("llm", "model \(rewrittenModel.isEmpty ? "<none>" : rewrittenModel) is not allowed, using \(llm.defaultModel)")
                    }
                }
                let chat = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
                journal.log("llm", "request #\(count) today → \(upstreamPath) (\(body.count) bytes)\(ProxyServer.clientLabel(request))\(ProxyServer.previousToolCalls(chat).map { " after \($0)" } ?? "")")
                if let onCompletionRequest {
                    onCompletionRequest(secrets?.redact(body) ?? body)
                }
                if let onToolResults {
                    let secrets = self.secrets
                    let items = ToolIO.latest(chat) { text in
                        secrets.map { String(decoding: $0.redact(Data(text.utf8)), as: UTF8.self) } ?? text
                    }
                    if !items.isEmpty {
                        onToolResults(items)
                    }
                }
            }
            if config.provider == "chatgpt" {
                forwardToChatGPT(request, upstreamPath: upstreamPath, body: body, isCompletion: isCompletion, writer: writer)
                return
            }
            guard var url = URL(string: config.llmBaseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/" + upstreamPath) else {
                writer.respondJSON(status: 500, ["error": ["message": "bad upstream url"]])
                return
            }
            if let query = request.query, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                components.percentEncodedQuery = query
                url = components.url ?? url
            }
            var upstream = URLRequest(url: url)
            upstream.httpMethod = request.method
            for (name, value) in request.headers where ["content-type", "accept", "user-agent"].contains(name.lowercased()) {
                upstream.setValue(value, forHTTPHeaderField: name)
            }
            for (name, value) in config.llmProvider?.headers(key: key) ?? [("Authorization", "Bearer \(key)")] {
                upstream.setValue(value, forHTTPHeaderField: name)
            }
            if request.method != "GET" {
                let redacted = secrets?.redact(body) ?? body
                if redacted != body {
                    journal.log("secrets", "removed secret values from a model request")
                }
                upstream.httpBody = redacted
            }
            let watched = LocalModelMonitor.watches(provider: config.llmProvider, baseURL: config.llmBaseURL)
            if watched, isCompletion, let health = localModel?.current(), health.kind == .notRunning || health.kind == .otherAddress {
                journal.log("llm", "← 503 without asking: \(health.message ?? "the local model isn't running")")
                writer.respondJSON(status: 503, ProxyServer.localModelError(health))
                return
            }
            let started = Date()
            let provider = config.llmProvider
            let baseURL = config.llmBaseURL
            let monitor = watched ? localModel : nil
            let result = UpstreamFetcher.fetch(upstream, writer: writer, mode: .stream, idleTimeout: isCompletion ? ProxyServer.apiIdleTimeout : nil, transportFailure: provider.flatMap { provider in
                monitor.map { monitor in
                    { _ in
                        let health = LocalModelHealth.notRunning(provider: provider, baseURL: baseURL)
                        monitor.note(health)
                        return (503, ProxyServer.localModelError(health))
                    }
                }
            })
            if let monitor, let provider, result.status >= 400, let text = result.errorText, LocalModelHealth.noModelLoaded(text) {
                monitor.note(LocalModelHealth.noModel(provider: provider))
            }
            if isCompletion || result.status >= 400 {
                journal.log("llm", "← \(result.status) \(result.bytes) bytes in \(String(format: "%.1f", Date().timeIntervalSince(started)))s\(result.error.map { " error: \(HarnessMessage.diagnostic($0))" } ?? "")\(result.errorText.map { ": " + String(decoding: secrets?.redact(Data($0.utf8)) ?? Data($0.utf8), as: UTF8.self).replacingOccurrences(of: "\n", with: " ") } ?? "")")
            }
            if result.status == 400, isCompletion, let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] {
                let fields = object.filter { $0.key != "messages" && $0.key != "tools" }.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: " ").replacingOccurrences(of: "\n", with: " ")
                journal.log("llm", "rejected request settings: \(fields.prefix(600))")
            }
            if result.status == 401 {
                journal.log("llm", "the provider rejected the model key; store the right one with: agent-harness secret set llm")
            }
        }
    }

    func refreshChatGPTModels(base: String, token: String) {
        guard let url = URL(string: base + "/models"), chatGPTModels.beginRefresh() else {
            return
        }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let configuration = UpstreamFetcher.configuration()
        if let classes = UpstreamFetcher.protocolClasses {
            configuration.protocolClasses = classes
        }
        let session = URLSession(configuration: configuration)
        let models = chatGPTModels
        session.dataTask(with: request) { data, response, _ in
            if (response as? HTTPURLResponse)?.statusCode == 200, let data {
                models.store(data)
            }
            models.endRefresh()
            session.finishTasksAndInvalidate()
        }.resume()
    }

    private func forwardToChatGPT(_ request: HTTPRequest, upstreamPath: String, body: Data, isCompletion: Bool, writer: SocketWriter) {
        guard let chatGPT else {
            writer.respondJSON(status: 503, ["error": ["message": "ChatGPT sign-in isn't set up in this mode", "type": "harness_policy"]])
            return
        }
        let token: String
        switch chatGPT.accessToken() {
        case let .success(value):
            token = value
        case let .failure(error):
            journal.log("llm", "ChatGPT: \(error.message)")
            writer.respondJSON(status: error.retryable ? 503 : 401, ["error": ["message": error.message, "type": "chatgpt"]])
            return
        }
        let base = ProxyServer.chatGPTBase
        var upstream: URLRequest
        var mode: UpstreamFetcher.Mode
        var translating: ResponsesStreamTranslator?
        var socketRequest: [String: Any]?
        var loopFingerprint = ""
        if isCompletion {
            guard let chat = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else {
                writer.respondJSON(status: 400, ["error": ["message": "request body is not a json object", "type": "harness_policy"]])
                return
            }
            let translated = ResponsesBridge.request(fromChat: chat, options: responseOptions)
            upstream = URLRequest(url: URL(string: base + "/responses")!)
            upstream.httpMethod = "POST"
            upstream.setValue("application/json", forHTTPHeaderField: "Content-Type")
            upstream.setValue("text/event-stream", forHTTPHeaderField: "Accept")
            journal.log("llm", ResponsesBridge.fingerprint(chat: chat, translated: translated))
            if let key = translated["prompt_cache_key"] as? String {
                upstream.setValue(key, forHTTPHeaderField: "session_id")
                upstream.setValue(key, forHTTPHeaderField: "conversation_id")
                if let state = turnState(for: key, startsTurn: ProxyServer.previousToolCalls(chat) == nil) {
                    upstream.setValue(state, forHTTPHeaderField: ProxyServer.turnStateHeader)
                }
            }
            let data = (try? JSONSerialization.data(withJSONObject: translated)) ?? Data()
            let redacted = secrets?.redact(data) ?? data
            if redacted != data {
                journal.log("secrets", "removed secret values from a model request")
            }
            upstream.httpBody = redacted
            socketRequest = (try? JSONSerialization.jsonObject(with: redacted)) as? [String: Any]
            loopFingerprint = LoopCuts.fingerprint(chat: chat)
            let retried = loopCuts.take(loopFingerprint)
            if retried {
                journal.log("llm", "the same request came again after a loop was cut; letting this answer run to the output cap")
            }
            let translator = ResponsesStreamTranslator(streaming: chat["stream"] as? Bool ?? false, model: chat["model"] as? String ?? "", outputLimit: ResponsesStreamTranslator.outputLimit(maxTokens: ((chat["max_tokens"] ?? chat["max_completion_tokens"]) as? NSNumber)?.intValue), loopGuard: !retried)
            translating = translator
            mode = .translate(translator)
        } else if upstreamPath == "models" {
            if let cached = chatGPTModels.cached() {
                writer.writeHead(status: 200, headers: [("Content-Type", "application/json")], contentLength: cached.body.count)
                writer.write(cached.body)
                if cached.stale {
                    refreshChatGPTModels(base: base, token: token)
                }
                return
            }
            upstream = URLRequest(url: URL(string: base + "/models")!)
            upstream.httpMethod = "GET"
            let models = chatGPTModels
            mode = .buffered(transform: { data in
                models.store(data)
                return ResponsesBridge.models(fromResponse: data)
            })
        } else {
            writer.respondJSON(status: 404, ["error": ["message": "ChatGPT plan sign-in supports chat and models only", "type": "harness_policy"]])
            return
        }
        upstream.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let conversation = upstream.value(forHTTPHeaderField: "session_id")
        if isCompletion, let conversation, chatGPTGiveUps.justGaveUp(conversation) {
            journal.log("llm", "← ChatGPT gave up on this conversation \(Int(ChatGPTGiveUps.window))s ago or less; answered the repeat with the same error instead of waiting again")
            ProxyServer.respondNotAnswering(writer)
            return
        }
        let started = Date()
        if isCompletion, let translator = translating, let socketRequest, UpstreamFetcher.protocolClasses == nil, webSocketsEnabled(), !chatGPTSockets.isPaused {
            if streamOverChatGPTSocket(base: base, token: token, request: socketRequest, writer: writer, translator: translator, started: started) {
                if translator.looping {
                    loopCuts.record(loopFingerprint)
                }
                return
            }
            translating = ResponsesStreamTranslator(streaming: translator.streaming, model: translator.model, outputLimit: translator.outputLimit, loopGuard: translator.loopGuard)
            if let fresh = translating {
                mode = .translate(fresh)
            }
        }
        let idleTimeout = isCompletion ? ProxyServer.chatGPTIdleTimeout : nil
        var result = UpstreamFetcher.fetch(upstream, writer: writer, mode: mode, firstByteTimeout: isCompletion ? ProxyServer.chatGPTFirstByteTimeout : nil, idleTimeout: idleTimeout)
        var attempt = 1
        while result.stalled {
            if writer.peerClosed {
                journal.log("llm", "← the agent hung up while ChatGPT was silent; not retrying")
                return
            }
            guard attempt < ProxyServer.chatGPTAttempts, let previous = translating else {
                journal.log("llm", "← ChatGPT sent nothing for \(Int(ProxyServer.chatGPTFirstByteTimeout))s, \(attempt) attempts; giving up")
                conversation.map { chatGPTGiveUps.record($0) }
                ProxyServer.respondNotAnswering(writer)
                return
            }
            attempt += 1
            journal.log("llm", "ChatGPT sent nothing for \(Int(ProxyServer.chatGPTFirstByteTimeout))s; retrying (attempt \(attempt))")
            let translator = ResponsesStreamTranslator(streaming: previous.streaming, model: previous.model, outputLimit: previous.outputLimit, loopGuard: previous.loopGuard)
            translating = translator
            result = UpstreamFetcher.fetch(upstream, writer: writer, mode: .translate(translator), firstByteTimeout: ProxyServer.chatGPTFirstByteTimeout, idleTimeout: idleTimeout)
        }
        if isCompletion, let conversation {
            keepTurnState(result.turnState, for: conversation)
        }
        if result.idled {
            journal.log("llm", "ChatGPT stopped sending for \(Int(ProxyServer.chatGPTIdleTimeout))s in the middle of an answer; ended it with an error")
            conversation.map { chatGPTGiveUps.record($0) }
        }
        if isCompletion, let reason = ProxyServer.dropsServiceTier(status: result.status, error: result.errorText), dropServiceTier() {
            journal.log("llm", "priority speed turned off until Dictator restarts: the ChatGPT plan answered \(result.status) (\(reason))")
        }
        if translating?.looping == true {
            loopCuts.record(loopFingerprint)
        }
        if isCompletion || result.status >= 400 {
            journal.log("llm", "← ChatGPT \(result.status) \(result.bytes) bytes in \(String(format: "%.1f", Date().timeIntervalSince(started)))s\(translating.map { $0.streaming ? ", streamed" : ", not streamed" } ?? "")\(upstream.value(forHTTPHeaderField: ProxyServer.turnStateHeader) != nil ? ", same route" : "")\(ProxyServer.timing(result, translating))\(result.errorText.map { ": " + $0.replacingOccurrences(of: "\n", with: " ") } ?? "")")
        }
    }
}

final class LoopCuts {
    static let window: TimeInterval = 120
    private let lock = NSLock()
    private var cuts: [String: Date] = [:]

    static func fingerprint(_ body: Data) -> String {
        return SHA256.hash(data: body).prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    static func fingerprint(chat: [String: Any]) -> String {
        return fingerprint((try? JSONSerialization.data(withJSONObject: (chat["messages"] as? [Any]) ?? [Any](), options: [.sortedKeys])) ?? Data())
    }

    func record(_ fingerprint: String, now: Date = Date()) {
        guard !fingerprint.isEmpty else {
            return
        }
        lock.lock()
        cuts = cuts.filter { now.timeIntervalSince($0.value) < LoopCuts.window }
        cuts[fingerprint] = now
        lock.unlock()
    }

    func take(_ fingerprint: String, now: Date = Date()) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let stamp = cuts.removeValue(forKey: fingerprint) else {
            return false
        }
        return now.timeIntervalSince(stamp) < LoopCuts.window
    }
}

final class ChatGPTModelList {
    static let fresh: TimeInterval = 10 * 60
    static let usable: TimeInterval = 24 * 60 * 60
    private let lock = NSLock()
    private var body: Data?
    private var stamp = Date.distantPast
    private var refreshing = false

    func cached(now: Date = Date()) -> (body: Data, stale: Bool)? {
        lock.lock()
        defer { lock.unlock() }
        let age = now.timeIntervalSince(stamp)
        guard let body, age < ChatGPTModelList.usable else {
            return nil
        }
        return (body, age >= ChatGPTModelList.fresh)
    }

    func store(_ response: Data, now: Date = Date()) {
        guard !ResponsesBridge.modelIds(fromResponse: response).isEmpty else {
            return
        }
        let listed = ResponsesBridge.models(fromResponse: response)
        lock.lock()
        body = listed
        stamp = now
        lock.unlock()
    }

    func beginRefresh() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !refreshing else {
            return false
        }
        refreshing = true
        return true
    }

    func endRefresh() {
        lock.lock()
        refreshing = false
        lock.unlock()
    }
}

final class ChatGPTGiveUps {
    static let window: TimeInterval = 3
    private let lock = NSLock()
    private var stamps: [String: Date] = [:]

    func record(_ conversation: String, now: Date = Date()) {
        lock.lock()
        defer { lock.unlock() }
        stamps = stamps.filter { now.timeIntervalSince($0.value) < ChatGPTGiveUps.window }
        stamps[conversation] = now
    }

    func justGaveUp(_ conversation: String, now: Date = Date()) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let stamp = stamps[conversation] else {
            return false
        }
        return now.timeIntervalSince(stamp) < ChatGPTGiveUps.window
    }
}

final class RateWindow {
    private let limit: Int
    private let window: TimeInterval
    private let lock = NSLock()
    private var stamps: [Date] = []
    private var reported: Date?

    init(limit: Int, window: TimeInterval) {
        self.limit = limit
        self.window = window
    }

    func allow(now: Date = Date()) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        stamps.removeAll { now.timeIntervalSince($0) >= window }
        guard stamps.count < limit else {
            return false
        }
        stamps.append(now)
        return true
    }

    func shouldReport(now: Date = Date()) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard reported.map({ now.timeIntervalSince($0) >= window }) ?? true else {
            return false
        }
        reported = now
        return true
    }
}
