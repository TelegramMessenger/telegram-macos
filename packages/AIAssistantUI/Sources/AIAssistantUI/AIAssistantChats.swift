import PlatformServices
import Foundation
import TelegramCore
import TelegramCoreBackend
import SwiftSignalKit
import ChatModeTypes
import ChatCore
import ChatTranslation
import InAppSettings
import TelegramMedia
import TelegramMediaResources
import TelegramContext
import TelegramTheme
import LocalAgent
import InputDataUI
import TelegramUtils
import LoomCore
import LoomUI

extension AIAssistantConversation: AssistantListedChat {}
extension LocalAgentGroup: AssistantListedGroup {}

public final class AIAssistantChats {
    private static var instances: [AccountRecordId: AIAssistantChats] = [:]

    public static var open: ((any AccountContextProtocol, AIAssistantChatContents, Bool, String?) -> Void)?
    public static var updateSidebar: ((any AccountContextProtocol, Bool) -> Void)?
    public static var notify: ((any AccountContextProtocol, Int32, String, String) -> Void)?
    public static var installProject: ((any AccountContextProtocol, [String: String]) -> Void)?
    static let storeFullText = L.aiAssistant.chatsChatLimitReached
    static let storageUnavailableText = L.aiAssistant.chatsHistoryUnavailable
    static let groupsFeature = "groups"

    static var groupsSupported: Bool {
        AIAssistantService.shared.currentConnection.status?.features.contains(groupsFeature) == true
    }

    public static func activateNotification(account: Int64, conversation: Int32) -> Bool {
        guard let chats = existing(AccountRecordId(rawValue: account)) else { return false }
        chats.open(conversation)
        return true
    }

    private static var removalObserver: NSObjectProtocol?

    static func forgetRemovedAccounts(_ accounts: Set<Int64>?) {
        assert(Thread.isMainThread)
        for (id, chats) in instances where accounts.map({ $0.contains(chats.context.peerId.toInt64()) }) ?? true {
            instances.removeValue(forKey: id)
        }
    }

    private static var downloadFetches: [EngineMessage.Id: Disposable] = [:]

    private static func downloadFile(_ context: any AccountContextProtocol, _ id: EngineMessage.Id) -> Signal<(EngineRawMessage, TelegramMediaFile, Bool)?, NoError> {
        context.engine.messages.loadChatMessage(id) |> `catch` { _ in .single(nil) } |> deliverOnMainQueue |> map { message in
            guard let message, let file = message.effectiveMedia.compactMap({ $0 as? TelegramMediaFile }).first else { return nil }
            return (message, file, context.engine.resources.completedResourceStoragePath(id: .init(file.resource.id)) != nil)
        }
    }

    private static func installChatEvents() {
        AppActions.register(.chatAgentPairedInlineBot) { context, _ in LocalAgentPairedInlineBot.shared.peer(context: context) }
        ChatAgentHooks.transformInAccount = { account, peerId, event, text in
            let hookEvent: LocalAgentAppHook.Event
            switch event {
            case .send: hookEvent = .beforeSend
            case .edit: hookEvent = .beforeEdit
            case .caption: hookEvent = .beforeCaption
            case .poll: hookEvent = .beforePollSend
            case .story: hookEvent = .beforeStoryPost
            }
            guard !AIAssistantProtectedChat.isProtected(peerId) else { return nil }
            let service = AIAssistantService.shared
            let chat = peerId.toInt64()
            guard !service.appHooks(hookEvent, chat: chat, account: account).isEmpty else { return nil }
            return service.runAppHooks(hookEvent, chat: chat, text: text, account: account)
                |> map { $0.text }
                |> `catch` { _ -> Signal<String, NoError> in .single(text) }
                |> timeout(Double(LocalAgentAppHook.timeout) - 1, queue: .concurrentDefaultQueue(), alternate: .single(text))
        }
        ChatAgentHooks.observeInAccount = { account, peerId, title, event in
            if let peerId, AIAssistantProtectedChat.isProtected(peerId) { return }
            let service = AIAssistantService.shared
            guard service.hasAppHooks else { return }
            let chat = peerId?.toInt64() ?? 0
            let (hookEvent, payload): (LocalAgentAppHook.Event, [String: Any])
            switch event {
            case .chatOpened: (hookEvent, payload) = (.chatOpened, [:])
            case let .messageSent(text): (hookEvent, payload) = (.messageSent, ["from": "me", "text": String(text.prefix(2_000))])
            case let .linkOpened(url): (hookEvent, payload) = (.linkOpened, ["url": String(url.prefix(2_000))])
            }
            guard !service.appHooks(hookEvent, chat: chat, account: account).isEmpty else { return }
            let kind: String
            switch peerId?.namespace {
            case Namespaces.Peer.CloudUser?: kind = "private"
            case Namespaces.Peer.CloudChannel?, Namespaces.Peer.CloudGroup?: kind = "group"
            default: kind = "app"
            }
            service.postAppHookEvent(hookEvent, chat: chat, kind: kind, title: title.isEmpty ? "Telegram" : title, messages: [payload], account: account)
        }
        ChatAgentHooks.messageShortcuts = AIFloatingAssistant.messageShortcuts
    }

    public static func installChatActions<Context: AccountContextProtocol>(for _: Context.Type) {
        installChatEvents()
        AppActions.register(.localAgentSendFile) { context, input in
            let (peerId, path, kind, caption, entities, threadId) = input
            return AIAssistantForwardObject.enqueueFile(context, peerId: peerId, path: path, kind: kind, caption: caption, entities: entities, threadId: threadId) |> map { !$0.compactMap { $0 }.isEmpty }
        }
        AppActions.register(.localAgentChatTranslation) { context, peerId in
            let hidden = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.TranslationHidden(id: peerId))
            let premium = context.isPremium
            let combined = combineLatest(storedChatTranslationState(engine: context.engine, peerId: peerId), hidden, baseAppSettings(accountManager: context.sharedContext.accountManager) |> take(1))
            return combined |> map { state, hidden, settings -> LocalAgentChatTranslation? in
                guard let state, !state.fromLang.isEmpty else { return nil }
                return LocalAgentChatTranslation(from: state.fromLang, to: state.toLang ?? appAppearance.languageCode, enabled: premium && (state.isEnabled ?? settings.translateChats), tone: (state.tone ?? .neutral).rawValue, barHidden: hidden, premium: premium)
            }
        }
        AppActions.register(.localAgentSetChatTranslation) { context, input in
            let (peerId, enabled, to, tone, hideBar) = input
            var update: Signal<Never, NoError> = updateChatTranslationStateInteractively(engine: context.engine, peerId: peerId) { current in
                var current = current
                if let enabled { current.isEnabled = enabled }
                if let to { current.toLang = to }
                if let tone { current.tone = TranslationTone(rawValue: tone) ?? current.tone }
                return current
            } |> take(1)
            if let hidden = hideBar ?? (enabled == true ? false : nil) {
                update = update |> then(context.engine.messages.togglePeerMessagesTranslationHidden(peerId: peerId, hidden: hidden))
            }
            return storedChatTranslationState(engine: context.engine, peerId: peerId) |> mapToSignal { state -> Signal<Bool, NoError> in
                guard state != nil else { return .single(false) }
                return Signal<Bool, NoError> { subscriber in
                    update.start(completed: {
                        subscriber.putNext(true)
                        subscriber.putCompletion()
                    })
                }
            }
        }
        AppActions.register(.localAgentStartDownload) { context, id in
            guard let context = context as? Context else { return .single(.noFile) }
            return downloadFile(context, id) |> map { item -> LocalAgentDownloadStart in
                guard let (message, file, complete) = item else { return .noFile }
                let name = file.fileName ?? "file"
                if complete { return .alreadyDownloaded(name: name) }
                downloadFetches[id]?.dispose()
                downloadFetches[id] = messageMediaFileInteractiveFetched(context: context, messageId: id, messageReference: .init(message), file: file, userInitiated: true).start(completed: {
                    DispatchQueue.main.async { downloadFetches.removeValue(forKey: id) }
                })
                return .started(name: name, size: file.size)
            }
        }
        AppActions.register(.localAgentRevealDownload) { context, id in
            guard let context = context as? Context else { return .single(false) }
            return downloadFile(context, id) |> map { item in
                guard let (_, file, complete) = item, complete else { return false }
                showInFinder(file, account: context.account)
                return true
            }
        }
        AppActions.register(.localAgentActiveDownloads) { context, _ in
            guard let fetchManager = accountFetchManager(for: context) as? FetchManagerImpl else { return .single([]) }
            return (fetchManager.entriesSummary |> take(1)) |> map { entries in
                entries.compactMap { entry -> LocalAgentActiveDownloadEntry? in
                    guard case let .messageId(messageId) = entry.id.locationKey else { return nil }
                    return LocalAgentActiveDownloadEntry(messageId: messageId, resourceId: entry.resourceReference.resource.id.stringRepresentation, isPaused: entry.isPaused)
                }
            }
        }
        AppActions.register(.localAgentDownloadControl) { context, input in
            guard let fetchManager = accountFetchManager(for: context) else { return }
            switch input.1 {
            case .pause: fetchManager.toggleInteractiveFetchPaused(resourceId: input.0, isPaused: true)
            case .resume: fetchManager.toggleInteractiveFetchPaused(resourceId: input.0, isPaused: false)
            case .cancel: fetchManager.cancelInteractiveFetches(resourceId: input.0)
            }
        }
    }

    public static func shared(context: any AccountContextProtocol) -> AIAssistantChats {
        assert(Thread.isMainThread)
        if removalObserver == nil {
            removalObserver = NotificationCenter.default.addObserver(forName: LocalAgentAccountLifecycle.didRemoveAccounts, object: nil, queue: .main) { notification in
                forgetRemovedAccounts(LocalAgentAccountLifecycle.removed(notification))
            }
        }
        if let current = instances[context.account.id] { return current }
        let chats = AIAssistantChats(context: context)
        instances[context.account.id] = chats
        return chats
    }

    public static func activate(context: any AccountContextProtocol) {
        assert(Thread.isMainThread)
        let chats = shared(context: context)
        guard (chats.context as AnyObject) !== (context as AnyObject) else { return }
        Logger.shared.log("AIAssistant", "account \(context.account.id.int64) is active again with a new context; AI chats follow it")
        chats.context = context
    }

    private static let chatUsage = MetaDisposable()

    public static func observeUsage(context: any AccountContextProtocol) {
        LocalAgentUsageCollector.shared.start()
        let account = context.peerId
        let opened = context.openChatLocations |> map { $0?.peerId } |> distinctUntilChanged
        |> mapToSignal { [engine = context.engine] id -> Signal<EnginePeer?, NoError> in
            guard let id, id != AIAssistantChatContents.peerId, id.namespace != Namespaces.Peer.SecretChat else { return .single(nil) }
            return engine.data.storedPeer(id)
        }
        chatUsage.set((opened |> deliverOnMainQueue).start(next: { peer in
            guard let peer else { return }
            let type: LocalAgentUsageEvent.ChatType
            if peer.id == account {
                type = .saved
            } else {
                switch peer {
                case let .user(user): type = user.botInfo == nil ? .private : .bot
                case .legacyGroup: type = .group
                case let .channel(channel):
                    if case .broadcast = channel.info { type = .channel } else { type = .group }
                case .secretChat, .community: return
                }
            }
            let name = type == .saved ? "Saved Messages" : peer._asPeer().displayTitle
            LocalAgentUsageCollector.shared.recordChat(name: name, type: type, account: account.toInt64())
        }))
    }

    static func existing(_ account: AccountRecordId) -> AIAssistantChats? { instances[account] }

    public static func taskProgress(_ params: [String: Any], account: AccountRecordId, conversation: Int32) {
        assert(Thread.isMainThread)
        existing(account)?.taskProgress(params, conversation: conversation)
    }

    public static func receiver(of chatKey: String?, isProgress: Bool = false) -> Int32? {
        assert(Thread.isMainThread)
        guard let chatKey, let key = AIAssistantConversation.parse(chatKey: chatKey) else { return AIAssistantConversation.mainId }
        guard let chats = instances.values.first(where: { $0.context.peerId.toInt64() == key.account }) else {
            guard AIAssistantConversation.isTemporary(chatKey: chatKey) else { return key.conversation }
            return isProgress ? nil : AIAssistantConversation.mainId
        }
        return chats.list.receiver(of: chatKey, account: key.account, isProgress: isProgress)
    }

    static func directory(_ basePath: String) -> URL {
        URL(fileURLWithPath: basePath).appendingPathComponent("ai-assistant")
    }

    public let store: AIAssistantConversations
    public var tabPick: Int32?
    var tabShown = false
    private(set) var context: any AccountContextProtocol
    private var loadedShortcuts: AIAssistantShortcuts?
    var shortcuts: AIAssistantShortcuts {
        if let loadedShortcuts { return loadedShortcuts }
        let made = AIAssistantShortcuts(chats: self)
        loadedShortcuts = made
        return made
    }
    static let idleLimit: TimeInterval = 150
    static let releaseInterval: Double = 30
    private static let probeQueue = DispatchQueue(label: "org.telegram.ai-assistant.history-probe", qos: .utility)
    private let loadedContents = AIAssistantLoadedChats<AIAssistantChatContents>(idleLimit: AIAssistantChats.idleLimit)
    private var releaseScheduled = false
    private var launch = AIAssistantLaunchChat(current: AIAssistantConversation.mainId)
    private var probingLaunch = false
    private var pruneAfterProbe = false
    private var materialized = Set<Int32>()
    private let changesPipe = ValuePipe<Void>()
    private var storageObserver: NSObjectProtocol?
    private let titleDisposable = DisposableSet()
    private let tasksPipe = ValuePipe<Void>()
    private let usingToolsPipe = ValuePipe<Void>()

    private static let flushOnQuit: NSObjectProtocol = NotificationCenter.default.addObserver(forName: Platform.current.application.notification(.willTerminate), object: nil, queue: nil) { _ in
        for chats in instances.values {
            chats.loadedContents.all.forEach { $0.flushComposer() }
        }
        AIAssistantHistory.flushAll()
    }

    private init(context: any AccountContextProtocol) {
        _ = AIAssistantChats.flushOnQuit
        AIDuckRigStore.log = { Logger.shared.log("AIAssistant", $0) }
        AIDuckRemote.log = { Logger.shared.log("AIAssistant", $0) }
        AIDuckRig.reducesMotion = { Platform.current.accessibility.reduceMotion }
        self.context = context
        self.store = AIAssistantConversations(directory: AIAssistantChats.directory(context.account.basePath))
        self.groupList = AssistantGroupList(removals: Set(UserDefaults.settings.array(forKey: AIAssistantChats.groupRemovalsKey(context)) as? [Int] ?? []))
        AIAssistantMediaCache.removeLeftoverCopies(directory: AIAssistantChats.directory(context.account.basePath), engine: context.engine)
        storageObserver = NotificationCenter.default.addObserver(forName: LocalAgentPasscodeGate.didChange, object: nil, queue: .main) { [weak self] _ in
            guard let self, !LocalAgentPasscodeGate.shared.isLocked, self.store.reloadIfUnavailable() else { return }
            self.probeLaunch(restoreSelection: false)
            self.changesPipe.putNext(())
            self.recoverCalls()
        }
        probeLaunch()
        publishAgents()
        publishGroups()
        loadGroups()
        loadHooks()
        connectionDisposable.set((AIAssistantService.shared.connection |> map { $0.isOnline } |> distinctUntilChanged |> filter { $0 } |> deliverOnMainQueue).start(next: { [weak self] _ in
            self?.groupList.connected()
            self?.loadGroups()
            self?.loadHooks()
        }))
        hooksVersionDisposable.set((AIAssistantService.shared.hooksVersion |> filter { $0 >= 0 } |> distinctUntilChanged |> deliverOnMainQueue).start(next: { [weak self] _ in
            self?.loadHooks()
        }))
        recoverCalls()
    }

    private func recoverCalls() {
        DispatchQueue.main.async { [weak self] in
            if let self, AIAssistantChats.existing(self.context.account.id) === self { AIAssistantCallListener.recoverInterrupted(context: self.context) }
        }
    }

    deinit {
        if let storageObserver { NotificationCenter.default.removeObserver(storageObserver) }
    }

    public var current: AIAssistantChatContents {
        settleLaunchChat()
        return contents(store.current)
    }

    public func contents(_ id: Int32) -> AIAssistantChatContents {
        assert(Thread.isMainThread)
        let id = store.conversation(id) == nil ? AIAssistantConversation.mainId : id
        if let existing = loadedContents.value(id) {
            scheduleRelease()
            return existing
        }
        forgetStored(id)
        let value = AIAssistantChatContents(context: context, chats: self, conversation: id)
        value.onViewed = { [weak self, weak value] in
            if let self, let value, self.store.markRead(value.conversationId) { self.changed() }
        }
        value.onIncoming = { [weak self, weak value] incoming in
            if let self, let value, !value.isViewed {
                if incoming.unread > 0 { self.store.addUnread(value.conversationId, count: incoming.unread) }
                self.changed()
                if incoming.notifies, let conversation = self.store.conversation(value.conversationId) {
                    let preview = incoming.text ?? AIAssistantPreview(records: value.historyRecords).text
                    AIAssistantChats.notify?(self.context, conversation.id, conversation.isMain ? L.aiAssistant.chatsAIAssistant : conversation.title, preview.isEmpty ? L.aiAssistant.chatsNewMessage : preview)
                }
            }
        }
        loadedContents.insert(value, for: id)
        scheduleRelease()
        if store.conversation(id)?.peer != nil { loadHooks() }
        return value
    }

    private var storedBlank: [Int32: Bool] = [:]
    private var storedEmpty: [Int32: Bool] = [:]

    func isBlank(_ id: Int32) -> Bool {
        if let existing = loadedContents.peek(id) { return existing.isBlank }
        if let known = storedBlank[id] { return known }
        let history = AIAssistantHistory(directory: store.historyDirectory(id))
        let hasDraft = FileManager.default.fileExists(atPath: AIAssistantComposerDraft.file(in: history.directory).path)
        let blank = !hasDraft && history.isBlank
        storedBlank[id] = blank
        storedEmpty[id] = !hasDraft && history.records.isEmpty
        return blank
    }

    private func isEmpty(_ id: Int32) -> Bool {
        if let existing = loadedContents.peek(id) { return existing.isEmpty }
        if let known = storedEmpty[id] { return known }
        return contents(id).isEmpty
    }

    private func forgetStored(_ id: Int32) {
        storedBlank.removeValue(forKey: id)
        storedEmpty.removeValue(forKey: id)
        if probingLaunch { materialized.insert(id) }
    }

    private func probeLaunch(restoreSelection: Bool = true) {
        if restoreSelection {
            launch = AIAssistantLaunchChat(current: store.current, settled: !store.isStorageAvailable)
        }
        guard store.isStorageAvailable else { return }
        var directories: [Int32: URL] = [:]
        var created: [Int32: Int32] = [:]
        var attention: [Int32: ([AIAssistantRecord]) -> Bool] = [:]
        let loopHTML = AIAssistantLoopWidget.html
        let needsAttention: ([AIAssistantRecord]) -> Bool = { AIAssistantChats.needsAttention($0, loopHTML: loopHTML) }
        for conversation in store.conversations where !conversation.isTemporary {
            directories[conversation.id] = store.historyDirectory(conversation.id)
            created[conversation.id] = conversation.created
            if conversation.isDisposable { attention[conversation.id] = needsAttention }
        }
        probingLaunch = true
        AIAssistantHistory.probe(directories, attention: attention, on: AIAssistantChats.probeQueue) { [weak self] results in
            DispatchQueue.main.async { self?.launchProbed(results, created: created) }
        }
    }

    static func needsAttention(_ records: [AIAssistantRecord], loopHTML: String) -> Bool {
        records.contains { record in
            if !record.outgoing, record.turn != nil, record.kind == .text, record.text.isEmpty, record.widget == nil, record.attachment == nil, record.voice == nil, record.speaker == nil, record.draft == nil {
                return true
            }
            guard let widget = record.widget, let data = widget.data else { return false }
            if widget.html == loopHTML { return AIAssistantLoopWidget.card(record).map { !$0.ended } ?? false }
            return AIAssistantActivityWidget.isRunning(data)
        }
    }

    private func launchProbed(_ results: [Int32: AIAssistantHistoryProbe], created: [Int32: Int32]) {
        probingLaunch = false
        for (id, probe) in results where loadedContents.peek(id) == nil && !materialized.contains(id) && store.conversation(id)?.created == created[id] {
            if storedBlank[id] == nil { storedBlank[id] = probe.blank }
            if storedEmpty[id] == nil { storedEmpty[id] = probe.empty }
        }
        materialized.removeAll()
        settleLaunchChat()
        if pruneAfterProbe {
            pruneAfterProbe = false
            if pruneEmptyChats() { changed() }
        }
        for (id, probe) in results where probe.attention && store.conversation(id)?.created == created[id] && loadedContents.peek(id) == nil {
            _ = contents(id)
        }
    }

    func settleLaunchChat() {
        guard !launch.settled else { return }
        let showing = loadedContents.all.contains { $0.viewers > 0 }
        guard launch.settle(current: store.current, showing: showing) else { return }
        selectFreshChat()
        changed()
    }

    func select(_ id: Int32) {
        launch.markSettled()
        store.select(id)
    }

    private func scheduleRelease() {
        guard !releaseScheduled, !loadedContents.heldIds.subtracting([store.current]).isEmpty else { return }
        releaseScheduled = true
        Queue.mainQueue().after(AIAssistantChats.releaseInterval) { [weak self] in
            guard let self else { return }
            self.releaseScheduled = false
            self.releaseIdle(force: false)
            self.scheduleRelease()
        }
    }

    @discardableResult
    func releaseIdle(force: Bool) -> [Int32] {
        loadedContents.release(force: force) { self.keepsLoaded($0, $1) }
    }

    private func keepsLoaded(_ id: Int32, _ value: AIAssistantChatContents) -> Bool {
        id == store.current || store.conversation(id)?.isTemporary == true || !value.canRelease || AIAssistantLiveTranscript.writes(to: value) || loadedShortcuts?.isRunning(in: value) == true || floating?.isShowing(value) == true
    }

    public static func releaseUnused() {
        assert(Thread.isMainThread)
        instances.values.forEach { $0.releaseIdle(force: true) }
    }

    private var list: AssistantChatList<AIAssistantConversation> {
        AssistantChatList(store.conversations, current: store.current, places: { self.places(of: $0) }, isBlank: { self.isBlank($0) }, isEmpty: { self.isEmpty($0) })
    }

    private func places(of id: Int32) -> Set<AssistantPlace> {
        guard let contents = loadedContents.peek(id) else { return [] }
        let belongsToPanel = contents.floatingWindow != nil && contents.floatingWindow !== contents.editorWindow
        return AssistantPlace.places(of: id, viewers: contents.viewers - contents.parkedViewers, isInEditor: contents.isInEditor, isInPanel: floating?.isShowing(contents) == true, belongsToPanel: belongsToPanel)
    }

    @discardableResult
    private func apply(_ edits: [AssistantChatEdit]) -> Int32? {
        var opened: Int32?
        for edit in edits {
            switch edit {
            case let .remove(id):
                removeConversation(id)
            case let .startOver(id):
                if !isEmpty(id) { contents(id).clearHistory() }
                if AIAssistantEmbeddedChat.forget(id, account: context.account.id.int64) { resetTitle(id) }
                opened = id
                if edits.count > 1 { changed() }
            case let .create(project):
                guard store.nextFreeId != nil else { return nil }
                opened = store.create(project: project).id
                changed()
            }
        }
        return opened
    }

    private func removeConversation(_ id: Int32) {
        let conversation = store.conversation(id)
        if let removed = loadedContents.remove(id) {
            if conversation?.isTemporary == true, removed.isAnswering { removed.stopAnswering() }
            removed.removeAllFiles()
        } else if let conversation, !conversation.isMain {
            AIAssistantChats.resetHarness(chatKey: conversation.chatKey(account: context.peerId.toInt64()), agent: conversation.agent, group: conversation.group)
        }
        forgetStored(id)
        store.delete(id)
        if tabPick == id { tabPick = nil }
        floating?.forget(id)
        AIAssistantEmbeddedChat.forget(id, account: context.account.id.int64)
    }

    public func confirm(_ confirmation: LocalAgentConfirmation, mainChat: () -> AIAssistantChatContents? = { nil }, completion: @escaping (LocalAgentPendingConfirmation.Outcome) -> Void) -> Bool {
        let account = context.peerId.toInt64()
        if let chat = confirmation.chatKey, AIAssistantConversation.parse(chatKey: chat)?.account != account {
            completion(.declined)
            return true
        }
        if LocalAgentLateApprovals.shared.take(confirmation, account: account) {
            completion(.approved)
            return true
        }
        var confirmation = confirmation
        confirmation.chatKey = confirmation.chatKey ?? String(account)
        if confirmation.call == nil, confirmation.draft == nil, !confirmation.handsOff, !confirmation.dispatched, let ambient = LocalAgentAmbientCall.shared.current(account: account) {
            confirmation.call = ambient
            confirmation.chatKey = confirmation.chatKey ?? ambient.chatKey
        }
        if confirmation.draft != nil {
            func canPresent(_ contents: AIAssistantChatContents) -> Bool {
                return contents.isViewed && contents.historyAvailable && (confirmation.chatKey == nil || confirmation.chatKey == contents.chatKey)
            }
            let panel = loadedContents.all.first { contents in
                guard floating?.isShowing(contents) == true, let window = contents.floatingWindow, window.isVisible,
                      window.isKeyWindow || window.isExposed, !LoomModals.has(in: window), !window.hasSheet else { return false }
                return canPresent(contents)
            }
            if let visible = panel ?? mainChat().flatMap({ canPresent($0) ? $0 : nil }) {
                visible.confirm(confirmation, completion: completion)
                return true
            }
            if confirmation.handsOff {
                completion(.declined)
                return true
            }
            return false
        }
        if let requester = requester(of: confirmation) {
            requester.confirm(confirmation, completion: completion)
            return true
        }
        let candidates = loadedContents.all
        guard let target = candidates.first(where: { $0.isAnswering && $0.isViewed }) ?? candidates.first(where: { $0.isBusy && $0.isViewed }) ?? candidates.first(where: { $0.isAnswering }) ?? candidates.first(where: { $0.isBusy }) ?? candidates.first(where: { $0.isViewed }) else {
            if confirmation.handsOff {
                completion(.declined)
                return true
            }
            return false
        }
        target.confirm(confirmation, completion: completion)
        return true
    }

    public func designChanged(_ change: LocalAgentLoomChange, title: String, summary: String) {
        assert(Thread.isMainThread)
        let candidates = loadedContents.all
        let requested = change.chatKey.flatMap { chatKey -> AIAssistantChatContents? in
            guard store.isStorageAvailable, let conversation = store.conversation(chatKey: chatKey, account: context.peerId.toInt64()) else {
                return nil
            }
            return contents(conversation.id)
        }
        let target = requested ?? candidates.first(where: { $0.isAnswering && $0.isViewed }) ?? candidates.first(where: { $0.isAnswering }) ?? candidates.first(where: { $0.isViewed })
        target?.designChanged(change, title: title, summary: summary)
    }

    private func requester(of confirmation: LocalAgentConfirmation) -> AIAssistantChatContents? {
        guard let chatKey = confirmation.chatKey, store.isStorageAvailable, let conversation = store.conversation(chatKey: chatKey, account: context.peerId.toInt64()) else {
            return nil
        }
        return contents(conversation.id)
    }

    public var totalUnread: Int { store.totalUnread }

    public func markAllRead() {
        var changed = false
        for conversation in store.conversations where conversation.unread > 0 {
            changed = store.markRead(conversation.id) || changed
        }
        if changed { self.changed() }
    }

    public var unread: Signal<Int, NoError> {
        .single(store.totalUnread) |> then(changes |> map { [weak self] _ in self?.store.totalUnread ?? 0 }) |> distinctUntilChanged
    }

    public var unreadPeers: Set<Int64> {
        Set(store.conversations.filter { $0.unread > 0 && $0.agent == nil }.compactMap(\.peer))
    }

    public var unreadPeersSignal: Signal<Set<Int64>, NoError> {
        .single(unreadPeers) |> then(changes |> map { [weak self] _ in self?.unreadPeers ?? [] }) |> distinctUntilChanged
    }

    public var changes: Signal<Void, NoError> { changesPipe.signal() }

    func busyChanged(_ contents: AIAssistantChatContents) {
        if contents.isBusy, loadedContents.peek(contents.conversationId) === contents {
            _ = loadedContents.value(contents.conversationId)
            scheduleRelease()
        }
        changesPipe.putNext(())
    }

    var usingToolsChanges: Signal<Void, NoError> { usingToolsPipe.signal() }
    func usingToolsChanged() { usingToolsPipe.putNext(()) }
    public var taskChanges: Signal<Void, NoError> { tasksPipe.signal() }
    func routinesChanged() { tasksPipe.putNext(()) }
    public func agentDidPerform(_ action: String, params: [String: Any], conversation: Int32) { shortcuts.observe(action, params: params, conversation: conversation) }
    public func goalProgress(_ params: [String: Any], conversation: Int32) { contents(conversation).goalProgress(params) }

    public func taskProgress(_ params: [String: Any], conversation: Int32) {
        contents(conversation).taskProgress(params)
        if params["progress"] == nil { tasksPipe.putNext(()) }
    }

    func has(_ contents: AIAssistantChatContents) -> Bool { loadedContents.peek(contents.conversationId) === contents }
    func isBusy(_ id: Int32) -> Bool { loadedContents.peek(id)?.isBusy ?? false }
    func isUsingTools(ids: Set<Int32>) -> Bool { ids.contains { loadedContents.peek($0)?.isUsingTools ?? false } }

    public func conversationState(ids: Set<Int32>) -> (busy: Bool, unread: Int) {
        (ids.contains { loadedContents.peek($0)?.isBusy ?? false }, ids.reduce(0) { $0 + (store.conversation($1)?.unread ?? 0) })
    }

    func changed(leaving place: AssistantPlace? = nil) {
        apply(list.leftTemporary(in: place))
        changesPipe.putNext(())
        publishAgents()
        publishGroups()
        scheduleRelease()
    }

    private func publishGroups() {
        let account = context.peerId.toInt64()
        LocalAgentActionService.shared.setConversationGroups(store.conversationGroups(account: account, groups: groups), account: account)
    }

    private func publishAgents() {
        let account = context.peerId.toInt64()
        LocalAgentActionService.shared.setConversationAgents(AIAssistantChats.conversationAgents(store, account: account), account: account)
    }

    static func conversationAgents(_ store: AIAssistantConversations, account: Int64) -> [String: Int] {
        var agents: [String: Int] = [:]
        for conversation in store.conversations {
            if let agent = conversation.agent {
                agents[conversation.chatKey(account: account)] = agent
            }
        }
        return agents
    }

    private static var backgroundAccounts: [Int64: String] = [:]
    private static var knownGroups: [LocalAgentGroup]?
    private static let knownGroupsDisposable = MetaDisposable()

    public static func attachBackground(account: Int64, basePath: String) {
        assert(Thread.isMainThread)
        backgroundAccounts[account] = basePath
        publishBackground(account)
        if knownGroups == nil {
            knownGroupsDisposable.set((AIAssistantService.shared.perform { $0.groups() } |> deliverOnMainQueue).start(next: { groups in
                if knownGroups == nil {
                    knownGroups = groups
                    backgroundAccounts.keys.forEach(publishBackground)
                }
            }))
        }
    }

    public static func detachBackground(account: Int64) {
        assert(Thread.isMainThread)
        backgroundAccounts.removeValue(forKey: account)
    }

    private static func publishBackground(_ account: Int64) {
        guard let basePath = backgroundAccounts[account], !instances.values.contains(where: { $0.context.peerId.toInt64() == account }) else {
            return
        }
        let store = AIAssistantConversations(directory: directory(basePath))
        LocalAgentActionService.shared.setConversationAgents(conversationAgents(store, account: account), account: account)
        LocalAgentActionService.shared.setConversationGroups(store.conversationGroups(account: account, groups: knownGroups), account: account)
    }

    public func open(_ id: Int32, animated: Bool = true) {
        select(id)
        changed(leaving: .window)
        show(contents(id), animated: animated)
    }

    private func show(_ contents: AIAssistantChatContents, animated: Bool = true) {
        pickForTab(contents.conversationId)
        AIAssistantChats.open?(context, contents, animated, nil)
    }

    private func pickForTab(_ id: Int32) {
        if tabShown {
            tabPick = id
        }
    }

    @discardableResult
    func pruneEmptyChats() -> Bool {
        if probingLaunch {
            pruneAfterProbe = true
            return false
        }
        let spare = list.spare()
        apply(spare)
        return !spare.isEmpty
    }

    public func newChat(project: String? = nil) {
        guard checkStorage() else { return }
        let fresh = freshChat(project: project, in: .window)
        if fresh == nil { storeFull() }
        open(fresh ?? store.current)
    }

    public func newTemporaryChat() {
        guard checkStorage() else { return }
        guard let id = makeTemporaryChat(in: .window) else {
            storeFull()
            return
        }
        open(id)
    }

    func makeTemporaryChat(in place: AssistantPlace) -> Int32? {
        apply(list.leftTemporary(in: place, replacesCurrent: true))
        return store.createTemporary()?.id
    }

    func leaveTemporaryChat(_ id: Int32) {
        guard store.conversation(id)?.isTemporary == true, places(of: id).isEmpty else { return }
        if store.current == id { selectFreshChat() }
        changed()
    }

    private func selectFreshChat() {
        store.select(freshChat(project: nil, in: nil) ?? fallbackChat)
    }

    var fallbackChat: Int32 { store.isStorageAvailable ? AIAssistantConversation.mainId : store.current }

    func freshChat(project: String?, in place: AssistantPlace?, shared: Bool = true) -> Int32? {
        launch.markSettled()
        guard store.isStorageAvailable else { return nil }
        return apply(list.fresh(project: project, in: place, shared: shared))
    }

    var floating: (isShowing: (AIAssistantChatContents) -> Bool, show: (Int32?) -> Void, forget: (Int32) -> Void, toggle: () -> Void, menu: () -> (data: Value, peers: [Int64], pick: (Value) -> Void)?, isAuto: () -> Bool)?

    private func headerOffersNewChat(_ contents: AIAssistantChatContents) -> Bool {
        if contents.embeddedNewChat != nil { return false }
        if contents.floatingWindow != nil || floating?.isShowing(contents) == true, floating?.menu != nil { return true }
        return contents.switchHint == nil
    }

    func headerMenuItems(for contents: AIAssistantChatContents) -> [ContextMenuItem] {
        let conversation = store.conversation(contents.conversationId)
        let facts: [String: Value] = ["embedded": .bool(contents.isInEditor), "newChatButton": .bool(headerOffersNewChat(contents)),
                                      "recoverable": .bool(contents.hasRecoverableRequest), "clearable": .bool(!contents.isEmpty || contents.holdsCopyKeptAside),
                                      "ordinary": .bool(conversation.map { $0.isMain || $0.isDisposable } ?? true), "temporary": .bool(conversation?.isTemporary == true),
                                      "chips": .bool(shortcuts.hasChips(contents)), "chipsHidden": .bool(shortcuts.chipsHidden)]
        return LoomMenuHost.items("ai.chat.menu", bundle: .module, data: .record(LoomRecord(facts))) { [weak self, weak contents] id in
            guard let self, let contents else { return }
            switch id.asString {
            case "new": newChat(from: contents, project: conversation?.project)
            case "temporary": newTemporaryChat(from: contents)
            case "chips": shortcuts.chipsHidden.toggle()
            case "shortcut":
                shortcuts.chipsHidden = false
                shortcuts.edit(nil, window: contents.floatingWindow)
            case "library": shortcuts.openLibrary(contents: contents)
            case "recover": contents.recoverSavedRequest()
            case "clear": clearChat(contents)
            default: break
            }
        }
    }

    private func newChat(from contents: AIAssistantChatContents, project: String?) {
        if contents.isInEditor, let newChat = contents.embeddedNewChat { return newChat() }
        guard let floating, floating.isShowing(contents) else { return newChat(project: project) }
        guard let id = freshChat(project: project, in: .panel) else { return storeFull() }
        select(id)
        changed()
        floating.show(id)
    }

    func leaveEditor(in window: AssistantWindow) {
        for contents in loadedContents.all where contents.editorWindow === window {
            contents.editorWindow = nil
            if contents.floatingWindow === window { contents.floatingWindow = nil }
        }
    }

    private func newTemporaryChat(from contents: AIAssistantChatContents) {
        guard let floating, floating.isShowing(contents) else { return newTemporaryChat() }
        guard let id = makeTemporaryChat(in: .panel) else { return storeFull() }
        changed()
        floating.show(id)
    }

    private func clearChat(_ contents: AIAssistantChatContents) {
        guard let window = contents.window() else { return contents.clearHistory() }
        LoomAppUI.ask(L.aiAssistant.chatsClearChatConfirmation, title: L.aiAssistant.chatsClearChat, ok: L.aiAssistant.chatsClear, for: window) { [weak contents] answer in
            if answer.ok { contents?.clearHistory() }
        }
    }

    private var agentPeers: [Int: EngineRawPeer] = [:]
    private var agentPeersReload = AssistantReload()
    private let agentPeersDisposable = MetaDisposable()

    func agentPeer(_ id: Int) -> EngineRawPeer? {
        return agentPeers[id]
    }

    func agentPeersLoaded(_ peers: [Int: EngineRawPeer]) {
        let previous = agentPeers
        agentPeers = peers
        let changedAgents = Set(peers.compactMap { id, peer in previous[id].map({ !$0.isEqual(peer) }) ?? true ? id : nil })
        for id in changedAgents {
            agentPeerChanged(id)
        }
        groupAgentsChanged(changedAgents)
        if !changedAgents.isEmpty {
            changesPipe.putNext(())
        }
        if !changedAgents.isEmpty, hooks.contains(where: { $0.agent.map(changedAgents.contains) ?? false }) {
            for value in loadedContents.all {
                value.chatAgentsChanged()
            }
        }
    }

    private func groupAgentsChanged(_ agents: Set<Int>) {
        guard !agents.isEmpty else {
            return
        }
        for conversation in store.conversations where conversation.group != nil {
            guard let value = loadedContents.peek(conversation.id) else {
                continue
            }
            if let members = group(for: conversation)?.members, !members.contains(where: agents.contains) {
                continue
            }
            value.groupChanged()
        }
    }

    func loadAgentPeers() {
        guard agentPeersReload.start() else { return }
        let engine = context.engine
        agentPeersDisposable.set((AIAssistantService.shared.perform { $0.agents() } |> map { engine.agentPeers($0) } |> deliverOnMainQueue).start(next: { [weak self] peers in
            self?.agentPeersLoaded(peers)
            self?.agentPeersLoadEnded()
        }, error: { [weak self] _ in
            self?.agentPeersLoadEnded()
        }))
    }

    private func agentPeersLoadEnded() {
        if agentPeersReload.ended() { loadAgentPeers() }
    }

    private func setAgentPeer(_ agent: LocalAgentCustomAgent) {
        agentPeersReload.changed()
        let peer = AIAgentPeers.agentPeer(agent, engine: context.engine)
        if agentPeers[agent.id].map({ !$0.isEqual(peer) }) ?? true {
            agentPeers[agent.id] = peer
            agentPeerChanged(agent.id)
            groupAgentsChanged([agent.id])
            changesPipe.putNext(())
        }
    }

    private func agentPeerChanged(_ id: Int) {
        if let existing = store.conversation(agent: id) {
            loadedContents.peek(existing.id)?.agentPeerChanged()
            if existing.chatList == true {
                changesPipe.putNext(())
            }
        }
    }

    @discardableResult
    func checkStorage() -> Bool {
        guard store.isStorageAvailable else {
            LoomAppUI.info(AIAssistantChats.storageUnavailableText, for: context.window)
            return false
        }
        return true
    }

    func storeFull() {
        guard checkStorage() else { return }
        LoomAppUI.info(AIAssistantChats.storeFullText, for: context.window)
    }

    public func openAgent(_ agent: LocalAgentCustomAgent) {
        agentChanged(agent)
        Logger.shared.log("AIAssistant", "open agent \(agent.id): conversation \(store.conversation(agent: agent.id).map { String($0.id) } ?? "new"), hook \(AIAssistantChats.open != nil)")
        if let existing = store.conversation(agent: agent.id) {
            open(existing.id)
            return
        }
        guard store.nextFreeId != nil else {
            storeFull()
            return
        }
        open(store.create(title: agent.name, agent: agent.id).id)
    }

    public func openAgent(_ agent: LocalAgentCustomAgent, draft: String) {
        agentChanged(agent)
        guard let target = agentContents(id: agent.id, name: agent.name) else {
            return
        }
        select(target.conversationId)
        changed(leaving: .window)
        if let present = AIAssistantChats.open {
            pickForTab(target.conversationId)
            present(context, target, true, draft)
        } else {
            show(target)
        }
    }

    private let profileDisposable = MetaDisposable()

    private func fetchProfile<T>(for window: PlatformWindow?, _ work: @escaping (LocalAgentClient) -> Result<T, LocalAgentError>, next: @escaping (AIAssistantChats, T, PlatformWindow) -> Void) {
        let target = window ?? bestWindow(context, nil)
        profileDisposable.set((AIAssistantService.shared.perform(work) |> deliverOnMainQueue).start(next: { [weak self] value in
            guard let self else { return }
            next(self, value, target)
        }, error: { error in
            LoomAppUI.info(AIAssistantChatContents.describe(error), plain: true, for: target)
        }))
    }

    public func openProfile(agent: LocalAgentCustomAgent, for window: PlatformWindow? = nil) {
        AIProfileNavigation.present("ai.agent.profile", context: context, native: ["agent": agent], in: window ?? bestWindow(context, nil))
    }

    public func openProfile(agentId: Int, for window: PlatformWindow? = nil) {
        fetchProfile(for: window, { $0.agents() }) { chats, agents, target in
            if let agent = agents.first(where: { $0.id == agentId }) { chats.openProfile(agent: agent, for: target) }
        }
    }

    @discardableResult
    public func openProfile(peerId: EnginePeer.Id, for window: PlatformWindow? = nil) -> Bool {
        guard let agentId = AIAgentPeers.agentId(peerId) else { return false }
        openProfile(agentId: agentId, for: window)
        return true
    }

    func pushProfile(conversation id: Int32, onto host: LoomNavigationHost) {
        guard let conversation = store.conversation(id) else { return }
        let navigation = AIProfileNavigation(host: host)
        if let agentId = conversation.agent {
            profileDisposable.set((AIAssistantService.shared.perform { $0.agents() } |> deliverOnMainQueue).start(next: { [weak self] agents in
                guard let self, let agent = agents.first(where: { $0.id == agentId }) else { return }
                navigation.open("ai.agent.profile", context: self.context, native: ["agent": agent])
            }))
        } else if conversation.group != nil, let group = group(for: conversation) {
            navigation.open("ai.group.profile", context: context, state: ["id": .int(group.id)], native: ["group": group])
        } else {
            loadHooks()
            navigation.open("ai.chat.profile", context: context, state: ["id": .int(Int(conversation.id))])
        }
    }

    public func openProfile(conversation id: Int32, for window: PlatformWindow? = nil) {
        guard let conversation = store.conversation(id) else { return }
        if let agent = conversation.agent {
            openProfile(agentId: agent, for: window)
        } else if let group = conversation.group {
            openGroupProfile(groupId: group, conversation: conversation.id, for: window)
        } else {
            loadHooks()
            AIProfileNavigation.present("ai.chat.profile", context: context, state: ["id": .int(Int(conversation.id))], in: window ?? bestWindow(context, nil))
        }
    }

    public func openGroupProfile(_ group: LocalAgentGroup, for window: PlatformWindow? = nil) {
        AIProfileNavigation.present("ai.group.profile", context: context, state: ["id": .int(group.id)], native: ["group": group], in: window ?? bestWindow(context, nil))
    }

    public func openGroupProfile(groupId: Int, conversation: Int32? = nil, for window: PlatformWindow? = nil) {
        fetchProfile(for: window, { $0.groups() }) { chats, groups, target in
            chats.groupsLoaded(groups)
            if let group = groups.first(where: { $0.id == groupId }) {
                chats.openGroupProfile(group, for: target)
            } else if let id = conversation, let unbound = chats.store.conversation(id), unbound.group == nil {
                AIProfileNavigation.present("ai.chat.profile", context: chats.context, state: ["id": .int(Int(unbound.id))], in: target)
            }
        }
    }

    public func agentContents(id: Int, name: String) -> AIAssistantChatContents? {
        if let existing = store.conversation(agent: id) { return contents(existing.id) }
        guard store.nextFreeId != nil else {
            storeFull()
            return nil
        }
        let conversation = store.createUnselected(title: name, agent: id)
        changed()
        return contents(conversation?.id ?? AIAssistantConversation.mainId)
    }

    public func agentChanged(_ agent: LocalAgentCustomAgent) {
        setAgentPeer(agent)
        if let existing = store.conversation(agent: agent.id), existing.title != agent.name {
            rename(existing.id, title: agent.name)
        }
    }

    public func agentRemoved(_ id: Int, removedGroups: [Int] = []) {
        agentPeers[id] = nil
        AIAssistantCallListener.agentRemoved(id)
        if let existing = store.conversation(agent: id) { delete(existing.id) }
        apply(groupList.removed(removedGroups, chats: store.conversations))
        loadGroups()
    }

    func resetTitle(_ id: Int32) {
        guard let conversation = store.conversation(id), !conversation.isMain, !conversation.isTemporary, conversation.agent == nil, conversation.peer == nil, conversation.group == nil, conversation.title != AIAssistantConversations.defaultTitle else { return }
        rename(id, title: AIAssistantConversations.defaultTitle)
    }

    public func rename(_ id: Int32, title: String) {
        store.update(id) { $0.title = title }
        loadedContents.peek(id)?.titleChanged()
        changed()
    }

    public func setPinned(_ id: Int32, _ pinned: Bool) {
        store.update(id) { $0.pinned = pinned }
        changed()
    }

    public func move(_ id: Int32, toProject project: String?) {
        store.update(id) { $0.project = project }
        changed()
        loadedContents.peek(id)?.titleChanged()
    }

    @discardableResult
    public func addProject(_ name: String) -> String? {
        let added = store.addProject(name)
        changed()
        return added
    }

    public func removeProject(_ name: String) {
        store.removeProject(name)
        changed()
        loadedContents.all.forEach { $0.titleChanged() }
    }

    public func delete(_ id: Int32) {
        let emptied = list.emptied(byRemoving: id)
        let newEditorChat = loadedContents.peek(id)?.embeddedNewChat
        removeConversation(id)
        changed()
        if emptied.contains(.window) { AIAssistantChats.open?(context, current, true, nil) }
        if emptied.contains(.panel) { floating?.show(nil) }
        if emptied.contains(.editor(id)) { newEditorChat?() }
    }

    static func resetHarness(chatKey: String, agent: Int?, group: Int?) {
        _ = AIAssistantService.shared.perform { client -> Result<Void, LocalAgentError> in
            if let group { _ = client.resetGroup(chatKey: chatKey, group: group) }
            return client.reset(chatKey: chatKey, agent: agent)
        }.start()
    }

    private(set) var hooks: [LocalAgentHook] = []
    private let hooksDisposable = MetaDisposable()
    private let hookActions = DisposableSet()

    func loadHooks() {
        hooksDisposable.set((AIAssistantService.shared.perform { $0.hooks() } |> deliverOnMainQueue).start(next: { [weak self] in self?.hooksLoaded($0) }))
    }

    func hooksLoaded(_ loaded: [LocalAgentHook]) {
        guard loaded != hooks else { return }
        hooks = loaded
        if loaded.contains(where: { $0.agent.map { agentPeers[$0] == nil } ?? false }) { loadAgentPeers() }
        loadedContents.all.forEach { $0.chatAgentsChanged() }
        changesPipe.putNext(())
    }

    func chatAgents(_ chat: Int64) -> [Int] { AIAssistantChatAgents.agents(in: chat, hooks: hooks) }
    func chatAgentPeers(_ chat: Int64) -> [EngineRawPeer] { chatAgents(chat).compactMap { agentPeers[$0] } }
    func chatAgentNames(_ chat: Int64) -> [AIAssistantChatAgents.Named] { chatAgents(chat).compactMap { id in agentName(id).map { AIAssistantChatAgents.Named(id: id, name: $0) } } }
    func chatAgentHooks(_ agent: Int, in chat: Int64) -> [LocalAgentHook] { AIAssistantChatAgents.hooks(of: agent, in: chat, hooks: hooks) }

    func addAgent(_ agent: Int, toChat chat: Int64, conversation: Int32, completion: @escaping (String?) -> Void) {
        let account = context.peerId.toInt64()
        let reportTo = store.conversation(conversation)?.chatKey(account: account) ?? String(account)
        changeChatAgentHooks(completion) { $0.addAgentToChat(agent: agent, chat: chat, reportTo: reportTo) }
    }

    func removeAgent(_ agent: Int, fromChat chat: Int64, completion: @escaping (String?) -> Void) {
        let changes = AIAssistantChatAgents.removal(of: agent, from: chat, hooks: hooks)
        guard !changes.isEmpty else {
            completion(nil)
            return
        }
        changeChatAgentHooks(completion) { client -> Result<Void, LocalAgentError> in
            for change in changes {
                let result: Result<Void, LocalAgentError>
                switch change {
                case let .update(hook, chats): result = client.updateHook(id: hook, chats: .some(chats)).map { _ in () }
                case let .remove(hook): result = client.removeHook(id: hook)
                }
                if case let .failure(error) = result { return .failure(error) }
            }
            return .success(())
        }
    }

    private func changeChatAgentHooks<T>(_ completion: @escaping (String?) -> Void, _ change: @escaping (LocalAgentClient) -> Result<T, LocalAgentError>) {
        let finished: (LocalAgentError?) -> Void = { [weak self] error in
            self?.loadHooks()
            completion(error.map(AIAssistantChatContents.describe))
        }
        hookActions.add((AIAssistantService.shared.perform(change) |> deliverOnMainQueue).start(next: { _ in finished(nil) }, error: finished))
    }

    private var groupList: AssistantGroupList<LocalAgentGroup> {
        didSet {
            guard oldValue.removals != groupList.removals else { return }
            UserDefaults.settings.set(groupList.removals.isEmpty ? nil : groupList.removals.sorted(), forKey: AIAssistantChats.groupRemovalsKey(context))
        }
    }
    public var groups: [LocalAgentGroup]? { groupList.groups }
    private let groupsDisposable = MetaDisposable()
    private let groupActions = DisposableSet()
    private var groupPeers: [Int32: (key: String, peer: EngineRawPeer)] = [:]

    private let connectionDisposable = MetaDisposable()
    private let hooksVersionDisposable = MetaDisposable()

    public func loadGroups() {
        groupsDisposable.set((AIAssistantService.shared.perform { $0.groups() } |> deliverOnMainQueue).start(next: { [weak self] groups in
            self?.groupsLoaded(groups)
        }, error: { [weak self] _ in
            self?.retryGroups()
        }))
    }

    private func retryGroups() {
        guard let pause = groupList.failed() else { return }
        Queue.mainQueue().after(pause) { [weak self] in
            self?.groupList.retries()
            self?.loadGroups()
        }
    }

    private static func groupRemovalsKey(_ context: any AccountContextProtocol) -> String { "ai_assistant_pending_group_removals_\(context.peerId.toInt64())" }

    func groupsLoaded(_ loaded: [LocalAgentGroup]) {
        updateGroups { $0.loaded(loaded, chats: store.conversations) }
    }

    func groupSaved(_ group: LocalAgentGroup) {
        updateGroups { $0.saved(group) }
        loadGroups()
    }

    private func updateGroups(_ update: (inout AssistantGroupList<LocalAgentGroup>) -> [AssistantGroupEdit]) {
        let before = store.conversations
        let previous = groups
        let edits = update(&groupList)
        if groupList.isWhole { AIAssistantChats.knownGroups = groups }
        apply(edits)
        guard previous != groups || before != store.conversations else { return }
        if groupList.isWhole { AIAssistantChats.backgroundAccounts.keys.forEach(AIAssistantChats.publishBackground) }
        changed()
        for conversation in store.conversations where conversation.group != nil {
            loadedContents.peek(conversation.id)?.titleChanged()
            loadedContents.peek(conversation.id)?.groupChanged()
        }
    }

    private func apply(_ edits: [AssistantGroupEdit]) {
        var hasLeft = false
        for edit in edits {
            switch edit {
            case let .removeAgain(id):
                removeGroupAgain(id)
            case let .join(id):
                guard let group = groups?.first(where: { $0.id == id }) else { continue }
                _ = store.groupConversation(group: id, created: group.created, title: group.name)
            case let .leave(id):
                guard let conversation = store.conversation(id) else { continue }
                store.update(id) { ($0.group, $0.groupCreated) = (nil, nil) }
                AIAssistantChats.resetHarness(chatKey: conversation.chatKey(account: context.peerId.toInt64()), agent: nil, group: conversation.group)
                loadedContents.peek(id)?.titleChanged()
                hasLeft = true
            }
        }
        if hasLeft { changed() }
    }

    private func removeGroupAgain(_ id: Int) {
        groupActions.add((AIAssistantService.shared.perform { $0.removeGroup(id: id) } |> deliverOnMainQueue).start(error: { [weak self] error in
            if case let .agent(message) = error, message == AIAssistantChats.missingGroupError(id) { self?.groupList.removalEnded(id) }
        }, completed: { [weak self] in self?.groupList.removalEnded(id) }))
    }

    static func missingGroupError(_ id: Int) -> String { "no group #\(id)" }

    public func group(for conversation: AIAssistantConversation) -> LocalAgentGroup? {
        conversation.group.flatMap { id in groups?.first { $0.id == id && AIAssistantConversation.stamp($0.created) == conversation.groupCreated } }
    }

    func groupPeer(_ conversation: AIAssistantConversation) -> EngineRawPeer? {
        guard let id = conversation.group else { return nil }
        let group = self.group(for: conversation)
        let avatar = group?.avatar ?? LocalAgentAvatar.default(for: id, group: true)
        let key = "\(id)|\(conversation.title)|\(avatar.emoji)|\(avatar.palette)|\(avatar.shape)|\(conversation.groupCreated ?? 0)"
        if let cached = groupPeers[conversation.id], cached.key == key { return cached.peer }
        let peer = AIAgentPeers.groupPeer(id: conversation.id, title: conversation.title, avatar: avatar, created: group?.created ?? conversation.groupCreated.map { Date(timeIntervalSince1970: TimeInterval($0)) }, engine: context.engine)
        groupPeers[conversation.id] = (key, peer)
        return peer
    }

    func agentName(_ id: Int) -> String? { agentPeers[id]?.displayTitle }

    public func createGroup(name: String, members: [Int], completion: @escaping (Value?) -> Void) {
        guard store.nextFreeId != nil else {
            completion(.string(AIAssistantChats.storeFullText))
            return
        }
        groupActions.add((AIAssistantService.shared.perform { $0.saveGroup(name: name, members: members) } |> deliverOnMainQueue).start(next: { [weak self] group in
            guard let self else { return }
            self.groupSaved(group)
            guard let conversation = self.store.groupConversation(group: group.id, created: group.created, title: group.name) else {
                completion(.string(AIAssistantChats.storeFullText))
                return
            }
            self.changed()
            completion(nil)
            self.open(conversation.id)
        }, error: { error in
            completion(error.loomValue)
        }))
    }

    public func renameGroup(_ id: Int32, name: String) {
        guard let group = store.conversation(id)?.group else { return }
        groupActions.add((AIAssistantService.shared.perform { $0.saveGroup(id: group, name: name) } |> deliverOnMainQueue).start(next: { [weak self] saved in
            self?.groupSaved(saved)
        }, error: { [weak self] error in
            if let self { LoomAppUI.info(AIAssistantChatContents.describe(error), plain: true, for: self.context.window) }
        }))
    }

    public func deleteGroup(_ id: Int32, completion: @escaping (Bool) -> Void = { _ in }) {
        guard let conversation = store.conversation(id), let group = conversation.group else {
            completion(false)
            return
        }
        let finish: () -> Void = { [weak self] in
            guard let self else { return }
            if let chat = self.list.same(as: conversation) { self.delete(chat.id) }
            self.apply(self.groupList.removed([group], chats: self.store.conversations))
            self.loadGroups()
            completion(true)
        }
        if groupList.isGone(group) {
            finish()
            return
        }
        let chat = conversation.chatKey(account: context.peerId.toInt64())
        groupActions.add((AIAssistantService.shared.perform { client -> Result<Void, LocalAgentError> in
            _ = client.cancelGroup(chatKey: chat, group: group)
            _ = client.resetGroup(chatKey: chat, group: group)
            switch client.removeGroup(id: group) {
            case .success: return .success(())
            case let .failure(.agent(message)) where message == AIAssistantChats.missingGroupError(group): return .success(())
            case let .failure(error): return .failure(error)
            }
        } |> deliverOnMainQueue).start(error: { [weak self] error in
            guard let self else { return }
            switch error {
            case .unavailable, .transport:
                self.groupList.removalWaits(group)
                finish()
            default:
                LoomAppUI.info(AIAssistantChatContents.describe(error), plain: true, for: self.context.window)
                completion(false)
            }
        }, completed: finish))
    }

    func touched(_ id: Int32, text: String) {
        if store.conversation(id)?.isTemporary == true {
            changed()
            return
        }
        let before = store.conversation(id)?.title
        store.touch(id, firstMessage: text)
        if let provisional = store.conversation(id)?.title, provisional != before {
            loadedContents.peek(id)?.titleChanged()
            if before == AIAssistantConversations.defaultTitle { generateTitle(id, text: text, provisional: provisional) }
        }
        changed()
    }

    private func generateTitle(_ id: Int32, text: String, provisional: String) {
        titleDisposable.add((AIAssistantService.shared.perform { $0.chatTitle(text: text) } |> deliverOnMainQueue).start(next: { [weak self] title in
            guard let self, self.store.conversation(id)?.title == provisional, title != provisional else { return }
            self.rename(id, title: title)
        }))
    }

    static func agentConversation(_ message: AIAssistantAgentMessage, in store: AIAssistantConversations) -> AIAssistantConversation? {
        store.conversation(agent: message.agent) ?? store.createUnselected(title: message.agentName ?? L.aiAssistant.chatsAgent, agent: message.agent)
    }

    public func receive(_ message: AIAssistantAgentMessage) {
        assert(Thread.isMainThread)
        let known = store.conversation(agent: message.agent) != nil
        guard let target = AIAssistantChats.agentConversation(message, in: store) else { return }
        if !known { loadAgentPeers() }
        contents(target.id).receive(message)
        store.touch(target.id)
        changed()
    }

    public func receive(_ text: String, widget: AIAssistantRecord.Widget?, file: AIAssistantRecord.IncomingFile? = nil, conversation: Int32) {
        let target = contents(conversation)
        target.receive(text, widget: widget, file: file)
        store.touch(target.conversationId)
        changed()
    }

    func inputChips() -> Signal<[ChatCustomInputChip], NoError> { AIAssistantModelPicker.shared.chips(context: context) }
    func openSettings() { AIAssistantLoomScreens.openSettings(context) }

    func headerActions(for contents: AIAssistantChatContents) -> [ChatCustomHeaderAction] {
        if contents.embeddedNewChat != nil { return [] }
        if contents.floatingWindow != nil || floating?.isShowing(contents) == true, let floating {
            let context = self.context
            return [ChatCustomHeaderAction(icon: { [isAuto = floating.isAuto] in AIAssistantChats.chatsIcon(auto: isAuto()) }, accessibilityLabel: L.aiAssistant.chatsRecentChats, showsInPlainLayout: true, handler: { [menu = floating.menu] button, _ in
                guard let switcher = menu(), let event = Platform.current.input.nativeEvent else { return }
                var options = LoomMenuHost.Options()
                options.images = AIChatAvatars(account: context.account, peers: switcher.peers, fallback: (context as? LoomUIContextProviding)?.loomImages)
                let show = { [weak button] in
                    guard let button else { return }
                    LoomMenuHost.show("ai.chats.menu", bundle: .module, data: switcher.data, event: event, for: button, account: context, options: options) { _, args in
                        switcher.pick(args.first ?? .null)
                    }
                }
                if button.hostWindow?.isKeyWindow == true {
                    show()
                } else {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { show() }
                }
            })]
        }
        if let alternate = contents.switchHint {
            return [ChatCustomHeaderAction(icon: { AIAssistantChats.symbol(contents.companion == nil ? "bubble.left.and.text.bubble.right" : "sparkles") }, accessibilityLabel: L.aiAssistant.chatsSwitchTo(alternate), showsInPlainLayout: true, handler: { [weak self] _, _ in
                self?.floating?.toggle()
            })]
        }
        return [
            ChatCustomHeaderAction(icon: { AIAssistantChats.symbol("square.and.pencil") }, accessibilityLabel: L.voiceOver.aiAssistantStartNewChat, handler: { [weak self] _, _ in
                self?.newChat(project: self?.store.conversation(contents.conversationId)?.project)
            }),
        ]
    }

    static func chatsIcon(auto: Bool) -> LoomPixelImage? {
        guard let base = AIAssistantChats.symbol("bubble.left.and.bubble.right") else { return nil }
        guard auto else { return base }
        let scale = Platform.current.screens.main?.backingScaleFactor ?? 2
        let palette = theme.colors
        let colors = LoomTheme(colors: ["accent": palette.accent.cgColor, "accentText": palette.underSelectedColor.cgColor], isDark: palette.isDark)
        let state: [String: Value] = ["kind": .string("chats"), "auto": .bool(true),
                                      "symbolWidth": .double(Double(base.width) / Double(scale)), "symbolHeight": .double(Double(base.height) / Double(scale))]
        return AIAgentAvatarArtwork.render(state, images: ["source": base], theme: colors, scale: scale)
    }

    static func symbol(_ name: String, color: PlatformColor = theme.colors.text, size: CGFloat = 17) -> LoomPixelImage? {
        guard #available(macOS 11.0, *), let base = LoomImage(symbol: name, size: size, weight: .regular) else { return nil }
        return base.precomposed(color.cgColor)
    }
}

final class AIAssistantSidebarSymbols {
    static let shared = AIAssistantSidebarSymbols()
    private let cache = MemoryCache<String, LoomPixelImage>(maximumCount: 160)

    func record(name: String, size: CGFloat, maxWidth: CGFloat, color: String) -> Value {
        let key = "sidebar:symbol:\(size):\(maxWidth):\(color):\(name)"
        let dimensions = image(key)?.backingSize ?? .zero
        return .record(["image": .string(key), "w": .double(dimensions.width), "h": .double(dimensions.height)])
    }

    func imageSource(fallback: LoomImageSource?) -> LoomImageSource {
        LoomChainedImageSource(.prefix("sidebar:symbol:"), fallback: fallback, forwardsInlineMedia: false) { name, _, _, _, update in
            update(self.image(name), false)
            return nil
        }
    }

    private func image(_ key: String) -> LoomPixelImage? {
        let parts = key.split(separator: ":", maxSplits: 5)
        guard parts.count == 6, let pointSize = Double(parts[2]), let maxWidth = Double(parts[3]) else { return nil }
        let palette = theme.colors
        let color: PlatformColor
        switch parts[4] {
        case "accent": color = palette.accent
        case "text": color = palette.text
        default: color = palette.grayIcon
        }
        let coloredKey = key + color.loomSRGBHex
        if let image = cache.value(forKey: coloredKey) { return image }
        let name = String(parts[5])
        guard var image = AIAssistantChats.symbol(name, color: color, size: pointSize) else { return nil }
        let width = image.backingSize.width
        if maxWidth > 0, width > maxWidth {
            image = AIAssistantChats.symbol(name, color: color, size: floor(pointSize * maxWidth / width)) ?? image
        }
        cache.insert(image, forKey: coloredKey)
        return image
    }
}
