import Foundation
import Security

public enum HarnessPhase: String {
    case notProvisioned
    case stopped
    case provisioning
    case installingPlugin
    case starting
    case ready
    case failed
}

public final class Harness {
    public let paths: HarnessPaths
    public let journal: Journal
    public let incidents: HarnessIncidents
    public let broker: ActionBroker
    public let uploads = UploadStore()
    public let widgetRunner: ActionBroker
    let secrets: SecretStore
    public let vault: SecretVault
    public let rememberedAnswers: RememberedAnswers
    public private(set) var tasks: BackgroundTasks!
    public private(set) var pending: PendingRequests!
    public private(set) var automations: Automations!
    public private(set) var goals: ChatGoals!
    public private(set) var updates: AppUpdates?
    public private(set) var loops: ChatLoops!
    public private(set) var localModel: LocalModelMonitor!
    public private(set) var timers: ChatTimers!
    public private(set) var recipes: TurnRecipes!
    public private(set) var toolLearning: ToolLearning!
    public private(set) var agents: CustomAgents!
    public private(set) var groups: AgentGroups!
    public private(set) var appHooks: AppHooks!
    public let dictationRoutes = DictationRouteHook()
    public let setupRoutes = SetupRouteHook()
    lazy var pairingKeys = SealKey(secrets: secrets, account: PairingSeal.keyAccount)
    var activeSealValue: StateSeal?
    var deferredPairingMigrationValue = false
    var pairingRenewalValue = false
    var pairingDeclinesValue = 0
    var pairingDeclinedAtValue: Date?
    var setupNetworkProblemValue: String?
    public private(set) var missions: Missions!
    public private(set) var memory: UserMemory!
    public private(set) var deepMemory: DeepMemory!
    public private(set) var appUsage: UsageLog!
    var reviewingMemory = false
    public private(set) var integrations: Integrations!
    public private(set) var macMCP: MacMCPServers!
    public private(set) var telegramBot: TelegramBotRunner!
    let stateLock = NSLock()
    var machine: HarnessVirtualMachine?
    var currentMachine: HarnessVirtualMachine?
    var currentLink: AgentLink?
    var pendingRestart: [String]?
    var lockdownValue: Bool?
    var defaultPluginFailures = PluginFailures(url: nil)
    var pendingDiskPlugins = PendingDiskPlugins(url: nil)
    var defaultBatchFailed = false
    var currentProxy: ProxyServer?
    var phaseValue: HarnessPhase
    private var detailValue = ""
    private var progressValue: Double?
    private var setupValue: SetupProgress?
    var bootTimeouts = 0
    private var pluginInstallValue: PluginInstallProgress?
    private var pluginInstallCancelled = false
    private var pairingRequestedValue = false
    private var pairingDeclinedValue = false
    private var chatTitles: [String: String] = [:]
    private var clientServers: [ClientServer] = []
    private let clientServersLock = NSLock()
    private var controlGeneration = 0
    private var signalSources: [DispatchSourceSignal] = []
    public var handlesSignals = true
    public var confirmMacScript: (MacConfirmation) -> Bool = { _ in false }
    public let injectionGuard = InjectionGuard()
    public let integrity = IntegrityWatch()
    public let guardianRunner: ActionBroker
    public var onCredentialsChanged: (() -> Void)?
    public var onPhaseChange: (() -> Void)?
    public var onPluginInstallProgress: ((PluginInstallProgress?) -> Void)?
    public var onPairingChanged: (() -> Void)?
    public var onUnresponsive: (() -> Void)?
    public var onShowWindow: ((String) -> Void)?
    public var onRestartRequested: (() -> Void)?
    public var keyValidator = LLMKeyValidator()
    public let modelEffortStore = ModelEffortStore()
    public lazy var chatGPT: ChatGPTAccount = watching(ChatGPTAccount(store: KeychainChatGPTStore(secrets: secrets), journal: journal))
    public lazy var chatGPTSignIn = ChatGPTSignIn(account: chatGPT) { url in Harness.open(url) }
    public lazy var gmail = GoogleAccount(service: "gmail", title: "Gmail", scopes: GmailAPI.scopes, client: { [weak self] in self.flatMap { GoogleOAuthClient.load(file: $0.paths.googleOAuth) } }, secrets: secrets, journal: journal)
    public lazy var gmailSignIn = GoogleSignIn(account: gmail) { url in Harness.open(url) }
    public lazy var hermesReleases = HermesReleases(cacheURL: paths.root.appendingPathComponent("hermes-release.json"))
    var agentInstallValue: AgentInstall?
    var updateRunning = false
    let configLock = NSLock()
    private let configWriteLock = NSLock()
    var configCache: (stamp: String, config: HarnessConfig)?
    private var pluginsCache: (stamp: String, store: PluginStore)?
    private(set) var configReads = 0
    var storageMoving = false
    public var onAgentBehind: ((HermesRelease) -> Void)?
    public var onGoogleChanged: (() -> Void)?
    public lazy var phoneCalls = PhoneCalls(provider: BlandProvider(), secrets: secrets, url: paths.root.appendingPathComponent("phone.json"), journal: journal)

    public static let provisionStallTimeout: TimeInterval = 600
    public static let provisionAttempts = 3
    public static let maintenanceTimeout: TimeInterval = 2400

    public init(paths: HarnessPaths = HarnessPaths(), secrets: SecretStore = SecretStore()) throws {
        self.paths = paths
        self.secrets = secrets
        self.vault = SecretVault(store: secrets)
        signal(SIGPIPE, SIG_IGN)
        Harness.raiseFileLimit()
        try paths.prepare()
        self.journal = Journal(url: paths.journal)
        self.incidents = HarnessIncidents(url: paths.incidents, journal: journal)
        self.rememberedAnswers = RememberedAnswers(url: paths.root.appendingPathComponent("remembered-answers.json"), journal: journal)
        self.broker = ActionBroker(journal: journal)
        self.widgetRunner = ActionBroker(journal: journal, timeouts: [:])
        self.guardianRunner = ActionBroker(journal: journal, timeouts: [:])
        broker.transfer = FileTransfer.standard(paths: paths)
        broker.transfer?.startSweeping(journal: journal)
        self.phaseValue = paths.isProvisioned ? .stopped : .notProvisioned
        let permissionsURL = paths.telegramPermissions
        broker.policy = { TelegramPermissions.policy(from: permissionsURL) }
        pending = PendingRequests(url: paths.pendingRequests, journal: journal)
        tasks = BackgroundTasks(url: paths.backgroundTasks, journal: journal, broker: broker) { [weak self] in
            guard let self else { return nil }
            self.stateLock.lock()
            defer { self.stateLock.unlock() }
            return self.currentLink
        }
        tasks.onGaveUp = { [weak self] task in
            self?.incidents.report(CoreL10n.tr("notice.a.background.task.gave.up"), CoreL10n.tr("notice.was.interrupted.by.restarts.retry.it.from.the.chat.when", CoreL10n.argument(task.id), CoreL10n.argument(task.title), CoreL10n.argument(task.attempts)), lasting: true) //TODOLANG
        }
        tasks.review = { [weak self] task, report in
            guard let self, (try? self.loadConfig())?.reviewReports ?? true, let proxy = self.currentProxy else {
                return nil
            }
            switch proxy.quickCompletion(system: ReportReview.system, user: ReportReview.prompt(task: task, report: report), maxTokens: 2000, timeout: 180, effort: "medium") {
            case let .success(text):
                let verdict = ReportReview.parse(text)
                if verdict == nil {
                    self.journal.log("tasks", "#\(task.id) reviewer answered without a verdict: \(text.prefix(200))")
                }
                return verdict
            case let .failure(error):
                self.journal.log("tasks", "#\(task.id) reviewer failed: \(error.message)")
                return nil
            }
        }
        vault.onValuesChange = { [weak self] in
            self?.pushSecrets()
        }
        broker.account = { [weak self] tool in
            guard let self else { return nil }
            self.stateLock.lock()
            let link = self.currentLink
            self.stateLock.unlock()
            guard let link else { return nil }
            return self.tasks.callerChat(link, tool: tool)
        }
        broker.caller = { [weak self] tool in
            guard let self else { return ActionCaller() }
            self.stateLock.lock()
            let link = self.currentLink
            self.stateLock.unlock()
            guard let link else { return ActionCaller() }
            return self.tasks.actionCaller(link, tool: tool, agents: self.agents)
        }
        let broker = self.broker
        let runAgent: Automations.Run = { [weak self] key, prompt in
            guard let self else { return .failure(HarnessFailure("Dictator is shutting down")) }
            self.stateLock.lock()
            let link = self.currentLink
            self.stateLock.unlock()
            guard let link else { return .failure(HarnessFailure("the agent isn't running", retryable: true)) }
            self.injectionGuard.noteRunStarted(key)
            defer { self.injectionGuard.noteActive([key]) }
            do {
                return .success(try link.runDetached(key: key, text: prompt, timeout: 600, cancelKey: key, onProgress: { _ in }))
            } catch {
                self.tasks.noteAbandoned(key)
                return .failure(Harness.runFailure(error, link: link))
            }
        }
        agents = CustomAgents(url: paths.root.appendingPathComponent("agents.json"), journal: journal)
        groups = AgentGroups(url: paths.root.appendingPathComponent("groups.json"), journal: journal, agents: agents)
        appHooks = AppHooks(url: paths.root.appendingPathComponent("hooks.json"), inboxURL: paths.root.appendingPathComponent("hook-inbox.json"), journal: journal)
        missions = Missions(url: paths.root.appendingPathComponent("missions.json"), journal: journal)
        tasks.conversation = { [weak self] key in
            guard let self else { return nil }
            return self.agents.conversation(forSession: key) ?? self.missions.chat(forSession: key) ?? self.automations?.chat(forSession: key) ?? self.appHooks?.chat(forSession: key)
        }
        tasks.agent = { [weak self] id in
            return self?.agents.find(id)
        }
        tasks.memberName = { [weak self] key in
            guard CustomAgents.groupChat(forSession: key) != nil else { return nil }
            return self?.agents.agent(forSession: key)?.name
        }
        memory = UserMemory(url: paths.root.appendingPathComponent("memory.json"), journal: journal)
        memory.index = MemoryIndex(url: paths.root.appendingPathComponent("memory-vectors.json"), journal: journal)
        defaultPluginFailures = PluginFailures(url: paths.root.appendingPathComponent("default-plugin-retries.json"))
        pendingDiskPlugins = PendingDiskPlugins(url: paths.root.appendingPathComponent("disk-plugins-pending.json"))
        appUsage = UsageLog(url: paths.root.appendingPathComponent("app-usage.json"), journal: journal)
        deepMemory = DeepMemory(stateURL: paths.root.appendingPathComponent("deep-memory.json"), journal: journal) { [weak self] in
            guard let self else { throw AgentLinkError.notConnected }
            self.stateLock.lock()
            let machine = self.currentMachine
            self.stateLock.unlock()
            guard let machine else { throw AgentLinkError.notConnected }
            return try machine.connectToGuest(port: HarnessPlugins.memoryPort)
        }
        deepMemory.isEnabled = { [weak self] in
            self?.plugins.isInstalled(HarnessPlugins.memoryId) == true
        }
        deepMemory.readLog = { [weak self] lines in
            guard let self else { return .failure(HarnessFailure("the agent is stopping")) }
            return self.vmRun("systemctl show harness-hindsight.service -p NRestarts -p Result -p MemoryCurrent -p MemoryPeak -p ActiveEnterTimestamp; tail -n \(lines) /var/log/harness-hindsight/hindsight.log 2>&1 | tail -c 30000", timeout: 30).map(\.output)
        }
        deepMemory.redact = { [vault] text in
            String(decoding: vault.redact(Data(text.utf8)), as: UTF8.self)
        }
        integrations = Integrations(url: paths.root.appendingPathComponent("integrations.json"), journal: journal)
        macMCP = MacMCPServers(url: paths.root.appendingPathComponent("mcp.json"), journal: journal, tokens: MCPTokenStore(secrets: secrets))
        macMCP.addBuiltIns()
        macMCP.caller = { [weak self] in
            guard let self else {
                return nil
            }
            self.stateLock.lock()
            let link = self.currentLink
            self.stateLock.unlock()
            guard let link, let chat = self.tasks.callerChat(link, tool: "call_mac_tool") else {
                return nil
            }
            return (chat, self.chatTitle(chat))
        }
        macMCP.openURL = { url in
            guard url.scheme == "https" else { return }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            process.arguments = [url.absoluteString]
            try? process.run()
        }
        macMCP.secrets = { [weak self] in self?.vault.values ?? [:] }
        macMCP.confirm = { [weak self] confirmation in self?.confirmMacScript(confirmation) ?? false }
        agents.run = runAgent
        agents.isBusy = { [weak self] chat in
            guard let self else { return false }
            self.stateLock.lock()
            let link = self.currentLink
            self.stateLock.unlock()
            return link?.isBusy(chat: chat) ?? false
        }
        agents.converseTurn = CustomAgents.turns(through: { [weak self] in
            guard let self else { return nil }
            self.stateLock.lock()
            defer { self.stateLock.unlock() }
            return self.currentLink
        })
        agents.onHandOff = { [injectionGuard] parent, child in
            injectionGuard.inherit(from: parent, to: child)
        }
        agents.cancel = { [weak self] session in
            guard let self else { return }
            self.stateLock.lock()
            let link = self.currentLink
            self.stateLock.unlock()
            link?.cancel(chat: session, because: "with the chat that asked")
        }
        tasks.onRunStopped = { [weak self] runKey in
            self?.agents.stopAsks(by: runKey)
        }
        telegramBot = makeTelegramBot()
        agents.note = { [weak self] chat, text in
            guard let self else { return }
            self.stateLock.lock()
            let link = self.currentLink
            self.stateLock.unlock()
            link?.addNote(text, for: chat)
        }
        agents.onExchange = { [weak self] exchange in
            self?.tasks.post(exchange: exchange)
        }
        tasks.onDelegationEnded = { [weak self] task in
            guard let self, let id = task.agent, let agent = self.agents.find(NSNumber(value: id)) else { return }
            self.agents.announce(agent, sender: nil, callerChat: task.chat, message: task.prompt, task.status == .finished ? .answered(task.result ?? "") : .failed(task.result ?? "it didn't finish"))
        }
        agents.converse = { [weak self] chat, prompt, lane, onProgress in
            guard let self else { return .failure(HarnessFailure("Dictator is shutting down")) }
            self.stateLock.lock()
            let link = self.currentLink
            self.stateLock.unlock()
            guard let link else { return .failure(HarnessFailure("the agent isn't running")) }
            do {
                return .success(try link.message(chat: chat, text: prompt, remember: false, lane: lane, onProgress: onProgress).text)
            } catch {
                return .failure(HarnessFailure((error as? AgentLinkError)?.description ?? "\(error)"))
            }
        }
        automations = Automations(url: paths.root.appendingPathComponent("automations.json"), journal: journal, isReady: { [weak self] in
            guard let self, !self.isLockdown else { return false }
            self.stateLock.lock()
            defer { self.stateLock.unlock() }
            return self.currentLink?.isReady == true && broker.isAppConnected
        }, readMessages: { chat, account in
            let params: [String: Any] = ["chat": chat, "limit": 30]
            guard let data = try? JSONSerialization.data(withJSONObject: params) else {
                return .failure(HarnessFailure("bad chat"))
            }
            switch broker.call(action: "read_messages", paramsJSON: data, account: account) {
            case let .success(body):
                let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
                let title = (object["chat"] as? [String: Any])?["title"] as? String ?? chat
                return .success((title, object["messages"] as? [[String: Any]] ?? []))
            case let .failure(message):
                return .failure(HarnessFailure(message))
            }
        }, run: runAgent, deliver: botDelivery { params in
            guard broker.isAppConnected, case .success = broker.notify(event: BackgroundTasks.assistantEvent, params: params) else {
                return false
            }
            return true
        })
        automations.agents = agents
        automations.post = { [weak self] chat, text in
            self?.tasks.post(chat: chat, text: text)
        }
        automations.start()
        appHooks.agents = agents
        appHooks.run = runAgent
        appHooks.screen = { [weak self] system, user in
            guard let proxy = self?.currentProxy else {
                return .failure(HarnessFailure("the agent isn't running", retryable: true))
            }
            guard let self, let config = try? self.loadConfig(), !LocalModelMonitor.watches(provider: config.llmProvider, baseURL: config.llmBaseURL) else {
                return .failure(HarnessFailure("a model on this Mac answers too slowly to screen events"))
            }
            return proxy.quickCompletion(system: system, user: user, maxTokens: AppHooks.screenTokens, timeout: AppHooks.screenTimeout, effort: "low", model: config.lane(.fast).model)
        }
        appHooks.isReady = { [weak self] in
            guard let self, !self.isLockdown else { return false }
            self.stateLock.lock()
            defer { self.stateLock.unlock() }
            return self.currentLink?.isReady == true && broker.isAppConnected
        }
        appHooks.deliver = botDelivery { params in
            guard broker.isAppConnected, case .success = broker.notify(event: BackgroundTasks.assistantEvent, params: params) else {
                return false
            }
            return true
        }
        appHooks.start()
        timers = ChatTimers(url: paths.root.appendingPathComponent("timers.json"), journal: journal, deliver: botDelivery(ChatTimers.telegram(broker)))
        timers.postLater = { [weak self] chat, text in
            self?.tasks.post(chat: chat, text: text)
        }
        timers.start()
        goals = ChatGoals(url: paths.root.appendingPathComponent("goals.json"), journal: journal)
        pending.onAnswered = { [weak self] chat, reply in
            let provider = LLMProviders.provider(id: (try? self?.loadConfig())??.provider ?? "")
            self?.goals.turnFinished(chat: chat, reply: LLMProviders.explain(reply, provider: provider), tools: [])
        }
        pending.onDropped = { [weak self] chat in
            self?.goals.kickNow(chat: chat)
        }
        pending.onStopped = { [weak self] chat in
            self?.goals.turnFailed(chat: chat, error: AgentLinkError.cancelled)
        }
        updates = AppUpdates.forMainBundle(directory: paths.root.appendingPathComponent("updates", isDirectory: true), journal: journal)
        updates?.onCheckRequested = { [weak self] in
            guard let self, let updates = self.updates, self.broker.isAppConnected else {
                return
            }
            _ = self.broker.notify(event: AppUpdates.checkEvent, params: ["build": updates.currentBuild, "version": updates.currentVersion], timeout: 10)
        }
        if let updates {
            DispatchQueue.global(qos: .utility).async {
                updates.restoreReady()
            }
        }
        goals.runTurn = { [weak self] goal, text in
            guard let self else {
                return .failure(HarnessFailure("Dictator is shutting down"))
            }
            guard !self.isLockdown else {
                return .failure(HarnessFailure(ChatGoals.lockdownPause))
            }
            self.stateLock.lock()
            let link = self.currentLink
            self.stateLock.unlock()
            guard let link, link.isReady else {
                return .failure(AgentLinkError.agentNotReady)
            }
            let tools = ChatGoalTools()
            do {
                let reply = try link.message(chat: goal.key, text: text, remember: goal.agent == nil, record: false, onProgress: { tools.note($0) })
                let shown = LLMProviders.explain(reply.text, provider: LLMProviders.provider(id: (try? self.loadConfig())?.provider ?? ""))
                return .success(ChatGoals.TurnResult(reply: shown, tools: tools.names))
            } catch {
                return .failure(error)
            }
        }
        goals.evaluate = { [weak self] system, user in
            guard let self, let proxy = self.currentProxy else {
                return .failure(HarnessFailure("The agent isn't running. Start it in Dictator.", retryable: true))
            }
            let model = (try? self.loadConfig())?.lane(.fast).model
            return proxy.quickCompletion(system: system, user: user, maxTokens: 400, timeout: 60, effort: "low", model: model)
        }
        goals.post = { [weak self] chat, text in
            self?.tasks.post(chat: chat, text: text)
        }
        goals.report = { params in
            DispatchQueue.global(qos: .utility).async {
                if broker.isAppConnected {
                    _ = broker.notify(event: ChatGoals.progressEvent, params: params)
                }
            }
        }
        goals.isBusy = { [weak self] goal in
            return self?.tasks.all.contains { $0.status == .running && $0.chat == goal.chat } ?? false
        }
        loops = ChatLoops(url: paths.root.appendingPathComponent("loops.json"), journal: journal, isReady: { [weak self] in
            guard let self, !self.isLockdown else { return false }
            self.stateLock.lock()
            defer { self.stateLock.unlock() }
            return self.currentLink?.isReady == true && broker.isAppConnected
        }, isBusy: { [weak self] session in
            guard let self else { return true }
            self.stateLock.lock()
            let link = self.currentLink
            self.stateLock.unlock()
            return link?.isRunning(chat: session) ?? true
        }, run: { [weak self] loop, prompt in
            guard let self else { return .failure(HarnessFailure("Dictator is shutting down")) }
            self.stateLock.lock()
            let link = self.currentLink
            self.stateLock.unlock()
            guard let link else { return .failure(HarnessFailure("the agent isn't running", retryable: true)) }
            var text = prompt
            if let id = loop.agent {
                guard let agent = self.agents.find(NSNumber(value: id)) else {
                    return .failure(HarnessFailure("agent #\(id) was removed"))
                }
                text = agent.prompt(prompt)
            }
            do {
                return .success(try link.message(chat: loop.session, text: text, remember: false).text)
            } catch {
                return .failure(Harness.runFailure(error, link: link))
            }
        }, deliver: { [weak self] chat, text in
            self?.tasks.post(chat: chat, text: text)
        })
        loops.agentExists = { [weak self] id in self?.agents.find(NSNumber(value: id)) != nil }
        loops.start()
        localModel = LocalModelMonitor { [weak self] in
            guard let self, let config = try? self.loadConfig(), let provider = config.llmProvider, LocalModelMonitor.watches(provider: provider, baseURL: config.llmBaseURL) else {
                return nil
            }
            return (provider, config.llmBaseURL, config.model, self.modelKey(config) ?? LLMProvider.localKey)
        }
        localModel.onRecovered = { [weak self] in
            self?.journal.log("llm", "the local model is answering again; saved messages go out now")
            self?.replayPending(after: 0)
        }
        recipes = TurnRecipes(url: paths.root.appendingPathComponent("recipes.json"), journal: journal)
        toolLearning = ToolLearning(url: paths.root.appendingPathComponent("tool-learning.json"), recipes: recipes, journal: journal)
        missions.agents = agents
        missions.run = runAgent
        missions.isReady = { [weak self] in
            guard let self, !self.isLockdown else { return false }
            self.stateLock.lock()
            defer { self.stateLock.unlock() }
            return self.currentLink?.isReady == true && broker.isAppConnected
        }
        missions.deliver = { [weak self] chat, text in
            self?.tasks.post(chat: chat, text: text)
            return self != nil
        }
        missions.start()
        injectionGuard.exposuresURL = paths.root.appendingPathComponent("guard-exposures.json")
    }

    public func loadConfig() throws -> HarnessConfig {
        let stamp = Harness.fileStamp(paths.config)
        if let stamp {
            configLock.lock()
            let cached = configCache
            configLock.unlock()
            if let cached, cached.stamp == stamp {
                return cached.config
            }
        }
        do {
            var config = try HarnessConfig.load(from: paths.config)
            var verified = true
            if let seal = activeSeal {
                let resolved = seal.resolveVerified(ConfigGuards(config), at: paths.config, rewrite: nil)
                resolved.state.apply(to: &config)
                verified = resolved.verified
            }
            if let stamp, verified {
                configLock.lock()
                configCache = (stamp, config)
                configReads += 1
                configLock.unlock()
            }
            return config
        } catch {
            let aside = paths.config.deletingLastPathComponent().appendingPathComponent("config.unreadable-\(Int(Date().timeIntervalSince1970 * 1000)).json")
            guard (try? FileManager.default.moveItem(at: paths.config, to: aside)) != nil else {
                guard let seal = activeSeal else {
                    return try HarnessConfig.load(from: paths.config)
                }
                var config = HarnessConfig.default
                seal.resolveVerified(ConfigGuards(config), at: paths.config, rewrite: nil).state.apply(to: &config)
                return config
            }
            journal.log("config", "config.json couldn't be read (\(error)); kept it as \(aside.lastPathComponent) and went on with the default settings")
            incidents.report(CoreL10n.tr("notice.dictator.s.settings.couldn.t.be.read"), CoreL10n.tr("notice.they.were.set.aside.as.and.dictator.went.on.with", CoreL10n.argument(aside.lastPathComponent))) //TODOLANG
            var config = HarnessConfig.default
            if let seal = activeSeal {
                seal.resolveVerified(ConfigGuards(config), at: paths.config, rewrite: nil).state.apply(to: &config)
            }
            return config
        }
    }

    @discardableResult
    func changeConfig<T>(_ change: (inout HarnessConfig) throws -> T, afterSave: (HarnessConfig) -> Void = { _ in }) throws -> T {
        configWriteLock.lock()
        defer { configWriteLock.unlock() }
        var config = try loadConfig()
        let before = config
        let result = try change(&config)
        if config != before {
            if let seal = activeSeal, !seal.canVerify {
                guard ConfigGuards(config) == ConfigGuards(before), let raw = try? HarnessConfig.load(from: paths.config) else {
                    throw StateSeal.lockedFailure
                }
                ConfigGuards(raw).apply(to: &config)
                try config.save(to: paths.config)
            } else {
                try config.save(to: paths.config)
                activeSeal?.didWrite(ConfigGuards(config), at: paths.config)
            }
        }
        afterSave(config)
        return result
    }

    public var phase: HarnessPhase {
        stateLock.lock()
        defer { stateLock.unlock() }
        return phaseValue
    }

    public var phaseDetail: String {
        stateLock.lock()
        defer { stateLock.unlock() }
        return detailValue
    }

    public var phaseProgress: Double? {
        stateLock.lock()
        defer { stateLock.unlock() }
        if phaseValue == .provisioning, let setup = setupValue {
            progressValue = max(progressValue ?? 0, setup.fraction())
        }
        return progressValue
    }

    public var setupProgress: SetupProgress? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return setupValue
    }

    func startSetup(plugins: [String]) {
        stateLock.lock()
        setupValue = SetupProgress(plugins: plugins)
        stateLock.unlock()
    }

    func updateSetup(_ change: (inout SetupProgress) -> Void) {
        stateLock.lock()
        if var setup = setupValue, !setup.isFinished {
            change(&setup)
            setupValue = setup
        }
        stateLock.unlock()
    }

    public func resumeSetup() {
        stateLock.lock()
        if var setup = setupValue, !setup.isFinished, setup.isFailed {
            setup.recover()
            setup.begin(.start, CoreL10n.tr("setup.bootAgent")) //TODOLANG
            setupValue = setup
        }
        stateLock.unlock()
    }

    public func dismissSetup() {
        stateLock.lock()
        if setupValue?.isFinished == true || setupValue?.isFailed == true {
            setupValue = nil
        }
        stateLock.unlock()
    }

    func pushSecrets() {
        guard widgetRunner.isAppConnected else {
            return
        }
        let env = isLockdown ? "" : vault.envFile()
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else {
                return
            }
            if case let .failure(message) = self.widgetRunner.notify(event: "secrets", params: ["env": env], timeout: 10) {
                self.journal.log("secrets", "couldn't update secrets.env in the VM: \(message)")
            }
        }
    }

    func setPhase(_ phase: HarnessPhase, _ detail: String = "") {
        stateLock.lock()
        phaseValue = phase
        detailValue = detail
        progressValue = nil
        if var setup = setupValue, !setup.isFinished, setup.isFailed, phase == .ready {
            setup.recover()
            setup.complete()
            setupValue = setup
        } else if var setup = setupValue, !setup.isFinished, !setup.isFailed {
            switch phase {
            case .starting:
                setup.begin(.start, CoreL10n.tr("setup.bootAgent")) //TODOLANG
            case .installingPlugin:
                setup.begin(.start, detail)
            case .ready:
                setup.complete()
            case .failed:
                setup.failSetup(detail)
            case .stopped:
                if setup[.start].state == .active {
                    setup.begin(.start, CoreL10n.tr("setup.cleanSnapshot")) //TODOLANG
                }
            case .notProvisioned, .provisioning:
                break
            }
            setupValue = setup
        }
        stateLock.unlock()
        notify(onPhaseChange)
        switch phase {
        case .failed:
            incidents.report(CoreL10n.tr("incident.agentError"), detail.isEmpty ? CoreL10n.tr("incident.seeLog") : detail) //TODOLANG
        case .ready, .provisioning:
            incidents.resolveOpen()
        default:
            break
        }
    }

    func noteChatTitle(_ chat: String, _ title: String) {
        stateLock.lock()
        chatTitles[chat] = title
        stateLock.unlock()
    }

    func chatTitle(_ chat: String) -> String? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return chatTitles[chat]
    }

    public var pluginInstallProgress: PluginInstallProgress? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return pluginInstallValue
    }

    public func beginPluginInstall(_ plugin: HarnessPlugin, stage: PluginInstallProgress.Stage) {
        stateLock.lock()
        if let current = pluginInstallValue, current.isActive, current.plugin == plugin.id {
            stateLock.unlock()
            recordPluginInstall(plugin.id, stage == .waiting ? .waiting : stage == .stopping ? .stopping : .preparing(disk: 1, disks: 1))
            return
        }
        let progress = PluginInstallProgress(plugin: plugin.id, name: plugin.name, stage: stage)
        pluginInstallValue = progress
        pluginInstallCancelled = false
        stateLock.unlock()
        journal.log("plugin", "\(plugin.name): \(progress.englishLabel)")
        onPluginInstallProgress?(progress)
    }

    public func recordPluginInstall(_ plugin: String, _ event: PluginInstallEvent) {
        stateLock.lock()
        guard var progress = pluginInstallValue, progress.plugin == plugin else {
            stateLock.unlock()
            return
        }
        let stage = progress.stage
        guard progress.apply(event) else {
            stateLock.unlock()
            return
        }
        pluginInstallValue = progress
        if phaseValue == .installingPlugin {
            detailValue = progress.label
            progressValue = progress.fraction
        }
        stateLock.unlock()
        if progress.stage != stage {
            journal.log("plugin", "\(progress.name): \(progress.englishLabel)")
        }
        onPluginInstallProgress?(progress)
    }

    func clearPluginInstallCancel() {
        stateLock.lock()
        if pluginInstallValue?.isActive != true {
            pluginInstallCancelled = false
        }
        stateLock.unlock()
    }

    func pluginFailureSkips(_ signature: String) -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return defaultPluginFailures.skips(signature)
    }

    func recordPluginFailure(_ signature: String) {
        stateLock.lock()
        defaultPluginFailures.record(signature)
        stateLock.unlock()
    }

    func clearPluginFailures() {
        stateLock.lock()
        defaultPluginFailures.clear()
        stateLock.unlock()
    }

    public var isPluginInstallCancelled: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return pluginInstallCancelled
    }

    public func cancelPluginInstall() {
        stateLock.lock()
        guard let progress = pluginInstallValue, progress.canCancel else {
            stateLock.unlock()
            return
        }
        pluginInstallCancelled = true
        let installing = phaseValue == .installingPlugin
        stateLock.unlock()
        journal.log("plugin", "\(progress.name): install cancelled by the user")
        if installing, let machine {
            machine.stop(graceful: false)
        }
    }

    func setDetail(_ detail: String) {
        stateLock.lock()
        detailValue = detail
        stateLock.unlock()
    }

    var idlePhase: HarnessPhase {
        paths.isProvisioned ? .stopped : .notProvisioned
    }

    public var pairingRequested: Bool {
        get {
            stateLock.lock()
            defer { stateLock.unlock() }
            return pairingRequestedValue
        }
        set {
            stateLock.lock()
            pairingRequestedValue = newValue
            if newValue {
                pairingDeclinedValue = false
            }
            stateLock.unlock()
            journal.log("pairing", newValue ? "waiting for Telegram to accept" : "no pairing request")
        }
    }

    public var pairingDeclined: Bool {
        get {
            stateLock.lock()
            defer { stateLock.unlock() }
            return pairingDeclinedValue
        }
        set {
            stateLock.lock()
            pairingDeclinedValue = newValue
            stateLock.unlock()
        }
    }

    public var isRunning: Bool { machine != nil }

    public var isStopping: Bool { machine?.stopRequested ?? false }

    public var isAgentReady: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return phaseValue == .ready && (currentLink?.isReady ?? false)
    }

    public var isTelegramConnected: Bool { broker.isAppConnected }
    public var telegramProcess: Int32? { broker.appProcess }

    public var hasModelKey: Bool {
        guard let config = try? loadConfig(), let provider = config.llmProvider else {
            return false
        }
        if provider.signIn {
            return chatGPT.isSignedIn
        }
        return modelKey(config) != nil
    }

    public var plugins: PluginStore {
        let stamp = Harness.fileStamp(paths.plugins)
        configLock.lock()
        if let stamp, let cached = pluginsCache, cached.stamp == stamp {
            configLock.unlock()
            return cached.store
        }
        configLock.unlock()
        let store = PluginStore.load(from: paths.plugins)
        if let stamp {
            configLock.lock()
            pluginsCache = (stamp, store)
            configLock.unlock()
        }
        return store
    }

    static func fileStamp(_ url: URL) -> String? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else {
            return nil
        }
        return "\((attributes[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0)|\((attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)|\((attributes[.size] as? NSNumber)?.int64Value ?? -1)"
    }

    public func stop() {
        stop(failing: nil)
    }

    func stop(failing reason: String?) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in
                self?.stop(failing: reason)
            }
            return
        }
        guard let machine else { return }
        machine.stopRequested = true
        if let reason {
            machine.stopFailure = reason
        }
        tasks.prepareForRestart()
        journal.log("vm", "stopping")
        machine.stop(graceful: true)
    }

    public func startControl(shareWithSandboxedTelegram: Bool = false) throws {
        watchForeignKeychainItems()
        migratePairingSeal()
        startSealing()
        clientServersLock.lock()
        let running = !clientServers.isEmpty
        clientServersLock.unlock()
        guard !running else { return }
        var hooks = ClientHooks(
            link: { [weak self] in
                guard let self else { return nil }
                self.stateLock.lock()
                defer { self.stateLock.unlock() }
                return self.currentLink
            },
            status: { [weak self] in self?.statusJSON() ?? [:] },
            pair: { [weak self] object in self?.pair(object) ?? (503, ["error": "Dictator is shutting down"]) },
            credentials: { [weak self] object in self?.updateCredentials(object) ?? (503, ["error": "Dictator is shutting down"]) },
            disconnect: { [weak self] in self?.disconnect() ?? (503, ["error": "Dictator is shutting down"]) },
            transcribe: { [weak self] audio, languages in self?.transcribe(audio, languages: languages) ?? .failure(HarnessFailure("Dictator is shutting down")) }
        )
        hooks.pending = pending
        hooks.messageArriving = { [weak self] in
            self?.renewModelSignIn()
            DispatchQueue.global(qos: .userInitiated).async {
                self?.currentProxy?.prewarmChatGPTSocket()
            }
        }
        hooks.noteTitle = { [weak self] chat, title in
            self?.noteChatTitle(chat, title)
        }
        hooks.lockdown = { [weak self] in
            self?.isLockdown ?? false
        }
        hooks.setLockdown = { [weak self] enabled in
            self?.setLockdown(enabled, source: "Telegram") ?? .failure(HarnessFailure("Dictator is shutting down"))
        }
        hooks.confirmDesk = TelegramBotConfirmDesk { [weak self] ask, onAnswer, onUnposted in
            guard let self, !self.isLockdown else { return nil }
            return self.telegramBot?.ask(ask, onAnswer: onAnswer, onUnposted: onUnposted)
        }
        hooks.telegramBot = { [weak self] in
            self?.telegramBot?.identity
        }
        hooks.postReply = { [weak self] chat, text in
            self?.tasks.post(chat: chat, text: text)
        }
        hooks.replayPending = { [weak self] delay in
            self?.replayPending(after: delay)
        }
        hooks.updating = { [weak self] in
            guard let self else { return false }
            self.stateLock.lock()
            defer { self.stateLock.unlock() }
            return self.updateRunning
        }
        hooks.localModel = { [weak self] in
            self?.localModel?.check()
        }
        hooks.widgetRequest = { [weak self] name, data in
            self?.widgetRequest(name: name, data: data) ?? .failure(HarnessFailure("Dictator is shutting down"))
        }
        hooks.modelInfo = { [weak self] in
            guard let self, let config = try? self.loadConfig() else {
                return [:]
            }
            let efforts = self.modelEfforts(provider: config.provider, model: config.model)
            return ["provider": config.provider, "providerTitle": config.llmProvider?.title ?? config.provider, "model": config.model, "effort": config.effort, "efforts": HarnessConfig.efforts, "levels": (efforts?.levels ?? []).map(\.json), "levelsKnown": efforts != nil, "defaultEffort": efforts?.defaultLevel ?? "", "effectiveEffort": ModelEffortCatalog.effective(config.effort, efforts: efforts), "effortSource": efforts?.source ?? "unknown", "preferred": config.llmProvider?.preferredModels ?? [], "providers": self.modelAccounts().map { account in
                var provider = account.provider.json
                provider["connected"] = account.connected
                return provider
            }]
        }
        hooks.telegramRouterAvailable = { [weak self] in
            guard let config = try? self?.loadConfig() else {
                return false
            }
            return !LocalModelMonitor.watches(provider: config.llmProvider, baseURL: config.llmBaseURL) || (config.telegramRouterOnDevice && OnDeviceAI.modelStatus == "available")
        }
        hooks.telegramRoute = { [weak self] system, user, text, override, accept in
            guard let self else {
                return (nil, "main model")
            }
            let config = try? self.loadConfig()
            let started = Date()
            if override == nil, config?.telegramRouterOnDevice == true, OnDeviceAI.modelStatus == "available", OnDeviceAI.language(text).map(OnDeviceAI.supports(language:)) == true, case let .success(raw) = OnDeviceAI.respond(instructions: system, prompt: user, timeout: TelegramRouter.onDeviceDeadline), accept(raw) {
                return (raw, "on-device model")
            }
            guard let proxy = self.currentProxy, let current = config, !LocalModelMonitor.watches(provider: current.llmProvider, baseURL: current.llmBaseURL) else {
                return (nil, "main model")
            }
            let left = TelegramRouter.deadline - Date().timeIntervalSince(started)
            let answer = ResultBox<String>()
            let done = DispatchSemaphore(value: 0)
            DispatchQueue.global(qos: .userInitiated).async {
                if case let .success(raw) = proxy.quickCompletion(system: system, user: user, maxTokens: TelegramRouter.maxTokens, timeout: TelegramRouter.timeout, effort: "low", model: override ?? config?.lane(.fast).model, cacheKey: ["chatgpt", "openai"].contains(config?.provider ?? "") ? TelegramRouter.cacheKey : nil) {
                    answer.value = raw
                }
                done.signal()
            }
            guard left > 0, done.wait(timeout: .now() + left) == .success else {
                return (nil, "main model")
            }
            return (answer.value, override.map { "model \($0)" } ?? "main model")
        }
        hooks.telegramFastPath = { [weak self] in
            (try? self?.loadConfig())?.telegramFastPath ?? true
        }
        hooks.lane = { [weak self] text, agent in
            guard let config = try? self?.loadConfig() else {
                return agent?.lane
            }
            return config.chatLane(text, agent: agent)
        }
        hooks.models = { [weak self] in
            self?.availableModels() ?? .failure(HarnessFailure("Dictator is shutting down"))
        }
        hooks.setModel = { [weak self] model, effort, provider in
            self?.setModel(model, effort: effort, expectedProvider: provider) ?? .failure(HarnessFailure("Dictator is shutting down"))
        }
        hooks.callTool = { [weak self] service, tool, arguments in
            guard let self, let proxy = self.currentProxy, let body = try? JSONSerialization.data(withJSONObject: arguments), let reply = proxy.tools.call(service: service, tool: tool, body: body, fromUser: true) else {
                return nil
            }
            self.journal.log("tools", ProxyServer.toolLine(service: service, tool: tool, reply: reply) + " (chat command)")
            return reply.body
        }
        hooks.complete = { [weak self] system, user in
            guard let self, let proxy = self.currentProxy else {
                return .failure(HarnessFailure("The agent isn't running. Start it in Dictator."))
            }
            return proxy.quickCompletion(system: system, user: user)
        }
        hooks.small = { [weak self] job, system, user, input, accept in
            guard let self else {
                return .failure(HarnessFailure("Dictator is shutting down"))
            }
            return self.smallModelRouter.run(job: job, system: system, user: user, input: input, accept: accept).result
        }
        hooks.compose = { [weak self] system, user, onDelta in
            guard let self, let proxy = self.currentProxy else {
                return .failure(HarnessFailure("The agent isn't running. Start it in Dictator."))
            }
            return proxy.quickCompletion(system: system, user: user, maxTokens: ClientServer.composeTokens, timeout: ClientServer.composeTimeout, onDelta: onDelta)
        }
        hooks.onDeviceTransform = { system, user in
            guard OnDeviceAI.modelStatus == "available" else {
                return .failure(HarnessFailure("the on-device model is not available"))
            }
            if let language = OnDeviceAI.language(user), !OnDeviceAI.supports(language: language) {
                return .failure(HarnessFailure("the on-device model doesn't support \(language)"))
            }
            return OnDeviceAI.respond(instructions: system, prompt: user, timeout: AppHooks.onDeviceTimeout)
        }
        hooks.transform = { [weak self] system, user, maxTokens, timeout in
            guard let self, let proxy = self.currentProxy else {
                return .failure(HarnessFailure("The agent isn't running. Start it in Dictator."))
            }
            return proxy.quickCompletion(system: system, user: user, maxTokens: maxTokens, timeout: timeout)
        }
        hooks.vm = { [weak self] in
            self?.vmSettings() ?? [:]
        }
        hooks.restart = { [weak self] in
            guard let self else { return .failure(HarnessFailure("Dictator is shutting down")) }
            return .success(self.requestRestart())
        }
        hooks.chatGPT = { [weak self] action, model in
            guard let self else { return "Dictator is shutting down" }
            switch action {
            case "login":
                let (status, body) = self.connectChatGPT(model: model)
                guard status == 200 else {
                    return "Couldn't sign in to ChatGPT: \(body["error"] as? String ?? "HTTP \(status)")"
                }
                let email = (body["email"] as? String).flatMap { $0.isEmpty ? nil : " as \($0)" } ?? ""
                return "Signed in to ChatGPT\(email). The agent now uses your plan with \(body["model"] as? String ?? "the default model"); it restarts to switch."
            case "logout":
                return self.signOutChatGPT()
            default:
                return self.chatGPTSummary
            }
        }
        hooks.changeVM = { [weak self] cpus, memoryGB, internet in
            self?.changeVM(cpus: cpus, memoryGB: memoryGB, internet: internet) ?? .failure(HarnessFailure("Dictator is shutting down"))
        }
        hooks.installPlugin = { [weak self] id in
            self?.installIntegration(id: id) ?? .failure(HarnessFailure("Dictator is shutting down"))
        }
        hooks.permissionFiles = { [paths] in
            PermissionFiles(telegram: paths.telegramPermissions, telegramMirror: paths.sandboxedTelegramPermissions, mac: paths.macPermissions)
        }
        hooks.confirm = { [weak self] confirmation in self?.confirmMacScript(confirmation) ?? false }
        let server = ClientServer(socketURL: paths.agentSocket, hooks: hooks, journal: journal, broker: broker, uploads: uploads, tasks: tasks, automations: automations, agents: agents, integrations: integrations, memory: memory, deepMemory: deepMemory, appUsage: appUsage, groups: groups)
        server.transfer = broker.transfer
        server.appHooks = appHooks
        server.loops = loops
        server.toolLearning = toolLearning
        server.goals = goals
        server.updates = updates
        server.dictation = dictationRoutes
        server.setup = setupRoutes
        installSetupRoutes()
        server.diagnostics = { [weak self] in
            self?.makeDiagnostics() ?? .failure(HarnessFailure("Dictator is shutting down"))
        }
        server.modelProbe = { [weak self] system, user, model, repeats in
            guard let self, let proxy = self.currentProxy else {
                return ["error": "the agent isn't running"]
            }
            let configured = (try? self.loadConfig())?.model ?? ""
            return proxy.modelProbe(system: system, user: user, model: model ?? configured, repeats: repeats)
        }
        server.idleProbe = { [weak self] system, user, idle, pings in
            guard let self, let proxy = self.currentProxy else {
                return ["error": "the agent isn't running"]
            }
            return proxy.idleProbe(system: system, user: user, model: (try? self.loadConfig())?.model ?? "", idle: idle, pings: pings)
        }
        try server.start()
        server.warmWhenTelegramConnects(ready: { [weak self] in
            self?.currentProxy != nil && self?.currentLink?.isReady == true
        }, warm: { [weak self] in
            self?.currentProxy?.prewarmChatGPTSocket()
        })
        clientServersLock.lock()
        clientServers.append(server)
        let generation = controlGeneration
        clientServersLock.unlock()
        if shareWithSandboxedTelegram, let shared = paths.sandboxedTelegramSocket {
            let sharedServer = ClientServer(socketURL: shared, hooks: hooks, journal: journal, broker: broker, uploads: uploads, tasks: tasks, automations: automations, agents: agents, integrations: integrations, memory: memory, deepMemory: deepMemory, appUsage: appUsage, groups: groups)
            sharedServer.transfer = broker.transfer
            sharedServer.appHooks = appHooks
            sharedServer.loops = loops
            sharedServer.toolLearning = toolLearning
            sharedServer.goals = goals
            sharedServer.updates = updates
            let journal = self.journal
            let permissions = paths.telegramPermissions
            let permissionsMirror = paths.sandboxedTelegramPermissions
            DispatchQueue.global(qos: .utility).async { [weak self] in
                if permissionsMirror != nil, !TelegramPermissions.mirror(from: permissions, to: permissionsMirror) {
                    journal.log("client", "the Telegram rules couldn't be shared with the sandboxed Telegram build")
                }
                do {
                    try sharedServer.start()
                } catch {
                    journal.log("client", "no socket for the sandboxed Telegram build (\(error)); it needs Dictator signed with a provisioning profile for the \(HarnessPaths.telegramAppGroup) app group")
                    return
                }
                guard let self, self.keepSharedServer(sharedServer, generation: generation) else {
                    sharedServer.stop()
                    return
                }
            }
        }
    }

    private func keepSharedServer(_ server: ClientServer, generation: Int) -> Bool {
        clientServersLock.lock()
        defer { clientServersLock.unlock() }
        guard generation == controlGeneration, !clientServers.isEmpty else {
            return false
        }
        clientServers.append(server)
        return true
    }

    func widgetRequest(name: String, data: String) -> Result<String?, HarnessFailure> {
        guard widgetRunner.isAppConnected else {
            return .failure(HarnessFailure(isRunning ? "the widget runner in the VM isn't connected yet" : "the agent isn't running"))
        }
        let result = GuestWidgets.result(widgetRunner.notify(event: "widget_request", params: ["name": name, "data": data], timeout: GuestWidgets.requestTimeout))
        if case let .failure(error) = result {
            checkGuestDisk(error.message)
        }
        return result
    }

    public func installIntegration(id: String) -> Result<Void, HarnessFailure> {
        guard let plugin = integrations.find(id) else {
            return .failure(HarnessFailure("no plugin \(id)"))
        }
        guard widgetRunner.isAppConnected else {
            return .failure(HarnessFailure(isRunning ? "the VM isn't ready yet" : "start the agent first"))
        }
        journal.log("integrations", "installing \(plugin.id) from the app")
        let started = Date()
        let outcome = integrity.hostCommand { widgetRunner.notify(event: "plugin_setup", params: ["id": plugin.id, "setup": plugin.setup, "guide": plugin.guide], timeout: 660) }
        switch outcome {
        case .success:
            guard integrations.markInstalled(plugin.id, true, startedAt: started) else {
                return .failure(HarnessFailure("\(plugin.name) was removed while it installed")) //TODOLANG
            }
            return .success(())
        case let .failure(message):
            journal.log("integrations", "\(plugin.id) failed: \(message)")
            return .failure(HarnessFailure(message == ActionBrokerError.timedOut.description ? "setup didn't finish in time" : message))
        }
    }

    static func runFailure(_ error: Error, link: AgentLink?) -> HarnessFailure {
        return HarnessFailure((error as? AgentLinkError)?.description ?? "\(error)", retryable: agentWasDown(error, link: link))
    }

    static func agentWasDown(_ error: Error, link: AgentLink?, updatesReadiness: Bool = true) -> Bool {
        switch error as? AgentLinkError {
        case .notConnected?, .agentNotReady?:
            return true
        case .transport?:
            return !(link?.probe(timeout: 5, updatesReadiness: updatesReadiness) ?? false)
        default:
            return false
        }
    }

    public func stopChildren() {
        macMCP?.shutdown()
        telegramBot?.shutdown()
        memory?.flush()
        memory?.index?.flush()
        tasks?.flushSave()
    }

    var primaryClientServer: ClientServer? {
        clientServersLock.lock()
        defer { clientServersLock.unlock() }
        return clientServers.first
    }

    public func stopControl() {
        clientServersLock.lock()
        let servers = clientServers
        clientServers = []
        controlGeneration += 1
        clientServersLock.unlock()
        servers.forEach { $0.stop() }
        stopSealing()
    }

    public func statusJSON() -> [String: Any] {
        let config = (try? loadConfig()) ?? .default
        let pairing = pairingState(config)
        let store = plugins
        var status: [String: Any] = [
            "phase": phase.rawValue,
            "detail": phaseDetail,
            "model": config.model,
            "provider": config.provider,
            "providerTitle": config.llmProvider?.title ?? config.provider,
            "paired": pairing == .paired,
            "pairing": pairing.rawValue,
            "permissionsVersion": TelegramPermissions.policyVersion(from: paths.telegramPermissions),
            "internet": config.internet,
            "pairingRequested": pairingRequested,
            "provisioned": paths.isProvisioned,
            "hasKey": hasModelKey,
            "signInEnded": modelSignInEnded,
            "plugins": HarnessPlugins.all.filter { store.isInstalled($0.id) }.map(\.id),
            "voice": store.capabilities.contains("voice"),
            "learnUsage": appUsage?.isEnabled ?? false,
            "deepMemory": store.isInstalled(HarnessPlugins.memoryId) && deepMemory?.isPaused == false,
            "answering": currentLink?.runningCount ?? 0,
            "agentVersion": agentInstall?.label ?? ""
        ]
        if let progress = phaseProgress {
            status["progress"] = progress
        }
        if let health = localModel?.current() {
            status["modelStatus"] = health.json
        }
        return status
    }


    public func disconnect() -> (Int, [String: Any]) {
        guard endPairingKey() else {
            journal.log("pairing", "disconnect failed: the pairing key couldn't be replaced in the Keychain")
            return (503, ["error": "Dictator couldn't change its Keychain, so the connection can't be ended safely yet. Unlock the Mac and try again."])
        }
        do {
            try changeConfig { $0.markUnpaired() }
        } catch {
            return (500, ["error": "\(error)"])
        }
        pairingRenewal = false
        pairingDeclined = false
        journal.log("pairing", "disconnected from Telegram")
        notify(onPairingChanged)
        return (200, ["ok": true, "paired": false])
    }

    var diskFailureReported = false

    public func transcribe(_ audio: Data, languages: [String] = [], timeout: TimeInterval = 180) -> Result<HarnessTranscript, HarnessFailure> {
        guard plugins.isInstalled("whisper") else {
            return .failure(HarnessFailure("Voice messages need the Whisper plugin. Install it in Dictator → Plugins."))
        }
        stateLock.lock()
        let machine = currentMachine
        stateLock.unlock()
        guard let machine else {
            return .failure(HarnessFailure("The agent isn't running. Start it in Dictator."))
        }
        let result = PluginClient.transcribe(audio: audio, languages: languages, timeout: timeout) {
            try machine.connectToGuest(port: HarnessPlugins.whisperPort)
        }
        if case let .failure(error) = result {
            checkGuestDisk(error.message)
        }
        return result
    }

    static let fileLimit: rlim_t = 8192

    static func raiseFileLimit() {
        var limit = rlimit()
        guard getrlimit(RLIMIT_NOFILE, &limit) == 0 else { return }
        let wanted = min(fileLimit, limit.rlim_max)
        guard limit.rlim_cur < wanted else { return }
        limit.rlim_cur = wanted
        _ = setrlimit(RLIMIT_NOFILE, &limit)
    }

    func notify(_ callback: (() -> Void)?) {
        guard let callback else { return }
        DispatchQueue.main.async(execute: callback)
    }

    func credentialsDidChange() {
        stateLock.lock()
        let link = currentLink
        stateLock.unlock()
        if link != nil, !hasModelKey {
            journal.log("vm", "stopping: no model is connected any more")
            stop()
        } else if let link {
            link.suspendForRestart()
            setPhase(.starting, "Switching model provider")
        }
        notify(onCredentialsChanged)
    }

    public func reset() throws {
        try resetDisk()
        journal.log("reset", "agent disk and chat sessions removed; the next run starts from the clean snapshot")
    }

    func resetDisk() throws {
        try? FileManager.default.removeItem(at: paths.disk)
        try? FileManager.default.removeItem(at: paths.sessions)
        try? FileManager.default.removeItem(at: paths.runningMarker)
    }

    public func status() throws -> String {
        let config = try loadConfig()
        let store = plugins
        return """
        home:          \(paths.root.path)
        provisioned:   \(paths.isProvisioned ? "yes (image v\(paths.imageVersion))" : "no")
        agent disk:    \(FileManager.default.fileExists(atPath: paths.disk.path) ? "present" : "clean")
        provider:      \(config.llmProvider?.title ?? config.provider)
        llm key:       \(hasModelKey ? "set" : "missing")
        model:         \(config.model)
        paired:        \(isPaired(config) ? "yes" : "no")
        plugins:       \(store.installed.keys.sorted().joined(separator: ", ").isEmpty ? "none" : store.installed.keys.sorted().joined(separator: ", "))
        client socket: \(paths.agentSocket.path)
        """
    }

    static func randomKey() -> String {
        var bytes = [UInt8](repeating: 0, count: 24)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    func installSignalHandlers() {
        guard handlesSignals, signalSources.isEmpty else { return }
        for value in [SIGINT, SIGTERM] {
            signal(value, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: value, queue: .main)
            source.setEventHandler { [weak self] in
                self?.journal.log("app", "received signal \(value) from outside; \(self?.machine == nil ? "quitting" : "stopping the VM")")
                guard let self, let machine = self.machine else {
                    self?.journal.flush()
                    exit(130)
                }
                self.journal.log("vm", "stopping")
                machine.stop(graceful: true)
            }
            source.resume()
            signalSources.append(source)
        }
    }
}
