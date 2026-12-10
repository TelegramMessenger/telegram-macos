import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import ChatModeTypes
import TelegramContext
import TelegramTheme
import LocalAgent
import InputDataUI
import BasicAlerts
import TelegramUtils
import Localization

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
        return AIAssistantService.shared.currentConnection.status?.features.contains(groupsFeature) == true
    }

    public static func activateNotification(account: Int64, conversation: Int32) -> Bool {
        guard let chats = existing(AccountRecordId(rawValue: account)) else {
            return false
        }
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
        if let current = instances[context.account.id] {
            return current
        }
        let chats = AIAssistantChats(context: context)
        instances[context.account.id] = chats
        return chats
    }

    public static func activate(context: any AccountContextProtocol) {
        assert(Thread.isMainThread)
        let chats = shared(context: context)
        guard (chats.context as AnyObject) !== (context as AnyObject) else {
            return
        }
        Logger.shared.log("AIAssistant", "account \(context.account.id.int64) is active again with a new context; AI chats follow it")
        chats.context = context
    }

    static func existing(_ account: AccountRecordId) -> AIAssistantChats? {
        return instances[account]
    }

    public static func taskProgress(_ params: [String: Any], account: AccountRecordId, conversation: Int32) {
        assert(Thread.isMainThread)
        existing(account)?.taskProgress(params, conversation: conversation)
    }

    static func directory(_ basePath: String) -> URL {
        return URL(fileURLWithPath: basePath).appendingPathComponent("ai-assistant")
    }

    public let store: AIAssistantConversations
    public var tabPick: Int32?
    var tabShown = false
    private(set) var context: any AccountContextProtocol
    private var loadedShortcuts: AIAssistantShortcuts?
    var shortcuts: AIAssistantShortcuts {
        if let loadedShortcuts {
            return loadedShortcuts
        }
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
    private let currentPromise: ValuePromise<Int32>
    private let changesPipe = ValuePipe<Void>()
    private var storageObserver: NSObjectProtocol?
    private let titleDisposable = DisposableSet()
    private let tasksPipe = ValuePipe<Void>()
    private let usingToolsPipe = ValuePipe<Void>()

    private static let flushOnQuit: NSObjectProtocol = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { _ in
        for chats in instances.values {
            chats.loadedContents.all.forEach { $0.flushComposer() }
        }
        AIAssistantHistory.flushAll()
    }

    private init(context: any AccountContextProtocol) {
        _ = AIAssistantChats.flushOnQuit
        AIDuckRigStore.log = { Logger.shared.log("AIAssistant", $0) }
        AIDuckRemote.log = { Logger.shared.log("AIAssistant", $0) }
        AIDuckRigLayer.reducesMotion = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
        self.context = context
        self.store = AIAssistantConversations(directory: AIAssistantChats.directory(context.account.basePath))
        AIAssistantMediaCache.removeLeftoverCopies(directory: AIAssistantChats.directory(context.account.basePath), mediaBox: context.account.postbox.mediaBox)
        self.currentPromise = ValuePromise(store.current, ignoreRepeated: true)
        storageObserver = NotificationCenter.default.addObserver(forName: LocalAgentPasscodeGate.didChange, object: nil, queue: .main) { [weak self] _ in
            guard let self, !LocalAgentPasscodeGate.shared.isLocked, self.store.reloadIfUnavailable() else { return }
            self.probeLaunch(restoreSelection: false)
            self.currentPromise.set(self.store.current)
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
            if let self {
                AIAssistantCallListener.recoverInterrupted(context: self.context)
            }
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
            if let self, let value, self.store.markRead(value.conversationId) {
                self.changed()
            }
        }
        value.onIncoming = { [weak self, weak value] incoming in
            if let self, let value, !value.isViewed {
                if incoming.unread > 0 {
                    self.store.addUnread(value.conversationId, count: incoming.unread)
                }
                self.changed()
                if incoming.notifies, let conversation = self.store.conversation(value.conversationId) {
                    let preview = incoming.text ?? AIAssistantPreview(records: value.historyRecords).text
                    AIAssistantChats.notify?(self.context, conversation.id, conversation.isMain ? L.aiAssistant.chatsAIAssistant : conversation.title, preview.isEmpty ? L.aiAssistant.chatsNewMessage : preview)
                }
            }
        }
        loadedContents.insert(value, for: id)
        scheduleRelease()
        if store.conversation(id)?.peer != nil {
            loadHooks()
        }
        return value
    }

    private var storedBlank: [Int32: Bool] = [:]
    private var storedEmpty: [Int32: Bool] = [:]

    func isBlank(_ id: Int32) -> Bool {
        if let existing = loadedContents.peek(id) {
            return existing.isBlank
        }
        if let known = storedBlank[id] {
            return known
        }
        let history = AIAssistantHistory(directory: store.historyDirectory(id))
        let hasDraft = FileManager.default.fileExists(atPath: AIAssistantComposerDraft.file(in: history.directory).path)
        let blank = !hasDraft && history.isBlank
        storedBlank[id] = blank
        storedEmpty[id] = !hasDraft && history.records.isEmpty
        return blank
    }

    private func isEmpty(_ id: Int32) -> Bool {
        if let existing = loadedContents.peek(id) {
            return existing.isEmpty
        }
        if let known = storedEmpty[id] {
            return known
        }
        return contents(id).isEmpty
    }

    private func forgetStored(_ id: Int32) {
        storedBlank.removeValue(forKey: id)
        storedEmpty.removeValue(forKey: id)
        if probingLaunch {
            materialized.insert(id)
        }
    }

    private func probeLaunch(restoreSelection: Bool = true) {
        if restoreSelection {
            launch = AIAssistantLaunchChat(current: store.current, settled: !store.isStorageAvailable)
        }
        guard store.isStorageAvailable else {
            return
        }
        var directories: [Int32: URL] = [:]
        var created: [Int32: Int32] = [:]
        var attention: [Int32: ([AIAssistantRecord]) -> Bool] = [:]
        let loopHTML = AIAssistantLoopWidget.html
        let needsAttention: ([AIAssistantRecord]) -> Bool = { records in
            return AIAssistantChats.needsAttention(records, loopHTML: loopHTML)
        }
        for conversation in store.conversations where !conversation.isTemporary {
            directories[conversation.id] = store.historyDirectory(conversation.id)
            created[conversation.id] = conversation.created
            if conversation.isDisposable {
                attention[conversation.id] = needsAttention
            }
        }
        probingLaunch = true
        AIAssistantHistory.probe(directories, attention: attention, on: AIAssistantChats.probeQueue, completion: { [weak self] results in
            DispatchQueue.main.async {
                self?.launchProbed(results, created: created)
            }
        })
    }

    static func needsAttention(_ records: [AIAssistantRecord], loopHTML: String) -> Bool {
        return records.contains { record in
            if !record.outgoing, record.turn != nil, record.kind == .text, record.text.isEmpty, record.widget == nil, record.attachment == nil, record.voice == nil, record.speaker == nil, record.draft == nil {
                return true
            }
            guard let widget = record.widget, let data = widget.data else {
                return false
            }
            if widget.html == loopHTML {
                return AIAssistantLoopWidget.card(record).map { !$0.ended } ?? false
            }
            return AIAssistantActivityWidget.isRunning(data)
        }
    }

    private func launchProbed(_ results: [Int32: AIAssistantHistoryProbe], created: [Int32: Int32]) {
        probingLaunch = false
        for (id, probe) in results where loadedContents.peek(id) == nil && !materialized.contains(id) && store.conversation(id)?.created == created[id] {
            if storedBlank[id] == nil {
                storedBlank[id] = probe.blank
            }
            if storedEmpty[id] == nil {
                storedEmpty[id] = probe.empty
            }
        }
        materialized.removeAll()
        settleLaunchChat()
        if pruneAfterProbe {
            pruneAfterProbe = false
            if pruneEmptyChats() {
                changed()
            }
        }
        for (id, probe) in results where probe.attention && store.conversation(id)?.created == created[id] && loadedContents.peek(id) == nil {
            _ = contents(id)
        }
    }

    func settleLaunchChat() {
        guard !launch.settled else {
            return
        }
        let showing = loadedContents.all.contains { $0.viewers > 0 }
        guard launch.settle(current: store.current, showing: showing) else {
            return
        }
        store.select(freshChat(project: nil))
        currentPromise.set(store.current)
        changed()
    }

    func select(_ id: Int32) {
        launch.markSettled()
        store.select(id)
    }

    private func scheduleRelease() {
        guard !releaseScheduled, !loadedContents.heldIds.subtracting([store.current]).isEmpty else {
            return
        }
        releaseScheduled = true
        Queue.mainQueue().after(AIAssistantChats.releaseInterval) { [weak self] in
            guard let self else {
                return
            }
            self.releaseScheduled = false
            self.releaseIdle(force: false)
            self.scheduleRelease()
        }
    }

    @discardableResult
    func releaseIdle(force: Bool) -> [Int32] {
        return loadedContents.release(force: force, keep: { id, value in
            return self.keepsLoaded(id, value)
        })
    }

    private func keepsLoaded(_ id: Int32, _ value: AIAssistantChatContents) -> Bool {
        if id == store.current || store.conversation(id)?.isTemporary == true || !value.canRelease {
            return true
        }
        if AIAssistantLiveTranscript.writes(to: value) || loadedShortcuts?.isRunning(in: value) == true {
            return true
        }
        return floating?.isShowing(value) == true
    }

    public static func releaseUnused() {
        assert(Thread.isMainThread)
        for chats in instances.values {
            chats.releaseIdle(force: true)
        }
    }

    private func discard(_ conversation: AIAssistantConversation) {
        if let removed = loadedContents.remove(conversation.id) {
            removed.removeAllFiles()
        } else {
            AIAssistantChats.resetHarness(chatKey: conversation.chatKey(account: context.peerId.toInt64()), agent: conversation.agent, group: conversation.group)
        }
        forgetStored(conversation.id)
        store.delete(conversation.id)
    }

    public func confirm(_ confirmation: LocalAgentConfirmation, mainChat: () -> AIAssistantChatContents? = { nil }, completion: @escaping (LocalAgentPendingConfirmation.Outcome) -> Void) -> Bool {
        if LocalAgentLateApprovals.shared.take(confirmation) {
            completion(.approved)
            return true
        }
        var confirmation = confirmation
        if confirmation.call == nil, confirmation.draft == nil, !confirmation.handsOff, !confirmation.dispatched, let ambient = LocalAgentAmbientCall.shared.current {
            confirmation.call = ambient
            confirmation.chatKey = confirmation.chatKey ?? ambient.chatKey
        }
        if confirmation.draft?.tool == "send_message" {
            func canPresent(_ contents: AIAssistantChatContents) -> Bool {
                return contents.isViewed && contents.historyAvailable && (confirmation.chatKey == nil || confirmation.chatKey == contents.chatKey)
            }
            let panel = loadedContents.all.first { contents in
                guard floating?.isShowing(contents) == true, let window = contents.floatingWindow, window.isVisible,
                      window.isKeyWindow || window.occlusionState.contains(.visible), !hasModals(window), window.attachedSheet == nil else { return false }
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

    public var totalUnread: Int {
        return store.totalUnread
    }

    public func markAllRead() {
        var changed = false
        for conversation in store.conversations where conversation.unread > 0 {
            changed = store.markRead(conversation.id) || changed
        }
        if changed {
            self.changed()
        }
    }

    public var unread: Signal<Int, NoError> {
        return .single(store.totalUnread) |> then(changes |> map { [weak self] _ in self?.store.totalUnread ?? 0 }) |> distinctUntilChanged
    }

    public var unreadPeers: Set<Int64> {
        return Set(store.conversations.filter { $0.unread > 0 && $0.agent == nil }.compactMap(\.peer))
    }

    public var unreadPeersSignal: Signal<Set<Int64>, NoError> {
        return .single(unreadPeers) |> then(changes |> map { [weak self] _ in self?.unreadPeers ?? [] }) |> distinctUntilChanged
    }

    public var preview: Signal<AIAssistantPreview, NoError> {
        return currentPromise.get() |> deliverOnMainQueue |> mapToSignal { [weak self] id -> Signal<AIAssistantPreview, NoError> in
            guard let self else {
                return .complete()
            }
            return self.contents(id).preview
        }
    }

    public var changes: Signal<Void, NoError> {
        return changesPipe.signal()
    }

    func busyChanged(_ contents: AIAssistantChatContents) {
        if contents.isBusy, loadedContents.peek(contents.conversationId) === contents {
            _ = loadedContents.value(contents.conversationId)
            scheduleRelease()
        }
        changesPipe.putNext(())
    }

    var usingToolsChanges: Signal<Void, NoError> {
        return usingToolsPipe.signal()
    }

    func usingToolsChanged() {
        usingToolsPipe.putNext(())
    }

    public var taskChanges: Signal<Void, NoError> {
        return tasksPipe.signal()
    }

    func routinesChanged() {
        tasksPipe.putNext(())
    }

    public func agentDidPerform(_ action: String, params: [String: Any], conversation: Int32) {
        shortcuts.observe(action, params: params, conversation: conversation)
    }

    public func goalProgress(_ params: [String: Any], conversation: Int32) {
        contents(conversation).goalProgress(params)
    }

    public func taskProgress(_ params: [String: Any], conversation: Int32) {
        contents(conversation).taskProgress(params)
        if params["progress"] == nil {
            tasksPipe.putNext(())
        }
    }

    func isBusy(_ id: Int32) -> Bool {
        return loadedContents.peek(id)?.isBusy ?? false
    }

    func isUsingTools(ids: Set<Int32>) -> Bool {
        return ids.contains { loadedContents.peek($0)?.isUsingTools ?? false }
    }

    public func conversationState(ids: Set<Int32>) -> (busy: Bool, unread: Int) {
        let busy = ids.contains { loadedContents.peek($0)?.isBusy ?? false }
        let unread = ids.reduce(0) { $0 + (store.conversation($1)?.unread ?? 0) }
        return (busy, unread)
    }

    func changed() {
        discardLeftTemporaryChats()
        currentPromise.set(store.current)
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
        guard store.conversation(id)?.isTemporary == true else {
            return
        }
        if store.current == id {
            store.select(freshChat(project: nil))
        }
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
            if let removed = loadedContents.remove(conversation.id) {
                if removed.isAnswering {
                    removed.stopAnswering()
                }
                removed.removeAllFiles()
            } else {
                AIAssistantChats.resetHarness(chatKey: conversation.chatKey(account: context.peerId.toInt64()), agent: nil, group: nil)
            }
            store.delete(conversation.id)
        }
    }

    func freshChat(project: String?) -> Int32 {
        launch.markSettled()
        guard store.isStorageAvailable else { return store.current }
        let empty = store.conversations.filter { $0.isDisposable && isBlank($0.id) }.sorted { $0.updated > $1.updated }
        let reuse = empty.first(where: { $0.project == project })
        for extra in empty where extra.id != reuse?.id {
            discard(extra)
        }
        if let reuse {
            if !isEmpty(reuse.id) {
                contents(reuse.id).clearHistory()
            }
            return reuse.id
        }
        let conversation = store.create(project: project)
        changed()
        return conversation.id
    }

    var floating: (isShowing: (AIAssistantChatContents) -> Bool, show: (Int32?) -> Void, toggle: () -> Void, menu: () -> [ContextMenuItem], isAuto: () -> Bool)?

    private func headerOffersNewChat(_ contents: AIAssistantChatContents) -> Bool {
        if contents.floatingWindow != nil || floating?.isShowing(contents) == true, floating?.menu != nil {
            return true
        }
        return contents.switchHint == nil
    }

    func headerMenuItems(for contents: AIAssistantChatContents) -> [ContextMenuItem] {
        if let newChat = contents.embeddedNewChat {
            var items: [ContextMenuItem] = [ContextMenuItem(L.aiAssistant.chatsNewChat, handler: newChat, itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_edit"))]
            if !contents.isEmpty || contents.holdsCopyKeptAside {
                items.append(ContextSeparatorItem())
                items.append(clearChatItem(contents))
            }
            return items
        }
        let conversation = store.conversation(contents.conversationId)
        var items: [ContextMenuItem] = []
        if !headerOffersNewChat(contents), conversation.map({ $0.isMain || $0.isDisposable || $0.isTemporary }) ?? true {
            items.append(ContextMenuItem(L.aiAssistant.chatsNewChat, handler: { [weak self] in
                guard let self else {
                    return
                }
                if let floating = self.floating, floating.isShowing(contents) {
                    let id = self.freshChat(project: conversation?.project)
                    self.select(id)
                    self.changed()
                    floating.show(id)
                } else {
                    self.newChat(project: conversation?.project)
                }
            }, itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_edit")))
        }
        if conversation.map({ $0.isMain || $0.isDisposable }) ?? true {
            items.append(ContextMenuItem(AIAssistantChats.newTemporaryChatTitle, handler: { [weak self] in
                guard let self else {
                    return
                }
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
            }, itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_secret_chat")))
        }
        if !items.isEmpty {
            items.append(ContextSeparatorItem())
        }
        items.append(contentsOf: shortcuts.menuItems(contents))
        if contents.hasRecoverableRequest {
            items.append(ContextMenuItem(L.aiAssistant.chatsRecoverSavedRequest, handler: { [weak contents] in
                contents?.recoverSavedRequest()
            }, itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_edit")))
        }
        if !contents.isEmpty || contents.holdsCopyKeptAside {
            items.append(ContextSeparatorItem())
            items.append(clearChatItem(contents))
        }
        return items
    }

    private func clearChatItem(_ contents: AIAssistantChatContents) -> ContextMenuItem {
        return ContextMenuItem(L.aiAssistant.chatsClearChat, handler: { [weak contents] in
            guard let contents, let window = contents.window() else {
                contents?.clearHistory()
                return
            }
            verifyAlert(for: window, header: L.aiAssistant.chatsClearChat, information: L.aiAssistant.chatsClearChatConfirmation, ok: L.aiAssistant.chatsClear, successHandler: { [weak contents] _ in
                contents?.clearHistory()
            })
        }, itemMode: .destruct, itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_clear_history"))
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
        let postbox = context.account.postbox
        agentPeersDisposable.set((AIAssistantService.shared.perform { $0.agents() } |> map { AIAgentPeers.agentPeers($0, postbox: postbox) } |> deliverOnMainQueue).start(next: { [weak self] peers in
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
            alert(for: context.window, info: AIAssistantChats.storageUnavailableText)
            return false
        }
        return true
    }

    func storeFull() {
        guard checkStorage() else { return }
        alert(for: context.window, info: AIAssistantChats.storeFullText)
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

    public func openProfile(agent: LocalAgentCustomAgent, for window: Window? = nil) {
        if let modal = AIAgentProfileModal(context: context, agent: agent) {
            showModal(with: modal, for: window ?? bestWindow(context, nil))
        }
    }

    public func openProfile(agentId: Int, for window: Window? = nil) {
        let target = window ?? bestWindow(context, nil)
        profileDisposable.set((AIAssistantService.shared.perform { $0.agents() } |> deliverOnMainQueue).start(next: { [weak self] agents in
            guard let self, let agent = agents.first(where: { $0.id == agentId }) else {
                return
            }
            self.openProfile(agent: agent, for: target)
        }, error: { error in
            alert(for: target, info: AIAssistantChatContents.describe(error))
        }))
    }

    @discardableResult
    public func openProfile(peerId: PeerId, for window: Window? = nil) -> Bool {
        guard let agentId = AIAgentPeers.agentId(peerId) else {
            return false
        }
        openProfile(agentId: agentId, for: window)
        return true
    }

    func pushProfile(conversation id: Int32, onto host: NavigationViewController) {
        guard let conversation = store.conversation(id) else {
            return
        }
        let navigation = AIProfileNavigation(host: host)
        if let agentId = conversation.agent {
            profileDisposable.set((AIAssistantService.shared.perform { $0.agents() } |> deliverOnMainQueue).start(next: { [weak self] agents in
                guard let self, let agent = agents.first(where: { $0.id == agentId }) else {
                    return
                }
                if let screen = AIAgentProfileController(context: self.context, chats: self, agent: agent, navigation: navigation, openGroup: { [weak self] group in
                    guard let self else {
                        return
                    }
                    if let screen = LoomScreens.controller(
                        "ai.group.profile",
                        context: self.context,
                        native: ["chats": self, "group": group, "navigation": navigation]
                    ) as? LoomScreenController {
                        navigation.push(screen)
                    }
                }) {
                    navigation.push(screen)
                }
            }))
        } else if conversation.group != nil, let group = group(for: conversation) {
            if let screen = LoomScreens.controller(
                "ai.group.profile",
                context: context,
                native: ["chats": self, "group": group, "navigation": navigation]
            ) as? LoomScreenController {
                navigation.push(screen)
            }
        } else {
            loadHooks()
            if let screen = LoomScreens.controller(
                "ai.chat.profile",
                context: context,
                native: ["chats": self, "conversation": conversation, "navigation": navigation]
            ) as? LoomScreenController {
                navigation.push(screen)
            }
        }
    }

    public func openProfile(conversation id: Int32, for window: Window? = nil) {
        guard let conversation = store.conversation(id) else {
            return
        }
        if let agent = conversation.agent {
            openProfile(agentId: agent, for: window)
        } else if let group = conversation.group {
            openGroupProfile(groupId: group, conversation: conversation.id, for: window)
        } else {
            loadHooks()
            if let modal = AIChatProfileModal(context: context, conversation: conversation) {
                showModal(with: modal, for: window ?? bestWindow(context, nil))
            }
        }
    }

    public func openGroupProfile(_ group: LocalAgentGroup, for window: Window? = nil) {
        if let modal = AIGroupProfileModal(context: context, group: group) {
            showModal(with: modal, for: window ?? bestWindow(context, nil))
        }
    }

    public func openGroupProfile(groupId: Int, conversation: Int32? = nil, for window: Window? = nil) {
        let target = window ?? bestWindow(context, nil)
        profileDisposable.set((AIAssistantService.shared.perform { $0.groups() } |> deliverOnMainQueue).start(next: { [weak self] groups in
            guard let self else {
                return
            }
            self.groupsLoaded(groups)
            guard let group = groups.first(where: { $0.id == groupId }) else {
                if let id = conversation, let unbound = self.store.conversation(id), unbound.group == nil {
                    if let modal = AIChatProfileModal(context: self.context, conversation: unbound) {
                        showModal(with: modal, for: target)
                    }
                }
                return
            }
            self.openGroupProfile(group, for: target)
        }, error: { error in
            alert(for: target, info: AIAssistantChatContents.describe(error))
        }))
    }

    public func agentContents(id: Int, name: String) -> AIAssistantChatContents? {
        if let existing = store.conversation(agent: id) {
            return contents(existing.id)
        }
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
        if let existing = store.conversation(agent: id) {
            delete(existing.id)
        }
        if !removedGroups.isEmpty {
            groups?.removeAll { removedGroups.contains($0.id) }
            unbindGroups { removedGroups.contains($0) }
        }
        loadGroups()
    }

    func resetTitle(_ id: Int32) {
        guard let conversation = store.conversation(id), !conversation.isMain, !conversation.isTemporary, conversation.agent == nil, conversation.peer == nil, conversation.group == nil, conversation.title != AIAssistantConversations.defaultTitle else {
            return
        }
        store.update(id) { $0.title = AIAssistantConversations.defaultTitle }
        loadedContents.peek(id)?.titleChanged()
        changed()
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
        if let removed = loadedContents.remove(id) {
            removed.removeAllFiles()
        } else if let conversation = store.conversation(id), !conversation.isMain {
            AIAssistantChats.resetHarness(chatKey: conversation.chatKey(account: context.peerId.toInt64()), agent: conversation.agent, group: conversation.group)
        }
        forgetStored(id)
        store.delete(id)
        changed()
        if wasCurrent {
            AIAssistantChats.open?(context, current, true)
        }
    }

    static func resetHarness(chatKey: String, agent: Int?, group: Int?) {
        _ = AIAssistantService.shared.perform { client -> Result<Void, LocalAgentError> in
            if let group {
                _ = client.resetGroup(chatKey: chatKey, group: group)
            }
            return client.reset(chatKey: chatKey, agent: agent)
        }.start()
    }

    private(set) var hooks: [LocalAgentHook] = []
    private let hooksDisposable = MetaDisposable()
    private let hookActions = DisposableSet()

    func loadHooks() {
        hooksDisposable.set((AIAssistantService.shared.perform { $0.hooks() } |> deliverOnMainQueue).start(next: { [weak self] hooks in
            self?.hooksLoaded(hooks)
        }))
    }

    func hooksLoaded(_ loaded: [LocalAgentHook]) {
        guard loaded != hooks else {
            return
        }
        hooks = loaded
        if loaded.contains(where: { $0.agent.map { agentPeers[$0] == nil } ?? false }) {
            loadAgentPeers()
        }
        for value in loadedContents.all {
            value.chatAgentsChanged()
        }
        changesPipe.putNext(())
    }

    func chatAgents(_ chat: Int64) -> [Int] {
        return AIAssistantChatAgents.agents(in: chat, hooks: hooks)
    }

    func chatAgentPeers(_ chat: Int64) -> [Peer] {
        return chatAgents(chat).compactMap { agentPeers[$0] }
    }

    func chatAgentNames(_ chat: Int64) -> [AIAssistantChatAgents.Named] {
        return chatAgents(chat).compactMap { id in agentName(id).map { AIAssistantChatAgents.Named(id: id, name: $0) } }
    }

    func chatAgentHooks(_ agent: Int, in chat: Int64) -> [LocalAgentHook] {
        return AIAssistantChatAgents.hooks(of: agent, in: chat, hooks: hooks)
    }

    func addAgent(_ agent: Int, toChat chat: Int64, conversation: Int32, completion: @escaping (String?) -> Void) {
        let account = context.peerId.toInt64()
        let reportTo = store.conversation(conversation)?.chatKey(account: account) ?? String(account)
        hookActions.add((AIAssistantService.shared.perform { client in
            client.addAgentToChat(agent: agent, chat: chat, reportTo: reportTo)
        } |> deliverOnMainQueue).start(next: { [weak self] _ in
            self?.loadHooks()
            completion(nil)
        }, error: { [weak self] error in
            self?.loadHooks()
            completion(AIAssistantChatContents.describe(error))
        }))
    }

    func removeAgent(_ agent: Int, fromChat chat: Int64, completion: @escaping (String?) -> Void) {
        let changes = AIAssistantChatAgents.removal(of: agent, from: chat, hooks: hooks)
        guard !changes.isEmpty else {
            completion(nil)
            return
        }
        hookActions.add((AIAssistantService.shared.perform { client -> Result<Void, LocalAgentError> in
            for change in changes {
                switch change {
                case let .update(hook, chats):
                    if case let .failure(error) = client.updateHook(id: hook, chats: .some(chats)) {
                        return .failure(error)
                    }
                case let .remove(hook):
                    if case let .failure(error) = client.removeHook(id: hook) {
                        return .failure(error)
                    }
                }
            }
            return .success(())
        } |> deliverOnMainQueue).start(next: { [weak self] in
            self?.loadHooks()
            completion(nil)
        }, error: { [weak self] error in
            self?.loadHooks()
            completion(AIAssistantChatContents.describe(error))
        }))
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
        guard !groupsRetryScheduled, groupsRetry < AIAssistantChats.groupsRetryLimit else {
            return
        }
        groupsRetryScheduled = true
        let delay = Double(min(60, 2 << groupsRetry))
        groupsRetry += 1
        Queue.mainQueue().after(delay) { [weak self] in
            self?.groupsRetryScheduled = false
            self?.loadGroups()
        }
    }

    private var pendingGroupRemovalsKey: String {
        return "ai_assistant_pending_group_removals_\(context.peerId.toInt64())"
    }

    private var pendingGroupRemovals: Set<Int> {
        get {
            return Set((UserDefaults.standard.array(forKey: pendingGroupRemovalsKey) as? [Int]) ?? [])
        }
        set {
            UserDefaults.standard.set(newValue.isEmpty ? nil : Array(newValue).sorted(), forKey: pendingGroupRemovalsKey)
        }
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
        if complete {
            AIAssistantChats.knownGroups = list
        }
        for group in list where store.conversation(group: group.id).map({ $0.groupCreated != AIAssistantConversation.stamp(group.created) || $0.title != group.name }) ?? true {
            if store.groupConversation(group: group.id, created: group.created, title: group.name) == nil {
                break
            }
        }
        if complete {
            unbindGroups { id in !list.contains { $0.id == id } }
        }
        guard previous != list || before != store.conversations else {
            return
        }
        if complete {
            AIAssistantChats.backgroundAccounts.keys.forEach(AIAssistantChats.publishBackground)
        }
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
            guard let group = conversation.group, gone(group) else {
                continue
            }
            store.update(conversation.id) {
                $0.group = nil
                $0.groupCreated = nil
            }
            AIAssistantChats.resetHarness(chatKey: conversation.chatKey(account: account), agent: nil, group: group)
            loadedContents.peek(conversation.id)?.titleChanged()
            unbound = true
        }
        if unbound {
            changed()
        }
    }

    private func retryGroupRemovals(_ ids: Set<Int>, done: Set<Int>) {
        pendingGroupRemovals = pendingGroupRemovals.subtracting(done)
        for id in ids {
            groupActions.add((AIAssistantService.shared.perform { $0.removeGroup(id: id) } |> deliverOnMainQueue).start(error: { [weak self] error in
                if case let .agent(message) = error, message == AIAssistantChats.missingGroupError(id) {
                    self?.pendingGroupRemovals.remove(id)
                }
            }, completed: { [weak self] in
                self?.pendingGroupRemovals.remove(id)
            }))
        }
    }

    static func missingGroupError(_ id: Int) -> String {
        return "no group #\(id)"
    }

    func groupSaved(_ group: LocalAgentGroup) {
        var list = groups ?? []
        if let index = list.firstIndex(where: { $0.id == group.id }) {
            list[index] = group
        } else {
            list.append(group)
        }
        groupsLoaded(list, complete: groups != nil)
        loadGroups()
    }

    public func group(for conversation: AIAssistantConversation) -> LocalAgentGroup? {
        guard let id = conversation.group else {
            return nil
        }
        return groups?.first { $0.id == id && AIAssistantConversation.stamp($0.created) == conversation.groupCreated }
    }

    func groupPeer(_ conversation: AIAssistantConversation) -> Peer? {
        guard let id = conversation.group else {
            return nil
        }
        let group = self.group(for: conversation)
        let avatar = group?.avatar ?? LocalAgentAvatar.default(for: id, group: true)
        let key = "\(id)|\(conversation.title)|\(avatar.emoji)|\(avatar.palette)|\(avatar.shape)|\(conversation.groupCreated ?? 0)"
        if let cached = groupPeers[conversation.id], cached.key == key {
            return cached.peer
        }
        let peer = AIAgentPeers.groupPeer(id: conversation.id, title: conversation.title, avatar: avatar, created: group?.created ?? conversation.groupCreated.map { Date(timeIntervalSince1970: TimeInterval($0)) }, postbox: context.account.postbox)
        groupPeers[conversation.id] = (key, peer)
        return peer
    }

    func agentName(_ id: Int) -> String? {
        return agentPeers[id]?.displayTitle
    }

    public func createGroup(name: String, members: [Int], completion: @escaping (String?) -> Void) {
        guard store.nextFreeId != nil else {
            completion(AIAssistantChats.storeFullText)
            return
        }
        groupActions.add((AIAssistantService.shared.perform { $0.saveGroup(name: name, members: members) } |> deliverOnMainQueue).start(next: { [weak self] group in
            guard let self else {
                return
            }
            self.groupSaved(group)
            guard let conversation = self.store.groupConversation(group: group.id, created: group.created, title: group.name) else {
                completion(AIAssistantChats.storeFullText)
                return
            }
            self.changed()
            completion(nil)
            self.open(conversation.id)
        }, error: { error in
            completion(AIAssistantChatContents.describe(error))
        }))
    }

    public func renameGroup(_ id: Int32, name: String) {
        guard let group = store.conversation(id)?.group else {
            return
        }
        groupActions.add((AIAssistantService.shared.perform { $0.saveGroup(id: group, name: name) } |> deliverOnMainQueue).start(next: { [weak self] saved in
            self?.rename(id, title: saved.name)
            self?.groupSaved(saved)
        }, error: { [weak self] error in
            if let self {
                alert(for: self.context.window, info: AIAssistantChatContents.describe(error))
            }
        }))
    }

    public func deleteGroup(_ id: Int32, completion: @escaping (Bool) -> Void = { _ in }) {
        guard let conversation = store.conversation(id), let group = conversation.group else {
            completion(false)
            return
        }
        let finish: () -> Void = { [weak self] in
            guard let self else {
                return
            }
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
            case .success:
                return .success(())
            case let .failure(.agent(message)) where message == AIAssistantChats.missingGroupError(group):
                return .success(())
            case let .failure(error):
                return .failure(error)
            }
        } |> deliverOnMainQueue).start(error: { [weak self] error in
            guard let self else {
                return
            }
            switch error {
            case .unavailable, .transport:
                self.pendingGroupRemovals.insert(group)
                finish()
            default:
                alert(for: self.context.window, info: AIAssistantChatContents.describe(error))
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
            if before == AIAssistantConversations.defaultTitle {
                generateTitle(id, text: text, provisional: provisional)
            }
        }
        changed()
    }

    private func generateTitle(_ id: Int32, text: String, provisional: String) {
        titleDisposable.add((AIAssistantService.shared.perform { $0.chatTitle(text: text) } |> deliverOnMainQueue).start(next: { [weak self] title in
            guard let self, self.store.conversation(id)?.title == provisional, title != provisional else {
                return
            }
            self.rename(id, title: title)
        }))
    }

    static func agentConversation(_ message: AIAssistantAgentMessage, in store: AIAssistantConversations) -> AIAssistantConversation? {
        if let existing = store.conversation(agent: message.agent) {
            return existing
        }
        return store.createUnselected(title: message.agentName ?? L.aiAssistant.chatsAgent, agent: message.agent)
    }

    public func receive(_ message: AIAssistantAgentMessage) {
        assert(Thread.isMainThread)
        let known = store.conversation(agent: message.agent) != nil
        guard let target = AIAssistantChats.agentConversation(message, in: store) else {
            return
        }
        if !known {
            loadAgentPeers()
        }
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

    func inputChips() -> Signal<[ChatCustomInputChip], NoError> {
        return AIAssistantModelPicker.shared.chips(context: context)
    }

    func openSettings() {
        AIAssistantChats.openSettings?(context, nil)
    }

    func headerActions(for contents: AIAssistantChatContents) -> [ChatCustomHeaderAction] {
        if contents.embeddedNewChat != nil {
            return []
        }
        if contents.floatingWindow != nil || floating?.isShowing(contents) == true, let menu = floating?.menu {
            let isAuto = floating?.isAuto
            return [ChatCustomHeaderAction(icon: { AIAssistantChats.chatsIcon(auto: isAuto?() ?? false) }, accessibilityLabel: L.aiAssistant.chatsRecentChats, showsInPlainLayout: true, handler: { button, _ in
                let items = menu()
                guard !items.isEmpty, let event = NSApp.currentEvent else {
                    return
                }
                let contextMenu = ContextMenu()
                for item in items {
                    contextMenu.addItem(item)
                }
                if button.window?.isKeyWindow == true {
                    AppMenu.show(menu: contextMenu, event: event, for: button)
                } else {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak button] in
                        if let button {
                            AppMenu.show(menu: contextMenu, event: event, for: button)
                        }
                    }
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
        guard let base = AIAssistantChats.symbol("bubble.left.and.bubble.right") else {
            return nil
        }
        guard auto else {
            return base
        }
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let symbolSize = NSMakeSize(CGFloat(base.width) / scale, CGFloat(base.height) / scale)
        let padding: CGFloat = 4
        let size = NSMakeSize(symbolSize.width + padding, symbolSize.height + padding)
        let image = NSImage(size: size, flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else {
                return false
            }
            context.draw(base, in: NSRect(x: padding / 2, y: padding / 2, width: symbolSize.width, height: symbolSize.height))
            let font = NSFont.themed(8, weight: .heavy)
            let badge = NSRect(x: rect.maxX - 12.5, y: rect.minY + 1.5, width: 11, height: 11)
            context.setBlendMode(.clear)
            context.fillEllipse(in: badge.insetBy(dx: -1.5, dy: -1.5))
            context.setBlendMode(.normal)
            context.setFillColor(theme.colors.accent.cgColor)
            context.fillEllipse(in: badge)
            let letter = NSAttributedString(string: "A", attributes: [.font: font, .foregroundColor: theme.colors.underSelectedColor])
            let letterSize = letter.size()
            letter.draw(at: NSPoint(x: badge.midX - letterSize.width / 2, y: badge.midY - letterSize.height / 2))
            return true
        }
        return image.cgImage(forProposedRect: nil, context: nil, hints: [.ctm: AffineTransform(scale: scale)])
    }

    static func symbol(_ name: String, color: NSColor = theme.colors.text, size: CGFloat = 17, flipVertical: Bool = false) -> CGImage? {
        guard #available(macOS 11.0, *), let base = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: size, weight: .regular)) else {
            return nil
        }
        return base.precomposed(color, flipVertical: flipVertical)
    }
}
