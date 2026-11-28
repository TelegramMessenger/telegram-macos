import AppKit
import Combine
import HarnessCore
import Virtualization

@MainActor
@Observable
final class HarnessController {
    static let shared = HarnessController()

    private(set) var phase: HarnessPhase = .stopped
    private(set) var detail = ""
    private(set) var progress: Double?
    private(set) var setup: SetupProgress?
    private(set) var accessibility = MacAccess.isTrusted
    private(set) var unavailable: String?
    private(set) var telegramConnected = false
    var telegramAppProblem: TelegramAppProblem?
    var telegramAppScan: Date?
    private(set) var paired = false
    private(set) var pairingRequested = false
    private(set) var pairingDeclined = false
    private(set) var hasModelKey = false
    private(set) var signInEnded = false
    private(set) var provider = ""
    private(set) var providerTitle = ""
    private(set) var model = ""
    private(set) var isLocalModel = false
    private(set) var usesChatGPTPlan = false
    private(set) var chatGPTAccount: String?
    private(set) var gmailAccount: String?
    private(set) var gmailSigningIn = false
    private(set) var googleConfigured = false
    private(set) var phoneConnected = false
    private(set) var phoneFrom: String?
    private(set) var phoneCallsToday = 0
    private(set) var phoneBusy = false
    private(set) var phoneAskFirst = true
    private(set) var phoneDailyLimit = PhoneCalls.defaultDailyLimit
    private(set) var phoneConcurrent = PhoneCalls.concurrentLimit
    private(set) var accounts: [Harness.ModelAccount] = []
    private(set) var baseURL = ""
    private(set) var models: [String] = []
    private(set) var modelsError: String?
    private(set) var modelAddressSuggestion: (message: String, address: String)?
    private(set) var resources = HarnessResources(HarnessConfig.default)
    private(set) var storage: VMStorageInfo?
    private(set) var storageProgress: Double?
    private(set) var removingVM = false
    private(set) var diskCopies: [VMDiskCopy] = []
    private(set) var diskCopyBusy = false
    private(set) var agentInstall: AgentInstall?
    private(set) var latestAgent: HermesRelease?
    private(set) var agentUpdateStep: AgentUpdateStep?
    private var startingForUpdate = false
    private(set) var autoUpdateAgent = false
    private(set) var lockdown = false
    var appUpdate: AppUpdates.State = .idle
    var appAutoInstall = true
    var appUpdateChecking = false
    var appUpdateLastCheck: Date?
    var opensAtLogin = false
    var keepsMacAwake = false
    var appUpdateDownload: AppUpdates.Download?
    var appUpdateTimer: Timer?
    var appUpdateAskedTelegram = false
    private var agentUpdateTimer: Timer?
    private var agentUpdatePausedUntil: Date?
    private var resumeAfterMount = false
    private var volumeObservers: [NSObjectProtocol] = []
    private(set) var diskUsedGB: Double = 0
    private(set) var installedPlugins: Set<String> = []
    private(set) var internet = true
    private(set) var autoApprove = true
    private(set) var reviewReports = true
    private(set) var autoSpeed = true
    private(set) var priority = false
    private(set) var fastModel = ""
    var secretNames: [String] = []
    var rememberedAnswers: [RememberedAnswers.Entry] = []
    var telegramBot = TelegramBotStatus()
    var secretRequests: [SecretRequest] = []
    var integrations: [HarnessIntegration] = []
    var installedIntegrations: [String: Date] = [:]
    var installingIntegrations: Set<String> = []
    var signInStates: [String: CLISignInSession.State] = [:]
    var signedInAccounts: [String: String] = (UserDefaults.standard.dictionary(forKey: HarnessController.signedInAccountsKey) as? [String: String]) ?? [:]
    var signInSessions: [String: CLISignInSession] = [:]
    private(set) var dailyLimit = HarnessConfig.default.dailyRequestLimit
    private(set) var requestsToday = 0
    var mcpServers: [MacMCPServer] = []
    var mcpPresets: [MacMCPServer] = MacMCPServers.presets
    var mcpTools: [String: [MacMCPTool]] = [:]
    var mcpErrors: [String: String] = [:]
    var mcpLoading: Set<String> = []
    var mcpSignedIn: Set<String> = []
    var mcpSigningIn: Set<String> = []
    var memories: [MemoryItem] = []
    var lastMemoryReview: Date?
    var reviewingMemory = false
    var deepStatus: DeepMemoryStatus?
    var deepPaused = false
    var learnUsage = false
    var usageEvents = 0
    var learnedFacts: [DeepFact] = []
    var learnedError: String?
    var memoryAnswer: String?
    var askingMemory = false
    var computerTab: ComputerTab = .overview
    var desktopDetached = false
    var focusTarget: String?
    private(set) var displayMachine: VZVirtualMachine?
    private(set) var waitingToInstall: String?
    private(set) var installingPlugin: String?
    private(set) var pluginProgress: PluginInstallProgress?
    var queuedAddons: [String] = []
    var claudeCodeStatus: ClaudeCodeStatus?
    var claudeCodeSettings = ClaudeCodeSettings()
    var claudeCodeJobs: [(id: Int, folder: String, steps: Int, last: String?)] = []
    var pluginsTab: String?
    private(set) var showsReadyTip = UserDefaults.standard.bool(forKey: HarnessController.readyTipKey)
    private(set) var firstSetup = false
    private(set) var startsAfterSetup = false
    @ObservationIgnored private(set) lazy var activityLog = ActivityLog(url: harness?.paths.journal)
    private(set) var incidents: [HarnessIncident] = []
    private(set) var crashReports: [URL] = []
    private let crashReportStore = HarnessCrashReports()
    private(set) var lastEval: EvalRun?
    private(set) var evalRegressions: [String] = []
    private(set) var evaluating: String?
    var telegram = TelegramPermissions()
    var mac = MacPermissions()
    var message: String?
    private(set) var checkingNetwork = false
    private(set) var setupBlocked: String?
    var vmStats: VMStats?
    var vmStatsError: String?
    var console: [ConsoleEntry] = []
    var consoleBusy = false
    var extras = ToolboxExtras()
    var stoppingProcesses: Set<Int> = []
    private(set) var stopping = false
    private(set) var working = false

    let harness: Harness?
    private var timer: Timer?
    private var stopWaiters: [() -> Void] = []
    private var restartAfterStop = false
    private var quitting = false
    private var bootRetries = BootRetry()
    private var bootRetry: Task<Void, Never>?
    private let instanceLock = InstanceLock.forHarness()
    private(set) var anotherCopyRunning = false

    private init(preview: Void) {
        harness = nil
    }

    static func preview(_ state: PreviewState = PreviewState()) -> HarnessController {
        let controller = HarnessController(preview: ())
        controller.apply(state)
        return controller
    }

    struct PreviewState {
        var phase: HarnessPhase = .notProvisioned
        var detail = ""
        var progress: Double?
        var setup: SetupProgress?
        var paired = false
        var hasModelKey = false
        var signInEnded = false
        var telegramConnected = false
        var provider = ""
        var providerTitle = ""
        var model = ""
        var setupBlocked: String?
        var installedPlugins: Set<String> = []
        var requestsToday = 0
        var message: String?
        var provisioned = false
        var readyTip = false
        var accounts: [Harness.ModelAccount] = LLMProviders.all.map { Harness.ModelAccount(provider: $0, connected: false, active: false, model: nil, detail: nil) }
        var pairingRequested = false
        var pairingDeclined = false
        var checkingNetwork = false
        var firstSetup = false
        var startsAfterSetup = false
        var running = false
        var working = false
        var stopping = false
        var telegramAppProblem: TelegramAppProblem?
    }

    func apply(_ state: PreviewState) {
        update(\.phase, state.phase)
        update(\.detail, state.detail)
        update(\.progress, state.progress)
        update(\.setup, state.setup)
        update(\.paired, state.paired)
        update(\.hasModelKey, state.hasModelKey)
        update(\.signInEnded, state.signInEnded)
        update(\.telegramConnected, state.telegramConnected)
        update(\.provider, state.provider)
        update(\.providerTitle, state.providerTitle)
        update(\.model, state.model)
        update(\.setupBlocked, state.setupBlocked)
        update(\.installedPlugins, state.installedPlugins)
        update(\.requestsToday, state.requestsToday)
        update(\.message, state.message)
        update(\.previewProvisioned, state.provisioned)
        update(\.accounts, state.accounts)
        update(\.showsReadyTip, state.readyTip)
        update(\.pairingRequested, state.pairingRequested)
        update(\.pairingDeclined, state.pairingDeclined)
        update(\.checkingNetwork, state.checkingNetwork)
        update(\.firstSetup, state.firstSetup)
        update(\.startsAfterSetup, state.startsAfterSetup)
        update(\.previewRunning, state.running)
        update(\.working, state.working)
        update(\.stopping, state.stopping)
        update(\.telegramAppProblem, state.telegramAppProblem)
    }

    @ObservationIgnored weak var rehearsal: SetupRehearsal?

    var now: Date {
        return rehearsal?.now ?? Date()
    }

    private init() {
        guard instanceLock.acquire(waiting: 8) else {
            harness = nil
            anotherCopyRunning = true
            unavailable = L10n.tr("harnessController.another.copy.of.dictator.is.already.running") + (instanceLock.owner.map { " (pid \($0))" } ?? "") + L10n.tr("harnessController.quit.it.first")
            return
        }
        do {
            let harness = try Harness()
            harness.handlesSignals = false
            self.harness = harness
        } catch {
            self.harness = nil
            unavailable = HarnessMessage.text(error)
        }
        AppPresence.startKeepingAwake(self)
        guard harness != nil else { return }
        observeVolumes()
        refreshGoogle()
        refreshPhone()
        harness?.macMCP.requestAccessibility = {
            HarnessController.requestAccessibility()
        }
        harness?.confirmMacScript = { [weak harness] confirmation in
            if let remembered = harness?.rememberedAnswer(confirmation) {
                return remembered
            }
            let choice = HarnessController.ask(confirmation, offerAlways: confirmation.memoryKey != nil, bot: harness?.telegramBot, remote: harness?.isLockdown == false)
            guard choice.always else {
                return choice.allowed
            }
            if choice.allowed, MacMCPServers.remembers(confirmation.script) {
                harness?.macMCP.alwaysAllow(confirmation)
            } else {
                harness?.rememberedAnswers.remember(confirmation, allowed: choice.allowed)
            }
            return choice.allowed
        }
        harness?.onCredentialsChanged = { [weak self] in
            Task { @MainActor in self?.credentialsChanged() }
        }
        harness?.onPluginInstallProgress = { [weak self] progress in
            Task { @MainActor in self?.update(\.pluginProgress, progress) }
        }
        harness?.onAgentBehind = { [weak self] release in
            Task { @MainActor in self?.runAgentUpdate(to: release, trigger: .reset) }
        }
        startAgentUpdateTimer()
        observeAppUpdates()
        scanCrashReports()
        harness?.onRestartRequested = { [weak self] in
            Task { @MainActor in
                self?.refresh()
                self?.ensureRunning(restart: true)
            }
        }
        harness?.incidents.onChange = { [weak self] in
            Task { @MainActor in self?.refreshIncidents() }
        }
        harness?.onUnresponsive = { [weak self] in
            Task { @MainActor in self?.ensureRunning(restart: true) }
        }
        harness?.onShowWindow = { section in
            Task { @MainActor in
                SettingsWindow.route(section)
            }
        }
        harness?.onPairingChanged = { [weak self] in
            Task { @MainActor in self?.refresh() }
        }
        harness?.onGoogleChanged = { [weak self] in
            Task { @MainActor in self?.refreshGoogle() }
        }
        harness?.vault.onChange = { [weak self] in
            Task { @MainActor in self?.refreshSecrets() }
        }
        harness?.vault.onRequest = { [weak self] _ in
            Task { @MainActor in
                self?.refreshSecrets()
                SettingsWindow.route("secrets")
            }
        }
        harness?.rememberedAnswers.onChange = { [weak self] in
            Task { @MainActor in self?.refreshRememberedAnswers() }
        }
        harness?.integrations.onChange = { [weak self] in
            Task { @MainActor in self?.refreshIntegrations() }
        }
        harness?.macMCP.onChange = { [weak self] in
            Task { @MainActor in self?.refreshMCP() }
        }
        harness?.memory.onChange = { [weak self] in
            Task { @MainActor in self?.refreshMemory() }
        }
        refreshMemory()
        refreshSecrets()
        refreshRememberedAnswers()
        refreshIntegrations()
        refreshMCP()
        startTelegramBot()
        do {
            try harness?.startControl(shareWithSandboxedTelegram: true)
            installSetupRoutes()
        } catch {
            message = L10n.tr("harnessController.telegram.can.t.reach.dictator", L10n.argument(error))
        }
        if let harness {
            DuckRenderHost.startForApp(paths: harness.paths, journal: harness.journal)
        }
        hasModelKey = harness?.hasModelKey ?? false
        signInEnded = harness?.modelSignInEnded ?? false
        reloadSettings()
        harness?.onPhaseChange = { [weak self] in
            Task { @MainActor in self?.refreshNow() }
        }
        AgentLink.workingChanged = { [weak self] in
            Task { @MainActor in self?.working = AgentLink.working }
        }
        for name in [NSWindow.didChangeOcclusionStateNotification, NSApplication.didBecomeActiveNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refreshNow() }
            }
        }
        refreshNow()
        setUpInBackground()
    }

    static let visibleRefresh: TimeInterval = 1.5
    static let hiddenRefresh: TimeInterval = 10

    var refreshesOften: Bool {
        isBusy || checkingNetwork || (NSApp?.windows.contains { $0.canBecomeMain && $0.isVisible && $0.occlusionState.contains(.visible) } ?? false)
    }

    func refreshNow() {
        refresh()
        retryBackgroundSetupIfDue()
        timer?.invalidate()
        let interval = refreshesOften ? HarnessController.visibleRefresh : HarnessController.hiddenRefresh
        let next = Timer(timeInterval: interval, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.refreshNow() }
        }
        next.tolerance = interval * 0.2
        RunLoop.main.add(next, forMode: .common)
        timer = next
    }

    static let backgroundSetupDeclinedKey = "backgroundSetupDeclined"
    static let readyTipKey = "readyTipPending"
    static let readyCelebratedKey = "readyTipCelebrated"

    var bootsAfterSetup: Bool {
        guard firstSetup else { return false }
        switch phase {
        case .starting, .installingPlugin, .provisioning:
            return true
        case .stopped, .notProvisioned:
            return startsAfterSetup
        case .ready, .failed:
            return false
        }
    }

    var readyCelebrated: Bool {
        get { rehearsal?.celebrated ?? UserDefaults.standard.bool(forKey: HarnessController.readyCelebratedKey) }
        set {
            if let rehearsal {
                rehearsal.celebrated = newValue
            } else {
                UserDefaults.standard.set(newValue, forKey: HarnessController.readyCelebratedKey)
            }
        }
    }

    func dismissReadyTip(openTelegram: Bool) {
        if let rehearsal {
            rehearsal.dismissReady()
            return
        }
        UserDefaults.standard.removeObject(forKey: HarnessController.readyTipKey)
        UserDefaults.standard.removeObject(forKey: HarnessController.readyCelebratedKey)
        showsReadyTip = false
        if openTelegram {
            showTelegram()
        }
    }

    private func setUpInBackground() {
        guard let harness, !isProvisioned, phase != .provisioning, harness.paths.storageProblem == nil,
              !UserDefaults.standard.bool(forKey: HarnessController.backgroundSetupDeclinedKey) else { return }
        harness.journal.log("app", "setting up the VM in the background while Telegram and the model are being set up")
        lastBackgroundSetup = Date()
        provision(thenStart: true, automatic: true)
    }

    @ObservationIgnored private var lastBackgroundSetup: Date?
    @ObservationIgnored private var backgroundRetries = 0
    nonisolated static let backgroundRetryLimit = 3

    var retriesSetupOnItsOwn: Bool {
        backgroundRetries < HarnessController.backgroundRetryLimit && !UserDefaults.standard.bool(forKey: HarnessController.backgroundSetupDeclinedKey) && (harness != nil || rehearsal != nil)
    }

    nonisolated static func backgroundRetryDue(blocked: Bool, failed: Bool, since last: Date?, retries: Int, now: Date = Date()) -> Bool {
        guard blocked || failed, retries < backgroundRetryLimit else {
            return false
        }
        let wait: TimeInterval = blocked ? 5 * 60 : 10 * 60
        return now.timeIntervalSince(last ?? .distantPast) >= wait
    }

    private func retryBackgroundSetupIfDue() {
        guard harness != nil, !isProvisioned, phase != .provisioning, !checkingNetwork,
              !UserDefaults.standard.bool(forKey: HarnessController.backgroundSetupDeclinedKey),
              HarnessController.backgroundRetryDue(blocked: setupBlocked != nil, failed: setup?.isFailed == true, since: lastBackgroundSetup, retries: backgroundRetries) else { return }
        backgroundRetries += 1
        harness?.journal.log("app", "trying the background VM setup again (\(backgroundRetries) of \(HarnessController.backgroundRetryLimit))")
        setUpInBackground()
    }

    var paths: HarnessPaths? { harness?.paths }
    var isProvisioned: Bool { harness?.paths.isProvisioned ?? previewProvisioned }
    private var previewProvisioned = false
    private var previewRunning = false
    var isRunning: Bool { harness?.isRunning ?? previewRunning }
    var isBusy: Bool { phase == .provisioning || phase == .installingPlugin || phase == .starting }

    var canStart: Bool {
        guard harness != nil || rehearsal != nil else { return false }
        let holding = HarnessController.holdsVM(movingStorage: storageProgress != nil, updateStep: agentUpdateStep, startingForUpdate: startingForUpdate)
        return HarnessController.mayStart(hasModelKey: hasModelKey, isProvisioned: isProvisioned, isRunning: isRunning, movingStorage: holding, phase: phase)
    }

    nonisolated static func holdsVM(movingStorage: Bool, updateStep: AgentUpdateStep?, startingForUpdate: Bool) -> Bool {
        return movingStorage || (updateStep == .restorePoint && !startingForUpdate)
    }

    nonisolated static func mayStart(hasModelKey: Bool, isProvisioned: Bool, isRunning: Bool, movingStorage: Bool, phase: HarnessPhase) -> Bool {
        guard hasModelKey, isProvisioned, !isRunning, !movingStorage else { return false }
        return phase == .stopped || phase == .failed
    }

    nonisolated static func restartsWhenAsked(phase: HarnessPhase, movingStorage: Bool) -> Bool {
        return phase != .installingPlugin && phase != .provisioning && !movingStorage
    }

    var phaseTitle: String {
        if let unavailable { return L10n.tr("harnessController.unavailable", L10n.argument(unavailable)) }
        if agentUpdateStep != nil { return L10n.tr("harnessController.updating.the.agent") }
        if stopping { return restartAfterStop ? L10n.tr("harnessController.restarting") : L10n.tr("harnessController.stopping") } //TODOLANG
        switch phase {
        case .notProvisioned: return L10n.tr("harnessController.not.set.up")
        case .stopped: return L10n.tr("harnessController.stopped")
        case .provisioning: return L10n.tr("harnessController.getting.ready") //TODOLANG
        case .installingPlugin: return L10n.tr("harnessController.installing.a.plugin")
        case .starting: return L10n.tr("harnessController.starting.the.agent")
        case .ready: return L10n.tr("harnessController.running")
        case .failed: return L10n.tr("harnessController.something.went.wrong")
        }
    }

    var symbol: String {
        switch phase {
        case .ready: return telegramConnected ? "brain.head.profile.fill" : "brain.head.profile"
        case .starting, .provisioning, .installingPlugin: return "hourglass"
        case .failed: return "exclamationmark.triangle"
        default: return "brain"
        }
    }

    func refresh() {
        guard let harness else { return }
        let config = (try? harness.loadConfig()) ?? .default
        update(\.requestsToday, harness.requestsToday)
        update(\.dailyLimit, config.dailyRequestLimit)
        update(\.telegramBot, harness.telegramBot.status)
        update(\.phase, harness.phase)
        update(\.stopping, harness.isStopping)
        if phase == .ready {
            bootRetries.succeeded()
        }
        update(\.detail, CoreL10n.diagnostic(harness.phaseDetail))
        update(\.progress, harness.phaseProgress)
        update(\.setup, harness.setupProgress)
        update(\.accessibility, MacAccess.isTrusted)
        update(\.telegramConnected, harness.isTelegramConnected)
        refreshTelegramApp(connected: harness.isTelegramConnected)
        update(\.pairingRequested, harness.pairingRequested)
        update(\.pairingDeclined, harness.pairingDeclined)
        let pairing = harness.pairingState(config)
        update(\.paired, pairing == .paired || (pairing == .unverified && config.paired))
        update(\.agentInstall, harness.agentInstall)
        update(\.autoUpdateAgent, config.autoUpdateAgent)
        update(\.provider, config.provider)
        update(\.providerTitle, config.llmProvider?.title ?? config.provider)
        update(\.model, config.model)
        update(\.isLocalModel, config.llmProvider?.isLocal == true)
        update(\.usesChatGPTPlan, config.llmProvider?.signIn == true)
        update(\.baseURL, config.llmBaseURL)
        update(\.resources, HarnessResources(config))
        update(\.diskUsedGB, (harness.diskUsedGB * 10).rounded() / 10)
        update(\.internet, config.internet)
        update(\.autoApprove, config.autoApprove)
        update(\.lockdown, config.lockdown)
        update(\.reviewReports, config.reviewReports)
        update(\.autoSpeed, config.autoSpeed)
        update(\.priority, config.serviceTier == "priority")
        update(\.fastModel, config.fastModel)
        update(\.installedPlugins, Set(harness.plugins.installed.keys))
        update(\.pluginProgress, harness.pluginInstallProgress)
        let display = harness.isRunning ? harness.displayMachine : nil
        if display !== displayMachine {
            displayMachine = display
        }
        refreshIncidents()
        refreshEvals()
    }

    private func update<Value: Equatable>(_ keyPath: ReferenceWritableKeyPath<HarnessController, Value>, _ value: Value) {
        if self[keyPath: keyPath] != value {
            self[keyPath: keyPath] = value
        }
    }

    private var evalsStamp: [AnyHashable]?

    func refreshEvals() {
        guard let harness else { return }
        let attributes = try? FileManager.default.attributesOfItem(atPath: harness.paths.evals.path)
        let stamp: [AnyHashable] = [attributes?[.modificationDate] as? Date ?? .distantPast, attributes?[.size] as? Int ?? -1]
        guard stamp != evalsStamp else { return }
        evalsStamp = stamp
        let runs = EvalStore.runs(at: harness.paths.evals)
        guard let last = runs.last else {
            lastEval = nil
            return
        }
        if last != lastEval {
            lastEval = last
            evalRegressions = last.regressions(since: runs.dropLast().last { $0.suite == last.suite })
        }
    }

    func runEvals(suite: String = "default") {
        guard let harness, evaluating == nil else { return }
        evaluating = L10n.tr("harnessController.starting")
        let paths = harness.paths
        Task.detached { [weak self] in
            let runner = EvalRunner(paths: paths)
            runner.log = { line in
                Task { @MainActor in self?.evaluating = line }
            }
            let result = runner.run(suite: suite)
            if case let .success(run) = result {
                try? EvalStore.append(run, to: paths.evals)
            }
            await MainActor.run {
                self?.evaluating = nil
                if case let .failure(error) = result {
                    self?.message = error.localizedMessage
                }
                self?.refreshEvals()
            }
        }
    }

    func refreshIncidents() {
        guard let harness else { return }
        let all = harness.incidents.all
        if all != incidents {
            incidents = all
        }
        let label = all.contains { $0.resolved == nil } ? "!" : nil
        if let app = NSApp, app.dockTile.badgeLabel != label {
            app.dockTile.badgeLabel = label
        }
    }

    func scanCrashReports() {
        for delay in [0.0, 15, 60, 180] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self else { return }
                let pending = self.crashReportStore.pending()
                if pending != self.crashReports {
                    self.crashReports = pending
                }
            }
        }
    }

    func sendCrashReportsFromTelegram() {
        crashReportStore.markHandled(crashReports)
        crashReports = []
        if let telegram = NSWorkspace.shared.urlForApplication(withBundleIdentifier: HarnessCrashReports.telegramBundleIdentifier) {
            NSWorkspace.shared.openApplication(at: telegram, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    func dismissCrashReports() {
        crashReportStore.markHandled(crashReports)
        crashReports = []
    }

    func dismissIncident(_ id: UUID?) {
        harness?.incidents.dismiss(id: id)
        refreshIncidents()
    }

    func connect() {
        if let rehearsal {
            rehearsal.connect()
            return
        }
        harness?.pairingRequested = true
        message = nil
        refresh()
        bringTelegramForward()
    }

    func showTelegram() {
        guard rehearsal == nil else { return }
        guard let pid = harness?.telegramProcess, let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated else {
            bringTelegramForward()
            return
        }
        guard let url = app.bundleURL else {
            app.activate()
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
            if error != nil {
                NSRunningApplication(processIdentifier: pid)?.activate()
            }
        }
    }

    private func bringTelegramForward() {
        let running = TelegramApps.allBundleIdentifiers.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0) }.filter { !$0.isTerminated }
        if let app = running.first {
            app.activate()
            return
        }
        Task.detached(priority: .userInitiated) {
            guard let app = TelegramApps.installed().first(where: \.isHarness) else {
                return
            }
            await MainActor.run {
                NSWorkspace.shared.openApplication(at: app.url, configuration: NSWorkspace.OpenConfiguration())
            }
        }
    }

    func cancelPairing() {
        if let rehearsal {
            rehearsal.cancelPairing()
            return
        }
        harness?.pairingRequested = false
        refresh()
    }

    func disconnect() {
        if let rehearsal {
            rehearsal.disconnect()
            return
        }
        _ = harness?.disconnect()
        refresh()
    }

    private func credentialsChanged() {
        hasModelKey = harness?.hasModelKey ?? false
        signInEnded = harness?.modelSignInEnded ?? false
        refreshChatGPT()
        refreshAccounts()
        refresh()
        ensureRunning(restart: true)
    }

    func ensureRunning(restart: Bool = false) {
        guard let harness, hasModelKey, !quitting else { return }
        let outdated = isProvisioned && harness.paths.imageVersion < GuestScripts.imageVersion
        if !isProvisioned || (outdated && !harness.isRunning) {
            guard phase != .provisioning else { return }
            provision(thenStart: true)
        } else if harness.isRunning {
            if restart && HarnessController.restartsWhenAsked(phase: phase, movingStorage: storageProgress != nil) {
                restartAfterStop = true
                harness.stop()
                refresh()
            }
        } else {
            start()
        }
    }

    func start() {
        if let rehearsal {
            rehearsal.start()
            return
        }
        guard let harness, canStart, !quitting else { return }
        bootRetry?.cancel()
        bootRetry = nil
        harness.run(fresh: false) { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                self.refresh()
                self.finishStopping()
                if self.restartAfterStop {
                    self.restartAfterStop = false
                    self.start()
                } else if case .failure = result {
                    self.scheduleBootRetry()
                }
            }
        }
        refresh()
    }

    func stop() {
        if let rehearsal {
            rehearsal.stop()
            return
        }
        restartAfterStop = false
        firstSetup = false
        startsAfterSetup = false
        bootRetry?.cancel()
        bootRetry = nil
        harness?.stop()
        refresh()
    }

    private func scheduleBootRetry() {
        guard bootRetry == nil, let harness, BootRetry.shouldRetry(quitting: quitting, running: harness.isRunning, phase: phase) else { return }
        let delay = bootRetries.failed()
        harness.journal.log("app", "agent failed to start, retrying in \(Int(delay))s (attempt \(bootRetries.failures))")
        bootRetry = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            self.bootRetry = nil
            guard let harness = self.harness, BootRetry.shouldRetry(quitting: self.quitting, running: harness.isRunning, phase: self.phase) else { return }
            if HarnessController.holdsVM(movingStorage: self.storageProgress != nil, updateStep: self.agentUpdateStep, startingForUpdate: self.startingForUpdate) {
                self.scheduleBootRetry()
                return
            }
            self.ensureRunning()
        }
    }

    func stopForQuit(_ finished: @escaping () -> Void) {
        quitting = true
        bootRetry?.cancel()
        bootRetry = nil
        let done = { [weak harness] in
            harness?.stopChildren()
            harness?.stopControl()
            DuckRenderHost.stopForApp()
            guard let harness else {
                finished()
                return
            }
            DispatchQueue.global(qos: .userInitiated).async {
                let closed = DispatchSemaphore(value: 0)
                DispatchQueue.global(qos: .userInitiated).async {
                    harness.chatGPT.close(within: 5)
                    closed.signal()
                }
                _ = closed.wait(timeout: .now() + 8)
                DispatchQueue.main.async(execute: finished)
            }
        }
        guard let harness, harness.isRunning else {
            done()
            return
        }
        restartAfterStop = false
        stopWaiters.append(done)
        harness.stop()
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 30_000_000_000)
            self?.finishStopping()
        }
    }

    private func finishStopping() {
        let waiters = stopWaiters
        stopWaiters = []
        waiters.forEach { $0() }
    }

    func provision(thenStart: Bool = false, automatic: Bool = false) {
        if let rehearsal {
            rehearsal.provision(automatic: automatic)
            return
        }
        guard let harness, !harness.isRunning, phase != .provisioning, !checkingNetwork, storageProgress == nil else { return }
        if !automatic {
            UserDefaults.standard.removeObject(forKey: HarnessController.backgroundSetupDeclinedKey)
            backgroundRetries = 0
        }
        checkingNetwork = true
        if !automatic {
            message = L10n.tr("harnessController.checking.the.network.before.setting.up.the.agent") //TODOLANG
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let issue = harness.preflightNetwork()
            DispatchQueue.main.async {
                self.checkingNetwork = false
                if !automatic {
                    self.message = nil
                }
                if let issue {
                    if automatic {
                        harness.journal.log("app", "background VM setup waits: \(SetupNetwork.message(issue, language: "en"))")
                        self.setupBlocked = SetupNetwork.message(issue)
                        return
                    }
                    SettingsAlert.confirm(L10n.tr("harnessController.the.agent.s.computer.may.not.be.able"), SetupNetwork.message(issue), ok: L10n.tr("harnessController.start.anyway"), declined: { //TODOLANG
                        self.message = SetupNetwork.message(issue)
                    }) {
                        self.setupBlocked = nil
                        self.startProvisioning(thenStart: thenStart)
                    }
                    return
                }
                self.setupBlocked = nil
                self.startProvisioning(thenStart: thenStart)
            }
        }
    }

    func dismissSetup() {
        if let rehearsal {
            rehearsal.dismissSetup()
            return
        }
        harness?.dismissSetup()
        refresh()
    }

    func retrySetup() {
        if let rehearsal {
            rehearsal.retry()
            return
        }
        guard let harness else { return }
        if HarnessController.retryStartsTheAgent(isProvisioned: harness.paths.isProvisioned, imageVersion: harness.paths.imageVersion, failedAtStart: harness.setupProgress?[.start].state == .failed) {
            guard canStart else {
                message = hasModelKey ? L10n.tr("harnessController.the.agent.can.t.start.right.now.try") : signInEnded ? L10n.tr("harnessController.sign.in.to.chatgpt.again.first.in.model") : L10n.tr("harnessController.choose.a.model.first.in.model") //TODOLANG
                return
            }
            harness.resumeSetup()
            start()
        } else {
            provision(thenStart: true)
        }
    }

    nonisolated static func retryStartsTheAgent(isProvisioned: Bool, imageVersion: Int, failedAtStart: Bool) -> Bool {
        return failedAtStart && isProvisioned && imageVersion >= GuestScripts.imageVersion
    }

    private func startProvisioning(thenStart: Bool) {
        guard let harness, !harness.isRunning, phase != .provisioning else { return }
        let first = !harness.paths.isProvisioned
        firstSetup = first
        startsAfterSetup = first && thenStart
        harness.provision(force: harness.paths.isProvisioned) { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                self.refresh()
                self.finishStopping()
                if case let .failure(error) = result {
                    self.startsAfterSetup = false
                    self.lastBackgroundSetup = Date()
                    self.message = HarnessMessage.text(error)
                } else {
                    if first {
                        UserDefaults.standard.set(true, forKey: HarnessController.readyTipKey)
                        UserDefaults.standard.removeObject(forKey: HarnessController.readyCelebratedKey)
                        self.showsReadyTip = true
                    }
                    if thenStart, self.canStart, !self.quitting {
                        self.start()
                    } else {
                        self.startsAfterSetup = false
                    }
                }
            }
        }
        refresh()
    }

    private var latestInstalls: Set<String> = []

    func retryInstall(_ plugin: HarnessPlugin) {
        install(plugin, latest: latestInstalls.contains(plugin.id))
    }

    func install(_ plugin: HarnessPlugin, latest: Bool = false) {
        guard let harness, installingPlugin == nil, waitingToInstall == nil else { return }
        if latest {
            latestInstalls.insert(plugin.id)
        } else {
            latestInstalls.remove(plugin.id)
        }
        if harness.isRunning && !harness.isIdle {
            waitingToInstall = plugin.id
            harness.beginPluginInstall(plugin, stage: .waiting)
            message = L10n.tr("harnessController.installs.as.soon.as.the.agent.finishes.what", L10n.argument(plugin.localizedName))
            Task { @MainActor [weak self] in
                while harness.isRunning && !harness.isIdle && !harness.isPluginInstallCancelled {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                }
                guard let self else { return }
                self.waitingToInstall = nil
                if harness.isPluginInstallCancelled {
                    harness.recordPluginInstall(plugin.id, .cancelled)
                    self.message = L10n.tr("harnessController.install.cancelled", L10n.argument(plugin.localizedName))
                    return
                }
                self.install(plugin, latest: latest)
            }
            return
        }
        installingPlugin = plugin.id
        let wasRunning = harness.isRunning
        harness.beginPluginInstall(plugin, stage: wasRunning ? .stopping : .preparing)
        let begin = { [weak self] in
            guard let self else { return }
            harness.installPlugin(id: plugin.id, latest: latest) { result in
                Task { @MainActor in
                    self.installingPlugin = nil
                    self.refresh()
                    self.finishStopping()
                    if case let .failure(error) = result {
                        self.message = error is PluginInstallCancelled || error is VMStopRequested ? L10n.tr("harnessController.install.cancelled", L10n.argument(plugin.localizedName)) : "\(plugin.localizedName): \(Harness.pluginInstallFailure(error))"
                    } else {
                        self.message = L10n.tr("harnessController.is.installed", L10n.argument(plugin.localizedName))
                    }
                    if wasRunning || self.paired {
                        self.start()
                    }
                }
            }
            self.refresh()
        }
        if wasRunning {
            stopWaiters.append(begin)
            restartAfterStop = false
            harness.stop()
        } else {
            begin()
        }
    }

    func cancelInstall() {
        harness?.cancelPluginInstall()
    }

    func retryInstall(_ id: String) {
        guard let plugin = HarnessPlugins.all.first(where: { $0.id == id }) else { return }
        install(plugin)
    }

    func resetAgent() {
        if let rehearsal {
            rehearsal.reset()
            return
        }
        guard let harness, !harness.isRunning else { return }
        try? harness.reset()
        refresh()
    }

    func loadModels() {
        guard let harness else { return }
        DispatchQueue.global().async {
            let result = harness.availableModels()
            var suggestion: (message: String, address: String)?
            if case .failure = result, let health = harness.localModel?.check(), health.kind == .otherAddress, let address = health.suggestedBaseURL {
                suggestion = (health.message ?? address, address)
            }
            DispatchQueue.main.async {
                self.modelAddressSuggestion = suggestion
                switch result {
                case let .success(list):
                    self.models = list
                    self.modelsError = nil
                case let .failure(error):
                    self.models = []
                    self.modelsError = error.localizedMessage
                }
            }
        }
    }

    func useModelAddress(_ address: String) {
        guard let harness, let provider = (try? harness.loadConfig())?.provider else { return }
        DispatchQueue.global().async {
            let (status, body) = harness.updateCredentials(["provider": provider, "baseURL": address])
            DispatchQueue.main.async {
                self.message = status == 200 ? L10n.tr("harnessController.dictator.now.uses", L10n.argument(address)) : body["error"] as? String ?? L10n.tr("harnessController.that.address.didn.t.work") //TODOLANG
                self.modelAddressSuggestion = nil
                self.refresh()
                self.loadModels()
            }
        }
    }

    func chooseModel(_ value: String) {
        guard let harness, value != model else { return }
        switch harness.setModel(value, effort: nil) {
        case .success:
            model = value
            fastModel = (try? harness.loadConfig())?.fastModel ?? fastModel
            message = L10n.tr("harnessController.now.using", L10n.argument(value)) //TODOLANG
        case let .failure(error):
            message = error.localizedMessage
        }
    }

    func refreshStorage() {
        guard let harness else { return }
        DispatchQueue.global(qos: .utility).async {
            let info = harness.storageInfo()
            let copies = harness.diskCopies()
            DispatchQueue.main.async {
                self.storage = info
                self.diskCopies = copies
            }
        }
    }

    nonisolated static func diskCopyDate(_ date: Date) -> String {
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    func removeDiskCopy(_ copy: VMDiskCopy) {
        guard let harness, !diskCopyBusy else { return }
        let details = L10n.tr("harnessController.the.disk.from.is.deleted.this.frees", L10n.argument(HarnessController.diskCopyDate(copy.kept)), L10n.argument(VMStorage.bytes(copy.allocatedBytes))) //TODOLANG
        SettingsAlert.confirm(L10n.tr("harnessController.remove.this.disk"), details, ok: L10n.tr("harnessController.remove.disk"), destructive: true) { [weak self] in //TODOLANG
            guard let self, !self.diskCopyBusy else { return }
            self.diskCopyBusy = true
            DispatchQueue.global(qos: .userInitiated).async {
                let result = harness.removeDiskCopy(copy.url)
                DispatchQueue.main.async {
                    self.diskCopyBusy = false
                    switch result {
                    case let .success(freed):
                        self.message = L10n.tr("harnessController.the.disk.is.removed.and.is.free", L10n.argument(VMStorage.bytes(freed))) //TODOLANG
                    case let .failure(error):
                        self.message = error.localizedMessage
                    }
                    self.refreshStorage()
                }
            }
        }
    }

    func putBackDiskCopy(_ copy: VMDiskCopy) {
        guard let harness, copy.canPutBack, !diskCopyBusy, storageProgress == nil, !removingVM else { return }
        var details = [L10n.tr("harnessController.the.agent.goes.back.to.its.disk", L10n.argument(HarnessController.diskCopyDate(copy.kept)))] //TODOLANG
        if harness.isRunning {
            details.append(L10n.tr("harnessController.the.agent.stops.and.starts.again")) //TODOLANG
        }
        SettingsAlert.confirm(L10n.tr("harnessController.put.this.disk.back"), details.joined(separator: "\n\n"), ok: L10n.tr("harnessController.put.back"), destructive: false) { [weak self] in //TODOLANG
            self?.performPutBack(copy)
        }
    }

    private func performPutBack(_ copy: VMDiskCopy) {
        guard let harness, !diskCopyBusy, storageProgress == nil, !removingVM else { return }
        let wasRunning = harness.isRunning
        diskCopyBusy = true
        let perform: () -> Void = { [weak self] in
            DispatchQueue.global(qos: .userInitiated).async {
                let result = harness.putBackDiskCopy(copy.url)
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.diskCopyBusy = false
                    switch result {
                    case .success:
                        self.message = L10n.tr("harnessController.the.disk.from.is.back", L10n.argument(HarnessController.diskCopyDate(copy.kept))) //TODOLANG
                        if wasRunning {
                            self.ensureRunning()
                        }
                    case let .failure(error):
                        self.message = error.localizedMessage
                    }
                    self.refreshStorage()
                    self.refresh()
                }
            }
        }
        if wasRunning {
            restartAfterStop = false
            stopWaiters.append(perform)
            harness.stop()
        } else {
            perform()
        }
    }

    func chooseStorage() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = L10n.tr("harnessController.use.this.folder") //TODOLANG
        panel.message = L10n.tr("harnessController.choose.where.to.keep.the.agent.s.vm") //TODOLANG
        guard panel.runModal() == .OK, let url = panel.url else { return }
        moveStorage(to: url)
    }

    func moveStorage(to folder: URL?) {
        guard let harness, storageProgress == nil else { return }
        let (target, check) = harness.checkStorageMove(to: folder)
        if let problem = check.problem {
            message = VMStorage.message(problem)
            return
        }
        var details: [String] = [target.path]
        if harness.isRunning {
            details.append(L10n.tr("harnessController.the.agent.stops.while.its.disk.is.copied")) //TODOLANG
        }
        details.append(contentsOf: check.warnings.map(VMStorage.message))
        SettingsAlert.confirm(folder == nil ? L10n.tr("harnessController.move.the.vm.back.to.this.mac") : L10n.tr("harnessController.move.the.vm.to", L10n.argument(target.deletingLastPathComponent().lastPathComponent)), details.joined(separator: "\n\n"), ok: L10n.tr("harnessController.move")) { [weak self] in //TODOLANG
            self?.performStorageMove(to: folder)
        }
    }

    private func performStorageMove(to folder: URL?) {
        guard let harness, storageProgress == nil else { return }
        let wasRunning = harness.isRunning
        storageProgress = 0
        let perform: () -> Void = { [weak self] in
            DispatchQueue.global(qos: .userInitiated).async {
                let result = harness.moveStorage(to: folder) { value in
                    DispatchQueue.main.async { self?.storageProgress = value }
                }
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.storageProgress = nil
                    switch result {
                    case let .success(url):
                        self.message = folder == nil ? L10n.tr("harnessController.the.vm.is.back.on.this.mac") : L10n.tr("harnessController.the.vm.now.lives.in", L10n.argument(url.path)) //TODOLANG
                    case let .failure(error):
                        self.message = error.localizedMessage
                    }
                    self.refreshStorage()
                    self.refresh()
                    if wasRunning {
                        self.ensureRunning()
                    }
                }
            }
        }
        if wasRunning {
            restartAfterStop = false
            stopWaiters.append(perform)
            harness.stop()
        } else {
            perform()
        }
    }

    func removeVM() {
        guard let harness, storageProgress == nil, !removingVM, !isBusy else { return }
        var details = [L10n.tr("harnessController.this.deletes.the.agent.s.linux.computer.its", L10n.argument(storage?.isExternal == true ? storage?.volumeName ?? harness.paths.storageRoot.path : L10n.tr("common.thisMac.source")))] //TODOLANG
        if harness.isRunning {
            details.append(L10n.tr("harnessController.the.agent.stops.first")) //TODOLANG
        }
        SettingsAlert.confirm(L10n.tr("harnessController.remove.the.vm"), details.joined(separator: "\n\n"), ok: L10n.tr("harnessController.remove.vm"), destructive: true) { [weak self] in //TODOLANG
            self?.performRemoveVM()
        }
    }

    private func performRemoveVM() {
        guard let harness, storageProgress == nil, !removingVM, !isBusy else { return }
        let wasRunning = harness.isRunning
        removingVM = true
        let perform: () -> Void = { [weak self] in
            DispatchQueue.global(qos: .userInitiated).async {
                let result = harness.removeVM()
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.removingVM = false
                    switch result {
                    case let .success(freed):
                        UserDefaults.standard.set(true, forKey: HarnessController.backgroundSetupDeclinedKey)
                        self.message = L10n.tr("harnessController.the.vm.is.removed.and.is.free.again", L10n.argument(VMStorage.bytes(freed))) //TODOLANG
                    case let .failure(error):
                        self.message = error.localizedMessage
                    }
                    self.refreshStorage()
                    self.refresh()
                }
            }
        }
        if wasRunning {
            restartAfterStop = false
            stopWaiters.append(perform)
            harness.stop()
        } else {
            perform()
        }
    }

    private func observeVolumes() {
        let center = NSWorkspace.shared.notificationCenter
        let volume: (Notification) -> URL? = { $0.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL }
        volumeObservers.append(center.addObserver(forName: NSWorkspace.willUnmountNotification, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, let harness = self.harness, let url = volume(note), VMStorage.matches(volume: url, location: harness.paths.externalStorage), harness.isRunning else { return }
                harness.journal.log("storage", "\(url.lastPathComponent) is being ejected; stopping the VM first")
                self.resumeAfterMount = true
                self.stop()
            }
        })
        volumeObservers.append(center.addObserver(forName: NSWorkspace.didUnmountNotification, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, let harness = self.harness, let url = volume(note), VMStorage.matches(volume: url, location: harness.paths.externalStorage) else { return }
                harness.noteStorageChanged()
                self.refresh()
                self.refreshStorage()
            }
        })
        volumeObservers.append(center.addObserver(forName: NSWorkspace.didMountNotification, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, let harness = self.harness, let url = volume(note), VMStorage.matches(volume: url, location: harness.paths.externalStorage) else { return }
                harness.noteStorageChanged()
                self.refresh()
                self.refreshStorage()
                if self.resumeAfterMount || (!harness.isRunning && self.hasModelKey) {
                    self.resumeAfterMount = false
                    self.ensureRunning()
                }
            }
        })
    }

    func applyResources(_ value: HarnessResources) {
        guard let harness else { return }
        do {
            try harness.setResources(value)
            resources = value
            message = L10n.tr("harnessController.resources.saved.restarting.the.vm")
            ensureRunning(restart: true)
        } catch {
            message = HarnessMessage.text(error)
        }
    }

    func saveCredentials(provider: LLMProvider, key: String, baseURL: String = "", completion: @escaping (String?) -> Void) {
        guard let harness else { return }
        DispatchQueue.global().async {
            let (status, body) = harness.updateCredentials(["provider": provider.id, "apiKey": key, "baseURL": baseURL])
            DispatchQueue.main.async {
                completion(status == 200 ? nil : body["error"] as? String ?? L10n.tr("harnessController.couldn.t.save.the.key"))
            }
        }
    }

    func saveCustom(id: String, name: String, baseURL: String, model: String, key: String, completion: @escaping (String?) -> Void) {
        guard let harness else { return }
        DispatchQueue.global().async {
            let (status, body) = harness.updateCredentials(["provider": id, "name": name, "baseURL": baseURL, "model": model, "apiKey": key])
            DispatchQueue.main.async {
                completion(status == 200 ? nil : body["error"] as? String ?? L10n.tr("harnessController.couldn.t.connect.the.endpoint")) //TODOLANG
            }
        }
    }

    func refreshAccounts() {
        guard let harness else { return }
        DispatchQueue.global().async {
            let list = harness.modelAccounts()
            DispatchQueue.main.async {
                self.accounts = list
            }
        }
    }

    func useAccount(_ provider: LLMProvider, completion: @escaping (String?) -> Void) {
        if let rehearsal {
            rehearsal.signIn(completion)
            return
        }
        saveCredentials(provider: provider, key: "") { message in
            if message == nil {
                self.message = L10n.tr("harnessController.now.using", L10n.argument(provider.title))
                self.hasModelKey = self.harness?.hasModelKey ?? false
                self.signInEnded = self.harness?.modelSignInEnded ?? false
                self.loadModels()
            }
            completion(message)
        }
    }

    func removeAccount(_ id: String) {
        guard let harness else { return }
        DispatchQueue.global().async {
            let result = harness.removeModelAccount(id)
            DispatchQueue.main.async {
                if case let .failure(error) = result {
                    self.message = error.localizedMessage
                }
                self.refreshAccounts()
            }
        }
    }

    func refreshChatGPT() {
        guard let harness else { return }
        DispatchQueue.global().async {
            let credentials = harness.chatGPT.credentials
            DispatchQueue.main.async {
                self.chatGPTAccount = credentials?.canUsePlan == true ? credentials?.email ?? L10n.tr("harnessController.your.chatgpt.account") : nil
            }
        }
    }

    func refreshGoogle() {
        guard let harness else { return }
        DispatchQueue.global().async {
            let email = harness.gmail.credentials.map { $0.email ?? L10n.tr("harnessController.your.google.account") } //TODOLANG
            let configured = harness.gmail.isConfigured
            let signingIn = harness.gmailSignIn.isRunning
            DispatchQueue.main.async {
                self.update(\.gmailAccount, email)
                self.update(\.googleConfigured, configured)
                self.update(\.gmailSigningIn, signingIn)
            }
        }
    }

    func signInGmail() {
        guard let harness, !gmailSigningIn else { return }
        gmailSigningIn = true
        DispatchQueue.global().async {
            let result = harness.signInGmail()
            DispatchQueue.main.async {
                self.gmailSigningIn = false
                if case let .failure(error) = result {
                    self.message = error.localizedMessage
                } else {
                    self.message = L10n.tr("harnessController.gmail.is.connected.the.agent.can.read.draft") //TODOLANG
                }
                self.refreshGoogle()
            }
        }
    }

    func refreshPhone() {
        guard let harness else { return }
        DispatchQueue.global().async {
            let calls = harness.phoneCalls
            let connected = calls.isConnected
            let from = calls.from
            let today = calls.history.filter { Calendar.current.isDateInToday($0.started) }.count
            let ask = calls.askFirst
            let daily = calls.dailyLimit
            let concurrent = calls.concurrentLimit
            DispatchQueue.main.async {
                if self.phoneConnected != connected { self.phoneConnected = connected }
                if self.phoneFrom != from { self.phoneFrom = from }
                if self.phoneCallsToday != today { self.phoneCallsToday = today }
                if self.phoneAskFirst != ask { self.phoneAskFirst = ask }
                if self.phoneDailyLimit != daily { self.phoneDailyLimit = daily }
                if self.phoneConcurrent != concurrent { self.phoneConcurrent = concurrent }
            }
        }
    }

    func connectPhone(key: String) {
        guard let harness, !phoneBusy else { return }
        phoneBusy = true
        DispatchQueue.global().async {
            let result = harness.phoneCalls.connect(key: key)
            DispatchQueue.main.async {
                self.phoneBusy = false
                switch result {
                case let .success(summary):
                    self.message = L10n.tr("harnessController.phone.calls.are.on", L10n.argument(summary)) + (harness.phoneCalls.askFirst ? L10n.tr("harnessController.every.call.asks.you.first") : L10n.tr("harnessController.calls.go.without.asking")) //TODOLANG
                case let .failure(error):
                    self.message = error.localizedMessage
                }
                self.refreshPhone()
            }
        }
    }

    func setPhoneOptions(askFirst: Bool? = nil, dailyLimit: Int? = nil, concurrentLimit: Int? = nil, confirmed: Bool = false) {
        guard let harness else { return }
        if askFirst == false, phoneAskFirst, !confirmed {
            SettingsAlert.confirm(L10n.tr("harnessController.let.the.agent.call.without.asking"), L10n.tr("harnessController.the.agent.will.dial.as.soon.as.it"), ok: L10n.tr("harnessController.call.without.asking"), destructive: true) { [weak self] in //TODOLANG
                self?.setPhoneOptions(askFirst: askFirst, dailyLimit: dailyLimit, concurrentLimit: concurrentLimit, confirmed: true)
            }
            return
        }
        harness.phoneCalls.setOptions(askFirst: askFirst, dailyLimit: dailyLimit, concurrentLimit: concurrentLimit)
        refreshPhone()
    }

    func disconnectPhone() {
        harness?.phoneCalls.disconnect()
        message = L10n.tr("harnessController.phone.calls.are.off.and.the.key.is") //TODOLANG
        refreshPhone()
    }

    func setPhoneFrom(_ value: String) {
        guard let harness else { return }
        switch harness.phoneCalls.setFrom(value) {
        case let .success(number):
            message = number.map { L10n.tr("harnessController.calls.now.show.as.the.caller", L10n.argument($0)) } ?? L10n.tr("harnessController.calls.come.from.the.provider.s.numbers") //TODOLANG
        case let .failure(error):
            message = error.localizedMessage
        }
        refreshPhone()
    }

    func testCall(to number: String) {
        guard let harness, !phoneBusy else { return }
        phoneBusy = true
        let confirm = harness.confirmMacScript
        DispatchQueue.global().async {
            let calls = harness.phoneCalls
            let placed = calls.place(to: number, goal: "This is a test call from Dictator, set up by the person you are calling. Say that it's a test, ask them to say something back, confirm you can hear them, then say goodbye and end the call.", caller: "Dictator", firstSentence: nil, language: nil, voice: nil, maxMinutes: 2, confirm: confirm) //TODOLANG
            DispatchQueue.main.async {
                self.phoneBusy = false
                switch placed {
                case .success:
                    self.message = L10n.tr("harnessController.calling.now.the.result.is.in.the.activity", L10n.argument(number)) //TODOLANG
                case let .failure(error):
                    self.message = error.localizedMessage
                }
                self.refreshPhone()
            }
            if case let .success(record) = placed {
                _ = calls.wait(id: record.id, timeout: 4 * 60)
                DispatchQueue.main.async { self.refreshPhone() }
            }
        }
    }

    func cancelGmailSignIn() {
        harness?.cancelGmailSignIn()
    }

    func signOutGmail() {
        guard let harness else { return }
        DispatchQueue.global().async {
            harness.signOutGmail()
            DispatchQueue.main.async {
                self.message = L10n.tr("harnessController.gmail.is.disconnected.and.dictator.s.access.is") //TODOLANG
                self.refreshGoogle()
            }
        }
    }

    func signOutChatGPT() {
        guard let harness else { return }
        DispatchQueue.global().async {
            let text = harness.signOutChatGPT()
            DispatchQueue.main.async {
                self.message = text
                self.refreshChatGPT()
            }
        }
    }

    func reloadSettings() {
        guard let paths else { return }
        do {
            telegram = try TelegramPermissions.load(from: paths.telegramPermissions)
            mac = try MacPermissions.load(from: paths.macPermissions)
        } catch {
            message = HarnessMessage.text(error)
        }
    }

    func setDailyLimit(_ value: Int) {
        do {
            try harness?.setDailyLimit(value)
            dailyLimit = value
            message = value == UsageCounter.unlimited ? L10n.tr("harnessController.the.agent.has.no.daily.ai.request.limit") : L10n.tr("harnessController.the.agent.can.now.make.ai.requests.a", L10n.argument(value))
        } catch {
            message = HarnessMessage.text(error)
        }
    }

    func setReviewReports(_ enabled: Bool) {
        guard let harness else { return }
        do {
            try harness.setReviewReports(enabled)
            reviewReports = enabled
        } catch {
            message = HarnessMessage.text(error)
        }
    }

    func setPriority(_ enabled: Bool) {
        guard let harness else { return }
        do {
            priority = try harness.setPriority(enabled)
        } catch {
            message = HarnessMessage.text(error)
        }
    }

    func setSpeed(auto: Bool? = nil, fastModel model: String? = nil) {
        guard let harness else { return }
        do {
            try harness.setSpeed(auto: auto, fastModel: model)
            if let auto {
                autoSpeed = auto
            }
            if let model {
                fastModel = model
            }
        } catch {
            message = HarnessMessage.text(error)
        }
    }

    func setAutoApprove(_ enabled: Bool) {
        guard let harness else { return }
        do {
            guard try harness.setAutoApprove(enabled) else { return }
            autoApprove = enabled
            message = L10n.tr("harnessController.restarting.the.agent.to.apply")
            ensureRunning(restart: true)
        } catch {
            message = HarnessMessage.text(error)
        }
    }

    func setInternet(_ enabled: Bool) {
        guard let harness else { return }
        do {
            guard try harness.setInternet(enabled) else { return }
            internet = enabled
            message = enabled ? L10n.tr("harnessController.internet.on.restarting.the.vm") : L10n.tr("harnessController.internet.off.restarting.the.vm.without.a.network")
            ensureRunning(restart: true)
        } catch {
            message = HarnessMessage.text(error)
        }
    }

    func changeTelegram(_ body: (inout TelegramPermissions) -> Void) {
        guard let paths else { return }
        do {
            telegram = try TelegramPermissions.change(at: paths.telegramPermissions, mirror: paths.sandboxedTelegramPermissions, body)
        } catch {
            message = HarnessMessage.text(error)
        }
    }

    func changeMac(_ body: (inout MacPermissions) -> Void) {
        guard let paths else { return }
        do {
            mac = try MacPermissions.change(at: paths.macPermissions, body)
        } catch {
            message = HarnessMessage.text(error)
        }
    }

    func revealLog() {
        guard let paths else { return }
        NSWorkspace.shared.activateFileViewerSelecting([paths.journal])
    }

    static func confirmDiagnostics(_ accept: @escaping () -> Void) {
        SettingsAlert.confirm(L10n.tr("harnessController.share.diagnostics"), L10n.tr("harnessController.dictator.makes.one.archive.with.its.activity.log"), ok: L10n.tr("harnessController.make.archive"), accept) //TODOLANG
    }

    func makeDiagnostics(completion: @escaping (URL) -> Void) {
        guard let harness else { return }
        message = L10n.tr("harnessController.making.the.diagnostics.archive") //TODOLANG
        DispatchQueue.global(qos: .userInitiated).async {
            let result = harness.makeDiagnostics()
            DispatchQueue.main.async {
                switch result {
                case let .success(url):
                    self.message = L10n.tr("harnessController.diagnostics.ready", L10n.argument(url.lastPathComponent)) //TODOLANG
                    completion(url)
                case let .failure(error):
                    self.message = L10n.tr("harnessController.couldn.t.make.the.diagnostics.archive", L10n.argument(error.localizedMessage)) //TODOLANG
                }
            }
        }
    }

    private nonisolated static let accessibilityDeclined = Locked<Date?>(nil)

    nonisolated static func requestAccessibility() -> Bool {
        if MacAccess.isTrusted {
            return true
        }
        if let declined = accessibilityDeclined.get(), Date().timeIntervalSince(declined) < 60 {
            return false
        }
        let confirmation = MacConfirmation(script: "accessibility", title: L10n.tr("harnessController.let.dictator.see.and.use.your.mac.apps"), text: L10n.tr("harnessController.the.agent.wants.to.work.in.an.app", L10n.argument(AppName.listed())))
        guard ask(confirmation, offerAlways: false) != .deny else {
            accessibilityDeclined.set(Date())
            return false
        }
        DispatchQueue.main.async {
            MacAccess.prompt()
            NSWorkspace.shared.open(MacAccess.settingsURL)
        }
        let granted = MacAccess.wait(timeout: 180)
        if !granted {
            accessibilityDeclined.set(Date())
        }
        return granted
    }

    nonisolated static func ask(_ confirmation: MacConfirmation) -> Bool {
        return ask(confirmation, offerAlways: false).allowed
    }

    nonisolated static func ask(_ confirmation: MacConfirmation, offerAlways: Bool, bot: TelegramBotRunner? = nil, remote allowsRemote: Bool = false) -> ConfirmationPrompt.Choice {
        guard !Thread.isMainThread else { return .deny }
        let prompt = Locked(ConfirmationPrompt.Choice.deny)
        let first = TelegramBotFirstAnswer()
        let remote = Locked<TelegramBotRemoteAsk?>(nil)
        let macChoice = Locked<ConfirmationPrompt.Choice?>(nil)
        let done = DispatchSemaphore(value: 0)
        let panel = Locked<ConfirmationPrompt?>(nil)
        DispatchQueue.main.sync {
            panel.set(MainActor.assumeIsolated {
                ConfirmationPrompt.show(confirmation, offerAlways: offerAlways) { choice in
                    guard first.claim() else { return }
                    prompt.set(choice)
                    macChoice.set(choice)
                    remote.get()?.answeredOnMac(choice.allowed)
                    done.signal()
                }
            })
        }
        if let bot, !first.isSettled {
            let handle = allowsRemote ? bot.ask(TelegramBotAsk(kind: confirmation.script, title: confirmation.title, text: confirmation.text, action: L10n.tr("harnessController.allow.once"))) { approved in //TODOLANG
                guard first.claim() else { return false }
                prompt.set(approved ? .once : .deny)
                done.signal()
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { panel.get()?.dismiss() }
                }
                return true
            } : nil
            remote.set(handle)
            if let handle, let choice = macChoice.get() {
                handle.answeredOnMac(choice.allowed)
            }
            if handle == nil {
                bot.noteConfirmation(confirmation.title)
            }
        }
        guard done.wait(timeout: .now() + TelegramBotConfirm.timeout) == .success else {
            if first.claim() {
                remote.get()?.expired()
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { panel.get()?.dismiss() }
            }
            return .deny
        }
        return prompt.get()
    }

    nonisolated static func tail(of url: URL, lines: Int) -> String {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        let start = size > 98304 ? size - 98304 : 0
        try? handle.seek(toOffset: start)
        let data = (try? handle.readToEnd()) ?? Data()
        let text = String(decoding: data, as: UTF8.self)
        return text.split(separator: "\n", omittingEmptySubsequences: true).suffix(lines).joined(separator: "\n")
    }
}

@MainActor
final class ActivityLog: ObservableObject {
    private(set) var text = ""
    private let url: URL?
    private var stamp: [AnyHashable]?
    private var watchers = 0
    private var timer: Timer?
    private var reading = false

    init(url: URL?) {
        self.url = url
    }

    func begin() {
        watchers += 1
        guard watchers == 1 else { return }
        reload()
        timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.reload() }
        }
    }

    func end() {
        watchers = max(0, watchers - 1)
        guard watchers == 0 else { return }
        timer?.invalidate()
        timer = nil
    }

    private func reload() {
        guard let url, !reading else { return }
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let stamp: [AnyHashable] = [attributes?[.modificationDate] as? Date ?? .distantPast, attributes?[.size] as? Int ?? -1]
        guard stamp != self.stamp else { return }
        self.stamp = stamp
        reading = true
        Task.detached(priority: .utility) {
            let text = autoreleasepool { HarnessController.tail(of: url, lines: 400) }
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.reading = false
                if self.text != text {
                    self.objectWillChange.send()
                    self.text = text
                }
            }
        }
    }
}

@MainActor
final class ConfirmationPrompt: NSObject {
    enum Choice: Sendable {
        case deny
        case once
        case always
        case never

        var allowed: Bool {
            return self == .once || self == .always
        }

        var always: Bool {
            return self == .always || self == .never
        }
    }

    private static var open: [ConfirmationPrompt] = []
    private let alert = NSAlert()
    private var completion: ((Choice) -> Void)?

    static func show(_ confirmation: MacConfirmation, offerAlways: Bool, completion: @escaping (Choice) -> Void) -> ConfirmationPrompt {
        let prompt = ConfirmationPrompt(confirmation, offerAlways: offerAlways, completion: completion)
        open.append(prompt)
        prompt.present()
        return prompt
    }

    private init(_ confirmation: MacConfirmation, offerAlways: Bool, completion: @escaping (Choice) -> Void) {
        self.completion = completion
        super.init()
        let access = confirmation.script == "accessibility"
        alert.messageText = confirmation.script == "claude-code" || access ? confirmation.title : L10n.tr("harnessController.the.agent.wants.to", L10n.argument(confirmation.title))
        alert.informativeText = confirmation.text
        alert.alertStyle = .warning
        let allow = alert.addButton(withTitle: access ? L10n.tr("harnessController.open.settings") : L10n.tr("dictationOnboardingView.allow"))
        allow.target = self
        allow.action = #selector(allowPressed)
        if offerAlways {
            alert.showsSuppressionButton = true
            alert.suppressionButton?.title = L10n.tr("harnessController.always")
            alert.suppressionButton?.state = .off
        }
        let deny = alert.addButton(withTitle: access ? L10n.tr("dictationController.not.now") : L10n.tr("harnessController.don.t.allow"))
        deny.target = self
        deny.action = #selector(denyPressed)
        deny.keyEquivalent = "\u{1b}"
        alert.layout()
    }

    private func present() {
        NSApp.activate(ignoringOtherApps: true)
        alert.window.level = .floating
        alert.window.center()
        alert.window.makeKeyAndOrderFront(nil)
    }

    private var alwaysChecked: Bool {
        return alert.showsSuppressionButton && alert.suppressionButton?.state == .on
    }

    @objc private func allowPressed() {
        finish(alwaysChecked ? .always : .once)
    }

    @objc private func denyPressed() {
        finish(alwaysChecked ? .never : .deny)
    }

    func dismiss() {
        finish(.deny)
    }

    private func finish(_ choice: Choice) {
        alert.window.orderOut(nil)
        ConfirmationPrompt.open.removeAll { $0 === self }
        guard let completion else { return }
        self.completion = nil
        completion(choice)
    }
}

private final class Locked<Value>: @unchecked Sendable {
    private var value: Value
    private let lock = NSLock()

    init(_ value: Value) {
        self.value = value
    }

    func get() -> Value {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func set(_ newValue: Value) {
        lock.lock()
        value = newValue
        lock.unlock()
    }
}

enum AgentUpdateTrigger {
    case user
    case night
    case reset

    var reason: String {
        switch self {
        case .user:
            return "you asked"
        case .night:
            return "automatic, at night while idle"
        case .reset:
            return "the VM was reset or rebuilt"
        }
    }
}

struct AgentRepair {
    let title: String
    let run: () -> Void
}

extension HarnessController {
    var agentRepair: AgentRepair? {
        guard agentUpdateStep == nil, !isBusy, let harness else {
            return nil
        }
        if (try? harness.loadConfig())?.gatewayBlocked == true, let release = latestAgent ?? harness.desiredAgent {
            return AgentRepair(title: L10n.tr("homePage.repair.reinstall")) { [weak self] in
                self?.runAgentUpdate(to: release, trigger: .user)
            }
        }
        if phase == .failed, isProvisioned, hasModelKey {
            return AgentRepair(title: L10n.tr("homePage.repair.restart")) { [weak self] in
                self?.ensureRunning(restart: true)
            }
        }
        return nil
    }

    var canStartBlockedAgent: Bool {
        return agentUpdateStep == nil && (try? harness?.loadConfig())?.gatewayBlocked == true
    }

    func startBlockedAgent() {
        SettingsAlert.confirm(L10n.tr("homePage.start.anyway.title"), L10n.tr("homePage.start.anyway.text"), ok: L10n.tr("homePage.start.anyway")) { [weak self] in
            guard let self, let harness = self.harness else { return }
            DispatchQueue.global(qos: .userInitiated).async {
                let result = harness.unblockGatewayAnyway()
                DispatchQueue.main.async {
                    if case .success = result {
                        self.dismissIncident(nil)
                        self.ensureRunning(restart: true)
                    }
                    self.refresh()
                }
            }
        }
    }

    var agentUpdateAvailable: HermesRelease? {
        if (try? harness?.loadConfig())?.gatewayBlocked == true, let release = latestAgent ?? harness?.desiredAgent {
            return release
        }
        guard let latest = latestAgent, let target = latest.version, let installed = agentInstall?.version, installed < target else {
            return nil
        }
        return latest
    }

    func refreshAgentRelease(force: Bool = false) {
        guard let harness else { return }
        DispatchQueue.global(qos: .utility).async {
            let release = harness.hermesReleases.latest(force: force)
            if harness.isRunning, harness.agentInstall == nil {
                _ = harness.probeAgent()
            }
            DispatchQueue.main.async {
                self.latestAgent = release
                self.refresh()
            }
        }
    }

    func setAutoUpdateAgent(_ enabled: Bool) {
        guard let harness else { return }
        do {
            try harness.setAutoUpdateAgent(enabled)
            refresh()
        } catch {
            message = HarnessMessage.text(error)
        }
    }

    func updateAgent() {
        guard let harness, let target = agentUpdateAvailable, agentUpdateStep == nil else { return }
        var details = [L10n.tr("harnessController.the.agent.restarts.and.is.away.for.a")] //TODOLANG
        if let version = target.version, !HermesCompatibility.isTested(version) {
            details.append(L10n.tr("harnessController.this.version.isn.t.tested.with.dictator.yet")) //TODOLANG
        }
        if !harness.isIdle {
            details.append(L10n.tr("harnessController.it.starts.when.the.agent.finishes.what.it")) //TODOLANG
        }
        SettingsAlert.confirm(L10n.tr("harnessController.update.hermes.to", L10n.argument(target.tag)), details.joined(separator: "\n\n"), ok: L10n.tr("harnessController.update")) { [weak self] in //TODOLANG
            self?.runAgentUpdate(to: target, trigger: .user)
        }
    }

    func runAgentUpdate(to target: HermesRelease, trigger: AgentUpdateTrigger) {
        guard let harness, agentUpdateStep == nil, harness.beginUpdate() else { return }
        agentUpdateStep = .waitingForIdle
        let driver = HarnessUpdateDriver(harness: harness, stop: { [weak self] in
            self?.stopForUpdate(harness) ?? .failure(HarnessFailure(CoreL10n.message("lifecycle.app.closing")))
        }, start: { [weak self] in
            self?.startForUpdate(harness) ?? .failure(HarnessFailure(CoreL10n.message("lifecycle.app.closing")))
        })
        harness.journal.log("update", "Hermes \(target.tag) update started (\(trigger.reason))")
        let channel = (try? harness.loadConfig().hermesChannel) ?? "stable"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let report = AgentUpdater(driver: driver).runReport(target: target, channel: channel) { step in
                DispatchQueue.main.async { self?.agentUpdateStep = step }
            }
            let outcome = report.outcome
            switch outcome {
            case .updated:
                harness.recordAgentUpdate(target)
            case let .rolledBack(_, _, _, blamesRelease):
                let remembered = blamesRelease && trigger != .reset
                if remembered {
                    harness.recordAgentUpdateFailure(target)
                }
                var detail = report.message + L10n.tr("harnessController.the.vm.is.back.as.it.was.before") //TODOLANG
                if remembered {
                    detail += L10n.tr("harnessController.dictator.won.t.try.again.on.its.own", L10n.argument(target.tag)) //TODOLANG
                } else if trigger == .night {
                    detail += L10n.tr("harnessController.dictator.tries.again.next.night") //TODOLANG
                }
                harness.incidents.report(blamesRelease ? L10n.tr("harnessController.hermes.didn.t.pass.the.checks", L10n.argument(target.tag)) : L10n.tr("harnessController.hermes.couldn.t.be.updated.to", L10n.argument(target.tag)), detail) //TODOLANG
            case .upToDate, .aborted:
                break
            }
            harness.updateSettled()
            _ = harness.probeAgent()
            harness.endUpdate()
            harness.journal.log("update", outcome.englishMessage)
            DispatchQueue.main.async {
                guard let self else { return }
                if trigger == .night, case .rolledBack = outcome {
                    self.agentUpdatePausedUntil = Date().addingTimeInterval(AgentUpdater.nightPause)
                }
                self.agentUpdateStep = nil
                self.message = report.message
                self.refresh()
            }
        }
    }

    nonisolated private func stopForUpdate(_ harness: Harness) -> Result<Void, HarnessFailure> {
        guard harness.isRunning else {
            return .success(())
        }
        let stopped = DispatchSemaphore(value: 0)
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                self.bootRetry?.cancel()
                self.bootRetry = nil
                self.restartAfterStop = false
                self.stopWaiters.append { stopped.signal() }
                harness.stop()
            }
        }
        guard stopped.wait(timeout: .now() + 180) == .success else {
            return .failure(HarnessFailure(L10n.tr("harnessController.the.vm.didn.t.stop.in.3.minutes"))) //TODOLANG
        }
        return .success(())
    }

    nonisolated private func startForUpdate(_ harness: Harness) -> Result<Void, HarnessFailure> {
        let deadline = Date().addingTimeInterval(360)
        var lastStart = Date.distantPast
        while Date() < deadline {
            if !harness.isRunning, Date().timeIntervalSince(lastStart) > 20 {
                lastStart = Date()
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self.refresh()
                        self.startingForUpdate = true
                        self.start()
                        self.startingForUpdate = false
                    }
                }
            }
            if harness.isRunning, harness.phase == .ready, harness.widgetRunner.isAppConnected {
                return .success(())
            }
            if harness.phase == .failed, Date().timeIntervalSince(lastStart) > 20 {
                return .failure(HarnessFailure(harness.phaseDetail.isEmpty ? L10n.tr("harnessController.the.agent.failed.to.start") : harness.phaseDetail)) //TODOLANG
            }
            Thread.sleep(forTimeInterval: 2)
        }
        return .failure(HarnessFailure(L10n.tr("harnessController.the.agent.didn.t.get.ready.in.6"))) //TODOLANG
    }

    func startAgentUpdateTimer() {
        agentUpdateTimer?.invalidate()
        let timer = Timer(timeInterval: 60 * 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.agentUpdateTick()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        agentUpdateTimer = timer
    }

    private func agentUpdateTick() {
        refreshAgentRelease()
        guard autoUpdateAgent, let harness, harness.isIdle, phase == .ready, agentUpdateStep == nil, (agentUpdatePausedUntil ?? .distantPast) <= Date(), let target = agentUpdateAvailable, harness.updatesAutomatically(to: target) else { return }
        let hour = Calendar.current.component(.hour, from: Date())
        guard (2 ..< 6).contains(hour) else { return }
        runAgentUpdate(to: target, trigger: .night)
    }
}

