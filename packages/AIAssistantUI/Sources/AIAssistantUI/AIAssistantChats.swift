import Cocoa
import LoomAppKit
import Postbox
import TelegramCore
import SwiftSignalKit
import ChatModeTypes
import TelegramContext
import TelegramTheme
import LocalAgent
import InputDataUI
import TelegramUtils
import LoomCore
import LoomUI

public final class AIAssistantChats {
    private static var instances: [AccountRecordId: AIAssistantChats] = [:]

    public static var open: ((any AccountContextProtocol, AIAssistantChatContents, Bool) -> Void)?
    public static var openWithDraft: ((any AccountContextProtocol, AIAssistantChatContents, String) -> Void)?
    public static var editImage: ((any AccountContextProtocol, URL, @escaping (URL) -> Void) -> Void)?
    public static var updateSidebar: ((any AccountContextProtocol, Bool) -> Void)?
    public static var openSettings: ((any AccountContextProtocol, String?) -> Void)?
    public static var openLockdownSettings: ((any AccountContextProtocol) -> Void)?
    public static var notify: ((any AccountContextProtocol, Int32, String, String) -> Void)?
    public static var markdownPage: ((any AccountContextProtocol, String, URL) -> Signal<InstantPage?, NoError>)?
    public static var installProject: ((any AccountContextProtocol, [String: String]) -> Void)?
    static let storeFullText = L.aiAssistant.chatsChatLimitReached
    static let storageUnavailableText = L.aiAssistant.chatsHistoryUnavailable
    static let newTemporaryChatTitle = L.aiAssistant.chatsNewTemporaryChat
    static let groupsFeature = "groups"

    static var groupsSupported: Bool {
        AIAssistantService.shared.currentConnection.status?.features.contains(groupsFeature) == true
    }

    public static func activateNotification(account: Int64, conversation: Int32) -> Bool {
        guard let chats = existing(AccountRecordId(rawValue: account)) else { return false }
        chats.launch.markSettled()
        chats.show(chats.contents(conversation))
        return true
    }

    private static var removalObserver: NSObjectProtocol?

    static func forgetRemovedAccounts(_ accounts: Set<Int64>?) {
        assert(Thread.isMainThread)
        for (id, chats) in instances where accounts.map({ $0.contains(chats.context.peerId.toInt64()) }) ?? true {
            instances.removeValue(forKey: id)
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

    static func existing(_ account: AccountRecordId) -> AIAssistantChats? { instances[account] }

    public static func taskProgress(_ params: [String: Any], account: AccountRecordId, conversation: Int32) {
        assert(Thread.isMainThread)
        existing(account)?.taskProgress(params, conversation: conversation)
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
        AIAssistantMediaCache.removeLeftoverCopies(directory: AIAssistantChats.directory(context.account.basePath), mediaBox: context.account.postbox.mediaBox)
        storageObserver = NotificationCenter.default.addObserver(forName: LocalAgentPasscodeGate.didChange, object: nil, queue: .main) { [weak self] _ in
            guard let self, !LocalAgentPasscodeGate.shared.isLocked, self.store.reloadIfUnavailable() else { return }
            self.probeLaunch(restoreSelection: false)
            self.changesPipe.putNext(())
        }
        probeLaunch()
        publishAgents()
        publishGroups()
        loadGroups()
        loadHooks()
        connectionDisposable.set((AIAssistantService.shared.connection |> map { $0.isOnline } |> distinctUntilChanged |> filter { $0 } |> deliverOnMainQueue).start(next: { [weak self] _ in
            self?.loadGroups()
            self?.loadHooks()
        }))
        hooksVersionDisposable.set((AIAssistantService.shared.hooksVersion |> filter { $0 >= 0 } |> distinctUntilChanged |> deliverOnMainQueue).start(next: { [weak self] _ in
            self?.loadHooks()
        }))
        DispatchQueue.main.async { [weak self] in
            if let self { AIAssistantCallListener.recoverInterrupted(context: self.context) }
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
        store.select(freshChat(project: nil))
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

    private func removeConversation(_ id: Int32, conversation: AIAssistantConversation?, stopIfAnswering: Bool = false) {
        if let removed = loadedContents.remove(id) {
            if stopIfAnswering, removed.isAnswering { removed.stopAnswering() }
            removed.removeAllFiles()
        } else if let conversation, !conversation.isMain {
            AIAssistantChats.resetHarness(chatKey: conversation.chatKey(account: context.peerId.toInt64()), agent: conversation.agent, group: conversation.group)
        }
        forgetStored(id)
        store.delete(id)
    }

    private func discard(_ conversation: AIAssistantConversation) {
        removeConversation(conversation.id, conversation: conversation)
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
                      window.isKeyWindow || window.occlusionState.contains(.visible), !LoomModals.has(in: window), window.attachedSheet == nil else { return false }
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

    func isBusy(_ id: Int32) -> Bool { loadedContents.peek(id)?.isBusy ?? false }
    func isUsingTools(ids: Set<Int32>) -> Bool { ids.contains { loadedContents.peek($0)?.isUsingTools ?? false } }

    public func conversationState(ids: Set<Int32>) -> (busy: Bool, unread: Int) {
        (ids.contains { loadedContents.peek($0)?.isBusy ?? false }, ids.reduce(0) { $0 + (store.conversation($1)?.unread ?? 0) })
    }

    func changed() {
        discardLeftTemporaryChats()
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
        changed()
        show(contents(id), animated: animated)
    }

    private func show(_ contents: AIAssistantChatContents, animated: Bool = true) {
        pickForTab(contents.conversationId)
        AIAssistantChats.open?(context, contents, animated)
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
        let empty = store.conversations.filter { $0.isDisposable && $0.id != store.current && isBlank($0.id) }.sorted { $0.updated > $1.updated }
        var keep = Set<String>()
        var pruned = false
        for conversation in empty {
            let project = conversation.project ?? ""
            if keep.contains(project) {
                discard(conversation)
                pruned = true
            } else if store.conversation(store.current).map({ isEmpty($0.id) && $0.isDisposable && ($0.project ?? "") == project }) == true {
                discard(conversation)
                pruned = true
            } else {
                keep.insert(project)
            }
        }
        return pruned
    }

    public func newChat(project: String? = nil) {
        guard checkStorage() else { return }
        open(freshChat(project: project))
    }

    public func newTemporaryChat() {
        guard checkStorage() else { return }
        guard let id = makeTemporaryChat() else {
            storeFull()
            return
        }
        open(id)
    }

    func makeTemporaryChat() -> Int32? {
        discardTemporaryChats(keeping: [])
        return store.createTemporary()?.id
    }

    func leaveTemporaryChat(_ id: Int32) {
        guard store.conversation(id)?.isTemporary == true else { return }
        if store.current == id { store.select(freshChat(project: nil)) }
        changed()
    }

    private func discardLeftTemporaryChats() {
        let shown = Set(store.temporary.filter { conversation in
            conversation.id == store.current || loadedContents.peek(conversation.id).map { floating?.isShowing($0) == true } == true
        }.map(\.id))
        discardTemporaryChats(keeping: shown)
    }

    private func discardTemporaryChats(keeping: Set<Int32>) {
        for conversation in store.temporary where !keeping.contains(conversation.id) {
            removeConversation(conversation.id, conversation: conversation, stopIfAnswering: true)
        }
    }

    func freshChat(project: String?) -> Int32 {
        launch.markSettled()
        guard store.isStorageAvailable else { return store.current }
        let empty = store.conversations.filter { $0.isDisposable && isBlank($0.id) }.sorted { $0.updated > $1.updated }
        let reuse = empty.first(where: { $0.project == project })
        for extra in empty where extra.id != reuse?.id { discard(extra) }
        if let reuse {
            if !isEmpty(reuse.id) { contents(reuse.id).clearHistory() }
            return reuse.id
        }
        let conversation = store.create(project: project)
        changed()
        return conversation.id
    }

    var floating: (isShowing: (AIAssistantChatContents) -> Bool, show: (Int32?) -> Void, toggle: () -> Void, menu: () -> (data: Value, peers: [Int64], pick: (Value) -> Void)?, isAuto: () -> Bool)?

    private func headerOffersNewChat(_ contents: AIAssistantChatContents) -> Bool {
        if contents.floatingWindow != nil || floating?.isShowing(contents) == true, floating?.menu != nil { return true }
        return contents.switchHint == nil
    }

    func headerMenuItems(for contents: AIAssistantChatContents) -> [ContextMenuItem] {
        if let newChat = contents.embeddedNewChat {
            var items: [ContextMenuItem] = [ContextMenuItem(L.aiAssistant.chatsNewChat, handler: newChat, itemImage: "menu_edit")]
            if !contents.isEmpty || contents.holdsCopyKeptAside {
                items.append(contentsOf: [ContextMenuItem.separator(), clearChatItem(contents)])
            }
            return items
        }
        let conversation = store.conversation(contents.conversationId)
        var items: [ContextMenuItem] = []
        if !headerOffersNewChat(contents), conversation.map({ $0.isMain || $0.isDisposable || $0.isTemporary }) ?? true {
            items.append(ContextMenuItem(L.aiAssistant.chatsNewChat, handler: { [weak self] in
                guard let self else { return }
                if let floating = self.floating, floating.isShowing(contents) {
                    let id = self.freshChat(project: conversation?.project)
                    self.select(id)
                    self.changed()
                    floating.show(id)
                } else {
                    self.newChat(project: conversation?.project)
                }
            }, itemImage: "menu_edit"))
        }
        if conversation.map({ $0.isMain || $0.isDisposable }) ?? true {
            items.append(ContextMenuItem(AIAssistantChats.newTemporaryChatTitle, handler: { [weak self] in
                guard let self else { return }
                if let floating = self.floating, floating.isShowing(contents) {
                    guard let id = self.makeTemporaryChat() else {
                        self.storeFull()
                        return
                    }
                    self.changed()
                    floating.show(id)
                } else {
                    self.newTemporaryChat()
                }
            }, itemImage: "menu_secret_chat"))
        }
        if !items.isEmpty { items.append(ContextMenuItem.separator()) }
        items.append(contentsOf: shortcuts.menuItems(contents))
        if contents.hasRecoverableRequest {
            items.append(ContextMenuItem(L.aiAssistant.chatsRecoverSavedRequest, handler: { [weak contents] in
                contents?.recoverSavedRequest()
            }, itemImage: "menu_edit"))
        }
        if !contents.isEmpty || contents.holdsCopyKeptAside {
            items.append(contentsOf: [ContextMenuItem.separator(), clearChatItem(contents)])
        }
        return items
    }

    private func clearChatItem(_ contents: AIAssistantChatContents) -> ContextMenuItem {
        ContextMenuItem(L.aiAssistant.chatsClearChat, handler: { [weak contents] in
            guard let contents, let window = contents.window() else {
                contents?.clearHistory()
                return
            }
            LoomAppUI.ask(L.aiAssistant.chatsClearChatConfirmation, title: L.aiAssistant.chatsClearChat, ok: L.aiAssistant.chatsClear, for: window) { [weak contents] answer in
                if answer.ok { contents?.clearHistory() }
            }
        }, destructive: true, itemImage: "menu_clear_history")
    }

    private var agentPeers: [Int: Peer] = [:]
    private var loadingAgentPeers = false
    private let agentPeersDisposable = MetaDisposable()

    func agentPeer(_ id: Int) -> Peer? {
        return agentPeers[id]
    }

    func agentPeersLoaded(_ peers: [Int: Peer]) {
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
        guard !loadingAgentPeers else {
            return
        }
        loadingAgentPeers = true
        let engine = context.engine
        agentPeersDisposable.set((AIAssistantService.shared.perform { $0.agents() } |> map { engine.agentPeers($0) } |> deliverOnMainQueue).start(next: { [weak self] peers in
            self?.loadingAgentPeers = false
            self?.agentPeersLoaded(peers)
        }, error: { [weak self] _ in
            self?.loadingAgentPeers = false
        }))
    }

    private func setAgentPeer(_ agent: LocalAgentCustomAgent) {
        let peer = AIAgentPeers.agentPeer(agent, postbox: context.account.postbox)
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
        setAgentPeer(agent)
        Logger.shared.log("AIAssistant", "open agent \(agent.id): conversation \(store.conversation(agent: agent.id).map { String($0.id) } ?? "new"), hook \(AIAssistantChats.open != nil)")
        if let existing = store.conversation(agent: agent.id) {
            if existing.title != agent.name {
                rename(existing.id, title: agent.name)
            }
            open(existing.id)
            return
        }
        guard store.nextFreeId != nil else {
            storeFull()
            return
        }
        let conversation = store.create(title: agent.name, agent: agent.id)
        changed()
        show(contents(conversation.id))
    }

    public func openAgent(_ agent: LocalAgentCustomAgent, draft: String) {
        setAgentPeer(agent)
        guard let target = agentContents(id: agent.id, name: agent.name) else {
            return
        }
        select(target.conversationId)
        changed()
        if let openWithDraft = AIAssistantChats.openWithDraft {
            pickForTab(target.conversationId)
            openWithDraft(context, target, draft)
        } else {
            show(target)
        }
    }

    private let profileDisposable = MetaDisposable()

    private func fetchProfile<T>(for window: Window?, _ work: @escaping (LocalAgentClient) -> Result<T, LocalAgentError>, next: @escaping (AIAssistantChats, T, Window) -> Void) {
        let target = window ?? bestWindow(context, nil)
        profileDisposable.set((AIAssistantService.shared.perform(work) |> deliverOnMainQueue).start(next: { [weak self] value in
            guard let self else { return }
            next(self, value, target)
        }, error: { error in
            LoomAppUI.info(AIAssistantChatContents.describe(error), plain: true, for: target)
        }))
    }

    public func openProfile(agent: LocalAgentCustomAgent, for window: Window? = nil) {
        AIProfileNavigation.present("ai.agent.profile", context: context, native: ["agent": agent], in: window ?? bestWindow(context, nil))
    }

    public func openProfile(agentId: Int, for window: Window? = nil) {
        fetchProfile(for: window, { $0.agents() }) { chats, agents, target in
            if let agent = agents.first(where: { $0.id == agentId }) { chats.openProfile(agent: agent, for: target) }
        }
    }

    @discardableResult
    public func openProfile(peerId: PeerId, for window: Window? = nil) -> Bool {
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
            navigation.open("ai.group.profile", context: context, native: ["group": group])
        } else {
            loadHooks()
            navigation.open("ai.chat.profile", context: context, native: ["conversation": conversation])
        }
    }

    public func openProfile(conversation id: Int32, for window: Window? = nil) {
        guard let conversation = store.conversation(id) else { return }
        if let agent = conversation.agent {
            openProfile(agentId: agent, for: window)
        } else if let group = conversation.group {
            openGroupProfile(groupId: group, conversation: conversation.id, for: window)
        } else {
            loadHooks()
            AIProfileNavigation.present("ai.chat.profile", context: context, native: ["conversation": conversation], in: window ?? bestWindow(context, nil))
        }
    }

    public func openGroupProfile(_ group: LocalAgentGroup, for window: Window? = nil) {
        AIProfileNavigation.present("ai.group.profile", context: context, native: ["group": group], in: window ?? bestWindow(context, nil))
    }

    public func openGroupProfile(groupId: Int, conversation: Int32? = nil, for window: Window? = nil) {
        fetchProfile(for: window, { $0.groups() }) { chats, groups, target in
            chats.groupsLoaded(groups)
            if let group = groups.first(where: { $0.id == groupId }) {
                chats.openGroupProfile(group, for: target)
            } else if let id = conversation, let unbound = chats.store.conversation(id), unbound.group == nil {
                AIProfileNavigation.present("ai.chat.profile", context: chats.context, native: ["conversation": unbound], in: target)
            }
        }
    }

    public func agentContents(id: Int, name: String) -> AIAssistantChatContents? {
        if let existing = store.conversation(agent: id) { return contents(existing.id) }
        guard store.nextFreeId != nil else {
            storeFull()
            return nil
        }
        let conversation = store.create(title: name, agent: id)
        changed()
        return contents(conversation.id)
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
        if !removedGroups.isEmpty {
            groups?.removeAll { removedGroups.contains($0.id) }
            unbindGroups { removedGroups.contains($0) }
        }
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
        let wasCurrent = store.current == id
        removeConversation(id, conversation: store.conversation(id))
        changed()
        if wasCurrent { AIAssistantChats.open?(context, current, true) }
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
    func chatAgentPeers(_ chat: Int64) -> [Peer] { chatAgents(chat).compactMap { agentPeers[$0] } }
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

    public private(set) var groups: [LocalAgentGroup]?
    private let groupsDisposable = MetaDisposable()
    private let groupActions = DisposableSet()
    private var groupPeers: [Int32: (key: String, peer: Peer)] = [:]

    private let connectionDisposable = MetaDisposable()
    private let hooksVersionDisposable = MetaDisposable()
    private var groupsRetry = 0
    private var groupsRetryScheduled = false
    private static let groupsRetryLimit = 6

    public func loadGroups() {
        groupsDisposable.set((AIAssistantService.shared.perform { $0.groups() } |> deliverOnMainQueue).start(next: { [weak self] groups in
            self?.groupsRetry = 0
            self?.groupsLoaded(groups)
        }, error: { [weak self] _ in
            self?.retryGroups()
        }))
    }

    private func retryGroups() {
        guard !groupsRetryScheduled, groupsRetry < AIAssistantChats.groupsRetryLimit else { return }
        groupsRetryScheduled = true
        let delay = Double(min(60, 2 << groupsRetry))
        groupsRetry += 1
        Queue.mainQueue().after(delay) { [weak self] in
            self?.groupsRetryScheduled = false
            self?.loadGroups()
        }
    }

    private var pendingGroupRemovalsKey: String { "ai_assistant_pending_group_removals_\(context.peerId.toInt64())" }

    private var pendingGroupRemovals: Set<Int> {
        get { Set((UserDefaults.standard.array(forKey: pendingGroupRemovalsKey) as? [Int]) ?? []) }
        set { UserDefaults.standard.set(newValue.isEmpty ? nil : Array(newValue).sorted(), forKey: pendingGroupRemovalsKey) }
    }

    func groupsLoaded(_ loaded: [LocalAgentGroup], complete: Bool = true) {
        let pending = pendingGroupRemovals
        if complete, !pending.isEmpty {
            retryGroupRemovals(pending.filter { id in loaded.contains { $0.id == id } }, done: pending.filter { id in !loaded.contains { $0.id == id } })
        }
        let list = loaded.filter { !pending.contains($0.id) }
        let before = store.conversations
        let previous = groups
        groups = list
        if complete { AIAssistantChats.knownGroups = list }
        for group in list where store.conversation(group: group.id).map({ $0.groupCreated != AIAssistantConversation.stamp(group.created) || $0.title != group.name }) ?? true {
            if store.groupConversation(group: group.id, created: group.created, title: group.name) == nil { break }
        }
        if complete { unbindGroups { id in !list.contains { $0.id == id } } }
        guard previous != list || before != store.conversations else { return }
        if complete { AIAssistantChats.backgroundAccounts.keys.forEach(AIAssistantChats.publishBackground) }
        changed()
        for conversation in store.conversations where conversation.group != nil {
            loadedContents.peek(conversation.id)?.titleChanged()
            loadedContents.peek(conversation.id)?.groupChanged()
        }
    }

    private func unbindGroups(_ gone: (Int) -> Bool) {
        let account = context.peerId.toInt64()
        var unbound = false
        for conversation in store.conversations {
            guard let group = conversation.group, gone(group) else { continue }
            store.update(conversation.id) {
                $0.group = nil
                $0.groupCreated = nil
            }
            AIAssistantChats.resetHarness(chatKey: conversation.chatKey(account: account), agent: nil, group: group)
            loadedContents.peek(conversation.id)?.titleChanged()
            unbound = true
        }
        if unbound { changed() }
    }

    private func retryGroupRemovals(_ ids: Set<Int>, done: Set<Int>) {
        pendingGroupRemovals = pendingGroupRemovals.subtracting(done)
        for id in ids {
            groupActions.add((AIAssistantService.shared.perform { $0.removeGroup(id: id) } |> deliverOnMainQueue).start(error: { [weak self] error in
                if case let .agent(message) = error, message == AIAssistantChats.missingGroupError(id) {
                    self?.pendingGroupRemovals.remove(id)
                }
            }, completed: { [weak self] in self?.pendingGroupRemovals.remove(id) }))
        }
    }

    static func missingGroupError(_ id: Int) -> String { "no group #\(id)" }

    func groupSaved(_ group: LocalAgentGroup) {
        var list = groups ?? []
        if let index = list.firstIndex(where: { $0.id == group.id }) { list[index] = group } else { list.append(group) }
        groupsLoaded(list, complete: groups != nil)
        loadGroups()
    }

    public func group(for conversation: AIAssistantConversation) -> LocalAgentGroup? {
        conversation.group.flatMap { id in groups?.first { $0.id == id && AIAssistantConversation.stamp($0.created) == conversation.groupCreated } }
    }

    func groupPeer(_ conversation: AIAssistantConversation) -> Peer? {
        guard let id = conversation.group else { return nil }
        let group = self.group(for: conversation)
        let avatar = group?.avatar ?? LocalAgentAvatar.default(for: id, group: true)
        let key = "\(id)|\(conversation.title)|\(avatar.emoji)|\(avatar.palette)|\(avatar.shape)|\(conversation.groupCreated ?? 0)"
        if let cached = groupPeers[conversation.id], cached.key == key { return cached.peer }
        let peer = AIAgentPeers.groupPeer(id: conversation.id, title: conversation.title, avatar: avatar, created: group?.created ?? conversation.groupCreated.map { Date(timeIntervalSince1970: TimeInterval($0)) }, postbox: context.account.postbox)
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
            self?.rename(id, title: saved.name)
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
            self.groups?.removeAll { $0.id == group }
            self.delete(id)
            self.loadGroups()
            completion(true)
        }
        if let groups, self.group(for: conversation) == nil, !groups.contains(where: { $0.id == group }) {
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
                self.pendingGroupRemovals.insert(group)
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
    func openSettings() { AIAssistantChats.openSettings?(context, nil) }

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
                if button.window?.isKeyWindow == true {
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

    static func chatsIcon(auto: Bool) -> CGImage? {
        guard let base = AIAssistantChats.symbol("bubble.left.and.bubble.right") else { return nil }
        guard auto else { return base }
        let scale = Platform.current.screens.main?.backingScaleFactor ?? 2
        let symbolSize = NSMakeSize(CGFloat(base.width) / scale, CGFloat(base.height) / scale)
        let padding: CGFloat = 4
        let size = NSMakeSize(symbolSize.width + padding, symbolSize.height + padding)
        let image = NSImage(size: size, flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.draw(base, in: NSRect(x: padding / 2, y: padding / 2, width: symbolSize.width, height: symbolSize.height))
            let font = NSFont.themed(8, weight: .heavy)
            let badge = NSRect(x: rect.maxX - 12.5, y: rect.minY + 1.5, width: 11, height: 11)
            context.setBlendMode(.clear)
            context.fillEllipse(in: badge.insetBy(dx: -1.5, dy: -1.5))
            context.setBlendMode(.normal)
            context.setFillColor(theme.colors.accent.cgColor)
            context.fillEllipse(in: badge)
            let letter = LoomCoreTextBackend.Label("A", font: font, color: theme.colors.underSelectedColor)
            let letterSize = letter.size
            letter.draw(at: NSPoint(x: badge.midX - letterSize.width / 2, y: badge.midY - letterSize.height / 2))
            return true
        }
        return image.cgImage(forProposedRect: nil, context: nil, hints: [.ctm: AffineTransform(scale: scale)])
    }

    static func symbol(_ name: String, color: NSColor = theme.colors.text, size: CGFloat = 17) -> CGImage? {
        guard #available(macOS 11.0, *), let base = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: size, weight: .regular)) else { return nil }
        return base.precomposed(color)
    }
}

final class AIAssistantSidebarSymbols {
    static let shared = AIAssistantSidebarSymbols()
    private var cache: [String: CGImage] = [:]

    func record(name: String, size: CGFloat, maxWidth: CGFloat, color: String) -> Value {
        let key = "sidebar:symbol:\(size):\(maxWidth):\(color):\(name)"
        let dimensions = image(key)?.backingSize ?? .zero
        return .record(["image": .string(key), "w": .double(dimensions.width), "h": .double(dimensions.height)])
    }

    func imageSource(fallback: LoomImageSource?) -> LoomImageSource {
        LoomChainedImageSource(.prefix("sidebar:symbol:"), fallback: fallback, fallbackOptions: .always, forwardsInlineMedia: false) { name, _, _, _, update in
            update(self.image(name), false)
            return nil
        }
    }

    private func image(_ key: String) -> CGImage? {
        let parts = key.split(separator: ":", maxSplits: 5)
        guard parts.count == 6, let pointSize = Double(parts[2]), let maxWidth = Double(parts[3]) else { return nil }
        let palette = theme.colors
        let color: NSColor
        switch parts[4] {
        case "accent": color = palette.accent
        case "text": color = palette.text
        default: color = palette.grayIcon
        }
        let coloredKey = key + color.description
        if let image = cache[coloredKey] { return image }
        let name = String(parts[5])
        guard var image = AIAssistantChats.symbol(name, color: color, size: pointSize) else { return nil }
        let width = image.backingSize.width
        if maxWidth > 0, width > maxWidth {
            image = AIAssistantChats.symbol(name, color: color, size: floor(pointSize * maxWidth / width)) ?? image
        }
        if cache.count >= 160 { cache.removeAll(keepingCapacity: true) }
        cache[coloredKey] = image
        return image
    }
}
