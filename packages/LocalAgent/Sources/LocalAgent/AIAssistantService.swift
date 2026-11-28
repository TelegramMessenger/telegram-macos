import Foundation
import SwiftSignalKit
import TelegramCore
import LockdownMode
import Localization

public enum AIAssistantConnection: Equatable {
    case notRunning
    case unreachable(String)
    case connected(LocalAgentStatus)

    public var status: LocalAgentStatus? {
        if case let .connected(status) = self {
            return status
        }
        return nil
    }

    public var isOnline: Bool {
        guard let status else {
            return false
        }
        return status.paired && status.phase == .ready && status.ready
    }

    public var canChat: Bool {
        return isOnline
    }

    public var statusText: String {
        switch self {
        case .notRunning:
            return strings().aiAssistantServiceNotRunning
        case .unreachable:
            return strings().aiAssistantServiceOfflineStatus
        case let .connected(status):
            guard status.paired else {
                return status.pairingRequested ? strings().aiAssistantServiceWaitingForApproval : strings().aiAssistantServiceNotConnectedStatus
            }
            guard status.hasKey else {
                return status.signInEnded ? strings().aiAssistantServiceSignInAgainStatus : strings().aiAssistantServiceChooseModelStatus
            }
            switch status.phase {
            case .notProvisioned:
                return strings().aiAssistantServiceSettingUp
            case .provisioning:
                return status.detail.isEmpty ? strings().aiAssistantServiceSettingUp : strings().aiAssistantServiceSettingUpDetail(status.detail.lowercased())
            case .installingPlugin:
                return strings().aiAssistantServiceInstallingPlugin
            case .starting:
                return strings().aiAssistantServiceConnectingStatus
            case .ready:
                return status.ready ? strings().aiAssistantServiceOnlineStatus : strings().aiAssistantServiceConnectingStatus
            case .stopped:
                return strings().aiAssistantServiceStopped
            case .failed:
                return strings().aiAssistantServiceSomethingWentWrong
            }
        }
    }

    public var settingsText: String {
        switch self {
        case .notRunning:
            return strings().aiAssistantServiceOff
        case .unreachable:
            return strings().aiAssistantServiceOffline
        case let .connected(status):
            guard status.paired else {
                return strings().aiAssistantServiceNotConnected
            }
            guard status.hasKey else {
                return status.signInEnded ? strings().aiAssistantServiceSignInAgain : strings().aiAssistantServiceChooseModel
            }
            return isOnline ? strings().aiAssistantServiceOnline : strings().aiAssistantServiceConnecting
        }
    }
}

public final class AIAssistantService {
    public static let shared: AIAssistantService = {
        #if HARNESS
        return AIAssistantService()
        #else
        return AIAssistantService(isAvailable: false)
        #endif
    }()

    public static let harnessBundleIdentifier = "org.telegram.agent-harness"
    private static let enabledKey = "aiAssistant.enabled"

    public let isAvailable: Bool
    private let queue = Queue(name: "AIAssistantService")
    private let connectionValue = Atomic<AIAssistantConnection>(value: .notRunning)
    private let appHooksValue = Atomic<(version: Int, hooks: [LocalAgentAppHook])>(value: (-1, []))
    private let appHookEventsPromise = ValuePromise<Set<LocalAgentAppHook.Event>>(Set(), ignoreRepeated: true)
    private let connectionPromise = ValuePromise<AIAssistantConnection>(.notRunning, ignoreRepeated: true)
    private let modelInfoPromise = ValuePromise<LocalAgentModelInfo?>(nil, ignoreRepeated: true)
    private let hooksVersionPromise = ValuePromise<Int>(-1, ignoreRepeated: true)
    private let appHookListPromise = ValuePromise<[LocalAgentAppHook]?>(nil, ignoreRepeated: true)
    private let setupStagePromise = ValuePromise<AIAssistantSetupStage?>(nil, ignoreRepeated: true)
    private let setupSince = Atomic<(kind: AIAssistantSetupStage.Kind?, date: Date)>(value: (nil, Date()))
    private let setupStageValue = Atomic<AIAssistantSetupStage?>(value: nil)
    private let enabledPromise: ValuePromise<Bool>
    private var timer: SwiftSignalKit.Timer?
    private var pairingPresented = false
    private let makeClient: () -> LocalAgentClient
    private let passcodeGate: LocalAgentPasscodeGate
    private let defaults: UserDefaults
    private var missedPolls = 0
    public static let missedPollLimit = 3
    public static let modelInfoInterval: TimeInterval = 60
    private var modelInfoStatus: LocalAgentStatus?
    private var modelInfoFetched: TimeInterval = 0
    private var modelInfoForced = true

    public var onPairingRequested: (() -> Void)?
    public var relaunchHarness: (() -> Void)?
    public static let relaunchInterval: TimeInterval = 60
    public static let healthyUptime: TimeInterval = 20
    private var lastRelaunch: Date?
    private var lastHealthy: Date?
    private var lockdownUnsupportedSince: Date?
    private var lockdownObserver: NSObjectProtocol?
    private let lockdownEnforcedValue = Atomic<Bool>(value: false)

    public var lockdownEnforced: Bool {
        return lockdownEnforcedValue.with { $0 }
    }

    public init(defaults: UserDefaults = .standard, passcodeGate: LocalAgentPasscodeGate = .shared, isAvailable: Bool = true, makeClient: @escaping () -> LocalAgentClient = { LocalAgentClient() }) {
        self.defaults = defaults
        self.passcodeGate = passcodeGate
        self.isAvailable = isAvailable
        self.makeClient = makeClient
        self.enabledPromise = ValuePromise(defaults.bool(forKey: AIAssistantService.enabledKey), ignoreRepeated: true)
    }

    public var connection: Signal<AIAssistantConnection, NoError> {
        return connectionPromise.get()
    }

    public var hooksVersion: Signal<Int, NoError> {
        return hooksVersionPromise.get()
    }

    public var modelInfo: Signal<LocalAgentModelInfo?, NoError> {
        return modelInfoPromise.get()
    }

    public var setupStage: Signal<AIAssistantSetupStage?, NoError> {
        return setupStagePromise.get()
    }

    public var currentSetupStage: AIAssistantSetupStage? {
        return setupStageValue.with { $0 }
    }

    func noteSetup(_ connection: AIAssistantConnection, now: Date = Date()) {
        let kind = AIAssistantSetupStage.kind(connection)
        let since = setupSince.modify { current in
            return current.kind == kind ? current : (kind, now)
        }.date
        let stage = AIAssistantSetupStage.from(connection, since: since, now: now)
        _ = setupStageValue.swap(stage)
        setupStagePromise.set(stage)
    }

    public var currentConnection: AIAssistantConnection {
        return connectionValue.with { $0 }
    }

    public var isEnabled: Bool {
        get {
            return isAvailable && defaults.bool(forKey: AIAssistantService.enabledKey)
        }
        set {
            guard isAvailable else {
                return
            }
            defaults.set(newValue, forKey: AIAssistantService.enabledKey)
            enabledPromise.set(newValue)
        }
    }

    public var enabled: Signal<Bool, NoError> {
        guard isAvailable else {
            return .single(false)
        }
        let installed = DictatorInstaller.shared.state |> map { $0.app != nil } |> distinctUntilChanged
        return combineLatest(enabledPromise.get(), installed) |> map { $0 && $1 } |> distinctUntilChanged
    }

    public var isHarnessInstalled: Bool {
        return LocalAgentClient.socketCandidates.contains(where: { FileManager.default.fileExists(atPath: $0) })
    }

    public func start() {
        guard isAvailable, timer == nil else {
            return
        }
        let timer = SwiftSignalKit.Timer(timeout: 2, repeat: true, completion: { [weak self] in
            self?.poll()
        }, queue: queue)
        self.timer = timer
        timer.start()
        if lockdownObserver == nil {
            lockdownObserver = LockdownMode.observe { [weak self] _ in
                self?.refresh()
            }
        }
        refresh()
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
    }

    public func refresh() {
        guard isAvailable else {
            return
        }
        queue.async { [weak self] in
            self?.modelInfoForced = true
            self?.poll()
        }
    }

    private var permissionsVersion: String?

    private func syncPermissions(_ status: LocalAgentStatus, client: LocalAgentClient) {
        guard let version = status.permissionsVersion, version != permissionsVersion else {
            return
        }
        guard case let .success(policy) = client.permissions() else {
            return
        }
        LocalAgentPolicySource.shared.note(policy)
        permissionsVersion = version
    }

    private func poll() {
        let client = makeClient()
        let connection: AIAssistantConnection
        if !client.isAvailable {
            connection = .notRunning
        } else {
            switch client.status(timeout: 3) {
            case let .success(status):
                missedPolls = 0
                connection = .connected(status)
                noteHealthy()
                syncAppHooks(status, client: client)
                syncLockdown(status, client: client)
                syncPermissions(status, client: client)
            case .failure(.unavailable):
                missedPolls = 0
                connection = .notRunning
                relaunchAfterCrash()
            case let .failure(error):
                missedPolls += 1
                connection = AIAssistantService.afterMissedPoll(previous: currentConnection, missed: missedPolls, error: error.text)
            }
        }
        apply(connection)
        guard let status = connection.status else {
            modelInfoStatus = nil
            return
        }
        if !status.paired {
            modelInfoStatus = nil
            modelInfoPromise.set(nil)
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        guard AIAssistantService.shouldFetchModelInfo(status: status, previous: modelInfoStatus, forced: modelInfoForced, fetchedAt: modelInfoFetched, now: now) else {
            return
        }
        if case let .success(info) = client.modelInfo() {
            modelInfoPromise.set(info)
            modelInfoStatus = status
            modelInfoFetched = now
            modelInfoForced = false
        }
    }

    static func shouldFetchModelInfo(status: LocalAgentStatus, previous: LocalAgentStatus?, forced: Bool, fetchedAt: TimeInterval, now: TimeInterval) -> Bool {
        if forced || previous != status {
            return true
        }
        return now < fetchedAt || now - fetchedAt >= modelInfoInterval
    }

    private func syncLockdown(_ status: LocalAgentStatus, client: LocalAgentClient) {
        let local = LockdownMode.effectiveRule(for: .assistant) != .allow
        _ = lockdownEnforcedValue.swap(status.lockdown == local && local)
        guard LocalAgentLockdownSync.shouldPost(local: local, remote: status.lockdown, unsupportedSince: lockdownUnsupportedSince) else {
            return
        }
        switch client.setLockdown(local) {
        case let .success(enforced):
            lockdownUnsupportedSince = nil
            _ = lockdownEnforcedValue.swap(local && enforced)
            Logger.shared.log("AIAssistant", "lockdown \(local ? "on" : "off") sent to Dictator")
        case let .failure(error):
            lockdownUnsupportedSince = Date()
            _ = lockdownEnforcedValue.swap(false)
            Logger.shared.log("AIAssistant", "Dictator didn't take lockdown \(local ? "on" : "off") (\(error.text)); the agent rules in Telegram still apply")
        }
    }

    private func syncAppHooks(_ status: LocalAgentStatus, client: LocalAgentClient) {
        hooksVersionPromise.set(status.hooksVersion)
        guard status.hooks > 0 else {
            _ = appHooksValue.swap((status.hooksVersion, []))
            appHookEventsPromise.set(Set())
            appHookListPromise.set([])
            return
        }
        guard appHooksValue.with({ $0.version }) != status.hooksVersion, case let .success(list) = client.appHooks() else {
            return
        }
        _ = appHooksValue.swap((list.version, list.hooks))
        appHookEventsPromise.set(Set(list.hooks.map(\.event)))
        appHookListPromise.set(list.hooks)
    }

    public var appHookList: Signal<[LocalAgentAppHook], NoError> {
        return appHookListPromise.get() |> filter { $0 != nil } |> map { $0 ?? [] }
    }

    public var appHookEvents: Signal<Set<LocalAgentAppHook.Event>, NoError> {
        return appHookEventsPromise.get()
    }

    public func appHooks(_ event: LocalAgentAppHook.Event, chat: Int64, kind: String? = nil) -> [LocalAgentAppHook] {
        guard LockdownMode.effectiveRule(for: .assistant) == .allow, let status = connectionValue.with({ $0 }).status, status.ready, status.paired, status.hooks > 0 else {
            return []
        }
        return appHooksValue.with { $0.hooks }.filter { $0.event == event && $0.applies(to: chat, kind: kind) }
    }

    public var hasAppHooks: Bool {
        guard LockdownMode.effectiveRule(for: .assistant) == .allow, let status = connectionValue.with({ $0 }).status, status.ready, status.paired else {
            return false
        }
        return status.hooks > 0
    }

    public func postAppHookEvent(_ event: LocalAgentAppHook.Event, chat: Int64, kind: String, title: String, messages: [[String: Any]]) {
        guard LockdownMode.effectiveRule(for: .assistant) == .allow else {
            return
        }
        if LocalAgentMessageHooks.shared.post(event, chat: chat, kind: kind, title: title, messages: messages) {
            return
        }
        _ = perform { $0.postAppHookEvent(event: event, chat: chat, kind: kind, title: title, messages: messages) }.start()
    }

    public func runAppHooks(_ event: LocalAgentAppHook.Event, chat: Int64, text: String) -> Signal<LocalAgentAppHookResult, LocalAgentError> {
        return perform { $0.runAppHooks(event: event, chat: chat, text: text) }
    }

    func relaunchAfterCrash(now: Date = Date()) {
        guard isEnabled, let relaunch = relaunchHarness else {
            return
        }
        if let lastRelaunch, now.timeIntervalSince(lastRelaunch) < AIAssistantService.relaunchInterval {
            guard let lastHealthy, lastHealthy.timeIntervalSince(lastRelaunch) >= AIAssistantService.healthyUptime else {
                return
            }
        }
        lastRelaunch = now
        Queue.mainQueue().async {
            relaunch()
        }
    }

    func noteHealthy(now: Date = Date()) {
        lastHealthy = now
    }

    static func afterMissedPoll(previous: AIAssistantConnection, missed: Int, error: String) -> AIAssistantConnection {
        if case .connected = previous, missed < missedPollLimit {
            return previous
        }
        return .unreachable(error)
    }

    func apply(_ connection: AIAssistantConnection) {
        _ = connectionValue.swap(connection)
        connectionPromise.set(connection)
        noteSetup(connection)
        let status = connection.status
        Queue.mainQueue().async { [weak self] in
            guard let self else {
                return
            }
            if let status {
                let enabled = status.assistantEnabled(current: self.isEnabled)
                if enabled != self.isEnabled {
                    self.isEnabled = enabled
                }
                if status.pairingRequested && !status.paired {
                    if !self.pairingPresented {
                        self.pairingPresented = true
                        self.onPairingRequested?()
                    }
                } else {
                    self.pairingPresented = false
                }
            }
        }
    }

    public func perform<T>(_ body: @escaping (LocalAgentClient) -> Result<T, LocalAgentError>) -> Signal<T, LocalAgentError> {
        return perform(gates: [passcodeGate], body)
    }

    public func perform<T>(account: Int64, _ body: @escaping (LocalAgentClient) -> Result<T, LocalAgentError>) -> Signal<T, LocalAgentError> {
        return perform(gates: [passcodeGate, LocalAgentAccountLifecycle.gate(for: account)], body)
    }

    private func perform<T>(gates: [LocalAgentPasscodeGate], _ body: @escaping (LocalAgentClient) -> Result<T, LocalAgentError>) -> Signal<T, LocalAgentError> {
        let makeClient = self.makeClient
        let access = LocalAgentOperationAccess(gates: gates)
        return Signal { subscriber in
            DispatchQueue.global(qos: .default).async(qos: .default, flags: .enforceQoS) {
                guard access.isValid else {
                    subscriber.putError(.agent(LocalAgentActionError.passcodeLocked.text))
                    return
                }
                let result = access.perform { body(makeClient()) }
                guard access.isValid else {
                    subscriber.putError(.agent(LocalAgentActionError.passcodeLocked.text))
                    return
                }
                switch result {
                case let .success(value):
                    subscriber.putNext(value)
                    subscriber.putCompletion()
                case let .failure(error):
                    subscriber.putError(error)
                }
            }
            return EmptyDisposable
        }
    }

    public func pair() -> Signal<Void, LocalAgentError> {
        return perform { $0.pair() } |> afterNext { [weak self] _ in
            Queue.mainQueue().async {
                self?.isEnabled = true
                self?.refresh()
            }
        }
    }

    public func declinePairing() -> Signal<Void, LocalAgentError> {
        return perform { $0.declinePairing() } |> afterNext { [weak self] _ in
            self?.refresh()
        }
    }

    private func performModelChange(_ body: @escaping (LocalAgentClient) -> Result<LocalAgentModelInfo, LocalAgentError>) -> Signal<LocalAgentModelInfo, LocalAgentError> {
        let access = LocalAgentOperationAccess(gates: [passcodeGate])
        return Signal { [weak self] subscriber in
            guard let self else {
                subscriber.putError(.unavailable)
                return EmptyDisposable
            }
            guard access.isValid else {
                subscriber.putError(.agent(LocalAgentActionError.passcodeLocked.text))
                return EmptyDisposable
            }
            let result = access.perform { body(self.makeClient()) }
            guard access.isValid else {
                subscriber.putError(.agent(LocalAgentActionError.passcodeLocked.text))
                return EmptyDisposable
            }
            switch result {
            case let .success(info):
                self.modelInfoPromise.set(info)
                self.refresh()
                subscriber.putNext(info)
                subscriber.putCompletion()
            case let .failure(error):
                subscriber.putError(error)
            }
            return EmptyDisposable
        } |> runOn(queue)
    }

    public func selectModel(_ model: String? = nil, effort: String? = nil, provider: String) -> Signal<LocalAgentModelInfo, LocalAgentError> {
        return performModelChange { $0.setModel(model, effort: effort, provider: provider) }
    }

    public func switchProvider(_ provider: String) -> Signal<LocalAgentModelInfo, LocalAgentError> {
        return performModelChange { client in
            client.updateCredentials(provider: provider, apiKey: "").flatMap { client.modelInfo() }
        }
    }

    public func updateCredentials(provider: String, apiKey: String) -> Signal<Void, LocalAgentError> {
        return performModelChange { client in
            client.updateCredentials(provider: provider, apiKey: apiKey).flatMap { client.modelInfo() }
        } |> map { _ in () }
    }

    public func disconnect() -> Signal<Void, NoError> {
        return perform { $0.disconnect() }
            |> map { _ in () }
            |> `catch` { _ in .single(()) }
            |> afterNext { [weak self] _ in
                Queue.mainQueue().async {
                    self?.isEnabled = false
                    self?.refresh()
                }
            }
    }

    public func providers() -> Signal<[LocalAgentProvider], NoError> {
        return perform { $0.providers() } |> `catch` { _ in .single(AIAssistantService.fallbackProviders) }
    }

    public static let fallbackProviders: [LocalAgentProvider] = [
        LocalAgentProvider(id: "openrouter", title: "OpenRouter", defaultModel: "anthropic/claude-sonnet-5.5", keyPage: "https://openrouter.ai/keys"),
        LocalAgentProvider(id: "openai", title: "OpenAI API (key)", defaultModel: "gpt-5", keyPage: "https://platform.openai.com/api-keys"),
        LocalAgentProvider(id: "anthropic", title: "Claude (Anthropic)", defaultModel: "claude-sonnet-5-5", keyPage: "https://console.anthropic.com/settings/keys"),
        LocalAgentProvider(id: "xai", title: "Grok (xAI)", defaultModel: "grok-4", keyPage: "https://console.x.ai"),
    ]
}
