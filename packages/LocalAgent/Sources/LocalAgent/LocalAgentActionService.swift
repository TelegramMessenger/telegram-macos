import Foundation
import Localization
import LockdownMode
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramCore
import TelegramContext

public extension AppAction where Input == (PeerId, String?), Output == Void {
    static var localAgentOpenChat: Self { .init("localAgent.openChat") }
    static var localAgentOpenProfile: Self { .init("localAgent.openProfile") }
}

public extension AppAction where Input == (LocalAgentConfirmation, (LocalAgentPendingConfirmation.Outcome) -> Void), Output == Void {
    static var localAgentConfirm: Self { .init("localAgent.confirm") }
}

public extension AppAction where Input == (PeerId, String, LocalAgentFile.Kind, String, [MessageTextEntity], Int64?), Output == Signal<Bool, NoError> {
    static var localAgentSendFile: Self { .init("localAgent.sendFile") }
}

public extension AppAction where Input == (PeerId, String, LocalAgentFile.Kind, String, [MessageTextEntity], Int64?, MessageId?), Output == Signal<[MessageId?], NoError> {
    static var localAgentEnqueueFile: Self { .init("localAgent.enqueueFile") }
}

public extension AppAction where Input == (PeerId, Bool), Output == Void {
    static var localAgentCall: Self { .init("localAgent.call") }
}

public extension AppAction where Input == PeerId, Output == Signal<[EngineChatList.Item], NoError> {
    static var localAgentForumTopics: Self { .init("localAgent.forumTopics") }
}

public extension AppAction where Input == String, Output == Void {
    static var localAgentOpenLink: Self { .init("localAgent.openLink") }
    static var localAgentGlobalSearch: Self { .init("localAgent.globalSearch") }
}

public extension AppAction where Input == (MessageId, TelegramMediaInvoice), Output == Void {
    static var localAgentOpenInvoiceCheckout: Self { .init("localAgent.openInvoiceCheckout") }
}

public extension AppAction where Input == (PeerId?, String), Output == Signal<Bool, NoError> {
    static var localAgentSetPhoto: Self { .init("localAgent.setPhoto") }
}

public extension AppAction where Input == (PeerId, CachedChannelData.ActiveCall), Output == Void {
    static var localAgentJoinVoiceChat: Self { .init("localAgent.joinVoiceChat") }
}

public extension AppAction where Input == Void, Output == Signal<[String: Any], NoError> {
    static var localAgentAppAppearance: Self { .init("localAgent.appAppearance") }
    static var localAgentAutoDownload: Self { .init("localAgent.autoDownload") }
}

public extension AppAction where Input == (String?, Int?, Bool?), Output == Signal<Void, NoError> {
    static var localAgentSetAppAppearance: Self { .init("localAgent.setAppAppearance") }
}

public extension AppAction where Input == Void, Output == LocalAgentScreenState? {
    static var localAgentCurrentScreen: Self { .init("localAgent.currentScreen") }
}

public extension AppAction where Input == Void, Output == LocalAgentUIRoots? {
    static var localAgentUIRoots: Self { .init("localAgent.uiRoots") }
}

public extension AppAction where Input == PeerId, Output == Signal<LocalAgentChatTranslation?, NoError> {
    static var localAgentChatTranslation: Self { .init("localAgent.chatTranslation") }
}

public extension AppAction where Input == (PeerId, Bool?, String?, String?, Bool?), Output == Signal<Bool, NoError> {
    static var localAgentSetChatTranslation: Self { .init("localAgent.setChatTranslation") }
}

public extension AppAction where Input == (Bool?, [LocalAgentAutoDownloadRule]), Output == Signal<Void, NoError> {
    static var localAgentSetAutoDownload: Self { .init("localAgent.setAutoDownload") }
}

public extension AppAction where Input == (PeerId, String?, Bool), Output == Signal<Bool, NoError> {
    static var localAgentSetContactPhoto: Self { .init("localAgent.setContactPhoto") }
}

public extension AppAction where Input == (String, [String: Any], ([String: Any]) -> Void), Output == Void {
    static var localAgentAddonTool: Self { .init("localAgent.addonTool") }
}

public extension AppAction where Input == Bool, Output == Signal<Data?, NoError> {
    static var localAgentScreenshot: Self { .init("localAgent.screenshot") }
}

public extension AppAction where Input == Void, Output == Void {
    static var localAgentSwitchAccount: Self { .init("localAgent.switchAccount") }
    static var localAgentShowArchive: Self { .init("localAgent.showArchive") }
}

public extension AppAction where Input == Void, Output == (store: AIShortcutStore, changed: () -> Void)? {
    static var localAgentShortcuts: Self { .init("localAgent.shortcuts") }
}

public extension AppAction where Input == String, Output == Int {
    static var localAgentShortcutScreen: Self { .init("localAgent.shortcutScreen") }
}

public extension AppAction where Input == (String, Int64, (Result<AIShortcutOutcome, LocalAgentActionError>) -> Void), Output == Void {
    static var localAgentRunShortcut: Self { .init("localAgent.runShortcut") }
}

public extension AppAction where Input == Void, Output == [[String: Any]] {
    static var localAgentLiveWidgets: Self { .init("localAgent.liveWidgets") }
}

public extension AppAction where Input == (LocalAgentWidgetTarget, LocalAgentWidgetCommand, (Result<Any, LocalAgentActionError>) -> Void), Output == Void {
    static var localAgentWidgetCommand: Self { .init("localAgent.widgetCommand") }
}

public extension AppAction where Input == LocalAgentCallCommand?, Output == LocalAgentCallState? {
    static var localAgentCallControl: Self { .init("localAgent.callControl") }
}

public extension AppAction where Input == LocalAgentVoiceChatCommand?, Output == LocalAgentVoiceChatState? {
    static var localAgentVoiceChatControl: Self { .init("localAgent.voiceChatControl") }
}

public extension AppAction where Input == String, Output == Signal<[LocalAgentSettingItem], NoError> {
    static var localAgentSearchSettings: Self { .init("localAgent.searchSettings") }
}

public extension AppAction where Input == Int64, Output == Signal<Bool, NoError> {
    static var localAgentOpenSetting: Self { .init("localAgent.openSetting") }
}

public extension AppAction where Input == Void, Output == Signal<[LocalAgentActiveDownloadEntry], NoError> {
    static var localAgentActiveDownloads: Self { .init("localAgent.activeDownloads") }
}

public extension AppAction where Input == (String, LocalAgentDownloadCommand), Output == Void {
    static var localAgentDownloadControl: Self { .init("localAgent.downloadControl") }
}

public extension AppAction where Input == PeerId, Output == Signal<LocalAgentDraft?, NoError> {
    static var localAgentReadDraft: Self { .init("localAgent.readDraft") }
}

public extension AppAction where Input == MessageId, Output == Void {
    static var localAgentOpenChatAtMessage: Self { .init("localAgent.openChatAtMessage") }
}

public extension AppAction where Input == Int32?, Output == Void {
    static var localAgentShowFolder: Self { .init("localAgent.showFolder") }
}

public extension AppAction where Input == (PeerId, [MessageId]), Output == Void {
    static var localAgentSelectMessages: Self { .init("localAgent.selectMessages") }
}

public extension AppAction where Input == (PeerId, String, LocalAgentHtmlExport), Output == Void {
    static var localAgentExportChatHtml: Self { .init("localAgent.exportChatHtml") }
}

public extension AppAction where Input == Int, Output == Signal<Bool, NoError> {
    static var localAgentSetAppAccent: Self { .init("localAgent.setAppAccent") }
}

public extension AppAction where Input == (Int32, Int32), Output == Signal<Void, NoError> {
    static var localAgentSetNightSchedule: Self { .init("localAgent.setNightSchedule") }
}

public extension AppAction where Input == LocalAgentAppearanceCommand, Output == Signal<LocalAgentAppearanceOutcome, NoError> {
    static var localAgentAppearanceCommand: Self { .init("localAgent.appearanceCommand") }
}

public extension AppAction where Input == Void, Output == Signal<(icons: [LocalAgentAppIcon], premium: Bool), NoError> {
    static var localAgentAppIconsRead: Self { .init("localAgent.appIconsRead") }
}

public extension AppAction where Input == String, Output == Signal<Void, NoError> {
    static var localAgentAppIconsWrite: Self { .init("localAgent.appIconsWrite") }
}

public extension AppAction where Input == (PeerId, String), Output == Void {
    static var localAgentChatSearch: Self { .init("localAgent.chatSearch") }
}

public extension AppAction where Input == MessageId, Output == Signal<LocalAgentDownloadStart, NoError> {
    static var localAgentStartDownload: Self { .init("localAgent.startDownload") }
}

public extension AppAction where Input == MessageId, Output == Signal<Bool, NoError> {
    static var localAgentRevealDownload: Self { .init("localAgent.revealDownload") }
    static var localAgentOpenMedia: Self { .init("localAgent.openMedia") }
}

public extension AppAction where Input == PeerId, Output == Void {
    static var localAgentOpenQrStudio: Self { .init("localAgent.openQrStudio") }
}

public extension AppAction where Input == MessageId, Output == Signal<LocalAgentRecognition?, NoError> {
    static var localAgentRecognizeText: Self { .init("localAgent.recognizeText") }
}

public extension AppAction where Input == Void, Output == Signal<Set<String>, NoError> {
    static var localAgentDoNotTranslateRead: Self { .init("localAgent.doNotTranslateRead") }
}

public extension AppAction where Input == Set<String>, Output == Signal<Void, NoError> {
    static var localAgentDoNotTranslateWrite: Self { .init("localAgent.doNotTranslateWrite") }
}

public struct LocalAgentHooks {
    public let folderPredicate: (ChatListFilter) -> ChatListFilterPredicate?
    public var miniApps: (() -> [LocalAgentMiniApp])?
    public var runInMiniApp: ((Int, String, [String: Any], Bool, @escaping (Any?, String?) -> Void) -> Void)?
    public var pressInMiniApp: ((Int, String) -> Bool)?
    public var readMiniAppText: ((Int, Int) -> String?)?
    public var appSettings: [LocalAgentAppSetting] = []
    public var macLocation: (() -> Signal<LocalAgentMacLocationResult, NoError>)?
    public var qrCode: ((String) -> Signal<Data?, NoError>)?
    public var loomTool: ((String, [String: Any]) -> [String: Any])?
    public var loomPrepare: ((@escaping (String?) -> Void) -> Void)?
    public var audioPlayer: ((any AccountContextProtocol, LocalAgentPlayerCommand?) -> LocalAgentPlayerState?)?
    public var updateStatus: (() -> Signal<[String: Any], NoError>)?
    public var newsAccess: ((any AccountContextProtocol) -> LocalAgentNewsAccess)?
    public var lockdownFileRule: ((TelegramMediaFile, LockdownMode.Scope) -> LockdownMode.Rule)?
    public var confirmLockdownFileAction: ((TelegramMediaFile, Window, LockdownMode.Scope, String, String, String, @escaping (Bool) -> Void) -> Void)?

    public init(folderPredicate: @escaping (ChatListFilter) -> ChatListFilterPredicate?) {
        self.folderPredicate = folderPredicate
    }

    public internal(set) static var shared: LocalAgentHooks?

    public static func install(_ hooks: LocalAgentHooks) {
        shared = hooks
        LocalAgentFileTransfer.startSweeping()
    }
}

public final class LocalAgentActionService {
    public static let shared = LocalAgentActionService()
    public static let assistantMessageEvent = "assistant_message"
    public static let taskProgressEvent = "task_progress"
    public static let goalProgressEvent = "goal_progress"
    public static let appUpdateCheckEvent = "harness_update_check"

    public var client = LocalAgentClient()
    private let lock = NSLock()
    public static let accountParameter = "_account"
    public static let hookParameter = "_hook"
    public static let agentParameter = "_agent"

    private var dispatcher: LocalAgentActionDispatcher?
    private var account: String?
    private var reportedTools: String?
    private var toolsReportedAt: Double = 0
    private var background: [String: LocalAgentActionDispatcher] = [:]
    private var assistantMessageHandler: ((String, AIAssistantRecord.Widget?, AIAssistantRecord.IncomingFile?, String?, Int64?) -> Void)?
    private var projectBubbleHandler: AIAssistantProjectBubble.Resolve?
    private var taskProgressHandler: (([String: Any]) -> Void)?
    private var agentMessageHandler: ((AIAssistantAgentMessage) -> Void)?
    private var goalProgressHandler: (([String: Any]) -> Void)?
    private var agentActionHandler: ((String?, String, [String: Any]) -> Void)?
    private var appUpdateCheckHandler: (() -> Void)?
    private var assetFetchHandler: (([String: Any]) -> Bool)?
    private var isLooping = false
    private var socketWatcher: LocalAgentSocketWatcher?
    private let workers = DispatchQueue(label: "LocalAgentActionService.workers", qos: .default, attributes: .concurrent)
    private let imageWorkers = DispatchQueue(label: "LocalAgentActionService.images", qos: .userInitiated)

    private func workers(for action: String) -> DispatchQueue {
        switch LocalAgentActionDispatcher.actionName(action) {
        case "post_story", "my_sticker_sets": return imageWorkers
        default: return workers
        }
    }
    private var conversationAgents: [String: Int] = [:]
    private var conversationGroups: [String: [Int]] = [:]
    private var scopes = LocalAgentScopeCache()
    let accessStore: AIAgentAccessStore

    let inbox: AIAssistantLockedInbox

    public init(accessStore: AIAgentAccessStore = .shared, inbox: AIAssistantLockedInbox = .shared) {
        self.accessStore = accessStore
        self.inbox = inbox
    }

    public func start(context: any AccountContextProtocol) {
        start(environment: TelegramAgentEnvironment(context: context), account: String(context.peerId.toInt64()))
        LocalAgentMessageHooks.shared.start(context: context)
        LocalAgentPairedInlineBot.shared.start(context: context)
    }

    public func start(environment: LocalAgentEnvironment, account: String? = nil, permissions: @escaping () -> LocalAgentPermissions = { LocalAgentPolicySource.shared.current() }) {
        lock.lock()
        dispatcher?.revoke()
        dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: permissions)
        self.account = account
        let socketPath = client.socketPath
        var watcher: LocalAgentSocketWatcher?
        if socketWatcher?.path != socketPath {
            socketWatcher?.cancel()
            watcher = LocalAgentSocketWatcher(path: socketPath, changed: { [weak self] in
                self?.startLoopIfAvailable()
            })
            socketWatcher = watcher
        }
        lock.unlock()
        watcher?.start()
        startLoopIfAvailable()
    }

    var isLoopRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isLooping
    }

    var watchedSocketPath: String? {
        lock.lock()
        defer { lock.unlock() }
        return socketWatcher?.path
    }

    private func startLoopIfAvailable() {
        lock.lock()
        let client = self.client
        let shouldSpawn = dispatcher != nil && !isLooping && client.isAvailable
        if shouldSpawn {
            isLooping = true
        }
        lock.unlock()
        if shouldSpawn {
            Thread.detachNewThread { [weak self] in
                self?.run(client: client)
            }
        }
    }

    private func stopLoopIfUnavailable(_ client: LocalAgentClient) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !client.isAvailable else {
            return false
        }
        isLooping = false
        return true
    }

    public func attach(background context: any AccountContextProtocol) {
        attach(background: TelegramAgentEnvironment(context: context), account: String(context.peerId.toInt64()))
    }

    public func attach(background environment: LocalAgentEnvironment, account: String, permissions: @escaping () -> LocalAgentPermissions = { LocalAgentPolicySource.shared.current() }) {
        lock.lock()
        background[account]?.revoke()
        background[account] = LocalAgentActionDispatcher(environment: environment, isBackground: true, permissions: permissions)
        lock.unlock()
    }

    public func detach(background account: String) {
        lock.lock()
        background.removeValue(forKey: account)?.revoke()
        lock.unlock()
    }

    public var backgroundAccounts: Set<String> {
        lock.lock()
        defer { lock.unlock() }
        return Set(background.keys)
    }

    func dispatcher(forChat chatKey: String?) -> Result<LocalAgentActionDispatcher, LocalAgentActionError> {
        lock.lock()
        defer { lock.unlock() }
        if let gate = dispatcher?.environment.passcodeGate ?? background.values.first?.environment.passcodeGate, gate.isLocked {
            return .failure(.passcodeLocked)
        }
        guard let chatKey, let owner = AIAssistantConversation.parse(chatKey: chatKey)?.account, String(owner) != account else {
            return dispatcher.map { .success($0) } ?? .failure(.failed(L.localAgent.actionServiceTelegramIsSwitchingAccountsTryAgain))
        }
        if let found = background[String(owner)] {
            return .success(found)
        }
        return .failure(.failed(L.localAgent.actionServiceThisConversationSTelegramAccountIsLoggedOutItMust))
    }

    public func setConversationAgents(_ agents: [String: Int], account: Int64) {
        let prefix = "\(account)-"
        lock.lock()
        conversationAgents = conversationAgents.filter { !$0.key.hasPrefix(prefix) }.merging(agents) { $1 }
        lock.unlock()
    }

    public func setConversationGroups(_ groups: [String: [Int]], account: Int64) {
        let prefix = "\(account)-"
        lock.lock()
        conversationGroups = conversationGroups.filter { !$0.key.hasPrefix(prefix) }.merging(groups) { $1 }
        lock.unlock()
    }

    func agent(forChat chatKey: String?) -> Int? {
        guard let chatKey else {
            return nil
        }
        lock.lock()
        defer { lock.unlock() }
        return conversationAgents[chatKey]
    }

    func members(forChat chatKey: String?) -> [Int]? {
        guard let chatKey else {
            return nil
        }
        lock.lock()
        defer { lock.unlock() }
        return conversationGroups[chatKey]
    }

    func policy(_ base: LocalAgentPermissions?, agent: Int?, dispatcher: LocalAgentActionDispatcher) -> LocalAgentPermissions? {
        let access = accessStore.access(for: AIAgentAccess.key(agent: agent))
        if access == AIAgentAccess() {
            return base
        }
        let allowed = access.folders.isEmpty ? nil : scope(access.folders, dispatcher: dispatcher)
        return (base ?? dispatcher.currentPermissions()).limited(by: access, allowedChats: allowed)
    }

    func resolve(_ base: LocalAgentPermissions?, chatKey: String?, caller: Int?, dispatcher: LocalAgentActionDispatcher) -> (agent: Int?, policy: LocalAgentPermissions?) {
        guard let members = members(forChat: chatKey) else {
            let agent = agent(forChat: chatKey)
            guard let caller else {
                return (agent, policy(base, agent: agent, dispatcher: dispatcher))
            }
            if let agent, agent != caller {
                return (caller, narrowestPolicy(base, agents: [agent, caller], dispatcher: dispatcher))
            }
            return (caller, policy(base, agent: caller, dispatcher: dispatcher))
        }
        guard let caller else {
            return (nil, narrowestPolicy(base, agents: members, dispatcher: dispatcher))
        }
        if members.contains(caller) {
            return (caller, policy(base, agent: caller, dispatcher: dispatcher))
        }
        return (caller, narrowestPolicy(base, agents: members + [caller], dispatcher: dispatcher))
    }

    private func narrowestPolicy(_ base: LocalAgentPermissions?, agents: [Int], dispatcher: LocalAgentActionDispatcher) -> LocalAgentPermissions? {
        let narrowest = LocalAgentActionService.narrowest(agents.map { accessStore.access(for: AIAgentAccess.key(agent: $0)) }, scope: { scope($0, dispatcher: dispatcher) })
        if narrowest.level == .full, narrowest.allowedChats == nil {
            return base
        }
        return (base ?? dispatcher.currentPermissions()).limited(by: AIAgentAccess(level: narrowest.level), allowedChats: narrowest.allowedChats)
    }

    static func narrowest(_ accesses: [AIAgentAccess], scope: ([Int32]) -> Set<String>) -> (level: AIAgentAccess.Level, allowedChats: Set<String>?) {
        guard !accesses.isEmpty else {
            return (.readOnly, [])
        }
        let level: AIAgentAccess.Level = accesses.contains { $0.level == .readOnly } ? .readOnly : accesses.contains { $0.level == .ask } ? .ask : .full
        let scoped = accesses.filter { !$0.folders.isEmpty }.map { scope($0.folders) }
        let allowed = scoped.first.map { first in scoped.dropFirst().reduce(first) { $0.intersection($1) } }
        return (level, allowed)
    }

    static func agentId(_ value: Any?) -> Int? {
        if let number = value as? NSNumber {
            return number.intValue
        }
        return (value as? String).flatMap { Int($0) }
    }

    static func guestParameters(_ raw: [String: Any]) -> (params: [String: Any], owner: String?, fromHook: Bool, caller: Int?) {
        var params = raw
        let owner = params.removeValue(forKey: LocalAgentActionService.accountParameter) as? String
        let fromHook = params.removeValue(forKey: LocalAgentActionService.hookParameter) as? Bool == true
        let caller = agentId(params.removeValue(forKey: LocalAgentActionService.agentParameter))
        return (params, owner, fromHook, caller)
    }

    private func scope(_ folders: [Int32], dispatcher: LocalAgentActionDispatcher) -> Set<String> {
        guard dispatcher.isAuthorized, LocalAgentOperationAccess.current?.isValid != false else {
            return []
        }
        lock.lock()
        let owner = self.dispatcher === dispatcher ? account : background.first(where: { $0.value === dispatcher })?.key
        let key = owner.map { LocalAgentScopeCache.Key(account: $0, folders: folders) }
        if let key, let cached = scopes.chats(for: key, now: Date()) {
            lock.unlock()
            return cached
        }
        lock.unlock()
        var chats = Set<String>()
        for folder in folders {
            guard dispatcher.isAuthorized, LocalAgentOperationAccess.current?.isValid != false else {
                return []
            }
            for chat in dispatcher.environment.chats(inFolder: folder, limit: 2000) ?? [] {
                chats.insert(chat.id)
            }
        }
        if let key {
            lock.lock()
            scopes.insert(chats, for: key, now: Date())
            lock.unlock()
        }
        return chats
    }

    static func auditor(chatKey: String?, agent: Int?, source: String) -> (String, [String: Any], Result<Any, LocalAgentActionError>) -> Void {
        return { action, params, result in
            guard LocalAgentPermissions.isWrite(action) else {
                return
            }
            AIAgentAuditLog.shared.append(AIAgentAuditEntry(action: action, params: params, result: result, chatKey: chatKey, agent: agent, source: source))
        }
    }

    public func perform(action: String, params: [String: Any], chatKey: String? = nil, source: String = "shortcut", completion: @escaping (Result<Any, LocalAgentActionError>) -> Void) {
        let dispatcher: LocalAgentActionDispatcher
        switch self.dispatcher(forChat: chatKey) {
        case let .success(found):
            dispatcher = found
        case let .failure(error):
            completion(.failure(error))
            return
        }
        let operation = dispatcher.authorizedDispatcher(chatKey: chatKey)
        workers(for: action).async { [weak self] in
            guard operation.isAuthorized else {
                DispatchQueue.main.async { completion(.failure(.passcodeLocked)) }
                return
            }
            let resolved = operation.operationAccess.flatMap { access in
                access.perform { self?.resolve(nil, chatKey: chatKey, caller: nil, dispatcher: dispatcher) }
            }
            let agent = resolved?.agent
            let policy = resolved?.policy
            let result = operation.perform(action: LocalAgentActionDispatcher.actionName(action), params: params, permissions: policy, audit: LocalAgentActionService.auditor(chatKey: chatKey, agent: agent, source: source))
            DispatchQueue.main.async {
                completion(operation.authorizedResult(result))
            }
        }
    }

    public func sendDraft(_ draft: AIAssistantRecord.Draft, file: URL?, context: any AccountContextProtocol, chatKey: String?, agent caller: Int? = nil, completion: @escaping (Result<Any, LocalAgentActionError>) -> Void) {
        let owner: LocalAgentActionDispatcher
        switch dispatcher(forChat: String(context.peerId.toInt64())) {
        case let .success(found):
            owner = found
        case let .failure(error):
            completion(.failure(error))
            return
        }
        let operation = owner.authorizedDispatcher()
        guard let access = operation.operationAccess else {
            completion(.failure(.passcodeLocked))
            return
        }
        let environment = owner.environment
        workers.async { [weak self] in
            guard access.isValid else {
                DispatchQueue.main.async { completion(.failure(.passcodeLocked)) }
                return
            }
            let data = file.flatMap { try? Data(contentsOf: $0, options: .mappedIfSafe) }
            guard let peer = draft.peer, let stored = LocalAgentActionDispatcher.storedDraft(draft, file: data) else {
                DispatchQueue.main.async {
                    completion(.failure(.failed(L.localAgent.actionServiceDraftCannotBeSentFromHereOpen)))
                }
                return
            }
            let dispatcher = access.perform {
                LocalAgentActionDispatcher(environment: environment, approval: LocalAgentDraftApproval(peer: peer)).authorizedDispatcher()
            }
            let resolved = access.perform { self?.resolve(nil, chatKey: chatKey, caller: caller, dispatcher: dispatcher) }
            let agent = resolved?.agent
            let policy = resolved?.policy
            let result = access.isValid ? dispatcher.perform(action: stored.action, params: stored.params, permissions: policy, audit: LocalAgentActionService.auditor(chatKey: chatKey, agent: agent, source: "draft")) : .failure(.passcodeLocked)
            DispatchQueue.main.async {
                completion(access.isValid ? dispatcher.authorizedResult(result) : .failure(.passcodeLocked))
            }
        }
    }

    public func performApproved(_ call: LocalAgentDeferredCall, approved fingerprint: LocalAgentApprovalFingerprint, context: any AccountContextProtocol, completion: @escaping (Result<Any, LocalAgentActionError>) -> Void) {
        let owner: LocalAgentActionDispatcher
        switch dispatcher(forChat: call.chatKey ?? String(context.peerId.toInt64())) {
        case let .success(found):
            owner = found
        case let .failure(error):
            completion(.failure(error))
            return
        }
        guard let params = call.parameters else {
            completion(.failure(.failed("the approved request couldn't be read back")))
            return
        }
        let operation = owner.authorizedDispatcher()
        guard let access = operation.operationAccess else {
            completion(.failure(.passcodeLocked))
            return
        }
        let environment = owner.environment
        LocalAgentLateApprovals.shared.grant(fingerprint)
        workers(for: call.action).async { [weak self] in
            guard access.isValid else {
                LocalAgentLateApprovals.shared.revoke(fingerprint)
                DispatchQueue.main.async { completion(.failure(.passcodeLocked)) }
                return
            }
            let dispatcher = access.perform {
                LocalAgentActionDispatcher(environment: environment, approval: LocalAgentDraftApproval(approved: fingerprint)).authorizedDispatcher(chatKey: call.chatKey)
            }
            dispatcher.callerAgent = call.agent
            dispatcher.fromHook = call.fromHook == true
            let resolved = access.perform { self?.resolve(nil, chatKey: call.chatKey, caller: call.agent, dispatcher: dispatcher) }
            var policy = resolved?.policy
            if call.fromHook == true {
                var capped = policy ?? dispatcher.currentPermissions()
                if capped.writeCap != .deny {
                    capped.writeCap = .confirm
                }
                policy = capped
            }
            let result = access.isValid ? dispatcher.perform(action: call.action, params: params, permissions: policy, audit: LocalAgentActionService.auditor(chatKey: call.chatKey, agent: resolved?.agent, source: "approval")) : .failure(.passcodeLocked)
            LocalAgentLateApprovals.shared.revoke(fingerprint)
            DispatchQueue.main.async {
                completion(access.isValid ? dispatcher.authorizedResult(result) : .failure(.passcodeLocked))
            }
        }
    }

    public static var actionSignatures: [String] {
        return LocalAgentCatalog.tools.filter { $0.rule != .deny }.map(\.signature)
    }

    public func screenContext() -> String? {
        lock.lock()
        let dispatcher = self.dispatcher
        lock.unlock()
        guard let operation = dispatcher?.authorizedDispatcher(), case let .success(value) = operation.perform(action: "current_screen", params: [:]), let data = try? JSONSerialization.data(withJSONObject: value, options: LocalAgentCompatibility.jsonWritingOptions), operation.isAuthorized else {
            return nil
        }
        return String(decoding: data, as: UTF8.self)
    }

    public func stop() {
        lock.lock()
        let revoked = [dispatcher].compactMap { $0 } + Array(background.values)
        background.removeAll()
        scopes = LocalAgentScopeCache()
        dispatcher = nil
        account = nil
        let watcher = socketWatcher
        socketWatcher = nil
        lock.unlock()
        watcher?.cancel()
        revoked.forEach { $0.revoke() }
        LocalAgentMessageHooks.shared.stop()
    }

    public var onAssistantMessage: ((String, AIAssistantRecord.Widget?, AIAssistantRecord.IncomingFile?, String?, Int64?) -> Void)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return assistantMessageHandler
        }
        set {
            lock.lock()
            assistantMessageHandler = newValue
            lock.unlock()
        }
    }

    public var onProjectBubble: AIAssistantProjectBubble.Resolve? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return projectBubbleHandler
        }
        set {
            lock.lock()
            projectBubbleHandler = newValue
            lock.unlock()
        }
    }

    public var onAgentMessage: ((AIAssistantAgentMessage) -> Void)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return agentMessageHandler
        }
        set {
            lock.lock()
            agentMessageHandler = newValue
            lock.unlock()
        }
    }

    public var onGoalProgress: (([String: Any]) -> Void)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return goalProgressHandler
        }
        set {
            lock.lock()
            goalProgressHandler = newValue
            lock.unlock()
        }
    }

    public var onTaskProgress: (([String: Any]) -> Void)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return taskProgressHandler
        }
        set {
            lock.lock()
            taskProgressHandler = newValue
            lock.unlock()
        }
    }

    public var onAgentAction: ((String?, String, [String: Any]) -> Void)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return agentActionHandler
        }
        set {
            lock.lock()
            agentActionHandler = newValue
            lock.unlock()
        }
    }

    public var onAssetFetch: (([String: Any]) -> Bool)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return assetFetchHandler
        }
        set {
            lock.lock()
            assetFetchHandler = newValue
            lock.unlock()
        }
    }

    public var onAppUpdateCheck: (() -> Void)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return appUpdateCheckHandler
        }
        set {
            lock.lock()
            appUpdateCheckHandler = newValue
            lock.unlock()
        }
    }

    public var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return dispatcher != nil
    }

    private func currentDispatcher() -> LocalAgentActionDispatcher? {
        lock.lock()
        defer { lock.unlock() }
        if dispatcher == nil {
            isLooping = false
        }
        return dispatcher
    }

    func receiveAssistantMessage(_ params: [String: Any]) -> Result<Any, LocalAgentActionError> {
        if params["agent"] != nil {
            guard let message = AIAssistantAgentMessage(params), let handler = onAgentMessage else {
                return .failure(.failed(L.localAgent.actionServiceTheAIAssistantChatIsnTReady))
            }
            return LocalAgentActionService.answer(inbox.whenUnlocked(bytes: message.text.utf8.count, account: messageAccount(message.chat)) { handler(message) })
        }
        let text = (params["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var widget = AIAssistantRecord.Widget(params["widget"])
        if let project = widget?.project {
            switch AIAssistantProjectBubble.resolve(project, with: onProjectBubble) {
            case let .success(bubble):
                guard widget?.attach(project: project, name: bubble.name, entry: bubble.entry, files: bubble.files) == true else {
                    return .failure(.invalid("the project is too large to show in a message"))
                }
            case let .failure(failure):
                return .failure(.invalid(failure.message))
            }
        }
        let file = AIAssistantRecord.IncomingFile(params["file"])
        if params["file"] != nil, file == nil {
            return .failure(.invalid("The assistant attachment could not be read."))
        }
        guard let handler = onAssistantMessage, !text.isEmpty || widget != nil || file != nil else {
            return .failure(.failed(L.localAgent.actionServiceTheAIAssistantChatIsnTReady))
        }
        let about = (params["about"] as? String).flatMap { Int64($0) } ?? (params["about"] as? NSNumber)?.int64Value
        let chat = params["chat"] as? String
        var bytes: Int = text.utf8.count
        if let file {
            bytes += file.data.count
        }
        if let widget {
            bytes += widget.html.utf8.count
            if let pendingWeb = widget.pendingWeb {
                bytes += pendingWeb.utf8.count
            }
            if let plugin = widget.plugin {
                for value in plugin.values {
                    bytes += value.utf8.count
                }
            }
        }
        return LocalAgentActionService.answer(inbox.whenUnlocked(bytes: bytes, account: messageAccount(chat)) { handler(text, widget, file, chat, about) })
    }

    private func messageAccount(_ chat: String?) -> Int64? {
        if let chat, let key = AIAssistantConversation.parse(chatKey: chat) {
            return key.account
        }
        lock.lock()
        defer { lock.unlock() }
        return account.flatMap { Int64($0) }
    }

    static func answer(_ outcome: AIAssistantLockedInbox.Outcome) -> Result<Any, LocalAgentActionError> {
        switch outcome {
        case .delivered:
            return .success(["delivered": true])
        case .queued:
            return .success(["queued": true])
        case .full:
            return .failure(.passcodeLocked)
        }
    }

    private func run(client: LocalAgentClient) {
        var backoff = LocalAgentReconnectBackoff()
        LocalAgentFileTransfer.startSweeping()
        while currentDispatcher() != nil {
            let keepGoing = autoreleasepool { () -> Bool in
                return self.poll(client: client, backoff: &backoff)
            }
            if !keepGoing {
                return
            }
        }
    }

    private func poll(client: LocalAgentClient, backoff: inout LocalAgentReconnectBackoff) -> Bool {
        guard client.isAvailable else {
            return !stopLoopIfUnavailable(client)
        }
        reportToolsIfNeeded(client: client)
        let polled = client.nextAction(wait: 20)
        if case .success = polled {
            backoff.succeeded()
        }
        switch polled {
        case let .success(request?):
            if request.action == LocalAgentActionService.goalProgressEvent {
                if let handler = onGoalProgress {
                    handler(request.params)
                    _ = client.completeAction(id: request.id, result: .success(["shown": true]))
                } else {
                    _ = client.completeAction(id: request.id, result: .failure(.failed(L.localAgent.actionServiceTheAIAssistantChatIsnTReady)))
                }
                return true
            }
            if request.action == LocalAgentActionService.appUpdateCheckEvent {
                if let handler = onAppUpdateCheck {
                    handler()
                    _ = client.completeAction(id: request.id, result: .success(["checking": true]))
                } else {
                    _ = client.completeAction(id: request.id, result: .failure(.failed(L.localAgent.actionServiceTelegramCanTCheckForDictatorUpdatesRightNow)))
                }
                return true
            }
            if request.action == DictatorAssets.fetchEvent {
                if let handler = onAssetFetch, handler(request.params) {
                    _ = client.completeAction(id: request.id, result: .success(["fetching": true]))
                } else {
                    _ = client.completeAction(id: request.id, result: .failure(.failed(DictatorAssetError.unavailable.text)))
                }
                return true
            }
            if request.action == LocalAgentActionService.taskProgressEvent {
                if let handler = onTaskProgress {
                    handler(request.params)
                    _ = client.completeAction(id: request.id, result: .success(["shown": true]))
                } else {
                    _ = client.completeAction(id: request.id, result: .failure(.failed(L.localAgent.actionServiceTheAIAssistantChatIsnTReady)))
                }
                return true
            }
            if request.action == LocalAgentActionService.assistantMessageEvent {
                switch LocalAgentFileTransfer.resolveEventParams(request.params) {
                case let .success(params):
                    _ = client.completeAction(id: request.id, result: receiveAssistantMessage(params))
                    LocalAgentFileTransfer.relieve(after: ((params["file"] as? [String: Any])?["data"] as? Data)?.count ?? 0)
                case let .failure(problem):
                    _ = client.completeAction(id: request.id, result: .failure(.failed(problem.text)))
                }
                return true
            }
            let (rawParams, owner, fromHook, caller) = LocalAgentActionService.guestParameters(request.params)
            if let refusal = AIAssistantPlanning.refusal(action: request.action, chat: owner) {
                _ = client.completeAction(id: request.id, result: .failure(refusal))
                return true
            }
            let dispatcher: LocalAgentActionDispatcher
            switch self.dispatcher(forChat: owner) {
            case let .success(found):
                dispatcher = found
            case let .failure(error):
                _ = client.completeAction(id: request.id, result: .failure(error))
                return true
            }
            let operation = dispatcher.authorizedDispatcher(chatKey: owner)
            operation.callerAgent = caller
            operation.fromHook = fromHook
            workers(for: request.action).async { [weak self] in
                autoreleasepool {
                guard operation.isAuthorized else {
                    _ = client.completeAction(id: request.id, result: .failure(.passcodeLocked))
                    return
                }
                let params: [String: Any]
                switch LocalAgentFileTransfer.resolveActionParams(rawParams) {
                case let .success(value):
                    params = value
                case let .failure(problem):
                    _ = client.completeAction(id: request.id, result: .failure(.failed(problem.text)))
                    return
                }
                LocalAgentPolicySource.shared.note(request.permissions)
                let resolved = operation.operationAccess.flatMap { access in
                    access.perform { self?.resolve(request.permissions, chatKey: owner, caller: caller, dispatcher: dispatcher) }
                }
                let agent = resolved?.agent
                var policy = resolved?.policy ?? request.permissions
                if fromHook {
                    var capped = policy ?? dispatcher.currentPermissions()
                    if capped.writeCap != .deny {
                        capped.writeCap = .confirm
                    }
                    policy = capped
                }
                let result = operation.perform(action: request.action, params: params, permissions: policy, audit: LocalAgentActionService.auditor(chatKey: owner, agent: agent, source: "agent"))
                _ = client.completeAction(id: request.id, result: result, isAuthorized: { operation.isAuthorized })
                LocalAgentFileTransfer.relieve(after: (params["data"] as? Data)?.count ?? 0)
                if case .success = result, let handler = self?.onAgentAction {
                    DispatchQueue.main.async {
                        guard operation.isAuthorized else {
                            return
                        }
                        handler(owner, request.action, rawParams)
                    }
                }
                }
            }
        case .success(nil):
            return true
        case .failure:
            reportedTools = nil
            Thread.sleep(forTimeInterval: backoff.failed())
        }
        return true
    }

    private func reportToolsIfNeeded(client: LocalAgentClient) {
        let names = LocalAgentCatalog.tools.map { $0.name }.sorted()
        guard !names.isEmpty else {
            return
        }
        let key = names.joined(separator: ",")
        let now = CFAbsoluteTimeGetCurrent()
        guard key != reportedTools || now - toolsReportedAt > 300 else {
            return
        }
        toolsReportedAt = now
        if case .success = client.reportTools(names) {
            reportedTools = key
        }
    }
}

struct LocalAgentScopeCache {
    struct Key: Hashable {
        let account: String
        let folders: [Int32]

        init(account: String, folders: [Int32]) {
            self.account = account
            self.folders = folders.sorted()
        }
    }

    static let lifetime: TimeInterval = 30

    private var entries: [Key: (date: Date, chats: Set<String>)] = [:]

    var count: Int {
        return entries.count
    }

    private static func isFresh(_ date: Date, now: Date) -> Bool {
        let age = now.timeIntervalSince(date)
        return age >= 0 && age < lifetime
    }

    func chats(for key: Key, now: Date) -> Set<String>? {
        guard let entry = entries[key], LocalAgentScopeCache.isFresh(entry.date, now: now) else {
            return nil
        }
        return entry.chats
    }

    mutating func insert(_ chats: Set<String>, for key: Key, now: Date) {
        entries = entries.filter { LocalAgentScopeCache.isFresh($0.value.date, now: now) }
        entries[key] = (now, chats)
    }
}

struct LocalAgentReconnectBackoff {
    static let firstPause: TimeInterval = 0.2
    static let longestPause: TimeInterval = 2

    private var next = LocalAgentReconnectBackoff.firstPause

    mutating func failed() -> TimeInterval {
        let pause = next
        next = min(next * 2, LocalAgentReconnectBackoff.longestPause)
        return pause
    }

    mutating func succeeded() {
        next = LocalAgentReconnectBackoff.firstPause
    }
}
