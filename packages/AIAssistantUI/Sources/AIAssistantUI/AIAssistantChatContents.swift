import Localization
import ImageDecodeXPC
import DocumentXPC
import Cocoa
import AVFoundation
import UniformTypeIdentifiers
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import ChatModeTypes
import InputView
import TelegramContext
import LocalAgent
import LoomUI
import LoomWidgets
import TelegramUtils
import BasicAlerts
import InputDataUI

public final class AIAssistantChatContents: ChatCustomContentsProtocol, ChatCustomComposer {
    public static let title = L.aiAssistant.chatContentsTitle
    public static let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(9_990_777_001))
    public static let resetCommands: Set<String> = ["/new", "/reset"]
    static let retryCommands: Set<String> = ["retry", "/retry"]
    static let compactCommands: Set<String> = ["/compact"]
    static let helpCommands: Set<String> = ["/help", "/commands"]
    static let widgetAskInterval: TimeInterval = 3
    static let helpText = L.aiAssistant.chatContentsHelp

    static let avatarResource = LocalFileMediaResource(fileId: 9_990_777_002)

    public static let peer: TelegramUser = TelegramUser(id: peerId, accessHash: nil, firstName: L.aiAssistant.chatContentsFirstName, lastName: L.aiAssistant.chatContentsLastName, username: nil, phone: nil, photo: [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 320, height: 320), resource: avatarResource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)], botInfo: BotUserInfo(flags: [], inlinePlaceholder: nil), restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)

    public static func shared(context: any AccountContextProtocol) -> AIAssistantChatContents {
        return AIAssistantChats.shared(context: context).current
    }

    public static func deliver(_ text: String, widget: AIAssistantRecord.Widget?, file: AIAssistantRecord.IncomingFile? = nil, account: AccountRecordId, peer: Int64, basePath: String, conversation: Int32) {
        assert(Thread.isMainThread)
        if AIAssistantEncryptedStorage.isLocked {
            AIAssistantLockedInbox.shared.hold(account: peer) { deliver(text, widget: widget, file: file, account: account, peer: peer, basePath: basePath, conversation: conversation) }
            return
        }
        if let file, file.needsImageMetadata {
            file.prepareImageMetadata { prepared in
                DispatchQueue.main.async {
                    deliver(text, widget: widget, file: prepared, account: account, peer: peer, basePath: basePath, conversation: conversation)
                }
            }
            return
        }
        if let chats = AIAssistantChats.existing(account) {
            chats.receive(text, widget: widget, file: file, conversation: conversation)
            return
        }
        let store = AIAssistantConversations(directory: AIAssistantChats.directory(basePath))
        let id = store.conversation(conversation) == nil ? AIAssistantConversation.mainId : conversation
        let history = AIAssistantHistory(directory: store.historyDirectory(id))
        if let file {
            history.appendIncoming(file: file, caption: text)
        } else if !text.isEmpty {
            AIAssistantChatContents.append(text, to: history)
        }
        if let widget {
            history.append(outgoing: false, text: "", widget: widget)
        }
        store.touch(id)
        store.addUnread(id)
        if let preview = AIAssistantChats.chatListPreview(history.records) {
            store.update(id) { $0.preview = preview }
        }
    }

    public static func deliver(_ message: AIAssistantAgentMessage, account: AccountRecordId, peer: Int64, basePath: String) {
        assert(Thread.isMainThread)
        if AIAssistantEncryptedStorage.isLocked {
            AIAssistantLockedInbox.shared.hold(account: peer) { deliver(message, account: account, peer: peer, basePath: basePath) }
            return
        }
        if let chats = AIAssistantChats.existing(account) {
            chats.receive(message)
            return
        }
        let store = AIAssistantConversations(directory: AIAssistantChats.directory(basePath))
        guard let target = AIAssistantChats.agentConversation(message, in: store) else {
            return
        }
        let history = AIAssistantHistory(directory: store.historyDirectory(target.id))
        message.append(to: history)
        store.touch(target.id)
        if let preview = AIAssistantChats.chatListPreview(history.records) {
            store.update(target.id) { $0.preview = preview }
        }
    }

    private static var storedAvatar = Set<String>()

    static func storeAvatar(_ context: any AccountContextProtocol) {
        if !storedAvatar.contains(context.account.basePath), let data = avatarData {
            storedAvatar.insert(context.account.basePath)
            context.account.postbox.mediaBox.storeResourceData(avatarResource.id, data: data)
        }
    }
    private static let avatarData: Data? = (AIAssistantArtwork.monochromeMark(size: 160) ?? AIAssistantArtwork.badge(size: 160, cornerRadius: 0)).flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }

    public let messageLimit: Int? = nil
    public var hashtagSearchResultsUpdate: ((SearchMessagesResult, SearchMessagesState)) -> Void = { _ in }

    private let postbox: Postbox
    private let mainWindow: () -> Window?
    private weak var _floatingWindow: Window?
    var floatingWindow: Window? {
        get { _floatingWindow }
        set { _floatingWindow = newValue }
    }
    public var embeddedNewChat: (() -> Void)?

    func window() -> Window? {
        return floatingWindow ?? mainWindow()
    }
    private let accountPeerId: PeerId
    private let accountPeer: Peer
    private let draft: AIAssistantComposerDraft
    private lazy var outbox = AIAssistantOutbox(history: history)
    private let composerUpdates = ValuePipe<ChatTextInputState>()
    private var stagedSources: [Int: AIAssistantRecord.ComposerFile] = [:]
    private var discardedFiles = Set<String>()
    private var resumes: [String: TurnResume] = [:]
    private var listingTurns = false
    private var restoredHistory = false
    private var restoringTurns: Bool { !resumes.isEmpty }
    private var fileRetry: String?
    private var failedFile: String?
    private var nativeTurns: [Int: String] = [:]
    private var checkingDelivery = false
    private var deliveryRetryScheduled = false
    private let history: AIAssistantHistory
    private var designCards: [Int32: AIAssistantDesignCard] = [:]
    private let designKeyToken = NSObject()
    private weak var designKeyWindow: Window?
    private var oldestShown: Int32?
    private let service: AIAssistantService
    private let pipe = ValuePipe<(MessageHistoryView, ViewUpdateType)>()
    private let kindPipe = ValuePipe<Void>()
    private let previewPromise: ValuePromise<AIAssistantPreview>
    private let disposables = DisposableSet()
    private var connection: AIAssistantConnection
    private var pending = 0 {
        didSet {
            if (pending > 0) != (oldValue > 0), !isMotionLab {
                chats?.busyChanged(self)
            }
            usingToolsMayHaveChanged()
        }
    }
    private var generation = 0

    private func supersede(_ removed: Set<Int32>) {
        generation += 1
        resumes.removeAll()
        listingTurns = false
        for id in removed {
            streaming.removeValue(forKey: id)
            groupBubbles.removeValue(forKey: id)
        }
        forgetRecordState(removed)
    }

    private func forgetRecordState(_ ids: Set<Int32>) {
        guard !ids.isEmpty else {
            return
        }
        var declined: [(LocalAgentPendingConfirmation.Outcome) -> Void] = []
        for id in ids {
            widgetMedia.removeValue(forKey: id)
            designCards.removeValue(forKey: id)
            preparedWidgets.remove(id)
            removeMarkdownPage(id)
            parsedMarkdown.removeValue(forKey: id)
            liveMarkdown.removeValue(forKey: id)
            toolDetails.removeValue(forKey: id)
            sentToChat.removeValue(forKey: id)
            widgetAsks.removeValue(forKey: id)
            sendingMedia.removeValue(forKey: id)
            sendingVoices.removeValue(forKey: id)
            if let pending = confirmations.removeValue(forKey: id) {
                declined.append(pending.completion)
            }
            approvals.settle(id)
            remoteConfirmations.removeValue(forKey: id)?.settle(.declined, from: .mac)
        }
        pumpMarkdownPages()
        toolDetailOrder.removeAll { ids.contains($0) }
        growingLines.subtract(ids)
        activeGoalRecords.subtract(ids)
        if let waiting = statusWaiting, ids.contains(waiting) {
            statusWaiting = nil
        }
        if !declined.isEmpty {
            kindPipe.putNext(())
            Queue.mainQueue().async {
                for completion in declined {
                    completion(.declined)
                }
            }
        }
    }

    private var oldestKept: Int32?

    private func forgetDroppedRecords() {
        let first = history.records.first?.id
        guard first != oldestKept else {
            return
        }
        oldestKept = first
        guard let oldest = history.records.map(\.id).min() else {
            return
        }
        var dropped = Set<Int32>()
        func below<Keys: Sequence>(_ keys: Keys) where Keys.Element == Int32 {
            for key in keys where key < oldest {
                dropped.insert(key)
            }
        }
        below(widgetMedia.keys)
        below(preparedWidgets.ids)
        below(markdownPages.keys.map(\.id))
        below(parsedMarkdown.keys)
        below(toolDetails.keys)
        below(sentToChat.keys)
        below(widgetAsks.keys)
        below(sendingMedia.keys)
        below(sendingVoices.keys)
        below(confirmations.keys)
        below(growingLines)
        below(activeGoalRecords)
        forgetRecordState(dropped)
        if versions.count > history.records.count {
            versions = versions.filter { $0.key >= oldest }
        }
    }

    #if DEBUG
    private var labAgent: ((@escaping ([String: Any]) -> Void, @escaping (String) -> Void) -> String)?
    private var labChatKey: String?

    public static func makeMotionLab(context: any AccountContextProtocol, directory: URL, agent: ((@escaping ([String: Any]) -> Void, @escaping (String) -> Void) -> String)?) -> AIAssistantChatContents {
        let contents = AIAssistantChatContents(context: context, chats: AIAssistantChats.shared(context: context), conversation: 2047, historyDirectory: directory)
        contents.labAgent = agent
        contents.labChatKey = ProcessInfo.processInfo.arguments.contains("-AIMotionBadChatKey") ? "motion-lab-invalid" : "\(context.peerId.toInt64())-\(2_000_000_000 + Int32.random(in: 1 ... 100_000_000))"
        return contents
    }

    public func debugLiveWidget(_ id: Int32?, html: String, data: String) -> Int32 {
        return liveWidget(id, html: html, data: data)
    }

    public static var debugTrace: ((String) -> Void)?

    public func debugResetAgent() {
        guard let chat = labChatKey else {
            return
        }
        let agent = self.agent
        _ = service.perform { $0.reset(chatKey: chat, agent: agent) }.start()
    }
    #endif

    private var isMotionLab: Bool {
        #if DEBUG
        return labChatKey != nil
        #else
        return false
        #endif
    }
    private var backgroundCards: [Int: (activity: AIAssistantActivity, record: Int32)] = [:]
    private var goalCards: [String: (activity: AIAssistantActivity, record: Int32)] = [:]
    private var activeGoalRecords: Set<Int32> = []
    public private(set) var runningTasks: Set<Int> = [] {
        didSet {
            if runningTasks.isEmpty != oldValue.isEmpty {
                chats?.busyChanged(self)
            }
        }
    }
    private var stops: [Int: () -> Void] = [:]
    private var handOffs: [Int: (Bool) -> Bool] = [:]
    private var nextStop = 0
    private var confirmations: [Int32: (confirmation: LocalAgentConfirmation, completion: (LocalAgentPendingConfirmation.Outcome) -> Void)] = [:]
    private var remoteConfirmations: [Int32: LocalAgentPendingConfirmation] = [:]
    private var sendingDrafts = Set<Int32>()
    static let confirmationTimeout: Double = LocalAgentApprovalWindow.shortWait
    private lazy var approvals: LocalAgentApprovalTracker = {
        let tracker = LocalAgentApprovalTracker(schedule: { delay, body in
            Queue.mainQueue().after(delay, body)
        })
        tracker.onShortWait = { [weak self] id, deferred in
            self?.approvalShortWaitPassed(id, deferred: deferred)
        }
        tracker.onExpire = { [weak self] id in
            self?.approvalExpired(id)
        }
        return tracker
    }()
    private var approvalNotes: [String] = []
    private let restoredVoices = AIAssistantRestoreTracker()
    private var mediaCacheObserver: NSObjectProtocol?
    private var storageUnlockObserver: NSObjectProtocol?
    private var sendingVoices: [Int32: TelegramMediaFile] = [:]
    private var sendingMedia: [Int32: Media] = [:]
    private var sentToChat: [Int32: Bool] = [:]
    private static let sendToChatData = "send_to_chat"
    public static var shareModal: ((ShareObject) -> ModalViewController?)?

    private var canSendToCompanion: Bool {
        return companionPeer.map { canSendMessagesToPeer(EnginePeer($0)) } ?? false
    }
    private let restoredAttachments = AIAssistantRestoreTracker()
    private var streaming: [Int32: String] = [:] {
        didSet { usingToolsMayHaveChanged() }
    }
    private var lastUsingTools = false
    private var versions: [Int32: UInt32] = [:]
    private var activityGroups: [Int32: [Int32]] = [:]
    private var activityAnchors: [Int32: Int32] = [:]
    private var toolDetails: [Int32: [String: (input: String, output: String)]] = [:]
    private var lastSettled: Set<Int32> = []
    private var shownGroups: [Int32: [Int32]] = [:]
    private var toolDetailOrder: [Int32] = []
    private var publishScheduled = false
    private var widgetMedia: [Int32: TelegramMediaWidget] = [:]
    private let preparedWidgets = AIAssistantWidgetPreparation()
    private var markdownPages: [MarkdownPageKey: (source: String, url: URL, page: InstantPage?)] = [:]
    private var markdownPageRequests: [(key: MarkdownPageKey, token: UUID, signal: Signal<InstantPage?, NoError>)] = []
    private var activeMarkdownPage: UUID?
    private let markdownPageDisposable = MetaDisposable()
    private struct MarkdownPageKey: Hashable {
        let id: Int32
        let attachment: Bool
    }
    private typealias ParsedInlineMarkdown = (source: String, text: String, entities: [MessageTextEntity], wantsPage: Bool, arriving: Bool, lockdown: DocumentMarkdownLockdown?)
    private var parsedMarkdown: [Int32: ParsedInlineMarkdown] = [:]
    private var inlineMarkdownRequests: [Int32: (token: UUID, request: DocumentCancellation)] = [:]
    private var inlineMarkdownPending = Set<Int32>()
    private var liveMarkdown: [Int32: (shown: ParsedInlineMarkdown, behind: CFTimeInterval?)] = [:]
    private var liveMarkdownCheckScheduled = false
    private static let liveMarkdownWait: CFTimeInterval = 0.3
    private var compactingId: Int32?
    private var widgetAsks: [Int32: Date] = [:]

    public let conversationId: Int32
    private weak var chats: AIAssistantChats?

    init(context: any AccountContextProtocol, chats: AIAssistantChats, conversation: Int32, historyDirectory: URL? = nil) {
        self.mainWindow = { [weak context] in context?.window }
        self.installProject = { [weak context] files in
            guard let context else { return }
            AIAssistantChats.installProject?(context, files)
        }
        self.conversationId = conversation
        self.chats = chats
        self.postbox = context.account.postbox
        self.accountPeerId = context.peerId
        self.accountPeer = context.myPeer ?? TelegramUser(id: context.peerId, accessHash: nil, firstName: L.aiAssistant.chatContentsYou, lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        self.history = AIAssistantHistory(directory: historyDirectory ?? chats.store.historyDirectory(conversation), persistent: chats.store.conversation(conversation)?.isTemporary != true)
        self.draft = AIAssistantComposerDraft(directory: history.directory, persistent: history.persistent)
        self.service = AIAssistantService.shared
        self.connection = service.currentConnection
        self.previewPromise = ValuePromise(AIAssistantPreview(records: history.records), ignoreRepeated: true)
        restoreComposer()
        mediaCacheObserver = NotificationCenter.default.addObserver(forName: LocalAgentPasscodeGate.didChange, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            if LocalAgentPasscodeGate.shared.isLocked {
                self.flushComposer()
                return
            }
            _ = self.history.reloadIfUnavailable()
            self.restoreHistory()
            self.unlockedComposer()
            self.recoverTurns()
            self.drainOutbox()
            self.restoredVoices.removeAll()
            self.restoredAttachments.removeAll()
            self.publish()
        }
        storageUnlockObserver = NotificationCenter.default.addObserver(forName: AIAssistantEncryptedStorage.didUnlock, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            _ = self.history.reloadIfUnavailable()
            self.restoreHistory()
            self.unlockedComposer()
            self.recoverTurns()
            self.drainOutbox()
            self.publish()
        }
        AIAssistantChatContents.storeAvatar(context)
        if chats.store.conversation(conversation)?.group != nil {
            chats.loadAgentPeers()
        }
        if let existing = chats.store.conversation(conversation), let agent = existing.agent {
            if let peer = chats.agentPeer(agent) {
                self.agentAvatarPeer = peer
            } else {
                self.agentAvatarPeer = AIAgentPeers.agentPeer(LocalAgentCustomAgent(id: agent, name: existing.title, instructions: ""), postbox: postbox)
                chats.loadAgentPeers()
            }
        }
        restoreHistory()
        if let peer = chats.store.conversation(conversation)?.peer {
            let peerId = PeerId(peer)
            disposables.add((postbox.transaction { $0.getPeer(peerId) } |> deliverOnMainQueue).start(next: { [weak self] peer in
                guard let self, let peer else {
                    return
                }
                self.conversationPeer = peer
                self.kindPipe.putNext(())
            }))
        }
        disposables.add((service.connection |> deliverOnMainQueue).start(next: { [weak self] connection in
            guard let self, self.connection != connection else {
                return
            }
            let wasOnline = self.connection.isOnline
            self.connection = connection
            self.kindPipe.putNext(())
            if wasOnline != connection.isOnline {
                self.tasksConnectionChanged(online: connection.isOnline)
            }
            if !wasOnline, connection.isOnline, let waiting = self.statusWaiting ?? self.recentOfflineCard() {
                self.statusWaiting = nil
                self.retryStatus(waiting)
            }
            if connection.isOnline {
                if !wasOnline { self.fileRetry = nil }
                self.recoverTurns()
                self.drainOutbox()
            }
        }))
        Queue.mainQueue().async { [weak self] in self?.drainOutbox() }
        var shownLockdown = AIAssistantLockdown.isOn
        lockdownDisposable.set((AIAssistantLockdown.enabled |> deliverOnMainQueue).start(next: { [weak self] locked in
            guard locked != shownLockdown else {
                return
            }
            shownLockdown = locked
            self?.lockdownChanged()
        }))
    }

    private let lockdownDisposable = MetaDisposable()

    private func lockdownChanged() {
        for record in history.records where !record.outgoing {
            bump(record.id)
        }
        publish()
    }

    func explainLockdown() {
        guard let window = window() else {
            return
        }
        verifyAlert(for: window, header: AIAssistantLockdown.explanationTitle, information: AIAssistantLockdown.explanation, ok: AIAssistantLockdown.openSettingsTitle, successHandler: { [weak self] _ in
            guard let self, let context = self.chats?.context else {
                return
            }
            AIAssistantChats.openLockdownSettings?(context)
        })
    }

    private func tasksConnectionChanged(online: Bool) {
        guard !runningTasks.isEmpty else {
            return
        }
        if online {
            reconcileTasks()
            return
        }
        for task in runningTasks where backgroundCards[task] != nil {
            taskProgress(["task": task, "state": "running", "progress": ["type": "status", "text": L.aiAssistant.chatContentsAgentOffline, "reset": true]])
        }
    }

    private func reconcileTasks() {
        let running = runningTasks
        disposables.add((service.perform { $0.tasks() } |> deliverOnMainQueue).start(next: { [weak self] tasks in
            guard let self else {
                return
            }
            for task in running where self.runningTasks.contains(task) {
                let state: String
                switch tasks.first(where: { $0.id == task })?.status {
                case .running:
                    continue
                case .finished:
                    state = "done"
                case .stopped:
                    state = "stopped"
                default:
                    state = "failed"
                }
                if self.backgroundCards[task] != nil {
                    self.taskProgress(["task": task, "state": state])
                } else {
                    self.runningTasks.remove(task)
                    if let record = self.history.records.last(where: { $0.widget?.data.flatMap(AIAssistantActivityWidget.task) == task }), let data = record.widget?.data.flatMap({ AIAssistantActivityWidget.settled($0, state: state) }) {
                        self.updateActivity(record.id, data: data)
                    }
                    self.kindPipe.putNext(())
                    self.publish()
                }
            }
            self.scheduleReconcile()
        }))
    }

    private func restoreHistory() {
        guard !restoredHistory, history.isStorageAvailable, !LocalAgentPasscodeGate.shared.isLocked else { return }
        restoredHistory = true
        history.upgradeVideos()
        for record in history.records where AIAssistantChatContents.isCompactCard(record) && record.kind != .summary && record.widget?.data?.contains("\"running\"") == true {
            history.update(id: record.id) { $0.widget?.data = AIAssistantCompactWidget.data(state: "failed", count: 0, error: L.aiAssistant.chatContentsCompactionInterrupted) }
        }
        let empty = history.records.filter { !$0.outgoing && $0.kind == .text && $0.text.isEmpty && $0.widget == nil && $0.attachment == nil && $0.voice == nil && $0.speaker == nil && $0.draft == nil }
        var resumable: [String: (activity: Int32?, placeholder: Int32?, started: TimeInterval?)] = [:]
        if let last = empty.last(where: { $0.turn != nil }), let turn = last.turn {
            resumable[turn] = (nil, last.id, nil)
        }
        let abandoned = empty.filter { record in record.turn.map { resumable[$0]?.placeholder != record.id } ?? true }
        if !abandoned.isEmpty {
            removeRecords(Set(abandoned.map(\.id)))
        }
        for record in history.records where AIAssistantChatContents.isLegacyStop(record) {
            history.update(id: record.id) {
                $0.kind = .text
                $0.text = ""
                $0.widget = AIAssistantActivityWidget.stopped(start: 0, end: 0, continueAfter: nil)
            }
        }
        restoreApprovals()
        for record in history.records where record.draft?.state == .pending && (record.draft?.direct != true || record.draft?.peer == nil) {
            history.update(id: record.id) { $0.draft?.state = .expired }
        }
        var backgroundRecords: [(record: Int32, task: Int)] = []
        for record in history.records where record.widget.map({ AIAssistantActivityWidget.isActivity($0.html) }) == true {
            if let task = record.widget?.data.flatMap(AIAssistantActivityWidget.task) {
                if record.widget?.data.flatMap(AIAssistantActivityWidget.isRunning) == true {
                    backgroundRecords.append((record.id, task))
                }
                continue
            }
            if let turn = record.turn, let data = record.widget?.data, AIAssistantActivityWidget.isRunning(data) {
                let started = ((try? JSONSerialization.jsonObject(with: Data(data.utf8))) as? [String: Any])?["start"].flatMap { ($0 as? NSNumber)?.doubleValue }
                resumable[turn] = (record.id, resumable[turn]?.placeholder, started)
                continue
            }
            if let data = record.widget?.data.flatMap(AIAssistantActivityWidget.interrupted) {
                history.update(id: record.id) { $0.widget?.data = data }
            }
        }
        if !resumable.isEmpty {
            for (_, value) in resumable {
                if let placeholder = value.placeholder {
                    streaming[placeholder] = ""
                }
            }
            resumeTurns(resumable.map { TurnResume(turn: $0.key, activity: $0.value.activity, placeholder: $0.value.placeholder, started: $0.value.started) })
        }
        for record in history.records where AIAssistantChatContents.isCompactCard(record) && (record.widget?.data?.utf8.count ?? 0) > AIAssistantWidgetData.maxBytes {
            let data = record.widget?.data.map(AIAssistantCompactWidget.refit)
            history.update(id: record.id) { $0.widget?.data = data }
        }
        if history.isStorageAvailable && history.records.isEmpty && conversationId == AIAssistantConversation.mainId {
            history.append(outgoing: false, text: AIAssistantChatContents.welcomeText)
            previewPromise.set(AIAssistantPreview(records: history.records))
        }
        if !backgroundRecords.isEmpty {
            disposables.add((service.perform { $0.tasks() } |> deliverOnMainQueue).start(next: { [weak self] tasks in
                self?.settleBackground(backgroundRecords, tasks: tasks)
            }))
        }
        if history.records.contains(where: { AIAssistantLoopWidget.card($0).map { !$0.ended } ?? false }) {
            Queue.mainQueue().async { [weak self] in
                self?.refreshLoops()
            }
        }
    }

    private var reconcileScheduled = false

    private func scheduleReconcile() {
        guard !runningTasks.isEmpty, !reconcileScheduled else {
            return
        }
        reconcileScheduled = true
        Queue.mainQueue().after(60) { [weak self] in
            guard let self else {
                return
            }
            self.reconcileScheduled = false
            if self.connection.isOnline {
                self.reconcileTasks()
            } else {
                self.scheduleReconcile()
            }
        }
    }

    deinit {
        if let mediaCacheObserver { NotificationCenter.default.removeObserver(mediaCacheObserver) }
        if let storageUnlockObserver { NotificationCenter.default.removeObserver(storageUnlockObserver) }
        disposables.dispose()
        loopsDisposable.dispose()
        lockdownDisposable.dispose()
        markdownPageDisposable.dispose()
        for value in inlineMarkdownRequests.values { value.request.cancel() }
        thinkingTimer?.invalidate()
        loopPoll?.invalidate()
    }

    private struct Shared {
        var kind: ChatCustomContentsKind
        var records: [AIAssistantRecord] = []
        var streaming: [Int32: String] = [:]
        var toolDetails: [Int32: [String: (input: String, output: String)]] = [:]
        var runningTasks: Set<Int> = []
        var activeGoalRecords: Set<Int32> = []
        var answering = false
        var confirmations = Set<Int32>()
        var sendingDrafts = Set<Int32>()
        var sendTarget: Peer?
        var speakerPeers: [String: Peer] = [:]
        var group: Int?
        var thinkingAgents: [Int32: [Int]] = [:]
        var isChat = false
        var activityGroups: [Int32: [Int32]] = [:]
    }

    private let shared = Atomic<Shared>(value: Shared(kind: .aiAssistant(title: AIAssistantChatContents.title, status: "")))

    private func share() {
        let next = Shared(kind: liveKind, records: history.records, streaming: streaming, toolDetails: toolDetails, runningTasks: runningTasks, activeGoalRecords: activeGoalRecords, answering: isAnswering, confirmations: Set(confirmations.keys), sendingDrafts: sendingDrafts, sendTarget: canSendToCompanion ? companionPeer : nil, speakerPeers: speakerPeers, group: group, thinkingAgents: thinkingRuns().agents, isChat: chatPeer != nil, activityGroups: activityGroups)
        _ = shared.swap(next)
    }

    private func read<T>(_ live: () -> T, shared value: (Shared) -> T) -> T {
        if Thread.isMainThread {
            return live()
        }
        return shared.with { value($0) }
    }

    public var kind: ChatCustomContentsKind {
        if Thread.isMainThread {
            return liveKind
        }
        return shared.with { $0.kind }
    }

    private var liveKind: ChatCustomContentsKind {
        let status: String
        if compactingId != nil && connection.isOnline {
            status = companion == nil ? L.aiAssistant.chatContentsCompacting : L.aiAssistant.chatContentsAssistantCompacting
        } else if pending > 0 && connection.isOnline, let liveStatus {
            status = liveStatus
        } else if pending > 0 && connection.isOnline {
            let typing = streaming.values.contains { !$0.isEmpty }
            status = typing ? L.aiAssistant.chatContentsTyping : AIAssistantChatContents.thinkingWords[thinkingWord % AIAssistantChatContents.thinkingWords.count] + "…"
        } else if isTemporary && connection.isOnline {
            status = L.aiAssistant.chatContentsTemporaryStatus
        } else if attachment != nil && connection.isOnline {
            status = L.aiAssistant.chatContentsSelectedWindow
        } else if companion != nil && connection.isOnline {
            let agents = chatPeer.map { chats?.chatAgents($0).count ?? 0 } ?? 0
            status = agents == 0 ? L.aiAssistant.chatContentsAssistant : L.aiAssistant.chatContentsAgents(agents)
        } else if connection.isOnline, let members = groupMembers {
            status = L.aiAssistant.chatContentsAgents(members)
        } else {
            status = connection.chatStatusText
        }
        let conversation = chats?.store.conversation(conversationId)
        let title: String
        if let attachment {
            title = attachment.chipLabel
        } else {
            title = [conversation?.title ?? AIAssistantChatContents.title, conversation?.project, place].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " • ")
        }
        return .aiAssistant(title: title, status: status)
    }

    public var thinkingStatus: String? {
        guard pending > 0 else {
            return nil
        }
        let word = liveStatus.map { $0.hasSuffix("…") ? String($0.dropLast()) : $0 } ?? AIAssistantChatContents.thinkingWords[thinkingWord % AIAssistantChatContents.thinkingWords.count]
        return word.prefix(1).uppercased() + word.dropFirst()
    }

    public var isWorking: Bool {
        return (pending > 0 || compactingId != nil) && connection.isOnline
    }

    public var companion: Peer?

    static let thinkingWords = [L.aiAssistant.chatContentsThinkingWordThinking, L.aiAssistant.chatContentsThinkingWordPondering, L.aiAssistant.chatContentsThinkingWordPercolating, L.aiAssistant.chatContentsThinkingWordMullingItOver, L.aiAssistant.chatContentsThinkingWordUntangling, L.aiAssistant.chatContentsThinkingWordConnectingTheDots, L.aiAssistant.chatContentsThinkingWordBrewingIdeas, L.aiAssistant.chatContentsThinkingWordCogitating, L.aiAssistant.chatContentsThinkingWordSynthesizing, L.aiAssistant.chatContentsThinkingWordRuminating, L.aiAssistant.chatContentsThinkingWordNoodling, L.aiAssistant.chatContentsThinkingWordConjuring, L.aiAssistant.chatContentsThinkingWordDeliberating, L.aiAssistant.chatContentsThinkingWordMusing, L.aiAssistant.chatContentsThinkingWordCrunching, L.aiAssistant.chatContentsThinkingWordWeavingThoughts, L.aiAssistant.chatContentsThinkingWordPiecingItTogether, L.aiAssistant.chatContentsThinkingWordSpelunking, L.aiAssistant.chatContentsThinkingWordDistilling, L.aiAssistant.chatContentsThinkingWordContemplating]
    private var thinkingWord = 0
    private var thinkingTimer: Foundation.Timer?

    private func startThinkingWords() {
        thinkingWord = 0
        thinkingTimer?.invalidate()
        let timer = Foundation.Timer(timeInterval: 3.2, repeats: true) { [weak self] _ in
            guard let self else {
                return
            }
            let count = AIAssistantChatContents.thinkingWords.count
            self.thinkingWord = (self.thinkingWord + 1 + Int.random(in: 0 ..< count - 1)) % count
            if self.liveStatus == nil, !self.streaming.values.contains(where: { !$0.isEmpty }) {
                self.kindPipe.putNext(())
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        thinkingTimer = timer
    }

    private func stopThinkingWords() {
        thinkingTimer?.invalidate()
        thinkingTimer = nil
    }

    private var liveStatus: String? {
        didSet {
            if liveStatus != oldValue {
                kindPipe.putNext(())
                usingToolsMayHaveChanged()
            }
        }
    }

    private func usingToolsMayHaveChanged() {
        let value = isUsingTools
        guard value != lastUsingTools else {
            return
        }
        lastUsingTools = value
        if !isMotionLab {
            chats?.usingToolsChanged()
        }
    }

    var switchHint: String? {
        didSet {
            if switchHint != oldValue {
                kindPipe.putNext(())
            }
        }
    }
    private var conversationPeer: Peer?

    public var place: String? {
        didSet {
            if place != oldValue {
                kindPipe.putNext(())
            }
        }
    }

    private let attachmentRevision = ValuePromise<Int>(0, ignoreRepeated: false)
    private var attachmentRevisionCounter: Int = 0

    public var attachment: AIAssistantAttachment? {
        didSet {
            if attachment == nil, oldValue != nil {
                place = nil
            }
            attachmentRevisionCounter &+= 1
            attachmentRevision.set(attachmentRevisionCounter)
            if attachment?.key != oldValue?.key || attachment?.chipTitle != oldValue?.chipTitle {
                kindPipe.putNext(())
            }
        }
    }

    var speakerPeers: [String: Peer] = [:]
    private var syntheticSpeakers: [String: Peer] = [:]

    func liveWidget(_ id: Int32?, html: String, data: String) -> Int32 {
        if let id, history.records.contains(where: { $0.id == id }) {
            updateActivity(id, data: data)
            schedulePublish()
            return id
        }
        let record = history.append(outgoing: false, text: "", widget: AIAssistantRecord.Widget(html: html, width: 0, height: 0, name: L.aiAssistant.chatContentsLiveTranscript, data: data))
        publish()
        return record.id
    }

    private var growingLines = Set<Int32>()

    func speakerLine(_ id: Int32?, speaker: String, text: String) -> Int32 {
        if let id, history.records.contains(where: { $0.id == id }) {
            history.update(id: id) { $0.text = text }
            bump(id)
            schedulePublish()
            return id
        }
        for previous in growingLines {
            bump(previous)
        }
        growingLines.removeAll()
        let record = history.append(outgoing: false, text: text, speaker: speaker)
        growingLines.insert(record.id)
        chats?.touched(conversationId, text: speaker + ": " + text)
        publish()
        return record.id
    }

    func endSpeakerLines() {
        guard !growingLines.isEmpty else {
            return
        }
        for previous in growingLines {
            bump(previous)
        }
        growingLines.removeAll()
        publish()
    }

    public func sideAction(_ message: Message) -> ChatCustomSideAction? {
        let id = recordId(message.id)
        let records = read({ history.records }, shared: { $0.records })
        guard let record = records.first(where: { $0.id == id }), !record.outgoing else {
            return nil
        }
        if let card = AIAssistantStatusWidget.card(record) {
            return statusActions(id, card: card)
        }
        if let card = AIAssistantLoopWidget.card(record) {
            guard !card.ended else {
                return nil
            }
            return ChatCustomSideAction(buttons: [ChatCustomSideAction.Button(symbol: "stop.fill", state: .ready, label: L.aiAssistant.chatContentsStopLoop, invoke: { [weak self] in
                self?.stopLoop(card.id)
            })])
        }
        if let card = AIAssistantPlanWidget.card(record, ready: { [weak self] in
            guard let self else { return }
            self.bump(id)
            self.publish()
        }) {
            return planActions(id, card: card)
        }
        let forward = ChatCustomSideAction.Button(symbol: "arrowshape.turn.up.right.fill", state: .ready, label: L.aiAssistant.chatContentsForward, invoke: { [weak self] in
            self?.forwardRecord(id)
        })
        if let draft = record.draft {
            let confirming = read({ confirmations[id] != nil }, shared: { $0.confirmations.contains(id) })
            let direct = !confirming && draft.direct == true && draft.peer != nil
            let pending = (confirming || direct) && draft.state == .pending
            let sending = direct && read({ sendingDrafts.contains(id) }, shared: { $0.sendingDrafts.contains(id) })
            let messageId = message.id
            let send: ChatCustomSideAction.Button
            switch draft.state {
            case .pending where sending:
                send = ChatCustomSideAction.Button(symbol: "paperplane.fill", state: .working, label: L.aiAssistant.chatContentsSending, invoke: {})
            case .pending where direct:
                send = ChatCustomSideAction.Button(symbol: "paperplane.fill", state: .ready, label: L.aiAssistant.chatContentsSend, invoke: { [weak self] in
                    self?.sendDraft(id, messageId: messageId)
                })
            case .pending where pending && draft.peer != nil:
                send = ChatCustomSideAction.Button(symbol: "paperplane.fill", state: .ready, label: L.aiAssistant.chatContentsSend, invoke: { [weak self] in
                    self?.openDraft(id)
                })
            case .pending where pending:
                send = ChatCustomSideAction.Button(symbol: "paperplane.fill", state: .ready, label: L.aiAssistant.chatContentsSend, invoke: { [weak self] in
                    self?.resolveConfirmation(id, approved: true, state: .approved)
                })
            case .sent where draft.scheduled == true:
                send = ChatCustomSideAction.Button(symbol: "calendar", state: .done, label: L.aiAssistant.chatContentsScheduled, invoke: {})
            case .sent:
                send = ChatCustomSideAction.Button(symbol: "checkmark", state: .done, label: L.aiAssistant.chatContentsSent, invoke: {})
            case .opened:
                send = ChatCustomSideAction.Button(symbol: "square.and.pencil", state: .done, label: L.aiAssistant.chatContentsInChat, invoke: { [weak self] in
                    self?.openDraft(id)
                })
            case .declined:
                send = ChatCustomSideAction.Button(symbol: "xmark", state: .unavailable, label: L.aiAssistant.chatContentsNotSent, invoke: {})
            case .pending, .expired:
                send = ChatCustomSideAction.Button(symbol: "clock", state: .unavailable, label: L.aiAssistant.chatContentsExpired, invoke: {})
            }
            let always = record.always?.offer?.label
            return ChatCustomSideAction(buttons: [send, forward], menu: { [weak self] in
                guard pending, !sending else {
                    return []
                }
                if direct {
                    var items: [ContextMenuItem] = [
                        ContextMenuItem(L.aiAssistant.chatContentsSendNowTo(draft.chat), handler: {
                            self?.sendDraft(id, messageId: messageId)
                        }, itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_forward")),
                        ContextMenuItem(L.aiAssistant.chatContentsOpenInChat, handler: {
                            self?.openDraft(id)
                        }, itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_edit")),
                        ContextMenuItem(L.aiAssistant.chatContentsDoNotSend, handler: {
                            self?.declineDraft(id)
                        }, itemMode: .destruct, itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_delete"))
                    ]
                    if let always {
                        items.insert(ContextMenuItem(always, handler: {
                            self?.chooseAlways(id)
                            self?.sendDraft(id, messageId: messageId)
                        }, itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_forward")), at: 1)
                    }
                    return items
                }
                var items: [ContextMenuItem] = [
                    ContextMenuItem(L.aiAssistant.chatContentsSendNowTo(draft.chat), handler: {
                        self?.resolveConfirmation(id, approved: true, state: .approved)
                    }, itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_forward")),
                    ContextMenuItem(L.aiAssistant.chatContentsDoNotSend, handler: {
                        self?.resolveConfirmation(id, approved: false, state: .declined)
                    }, itemMode: .destruct, itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_delete"))
                ]
                if let always {
                    items.insert(ContextMenuItem(always, handler: {
                        self?.answerApproval(id, approved: true, always: true)
                    }, itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_forward")), at: 1)
                }
                return items
            })
        }
        guard record.attachment != nil else {
            return nil
        }
        guard let target = read({ canSendToCompanion ? companionPeer : nil }, shared: { $0.sendTarget }) else {
            return ChatCustomSideAction(buttons: [forward])
        }
        let messageId = message.id
        let sending = read({ sendingDrafts.contains(id) }, shared: { $0.sendingDrafts.contains(id) })
        let send: ChatCustomSideAction.Button
        if record.sentTo != nil {
            send = ChatCustomSideAction.Button(symbol: "checkmark", state: .done, label: L.aiAssistant.chatContentsSent, invoke: {})
        } else if sending {
            send = ChatCustomSideAction.Button(symbol: "paperplane.fill", state: .working, label: L.aiAssistant.chatContentsSending, invoke: {})
        } else {
            send = ChatCustomSideAction.Button(symbol: "paperplane.fill", state: .ready, label: L.aiAssistant.chatContentsSend, invoke: { [weak self] in
                self?.sendAttachment(id, messageId: messageId, to: target)
            })
        }
        return ChatCustomSideAction(buttons: [send, forward], menu: { [weak self] in
            guard record.sentTo == nil, !sending else {
                return []
            }
            return [
                ContextMenuItem(L.aiAssistant.chatContentsSendNowTo(target.displayTitle), handler: {
                    self?.sendAttachment(id, messageId: messageId, to: target)
                }, itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_forward")),
                ContextMenuItem(L.aiAssistant.chatContentsEditBeforeSending, handler: {
                    self?.compose(id, in: target.id)
                }, itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_edit"))
            ]
        })
    }

    private func sendAttachment(_ id: Int32, messageId: MessageId, to target: Peer) {
        guard !sendingDrafts.contains(id), let record = history.records.first(where: { $0.id == id }), record.attachment != nil, record.sentTo == nil else {
            return
        }
        guard let object = forwardObject([messageId]) else {
            return
        }
        sendingDrafts.insert(id)
        bump(id)
        publish()
        let title = target.displayTitle
        _ = (object.perform(to: [target.id], threadId: nil) |> deliverOnMainQueue).start(error: { [weak self] error in
            guard let self else {
                return
            }
            self.sendingDrafts.remove(id)
            self.bump(id)
            self.publish()
            if let window = self.chats?.context.window {
                showModalText(for: window, text: error.isEmpty ? L.aiAssistant.chatContentsCouldNotSend(title) : error)
            }
        }, completed: { [weak self] in
            guard let self else {
                return
            }
            self.sendingDrafts.remove(id)
            self.history.update(id: id) { $0.sentTo = title }
            self.bump(id)
            self.publish()
        })
    }

    public func isThinking(_ message: Message) -> Bool {
        let id = recordId(message.id)
        return message.flags.contains(.Incoming) && read({ streaming[id] }, shared: { $0.streaming[id] })?.isEmpty == true
    }

    public func isStreaming(_ message: Message) -> Bool {
        let id = recordId(message.id)
        return message.flags.contains(.Incoming) && read({ streaming[id] }, shared: { $0.streaming[id] }) != nil
    }

    private func refuseWebWidget() {
        Queue.mainQueue().async { [weak self] in
            if let window = self?.chats?.context.window {
                showModalText(for: window, text: LocalWebWidget.refusal)
            }
        }
    }

    public func dissolvesOnRemoval(_ id: MessageId) -> Bool {
        let record = recordId(id)
        guard lastSettled.contains(record) else {
            return false
        }
        return (shownGroups[record] ?? [record]).allSatisfy(lastSettled.contains)
    }

    private enum LoomGate: Equatable {
        case none
        case ready
        case failed
        case pending
    }

    private let installProject: ([String: String]) -> Void

    static func loomSpec(_ widget: AIAssistantRecord.Widget, source: String) -> Result<LoomWidgetPayload.Spec, LoomWidgetPayload.Rejection> {
        guard let files = widget.plugin, let entry = widget.pluginEntry else {
            return LoomWidgetPayload.parse(source: source, version: widget.loomVersion ?? 1, stateJSON: widget.loomState)
        }
        return LoomWidgetPayload.parse(entry: entry, files: files.filter { LoomWidgetPackage.validPath($0.key) }, version: widget.loomVersion ?? 1, stateJSON: widget.loomState)
    }

    private let loomLock = NSLock()
    private var loomCompiles = Set<String>()
    private var loomFailures = Set<String>()
    private var loomReady: [Int32: String] = [:]

    private func loomGate(_ record: AIAssistantRecord) -> LoomGate {
        guard let widget = record.widget, let source = widget.loom, !AIAssistantLockdown.isOn else { return .none }
        let files = widget.plugin.map { $0.sorted { $0.key < $1.key }.map { $0.key + "\u{0}" + $0.value }.joined(separator: "\u{0}") } ?? ""
        let key = source + "\u{0}" + (widget.loomState ?? "") + "\u{0}\(widget.loomVersion ?? 1)" + "\u{0}" + files
        loomLock.lock()
        let known = loomReady[record.id] == key
        loomLock.unlock()
        if known { return .ready }
        let hidden: LoomGate = record.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .pending : .failed
        guard case let .success(spec) = Self.loomSpec(widget, source: source) else { return hidden }
        loomLock.lock()
        let failed = loomFailures.contains(spec.key)
        loomLock.unlock()
        if failed { return hidden }
        switch LoomWidgetCompiler.shared.cached(spec.key) {
        case let .ready(document)?:
            guard Thread.isMainThread else { return .ready }
            for width in LoomWidgetLayout.knownWidths {
                _ = LoomWidgetLayout.measure(document, source: spec.key, state: spec.state, width: width, fixed: CGFloat(widget.height), theme: .light, locale: appCurrentLanguage.languageCode)
            }
            loomLock.lock()
            loomReady[record.id] = key
            loomLock.unlock()
            return .ready
        case .failed?:
            return hidden
        case nil:
            loomLock.lock()
            let starts = loomCompiles.insert(spec.key).inserted
            loomLock.unlock()
            if starts {
                let id = record.id
                LoomWidgetCompiler.shared.document(spec.package) { [weak self] outcome in
                    guard let self else { return }
                    self.loomLock.lock()
                    self.loomCompiles.remove(spec.key)
                    if case .failed = outcome {
                        self.loomFailures.insert(spec.key)
                    }
                    self.loomLock.unlock()
                    #if DEBUG
                    if case let .failed(message) = outcome {
                        NSLog("AIAssistant: Loom widget \(id) failed to compile: \(message)")
                    }
                    #endif
                    self.bump(id)
                    self.publish()
                }
            }
            return .pending
        }
    }

    public func loomWidget(_ message: Message) -> ChatCustomLoomWidget? {
        guard !AIAssistantLockdown.isOn else {
            return nil
        }
        let id = recordId(message.id)
        let records = read({ history.records }, shared: { $0.records })
        guard let widget = records.first(where: { $0.id == id })?.widget, let source = widget.loom else {
            return nil
        }
        return ChatCustomLoomWidget(source: source, version: widget.loomVersion ?? 1, state: widget.loomState, width: CGFloat(widget.width), height: CGFloat(widget.height),
                                    canRequest: widget.name != nil && !widget.isPlugin, entry: widget.pluginEntry, files: widget.plugin ?? [:], project: widget.project)
    }

    public func installLoomWidget(_ message: Message) {
        guard !AIAssistantLockdown.isOn else {
            return
        }
        let id = recordId(message.id)
        let records = read({ history.records }, shared: { $0.records })
        guard let widget = records.first(where: { $0.id == id })?.widget, widget.isPlugin, let files = widget.plugin else {
            return
        }
        installProject(files)
    }

    public func activity(_ message: Message) -> ChatCustomActivity? {
        let id = recordId(message.id)
        let records = read({ history.records }, shared: { $0.records })
        guard let widget = records.first(where: { $0.id == id })?.widget, let data = widget.data else {
            return nil
        }
        if AIAssistantCompactWidget.isCompact(widget.html) {
            let point = concealPoint(records)
            let earlier = point.flatMap { records[$0].id == id ? $0 : nil } ?? 0
            return AIAssistantCompactWidget.activity(data, earlier: earlier, showsEarlier: showsEarlier, concealing: concealing == id)
        }
        guard AIAssistantActivityWidget.isActivity(widget.html) else {
            return nil
        }
        let tasks = read({ runningTasks }, shared: { $0.runningTasks })
        let answering = read({ isAnswering }, shared: { $0.answering })
        let goals = read({ activeGoalRecords }, shared: { $0.activeGoalRecords })
        let group = read({ activityGroups[id] }, shared: { $0.activityGroups[id] })
        func canStop(_ member: Int32, _ data: String) -> Bool {
            return goals.contains(member) || (AIAssistantActivityWidget.task(data).map { tasks.contains($0) } ?? answering)
        }
        func details(_ member: Int32) -> [String: (input: String, output: String)] {
            let stored = records.first(where: { $0.id == member })?.widget?.io
            return AIAssistantActivity.details(stored: stored).merging(read({ toolDetails[member] }, shared: { $0.toolDetails[member] }) ?? [:]) { $1 }
        }
        if let group, group.count > 1 {
            let members = activityMembers(group, records: records)
            guard let merged = AIAssistantActivityRuns.merge(members.map(\.data)), let live = AIAssistantActivityRuns.liveMember(members), let liveData = members.first(where: { $0.id == live })?.data else {
                return nil
            }
            let allDetails = members.reduce(into: [String: (input: String, output: String)]()) { result, member in
                result.merge(details(member.id)) { $1 }
            }
            let canContinue = !answering && records.last?.id == members.last?.id
            return AIAssistantActivityWidget.activity(merged, canStop: canStop(live, liveData), canContinue: canContinue, details: allDetails)
        }
        let canContinue = !answering && records.last?.id == id
        return AIAssistantActivityWidget.activity(data, canStop: canStop(id, data), canContinue: canContinue, details: details(id))
    }

    private func moveToolDetails(from old: Int32, to new: Int32) {
        guard let details = toolDetails.removeValue(forKey: old) else {
            return
        }
        toolDetails[new] = details
        toolDetailOrder = toolDetailOrder.map { $0 == old ? new : $0 }
    }

    private func storeToolDetails(_ id: Int32, _ details: (key: String, input: String, output: String)) {
        if toolDetails[id] == nil {
            toolDetailOrder.append(id)
            if toolDetailOrder.count > 40 {
                toolDetails.removeValue(forKey: toolDetailOrder.removeFirst())
            }
        }
        toolDetails[id, default: [:]][details.key] = (details.input, details.output)
        bump(id)
        schedulePublish()
    }

    public static var composeInChat: ((any AccountContextProtocol, PeerId, URL?, String) -> Void)?
    public static var pickChat: ((any AccountContextProtocol, Window, @escaping (PeerId) -> Void) -> Void)?

    private func recordFile(_ record: AIAssistantRecord) -> URL? {
        if let attachment = record.attachment, !attachment.fileName.isEmpty {
            guard FileManager.default.fileExists(atPath: history.attachmentURL(attachment).path) else {
                return nil
            }
            return history.namedAttachmentURL(attachment)
        }
        if let voice = record.voice {
            let url = history.voiceURL(voice)
            return FileManager.default.fileExists(atPath: url.path) ? url : nil
        }
        return nil
    }

    private func compose(_ id: Int32, in peerId: PeerId) {
        guard let context = chats?.context, let record = history.records.first(where: { $0.id == id }), let composeInChat = AIAssistantChatContents.composeInChat else {
            return
        }
        if record.widget?.isWeb == true {
            refuseWebWidget()
            return
        }
        let text = record.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let file = recordFile(record)
        if file == nil, text.isEmpty {
            return
        }
        AIFloatingAssistant.closeAll()
        composeInChat(context, peerId, file, text)
    }

    private func openDraft(_ id: Int32) {
        guard let record = history.records.first(where: { $0.id == id }), let draft = record.draft, let peer = draft.peer else {
            return
        }
        if let pending = confirmations.removeValue(forKey: id) {
            history.update(id: id) { $0.draft?.state = .opened }
            bump(id)
            publish()
            pending.completion(.declined)
        } else if draft.direct == true, draft.state == .pending, !sendingDrafts.contains(id) {
            history.update(id: id) { $0.draft?.state = .opened }
            bump(id)
            publish()
        }
        compose(id, in: PeerId(peer))
    }

    private func sendStoredDraft(_ id: Int32) {
        guard confirmations[id] == nil, !sendingDrafts.contains(id), let context = chats?.context, let record = history.records.first(where: { $0.id == id }), let draft = record.draft, draft.state == .pending, draft.direct == true, draft.peer != nil, draft.tool != nil else {
            return
        }
        sendingDrafts.insert(id)
        bump(id)
        publish()
        LocalAgentActionService.shared.sendDraft(draft, file: recordFile(record), context: context, chatKey: chatKey, agent: record.agent) { [weak self] result in
            switch result {
            case let .success(value):
                self?.draftSent(id, chat: draft.chat, failure: nil, scheduled: (value as? [String: Any])?["scheduled_for"] != nil)
            case let .failure(error):
                self?.draftSent(id, chat: draft.chat, failure: L.aiAssistant.chatContentsCouldNotSendWithError(draft.chat, error.text), reason: error.text)
            }
        }
    }

    private func sendDraft(_ id: Int32, messageId: MessageId) {
        guard confirmations[id] == nil, !sendingDrafts.contains(id), let record = history.records.first(where: { $0.id == id }), let draft = record.draft, draft.state == .pending, draft.direct == true, let peer = draft.peer else {
            return
        }
        if draft.tool != nil {
            sendStoredDraft(id)
            return
        }
        guard let object = forwardObject([messageId]) else {
            return
        }
        sendingDrafts.insert(id)
        bump(id)
        publish()
        _ = (object.perform(to: [PeerId(peer)], threadId: nil) |> deliverOnMainQueue).start(error: { [weak self] error in
            self?.draftSent(id, chat: draft.chat, failure: error)
        }, completed: { [weak self] in
            self?.draftSent(id, chat: draft.chat, failure: nil)
        })
    }

    private func draftSent(_ id: Int32, chat: String, failure: String?, scheduled: Bool = false, reason: String? = nil) {
        sendingDrafts.remove(id)
        settleDeferredDraft(id, approved: true, failure: failure == nil ? nil : (reason ?? failure))
        if let failure {
            if let window = chats?.context.window {
                showModalText(for: window, text: failure.isEmpty ? L.aiAssistant.chatContentsCouldNotSend(chat) : failure)
            }
        } else {
            history.update(id: id) {
                $0.draft?.state = .sent
                if scheduled {
                    $0.draft?.scheduled = true
                }
            }
        }
        bump(id)
        publish()
    }

    private func declineDraft(_ id: Int32) {
        guard confirmations[id] == nil, !sendingDrafts.contains(id), history.records.first(where: { $0.id == id })?.draft?.state == .pending else {
            return
        }
        history.update(id: id) { $0.draft?.state = .declined }
        settleDeferredDraft(id, approved: false, failure: nil)
        bump(id)
        publish()
    }

    private func forwardRecord(_ id: Int32) {
        if history.records.first(where: { $0.id == id })?.widget?.isWeb == true {
            refuseWebWidget()
            return
        }
        guard let context = chats?.context, let pickChat = AIAssistantChatContents.pickChat else {
            return
        }
        let window = (NSApp.keyWindow as? Window) ?? context.window
        pickChat(context, window) { [weak self] peerId in
            self?.compose(id, in: peerId)
        }
    }

    public func authorAvatarPeers(_ message: Message) -> [Peer] {
        let id = recordId(message.id)
        let records = read({ history.records }, shared: { $0.records })
        let record = records.first(where: { $0.id == id })
        if record?.draft != nil {
            return []
        }
        if record?.sender != nil {
            return message.author.map { [$0] } ?? []
        }
        if record?.agent != nil, showsAgentAuthors {
            let thinking = read({ thinkingAgents[id] }, shared: { $0.thinkingAgents[id] })?.compactMap { message.peers[AIAgentPeers.agentPeerId($0)] } ?? []
            if !thinking.isEmpty {
                return thinking
            }
            return message.author.map { [$0] } ?? []
        }
        guard let speaker = record?.speaker else {
            return []
        }
        let names = speaker.components(separatedBy: " & ")
        if Thread.isMainThread {
            return names.map(speakerPeer)
        }
        let known = shared.with { $0.speakerPeers }
        return names.map { known[$0] ?? AIAssistantChatContents.syntheticSpeaker($0) }
    }

    public func showsAuthor(_ message: Message) -> Bool {
        guard message.flags.contains(.Incoming) else {
            return false
        }
        let id = recordId(message.id)
        guard let record = read({ history.records }, shared: { $0.records }).first(where: { $0.id == id }) else {
            return false
        }
        if record.draft != nil || record.sender != nil {
            return true
        }
        return showsAgentAuthors && record.agent != nil && !isThinking(message)
    }

    public func openAuthor(_ peerId: PeerId) -> Bool {
        guard Thread.isMainThread else {
            return false
        }
        if syntheticSpeakers.values.contains(where: { $0.id == peerId }) {
            return true
        }
        let senders = history.records.compactMap(\.sender)
        if peerId == AIAssistantChatContents.peerId, senders.contains(where: { $0.agent == nil }) {
            return true
        }
        guard group != nil || senders.contains(where: { $0.agent.map(AIAgentPeers.agentPeerId) == peerId }), let chats else {
            return false
        }
        return chats.openProfile(peerId: peerId, for: window())
    }

    private var agentAuthors: [Int: Peer] = [:]
    private var thinkingAgents: [Int32: [Int]] = [:]

    private func thinkingRuns() -> AIAssistantThinkingRuns {
        guard group != nil else {
            return AIAssistantThinkingRuns()
        }
        return AIAssistantHistory.thinkingRuns(history.records, thinking: { [streaming] record in
            !record.outgoing && record.speaker == nil && record.draft == nil && record.kind != .error && record.kind != .summary && streaming[record.id]?.isEmpty == true
        })
    }

    private func agentAuthor(_ agent: Int, name: String?) -> Peer {
        if let peer = chats?.agentPeer(agent) {
            return peer
        }
        if let peer = agentAuthors[agent] {
            return peer
        }
        let peer = AIAgentPeers.agentPeer(LocalAgentCustomAgent(id: agent, name: name ?? L.aiAssistant.chatContentsAgent, instructions: ""), postbox: postbox)
        agentAuthors[agent] = peer
        chats?.loadAgentPeers()
        return peer
    }

    func agentName(_ agent: Int) -> String {
        return chats?.agentName(agent) ?? history.records.last(where: { $0.agent == agent && $0.agentName != nil })?.agentName ?? L.aiAssistant.chatContentsAgent
    }

    var group: Int? {
        return chats?.store.conversation(conversationId)?.group
    }

    var chatPeer: Int64? {
        return chats?.store.conversation(conversationId)?.peer
    }

    private var showsAgentAuthors: Bool {
        return read({ group != nil || chatPeer != nil }, shared: { $0.group != nil || $0.isChat })
    }

    public var headerAgentPeers: [Peer] {
        guard Thread.isMainThread, let chatPeer else {
            return []
        }
        return chats?.chatAgentPeers(chatPeer) ?? []
    }

    func chatAgentsChanged() {
        guard chatPeer != nil else {
            return
        }
        kindPipe.putNext(())
    }

    public func openHeaderProfile(in navigation: NavigationViewController?) -> Bool {
        guard Thread.isMainThread, let chats, let conversation = chats.store.conversation(conversationId) else {
            return false
        }
        if floatingWindow != nil, let navigation, conversation.peer != nil || conversation.agent != nil || conversation.group != nil {
            chats.pushProfile(conversation: conversation.id, onto: navigation)
            return true
        }
        if conversation.peer != nil {
            chats.openProfile(conversation: conversation.id, for: window())
            return true
        }
        return false
    }

    private var groupMembers: Int? {
        guard let chats, let conversation = chats.store.conversation(conversationId), conversation.group != nil else {
            return nil
        }
        return chats.group(for: conversation)?.members.count
    }

    func groupChanged() {
        guard group != nil else {
            return
        }
        for record in history.records where record.agent != nil {
            bump(record.id)
        }
        kindPipe.putNext(())
        publish()
    }

    private func speakerPeer(_ name: String) -> Peer {
        if let peer = speakerPeers[name] ?? syntheticSpeakers[name] {
            return peer
        }
        let peer = AIAssistantChatContents.syntheticSpeaker(name)
        syntheticSpeakers[name] = peer
        return peer
    }

    private static func syntheticSpeaker(_ name: String) -> Peer {
        var hash: UInt64 = 1469598103934665603
        for byte in name.utf8 {
            hash = (hash ^ UInt64(byte)) &* 1099511628211
        }
        let id = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(9_990_800_000 + Int64(hash % 1_000_000)))
        return TelegramUser(id: id, accessHash: nil, firstName: name, lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    public func detach(key: String, note: String? = nil) {
        guard let current = attachment, current.key == key else {
            return
        }
        attachment = nil
        current.onDetach?()
        if let note {
            receive(note)
        }
    }

    private func attachedContext() -> String {
        guard let attachment else {
            return ""
        }
        guard let text = attachment.context() else {
            let title = attachment.title
            self.attachment = nil
            receive(L.aiAssistant.chatContentsAttachmentClosed(title))
            return ""
        }
        return "\n\n" + text
    }

    public var companionPeer: Peer? {
        return companion ?? conversationPeer
    }

    public var avatarPeer: Peer? {
        if Thread.isMainThread, let chats {
            groupAvatarPeer = chats.store.conversation(conversationId).flatMap(chats.groupPeer)
        }
        return groupAvatarPeer ?? agentAvatarPeer ?? AIAssistantChatContents.peer
    }

    private var groupAvatarPeer: Peer?

    private var agentAvatarPeer: Peer?

    func agentPeerChanged() {
        guard let agent, let peer = chats?.agentPeer(agent), agentAvatarPeer.map({ !$0.isEqual(peer) }) ?? true else {
            return
        }
        agentAvatarPeer = peer
        kindPipe.putNext(())
    }

    public var kindUpdated: Signal<Void, NoError> {
        return kindPipe.signal()
    }

    private var conversationTitle: String? {
        return chats?.store.conversation(conversationId)?.title
    }

    public var chatKey: String {
        #if DEBUG
        if let labChatKey {
            return labChatKey
        }
        #endif
        let account = accountPeerId.toInt64()
        return chats?.store.conversation(conversationId)?.chatKey(account: account) ?? String(account)
    }

    func titleChanged() {
        kindPipe.putNext(())
    }

    public var headerActions: [ChatCustomHeaderAction] {
        return chats?.headerActions(for: self) ?? []
    }

    public var headerMenuItems: [ContextMenuItem] {
        return chats?.headerMenuItems(for: self) ?? []
    }

    private let avatarBadge = ValuePromise<Int>(0, ignoreRepeated: true)

    public var headerAvatarBadge: Signal<Int, NoError> {
        return avatarBadge.get()
    }

    func setAvatarBadge(_ count: Int) {
        avatarBadge.set(count)
    }

    public var actionChips: Signal<[ChatCustomActionChip], NoError> {
        return chats?.shortcuts.chips(self) ?? .single([])
    }

    public func messageActionChips(_ message: Message) -> [ChatCustomActionChip] {
        guard Thread.isMainThread, AIAssistantService.shared.currentConnection.isOnline, message.id.peerId == AIAssistantChatContents.peerId, let chats else {
            return []
        }
        let id = recordId(message.id)
        guard let record = history.records.first(where: { $0.id == id }), record.kind == .text, record.widget == nil else {
            return []
        }
        let text = (streaming[id] ?? record.text).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            return []
        }
        let author = record.outgoing ? L.aiAssistant.chatContentsYou : record.speaker ?? record.agentName ?? AIAssistantChatContents.peer.displayTitle
        let chat = chats.store.conversation(conversationId)?.title ?? AIAssistantChatContents.peer.displayTitle
        let focus = AIAssistantRecord.Quote(peer: AIAssistantChatContents.peerId.toInt64(), namespace: AIAssistantRecord.Quote.assistantNamespace, id: id, chat: chat, author: author, text: text)
        return chats.shortcuts.messageChips(self, focus: focus)
    }

    private static let commandCache = Atomic<(date: Date, commands: [BotCommand])?>(value: nil)

    public var inputCommands: Signal<[BotCommand], NoError>? {
        var local = [
            BotCommand(text: "new", description: L.aiAssistant.chatContentsNewCommand),
            BotCommand(text: "compact", description: L.aiAssistant.chatContentsCompactCommand),
            BotCommand(text: "help", description: L.aiAssistant.chatContentsHelpCommand)
        ]
        if group == nil {
            local.insert(BotCommand(text: AIAssistantPlan.commandName, description: L.aiAssistant.chatContentsPlanCommand), at: 1)
        }
        if failedPrompt != nil {
            local.insert(BotCommand(text: "retry", description: L.aiAssistant.chatContentsRetryCommand), at: 1)
        }
        local.insert(contentsOf: (attachment?.commands ?? []).map { BotCommand(text: $0.text, description: $0.description) }, at: 0)
        let taken = Set(local.map(\.text) + ["reset", "retry", "commands"])
        let merge: ([BotCommand]) -> [BotCommand] = { remote in
            return local + remote.filter { !taken.contains($0.text) }
        }
        let cache = AIAssistantChatContents.commandCache
        if let cached = cache.with({ $0 }), Date().timeIntervalSince(cached.date) < 30 {
            return .single(merge(cached.commands))
        }
        return service.perform { $0.commands() }
            |> map { list -> [BotCommand] in
                let commands = list.map { BotCommand(text: $0.command, description: $0.description) }
                _ = cache.swap((Date(), commands))
                return merge(commands)
            }
            |> `catch` { _ -> Signal<[BotCommand], NoError> in
                return .single(merge(cache.with { $0?.commands } ?? []))
            }
    }


    public var inputChips: Signal<[ChatCustomInputChip], NoError> {
        let base = chats?.inputChips() ?? .single([])
        let planned: Signal<[ChatCustomInputChip], NoError>
        if group != nil {
            planned = base
        } else {
            planned = combineLatest(base, planModeValue.get()) |> map { [weak self] chips, on in
                guard on else {
                    return chips
                }
                return chips + [ChatCustomInputChip(id: "plan", title: L.aiAssistant.chatContentsPlan, symbol: "list.number", isOn: true, toggle: {
                    self?.togglePlanMode()
                })]
            }
        }
        let withAttachment = combineLatest(planned, attachmentRevision.get()) |> map { [weak self] chips, _ -> [ChatCustomInputChip] in
            guard let current = self?.attachment, self?.embeddedNewChat == nil else {
                return chips
            }
            let key = current.key
            let chip = ChatCustomInputChip(
                id: "working-with",
                title: current.chipTitle,
                symbol: current.symbol,
                isOn: true,
                toggle: nil,
                menu: { [weak self] in
                    [ContextMenuItem(L.aiAssistant.chatContentsDetach, handler: { [weak self] in
                        self?.detach(key: key, note: nil)
                    })]
                }
            )
            return [chip] + chips
        }
        return combineLatest(withAttachment, AIAssistantLockdown.enabled) |> map { [weak self] chips, locked in
            guard locked else {
                return chips
            }
            return [ChatCustomInputChip(id: "lockdown", title: AIAssistantLockdown.chipTitle, symbol: "lock.shield", isOn: true, toggle: {
                self?.explainLockdown()
            })] + chips
        }
    }

    private let planModeValue = ValuePromise<Bool>(false)

    private var planMode = false {
        didSet {
            planModeValue.set(planMode)
        }
    }

    private func togglePlanMode() {
        planMode.toggle()
    }

    private let inputTextRequestValue = ValuePromise<String?>(nil, ignoreRepeated: false)

    public var inputTextRequest: Signal<String?, NoError> {
        return inputTextRequestValue.get()
    }

    public func inputTextRequestHandled() {
        inputTextRequestValue.set(nil)
    }

    private func planCard(_ id: Int32) -> AIAssistantPlanWidget.Card? {
        return history.records.first(where: { $0.id == id }).flatMap { AIAssistantPlanWidget.card($0) }
    }

    private func planActions(_ id: Int32, card: AIAssistantPlanWidget.Card) -> ChatCustomSideAction? {
        guard card.state == .ready else {
            return nil
        }
        let run = ChatCustomSideAction.Button(symbol: "play.fill", state: .ready, label: L.aiAssistant.chatContentsRunPlan, invoke: { [weak self] in
            self?.runPlan(id)
        })
        let edit = ChatCustomSideAction.Button(symbol: "pencil", state: .ready, label: L.aiAssistant.chatContentsEdit, invoke: { [weak self] in
            self?.editPlan(id)
        })
        return ChatCustomSideAction(buttons: [run, edit])
    }

    private func runPlan(_ id: Int32) {
        guard let card = planCard(id), card.state == .ready else {
            return
        }
        updateActivity(id, data: AIAssistantPlanWidget.data(card.plan, state: .approved))
        planMode = false
        let record = history.append(outgoing: true, text: L.aiAssistant.chatContentsRunPlanPrefix + card.plan.title)
        if !isMotionLab {
            chats?.touched(conversationId, text: record.text)
        }
        publish()
        ask(card.plan.runPrompt, own: "", after: record.id)
    }

    private func editPlan(_ id: Int32) {
        guard let card = planCard(id), card.state == .ready else {
            return
        }
        planMode = true
        inputTextRequestValue.set(AIAssistantPlan.editText(card.plan))
    }

    private func showPlan(after asked: Int32) {
        guard let record = history.records.last(where: { $0.id > asked && !$0.outgoing && $0.kind == .text && $0.widget == nil && $0.speaker == nil && $0.draft == nil && !$0.text.isEmpty }), let plan = AIAssistantPlan.parse(record.text) else {
            return
        }
        history.update(id: record.id) {
            $0.text = ""
            $0.widget = AIAssistantPlanWidget.widget(plan, state: .ready)
        }
        bump(record.id)
        publish()
    }

    public var composerInput: ChatTextInputState {
        get { draft.state.input }
        set {
            guard draft.state.input != newValue else { return }
            let referenced = AIAssistantPastedText.tokenPattern.matches(in: newValue.inputText, range: NSRange(newValue.inputText.startIndex..., in: newValue.inputText)).compactMap { match -> Int? in
                guard let range = Range(match.range(at: 1), in: newValue.inputText) else { return nil }
                return Int(newValue.inputText[range])
            }
            draft.update(input: newValue, pastes: pastes.filter { referenced.contains($0.key) })
            composerUpdates.putNext(newValue)
        }
    }

    public var composerDocument: Data? { draft.state.document }

    public func storeComposerDocument(_ document: Data?, media: [Media]) -> Bool {
        guard draft.available else { return false }
        let previous = draft.state.documentFiles ?? []
        var files: [AIAssistantRecord.ComposerFile] = []
        for item in media {
            guard let file = snapshotMedia(item, reusing: previous) else {
                files.forEach(discardComposerFile)
                return false
            }
            files.append(file)
        }
        draft.setDocument(document, files: files)
        previous.forEach(discardComposerFile)
        return !draft.dirty
    }

    public var composerInputUpdates: Signal<ChatTextInputState, NoError> { composerUpdates.signal() }

    public func flushComposer() {
        draft.flush()
        cleanDiscardedFiles()
    }

    private func unlockedComposer() {
        if !draft.available {
            draft.reload()
        }
        if draft.available {
            flushComposer()
            restoreComposer()
            composerUpdates.putNext(composerInput)
        }
    }

    private func restoreComposer() {
        draft.clearIfSubmitted(in: history)
        pastes = draft.state.pastes
        nextPasteId = (pastes.keys.max() ?? 0) + 1
        stagedSources.removeAll()
        staged = draft.state.files.map { file in
            let id = nextStagedId
            nextStagedId += 1
            stagedSources[id] = file
            return stagedFile(file, id: id)
        }
    }

    private func stagedFile(_ file: AIAssistantRecord.ComposerFile, id: Int) -> ChatCustomStagedFile {
        let url = file.stored.map { history.namedAttachmentURL(.init(fileName: $0, name: file.name, mimeType: "", size: file.size)) }
        let media = file.media.flatMap { PostboxDecoder(buffer: MemoryBuffer(data: $0)).decodeRootObject() as? Media }
        return ChatCustomStagedFile(id: id, url: url ?? URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(AIAssistantHistory.shownFileName(file.name)), isImage: file.isImage, name: file.name, size: file.size, duration: file.duration, media: media)
    }

    private func snapshot(_ file: ChatCustomStagedFile) -> AIAssistantRecord.ComposerFile? {
        var encoded: Data?
        var path: String?
        if let media = file.media {
            let encoder = PostboxEncoder()
            encoder.encodeRootObject(media)
            encoded = encoder.makeData()
            if let resource = Self.attachment(media)?.0 {
                if let local = resource as? LocalFileReferenceMediaResource {
                    path = postbox.mediaBox.completedResourceStoragePath(resource) ?? local.localFilePath
                } else if resource is LocalFileMediaResource || resource is AIAssistantMediaResource {
                    path = postbox.mediaBox.resourceStoragePath(resource)
                }
            }
        } else {
            path = file.url.path
        }
        var size = file.size
        var stored: String?
        if let path {
            guard let reader = MediaBoxContent.reader(path: path), reader.contentSize <= Int64(LocalAgentUpload.maximumBytes),
                  let data = reader.readAll(), let name = history.storeAttachment(data, name: file.name) else { return nil }
            size = Int64(data.count)
            stored = name
        }
        return .init(name: file.name, size: size, isImage: file.isImage, duration: file.duration, stored: stored, media: encoded)
    }

    private func savedMedia(_ file: AIAssistantRecord.ComposerFile?) -> Signal<Data?, NoError>? {
        guard let file, file.media != nil, let name = file.stored, name.hasPrefix("file-"), !name.contains("/") else { return nil }
        let url = history.directory.appendingPathComponent(name)
        return Signal { subscriber in
            subscriber.putNext(try? AIAssistantEncryptedStorage.read(from: url))
            subscriber.putCompletion()
            return EmptyDisposable
        } |> runOn(Queue.concurrentDefaultQueue())
    }

    private func saveStagedFiles() {
        draft.setFiles(staged.compactMap { stagedSources[$0.id] })
    }

    private var pastes: [Int: String] = [:]
    private var nextPasteId: Int = 1
    private var staged: [ChatCustomStagedFile] = [] {
        didSet {
            stagedPromise.set(staged)
        }
    }
    private let stagedPromise = ValuePromise<[ChatCustomStagedFile]>([], ignoreRepeated: true)
    private var nextStagedId = 1
    private static let maximumStaged = 10
    private static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "gif", "webp", "tiff", "tif", "bmp"]

    public var acceptsStagedFiles: Bool {
        return true
    }

    public var stagedFiles: Signal<[ChatCustomStagedFile], NoError> {
        return stagedPromise.get()
    }

    public var hasStagedFiles: Bool {
        return !staged.isEmpty
    }

    public func stageFiles(_ urls: [URL]) {
        assert(Thread.isMainThread)
        var files: [URL] = []
        for url in urls {
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue {
                AIAssistantChatContents.packFolder(url) { [weak self] packed in
                    guard let self else {
                        return
                    }
                    if let packed {
                        self.stage(packed.map { ChatCustomStagedFile(id: 0, url: $0, isImage: false, size: AIAssistantChatContents.fileSize($0)) })
                    } else {
                        self.appendError(L.aiAssistant.chatContentsCouldNotPackFolder(url.lastPathComponent))
                    }
                }
            } else {
                files.append(url)
            }
        }
        stage(files.map { ChatCustomStagedFile(id: 0, url: $0, isImage: AIAssistantChatContents.imageExtensions.contains($0.pathExtension.lowercased()), size: AIAssistantChatContents.fileSize($0)) })
    }

    public func stageMedia(_ media: [Media]) -> Bool {
        assert(Thread.isMainThread)
        let files = media.compactMap(AIAssistantChatContents.stagedFile)
        guard !files.isEmpty, files.count == media.count else {
            return false
        }
        stage(files)
        return true
    }

    public func toggleChecklistItem(_ messageId: MessageId, item: Int32) -> Bool {
        guard messageId.peerId == AIAssistantChatContents.peerId else {
            return false
        }
        let id = recordId(messageId)
        guard history.records.first(where: { $0.id == id })?.checklist?.items.contains(where: { $0.id == item }) == true else {
            return false
        }
        history.update(id: id) { record in
            if let index = record.checklist?.items.firstIndex(where: { $0.id == item }) {
                record.checklist?.items[index].done.toggle()
            }
        }
        bump(id)
        publish()
        return true
    }

    private func stage(_ files: [ChatCustomStagedFile]) {
        var total = staged.reduce(Int64(0)) { $0 + $1.size }
        var skipped = 0
        var updated = staged
        for file in files {
            guard updated.count < AIAssistantChatContents.maximumStaged else {
                skipped += 1
                continue
            }
            let structured = file.media is TelegramMediaMap || file.media is TelegramMediaTodo
            guard structured || file.size > 0, file.size >= 0, file.size <= Int64(LocalAgentUpload.maximumBytes) - total, file.media != nil || !updated.contains(where: { $0.url == file.url }) else {
                skipped += 1
                continue
            }
            guard let source = snapshot(file) else {
                appendError(L.aiAssistant.chatContentsCouldNotReadFile(file.name))
                continue
            }
            stagedSources[nextStagedId] = source
            total += file.size
            updated.append(ChatCustomStagedFile(id: nextStagedId, url: file.url, isImage: file.isImage, name: file.name, size: file.size, duration: file.duration, media: file.media))
            nextStagedId += 1
        }
        staged = updated
        saveStagedFiles()
        if skipped > 0, let window = window() {
            showModalText(for: window, text: L.aiAssistant.chatContentsFileLimit(AIAssistantChatContents.maximumStaged))
        }
    }

    private static func stagedFile(_ media: Media) -> ChatCustomStagedFile? {
        let placeholder = { (name: String) in URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(AIAssistantHistory.shownFileName(name)) }
        if let file = media as? TelegramMediaFile {
            guard !file.isSticker, !file.isAnimatedSticker, !file.isVideoSticker, !file.isVoice, !file.isInstantVideo, let resource = attachment(file) else {
                return nil
            }
            return ChatCustomStagedFile(id: 0, url: placeholder(resource.1.name), isImage: false, name: resource.1.name, size: resource.1.size, duration: file.duration, media: file)
        }
        if let map = media as? TelegramMediaMap, map.liveBroadcastingTimeout == nil {
            return ChatCustomStagedFile(id: 0, url: placeholder("location"), isImage: false, name: map.venue?.title ?? L.aiAssistant.chatContentsLocation, media: map)
        }
        if let todo = media as? TelegramMediaTodo {
            return ChatCustomStagedFile(id: 0, url: placeholder("checklist"), isImage: false, name: todo.text.isEmpty ? L.aiAssistant.chatContentsChecklist : todo.text, media: todo)
        }
        return nil
    }

    private static func packFolder(_ url: URL, completion: @escaping ([URL]?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            var packed: URL?
            var error: NSError?
            NSFileCoordinator().coordinate(readingItemAt: url, options: .forUploading, error: &error) { zip in
                let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ai-staged-\(UUID().uuidString)", isDirectory: true)
                let destination = folder.appendingPathComponent(url.lastPathComponent + ".zip")
                do {
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    try FileManager.default.copyItem(at: zip, to: destination)
                    packed = destination
                } catch {
                    packed = nil
                }
            }
            DispatchQueue.main.async {
                completion(packed.map { [$0] })
            }
        }
    }

    public func removeStagedFile(_ id: Int) {
        let removed = stagedSources.removeValue(forKey: id)
        staged.removeAll { $0.id == id }
        saveStagedFiles()
        discardComposerFile(removed)
    }

    public func editStagedFile(_ id: Int) {
        guard let file = staged.first(where: { $0.id == id }), file.isImage, let context = chats?.context, let edit = AIAssistantChats.editImage else {
            return
        }
        edit(context, file.url) { [weak self] url in
            guard let self, let index = self.staged.firstIndex(where: { $0.id == id }) else {
                return
            }
            let edited = ChatCustomStagedFile(id: id, url: url, isImage: true, size: AIAssistantChatContents.fileSize(url))
            guard let source = self.snapshot(edited) else { return }
            let previous = self.stagedSources.updateValue(source, forKey: id)
            self.staged[index] = edited
            self.saveStagedFiles()
            self.discardComposerFile(previous)
        }
    }

    public func sendStagedFiles(caption: String, replyTo: MessageId?) {
        _ = submitComposer(caption, reply: replyTo)
    }

    private func discardComposerFile(_ file: AIAssistantRecord.ComposerFile?) {
        guard let stored = file?.stored else { return }
        discardedFiles.insert(stored)
        cleanDiscardedFiles()
    }

    private func cleanDiscardedFiles() {
        guard !discardedFiles.isEmpty else { return }
        draft.flush()
        history.flush()
        guard !draft.dirty, !history.hasUnsavedRecords, history.isStorageAvailable else { return }
        let draftFiles = draft.state.files + (draft.state.documentFiles ?? [])
        var used = Set(draftFiles.compactMap(\.stored))
        for record in history.records {
            if let name = record.delivery?.file?.stored { used.insert(name) }
            if let name = record.attachment?.fileName { used.insert(name) }
        }
        for name in discardedFiles.subtracting(used) { history.discardStoredFile(name) }
        discardedFiles.removeAll()
    }

    public func submitComposer(_ text: String, reply: MessageId?) -> Bool {
        guard checkStorage(), draft.available else { return false }
        let caption = expandPastes(text).trimmingCharacters(in: .whitespacesAndNewlines)
        let stagedFiles = staged.compactMap { stagedSources[$0.id] }
        let files = stagedFiles + (draft.state.documentFiles ?? [])
        guard stagedFiles.count == staged.count, !caption.isEmpty || !files.isEmpty else { return false }
        let items: [(String, AIAssistantRecord.ComposerFile?)] = files.isEmpty ? [(caption, nil)] : files.enumerated().map { ($0.offset == 0 ? caption : "", $0.element) }
        let replyTo = reply.flatMap(replyRecord)
        let quote = reply.flatMap { id in pendingQuote.flatMap { Self.messageId($0) == id ? $0 : nil } }
        let submitted = draft.submit { revision in
            if files.isEmpty, handleLocalCommand(caption) { return true }
            return !enqueue(items, typed: text, replyTo: replyTo, quote: quote, composerRevision: revision).isEmpty
        }
        guard submitted else {
            if draft.dirty, let window = window() { showModalText(for: window, text: AIAssistantChats.storageUnavailableText) }
            return false
        }
        _ = takeQuote(reply)
        stagedSources.removeAll()
        staged = []
        pastes.removeAll()
        composerUpdates.putNext(ChatTextInputState())
        return true
    }

    private static func fileSize(_ url: URL) -> Int64 {
        return ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? 0
    }

    private func stagedMedia(_ file: ChatCustomStagedFile, decodedImage: CGImage?) -> Media? {
        guard var data = try? Data(contentsOf: file.url) else {
            return nil
        }
        let resource = mediaResource("staged-" + UUID().uuidString)
        let mediaId = resource.mediaId
        let ext = file.url.pathExtension.lowercased()
        if file.isImage, ext != "gif", let oriented = decodedImage {
            if let jpeg = NSBitmapImageRep(cgImage: oriented).representation(using: .jpeg, properties: [.compressionFactor: 0.9]) {
                data = jpeg
            }
            AIAssistantMediaCache.store(data, resource: resource, mediaBox: postbox.mediaBox, authorized: LocalAgentPasscodeGate.shared.authorizationCheck())
            let dimensions = PixelDimensions(width: Int32(oriented.width), height: Int32(oriented.height))
            return TelegramMediaImage(imageId: mediaId, representations: [TelegramMediaImageRepresentation(dimensions: dimensions, resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        }
        AIAssistantMediaCache.store(data, resource: resource, mediaBox: postbox.mediaBox, authorized: LocalAgentPasscodeGate.shared.authorizationCheck())
        var mimeType = AIAssistantChatContents.knownMimeTypes[ext] ?? "application/octet-stream"
        if #available(macOS 11.0, *), let type = UTType(filenameExtension: ext)?.preferredMIMEType {
            mimeType = type
        }
        var attributes: [TelegramMediaFileAttribute] = [.FileName(fileName: file.url.lastPathComponent)]
        if mimeType.hasPrefix("audio/") {
            let asset = AVURLAsset(url: file.url)
            let seconds = CMTimeGetSeconds(asset.duration)
            let metadata = asset.commonMetadata
            let title = AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: .commonIdentifierTitle).first?.stringValue
            let performer = AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: .commonIdentifierArtist).first?.stringValue
            attributes.append(.Audio(isVoice: false, duration: seconds.isFinite ? Int(seconds.rounded()) : 0, title: title ?? file.url.deletingPathExtension().lastPathComponent, performer: performer, waveform: nil))
        }
        return TelegramMediaFile(fileId: mediaId, partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: mimeType, size: Int64(data.count), attributes: attributes, alternativeRepresentations: [])
    }

    private static let knownMimeTypes: [String: String] = ["mp3": "audio/mpeg", "m4a": "audio/mp4", "aac": "audio/aac", "wav": "audio/wav", "flac": "audio/flac", "ogg": "audio/ogg", "opus": "audio/opus", "mp4": "video/mp4", "mov": "video/quicktime", "m4v": "video/x-m4v", "pdf": "application/pdf", "zip": "application/zip", "txt": "text/plain", "md": "text/markdown", "json": "application/json", "csv": "text/csv"]

    public var headerTitleAction: (() -> Void)? {
        return { [weak self] in
            guard let self, let chats = self.chats else {
                return
            }
            if let conversation = chats.store.conversation(self.conversationId), conversation.agent != nil || conversation.group != nil {
                chats.openProfile(conversation: conversation.id, for: self.window())
            } else {
                chats.openSettings()
            }
        }
    }

    public var preview: Signal<AIAssistantPreview, NoError> {
        assert(Thread.isMainThread)
        if !previewObserved {
            previewObserved = true
            previewPromise.set(currentPreview())
        }
        return previewPromise.get()
    }

    public private(set) var viewers = 0
    private var parkedViewers = 0
    public var isViewed: Bool {
        return viewers > parkedViewers
    }
    public private(set) var maxReadIndex: MessageIndex?
    private let unreadAnchorPipe = ValuePipe<MessageIndex>()
    var onViewed: (() -> Void)?

    public var unreadAnchorUpdated: Signal<MessageIndex, NoError> {
        return unreadAnchorPipe.signal()
    }
    struct Incoming {
        var unread = 1
        var text: String?
        var notifies = true
    }

    var onIncoming: ((Incoming) -> Void)?

    public func setParked(_ parked: Bool, viewed: Bool = true) {
        assert(Thread.isMainThread)
        parkedViewers = max(0, parkedViewers + (parked ? 1 : -1))
        if !parked, viewed {
            if viewers > 0, let anchor = unreadAnchor() {
                maxReadIndex = anchor
                unreadAnchorPipe.putNext(anchor)
            }
            onViewed?()
        }
    }

    public var historyView: Signal<(MessageHistoryView, ViewUpdateType), NoError> {
        return Signal { [weak self] subscriber in
            guard let self else {
                subscriber.putCompletion()
                return EmptyDisposable
            }
            self.viewers += 1
            if self.viewers == 1 {
                self.oldestShown = nil
                self.maxReadIndex = self.unreadAnchor()
            }
            self.onViewed?()
            self.updateDesignKeys()
            subscriber.putNext((self.makeView(), .Initial))
            let updates = self.pipe.signal().start(next: { value in
                subscriber.putNext(value)
            })
            return ActionDisposable { [weak self] in
                updates.dispose()
                Queue.mainQueue().async {
                    if let self {
                        self.viewers = max(0, self.viewers - 1)
                    }
                }
            }
        } |> runOn(Queue.mainQueue())
    }

    public func enqueueMessages(messages: [EnqueueMessage]) -> Signal<[MessageId?], NoError> {
        return Signal { [weak self] subscriber in
            var ids: [MessageId?] = []
            var attachments: [(media: Media, caption: String)] = []
            var attachmentsReply: Int32?
            var pendingText: (text: String, replyTo: Int32?, reply: MessageId?)?
            let flushText = {
                if let pending = pendingText {
                    pendingText = nil
                    ids.append(self?.sendText(self?.expandPastes(pending.text) ?? pending.text, typed: pending.text, replyTo: pending.replyTo, quote: self?.takeQuote(pending.reply)))
                }
            }
            func flushAttachments() {
                guard !attachments.isEmpty else { return }
                ids.append(contentsOf: self?.enqueueMedia(attachments, replyTo: attachmentsReply) ?? attachments.map { _ in nil })
                attachments.removeAll()
                attachmentsReply = nil
            }
            for message in messages {
                switch message {
                case let .message(text, _, _, mediaReference, _, reply, _, _, _, _):
                    let replyTo = reply.flatMap { self?.replyRecord($0.messageId) }
                    if let file = mediaReference?.media as? TelegramMediaFile, file.isVoice {
                        flushText()
                        flushAttachments()
                        ids.append(contentsOf: self?.enqueueMedia([(file, self?.expandPastes(text) ?? text)], replyTo: replyTo) ?? [nil])
                    } else if let media = mediaReference?.media, !(media is TelegramMediaWebpage) {
                        flushText()
                        if attachmentsReply != replyTo { flushAttachments() }
                        attachmentsReply = replyTo
                        attachments.append((media, self?.expandPastes(text) ?? text))
                    } else if let pending = pendingText, reply == nil || pending.reply == reply?.messageId {
                        pendingText = (pending.text + text, pending.replyTo, pending.reply)
                    } else {
                        flushText()
                        flushAttachments()
                        pendingText = (text, replyTo, reply?.messageId)
                    }
                case .forward:
                    flushText()
                    flushAttachments()
                    ids.append(nil)
                }
            }
            flushText()
            flushAttachments()
            subscriber.putNext(ids)
            subscriber.putCompletion()
            return EmptyDisposable
        } |> runOn(Queue.mainQueue())
    }

    public func deleteMessages(ids: [EngineMessage.Id]) {
        Queue.mainQueue().async {
            let localIds = ids.filter { $0 == self.messageId(self.recordId($0)) }.map(self.recordId)
            let removable = self.outbox.removable(Set(localIds))
            let files = self.history.records.filter { removable.contains($0.id) }.compactMap { $0.delivery?.file }
            self.removeRecords(removable)
            self.history.flush()
            files.forEach(self.discardComposerFile)
            self.drainOutbox()
            self.publish()
        }
    }

    public func editQueuedMessage(_ id: MessageId, token: String, text: String) {
        let recordId = recordId(id)
        guard id == messageId(recordId), history.records.first(where: { $0.id == recordId })?.delivery?.token == token,
              outbox.active != token else {
            appendIncoming(L.aiAssistant.chatContentsAlreadySent)
            return
        }
        if outbox.edit(recordId, text: text.trimmingCharacters(in: .whitespacesAndNewlines)) {
            drainOutbox()
            bump(recordId)
            publish()
        }
    }

    public func editMessage(id: EngineMessage.Id, text: String, media: RequestEditMessageMedia, entities: TextEntitiesMessageAttribute?, webpagePreviewAttribute: WebpagePreviewMessageAttribute?, disableUrlPreview: Bool) {
        let recordId = recordId(id)
        if let delivery = history.records.first(where: { $0.id == recordId })?.delivery {
            editQueuedMessage(id, token: delivery.token, text: text)
            return
        }
        guard id.peerId == AIAssistantChatContents.peerId, id.namespace == Namespaces.Message.Local,
              let record = history.records.first(where: { $0.id == recordId }), record.outgoing,
              record.voice == nil, record.attachment == nil, record.widget == nil, record.location == nil, record.checklist == nil else {
            return
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != record.text.trimmingCharacters(in: .whitespacesAndNewlines) else {
            return
        }
        var ran = false
        let rerun: () -> Void = { [weak self] in
            guard let self, !ran, let start = self.history.records.firstIndex(where: { $0.id == recordId }) else {
                return
            }
            ran = true
            let edited = self.history.records[start]
            let removed = Set(self.history.records[start...].filter { $0.delivery == nil }.map(\.id))
            self.supersede(removed)
            self.removeRecords(removed)
            self.publish()
            _ = self.sendText(trimmed, replyTo: edited.replyTo, quote: edited.quote)
        }
        supersede([])
        guard pending > 0 else {
            rerun()
            return
        }
        stopAnswering(acknowledged: rerun)
        Queue.mainQueue().after(5.0, rerun)
    }

    public func messagesAtIds(_ ids: [MessageId], album: Bool) -> Signal<[Message], NoError> {
        return Signal { [weak self] subscriber in
            let set = Set(ids)
            let own = self?.makeMessages(requested: set) ?? []
            let quoted = ids.compactMap { id in own.contains(where: { $0.id == id }) ? nil : self?.quotedMessages[id] }
            subscriber.putNext(own + quoted)
            subscriber.putCompletion()
            return EmptyDisposable
        } |> runOn(Queue.mainQueue())
    }

    public func loadMore() {
        Queue.mainQueue().async {
            if !self.showsEarlier, let point = self.concealPoint(self.history.records), (self.oldestShown ?? Int32.min) <= self.history.records[point].id {
                return
            }
            guard let earlier = AIAssistantHistory.earlierPage(self.history.records, oldestShown: self.oldestShown, page: AIAssistantChatContents.pageSize) else {
                return
            }
            self.oldestShown = earlier
            self.pipe.putNext((self.makeView(), .Generic))
        }
    }

    public func clearHistory() {
        guard checkStorage() else { return }
        assert(Thread.isMainThread)
        supersede(Set(history.records.map(\.id)))
        if let active = outbox.active { outbox.release(active) }
        let files = history.records.compactMap { $0.delivery?.file }
        history.clear()
        files.forEach(discardComposerFile)
        oldestShown = nil
        if conversationId == AIAssistantConversation.mainId {
            history.append(outgoing: false, text: AIAssistantChatContents.welcomeText)
        }
        publish()
        AIAssistantChats.resetHarness(chatKey: chatKey, agent: agent, group: group)
    }

    func removeAllFiles() {
        guard history.isStorageAvailable else { return }
        draft.clear()
        stagedSources.removeAll()
        staged = []
        supersede(Set(history.records.map(\.id)))
        if let active = outbox.active { outbox.release(active) }
        let files = history.records.compactMap { $0.delivery?.file }
        history.clear()
        files.forEach(discardComposerFile)
        oldestShown = nil
        AIAssistantChats.resetHarness(chatKey: chatKey, agent: agent, group: group)
    }

    public func receive(_ text: String, widget: AIAssistantRecord.Widget? = nil, file: AIAssistantRecord.IncomingFile? = nil) {
        if let file, file.needsImageMetadata {
            file.prepareImageMetadata { [weak self] prepared in
                DispatchQueue.main.async { [weak self] in
                    self?.receive(text, widget: widget, file: prepared)
                }
            }
            return
        }
        guard history.reloadIfUnavailable() else {
            if AIAssistantEncryptedStorage.isLocked {
                AIAssistantLockedInbox.shared.hold(account: accountPeerId.toInt64()) { [self] in self.receive(text, widget: widget, file: file) }
            }
            return
        }
        assert(Thread.isMainThread)
        onIncoming?(Incoming())
        if let file {
            if history.appendIncoming(file: file, caption: text) == nil {
                appendError(L.aiAssistant.chatContentsCouldNotSaveFile(file.name))
            } else {
                chats?.touched(conversationId, text: text.isEmpty ? file.name : text)
                publish()
            }
            return
        }
        guard let widget else {
            appendIncoming(text)
            return
        }
        if let project = widget.project, let earlier = history.records.last(where: { $0.widget?.project == project }) {
            history.update(id: earlier.id) { $0.widget = widget }
            bump(earlier.id)
            publish()
            return
        }
        if !text.isEmpty {
            AIAssistantChatContents.append(text, to: history)
        }
        history.append(outgoing: false, text: "", widget: widget)
        publish()
    }

    static func isProgress(_ record: AIAssistantRecord) -> Bool {
        return record.service == true || record.widget.map { AIAssistantActivityWidget.isActivity($0.html) || AIAssistantStatusWidget.isStatus($0.html) || AIAssistantLoopWidget.isLoop($0.html) } == true || (isCompactCard(record) && record.kind != .summary)
    }

    static func isCompactCard(_ record: AIAssistantRecord) -> Bool {
        return record.widget.map { AIAssistantCompactWidget.isCompact($0.html) } == true
    }

    static func mergesActivity(_ record: AIAssistantRecord) -> Bool {
        guard record.service != true, !record.outgoing, record.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let widget = record.widget, let data = widget.data else {
            return false
        }
        return AIAssistantActivityWidget.isActivity(widget.html) && !AIAssistantCompactWidget.isCompact(widget.html) && !AIAssistantActivityWidget.isGoal(data)
    }

    public func receive(_ message: AIAssistantAgentMessage) {
        guard history.reloadIfUnavailable() else {
            if AIAssistantEncryptedStorage.isLocked {
                AIAssistantLockedInbox.shared.hold(account: accountPeerId.toInt64()) { [self] in self.receive(message) }
            }
            return
        }
        assert(Thread.isMainThread)
        onIncoming?(Incoming(unread: 0, notifies: false))
        message.append(to: history)
        publish()
    }

    static func isReplyText(_ record: AIAssistantRecord, streaming: [Int32: String]) -> Bool {
        return !record.outgoing && record.sender == nil && record.service != true && record.widget == nil && record.kind != .error && streaming[record.id] == nil && !record.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static func settledActivities(_ records: ArraySlice<AIAssistantRecord>, now: Int32, streaming: [Int32: String]) -> Set<Int32> {
        let list = Array(records)
        let answered = Set(list.compactMap { isReplyText($0, streaming: streaming) ? $0.turn : nil })
        var hidden = Set<Int32>()
        for (index, record) in list.enumerated() {
            guard mergesActivity(record), let data = record.widget?.data, AIAssistantActivityWidget.finishedTurn(data, now: now) else {
                continue
            }
            let replied = record.turn.map { answered.contains($0) } ?? (index + 1 < list.count && isReplyText(list[index + 1], streaming: streaming))
            let later = list[(index + 1)...].prefix { !$0.outgoing }
            let showsMore = later.contains { other in
                other.attachment != nil || other.voice != nil || (other.widget.map { !AIAssistantActivityWidget.isActivity($0.html) } ?? false)
            }
            if replied, !showsMore {
                hidden.insert(record.id)
            }
        }
        return hidden
    }

    static func showsNothing(_ record: AIAssistantRecord, streaming: Bool) -> Bool {
        return !record.outgoing && record.service != true && record.widget == nil && record.attachment == nil && record.voice == nil && record.quote == nil && record.kind != .error && !streaming && record.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func activityMembers(_ ids: [Int32], records: [AIAssistantRecord]) -> [(id: Int32, data: String)] {
        return ids.compactMap { id in
            records.first(where: { $0.id == id })?.widget?.data.map { (id, $0) }
        }
    }

    private func activityTarget(_ id: Int32, request: String) -> Int32 {
        guard let ids = activityGroups[id], ids.count > 1 else {
            return id
        }
        let members = activityMembers(ids, records: history.records)
        switch request {
        case AIAssistantActivityWidget.stopRequest:
            return AIAssistantActivityRuns.liveMember(members) ?? id
        case AIAssistantActivityWidget.detailsRequest:
            return AIAssistantActivityRuns.taskMember(members) ?? id
        case AIAssistantActivityWidget.retryRequest:
            if let last = members.last, AIAssistantActivityWidget.task(last.data) != nil || AIAssistantActivityWidget.continueTarget(last.data) != nil {
                return last.id
            }
            return AIAssistantActivityRuns.taskMember(members) ?? id
        default:
            return id
        }
    }

    static func canContinue(_ record: AIAssistantRecord) -> Bool {
        let text = record.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return record.outgoing && !text.isEmpty && !text.hasPrefix("/") && record.voice == nil && record.attachment == nil && record.widget == nil && record.location == nil && record.checklist == nil
    }

    static func isLegacyStop(_ record: AIAssistantRecord) -> Bool {
        return record.kind == .error && record.widget == nil && record.text == LocalAgentError.stopped.text
    }

    private func continueStopped(_ asked: AIAssistantRecord) {
        guard let start = history.records.firstIndex(where: { $0.id == asked.id }) else {
            return
        }
        let removed = Set(history.records[(start + 1)...].filter { $0.delivery == nil }.map(\.id))
        supersede(removed)
        removeRecords(removed)
        publish()
        ask((asked.quote?.context ?? "") + replyPrefix(asked.replyTo) + asked.text, own: asked.text, after: asked.id, continuable: true)
    }

    public var inputLockedReason: String? {
        return history.isStorageAvailable && draft.available ? nil : AIAssistantChats.storageUnavailableText
    }

    public var inputPlaceholder: String? {
        if let attached = attachment?.title.trimmingCharacters(in: .whitespacesAndNewlines), !attached.isEmpty {
            return L.aiAssistant.chatContentsAskAbout(AIAssistantChatContents.shortPlaceholderTitle(attached))
        }
        if let protectedChat {
            return protectedChat.placeholder
        }
        let title = (conversationTitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title != AIAssistantConversations.defaultTitle else {
            return nil
        }
        return L.aiAssistant.chatContentsAskIn(AIAssistantChatContents.shortPlaceholderTitle(title))
    }

    public var protectedChat: AIAssistantProtectedChat? {
        guard let peer = chatPeer else {
            return nil
        }
        return AIAssistantProtectedChat(peerId: PeerId(peer), title: companion?.displayTitle ?? conversationTitle ?? "")
    }

    private static func shortPlaceholderTitle(_ title: String) -> String {
        return title.count > 32 ? String(title.prefix(31)).trimmingCharacters(in: .whitespaces) + "…" : title
    }

    func compact(manual: Bool) {
        assert(Thread.isMainThread)
        guard compactingId == nil, pending == 0, outbox.first == nil, !restoringTurns else {
            if manual {
                appendIncoming(L.aiAssistant.chatContentsWaitToCompact)
            }
            return
        }
        let past = history.turns(limit: 400, skip: AIAssistantChatContents.isProgress)
        let groupPast = history.groupTurns(limit: 400, skip: AIAssistantChatContents.isProgress)
        let group = self.group
        let count = history.sinceSummary.filter { $0.kind == .text && !AIAssistantChatContents.isProgress($0) }.count
        guard past.count >= 4 else {
            if manual {
                appendIncoming(L.aiAssistant.chatContentsNotEnoughToCompact)
            }
            return
        }
        let record = history.append(outgoing: false, text: "", widget: AIAssistantRecord.Widget(html: AIAssistantCompactWidget.html, width: 0, height: 0, data: AIAssistantCompactWidget.data(state: "running", count: count)))
        compactingId = record.id
        kindPipe.putNext(())
        publish()
        let chat = chatKey
        let agent = self.agent
        let work = group.map { group in service.perform { $0.compactGroup(chatKey: chat, group: group, history: groupPast) } } ?? service.perform { $0.compact(chatKey: chat, agent: agent, history: past) }
        disposables.add((work |> deliverOnMainQueue).start(next: { [weak self] summary in
            guard let self else {
                return
            }
            self.history.update(id: record.id) { record in
                record.kind = .summary
                record.text = summary
            }
            self.updateActivity(record.id, data: AIAssistantCompactWidget.data(state: "done", count: count, summary: summary))
            if self.isViewed, !self.showsEarlier, self.concealPoint(self.history.records) != nil {
                self.concealing = record.id
                Queue.mainQueue().after(AIAssistantChatContents.concealTimeout) { [weak self] in
                    self?.concealEarlier(record.id)
                }
            }
            self.compactingId = nil
            self.drainOutbox()
            self.kindPipe.putNext(())
            self.publish()
        }, error: { [weak self] error in
            guard let self else {
                return
            }
            self.updateActivity(record.id, data: AIAssistantCompactWidget.data(state: "failed", count: count, error: AIAssistantChatContents.describe(error)))
            self.compactingId = nil
            self.drainOutbox()
            self.kindPipe.putNext(())
            self.publish()
        }))
    }

    private func compactIfNeeded() {
        guard !isMotionLab, outbox.first == nil, compactingId == nil, pending == 0, connection.isOnline, history.needsCompaction(skip: AIAssistantChatContents.isProgress) else {
            return
        }
        compact(manual: false)
    }

    static func media(_ widget: AIAssistantRecord.Widget) -> TelegramMediaWidget? {
        let html = AIAssistantActivityWidget.isActivity(widget.html) ? AIAssistantActivityWidget.html : AIAssistantCompactWidget.isCompact(widget.html) ? AIAssistantCompactWidget.html : widget.html
        guard let compressed = TelegramMediaWidget(html: html, width: widget.width, height: widget.height) else {
            return nil
        }
        let queries = widget.name != nil
        let data = AIAssistantCompactWidget.isCompact(widget.html) ? widget.data.map(AIAssistantCompactWidget.refit) : widget.data
        return TelegramMediaWidget(width: compressed.width, height: compressed.height, payload: compressed.payload, canQuery: true, backgroundQuery: queries, chatData: data.map { Data($0.utf8) })
    }

    static func media(_ media: TelegramMediaWidget, chatData: Data) -> TelegramMediaWidget {
        return TelegramMediaWidget(width: media.width, height: media.height, payload: media.payload, isCopy: media.isCopy, canQuery: media.canQuery, backgroundQuery: media.backgroundQuery, chatData: chatData, publicData: media.publicData, publicDataHash: media.publicDataHash, widgetId: media.widgetId, invertMedia: media.invertMedia)
    }

    public var prefersDictation: Bool {
        return true
    }

    public func widgetRequest(messageId: MessageId, data: String, completion: @escaping (Result<String?, ChatCustomWidgetRequestError>) -> Void) -> Bool {
        guard messageId.peerId == AIAssistantChatContents.peerId else {
            return false
        }
        guard Queue.mainQueue().isCurrent() else {
            Queue.mainQueue().async { [weak self] in
                if self?.widgetRequest(messageId: messageId, data: data, completion: completion) != true {
                    completion(.failure(.failed))
                }
            }
            return true
        }
        let id = recordId(messageId)
        if data == AIAssistantConfirmWidget.dictatorRequest {
            AIAssistantService.openHarness(section: "telegram")
            completion(.success("ok"))
            return true
        }
        if let approved = AIAssistantConfirmWidget.answer(data), let record = history.records.first(where: { $0.id == id }), let draft = record.draft {
            guard messageId == self.messageId(id), draft.state == .pending, !sendingDrafts.contains(id), history.isStorageAvailable, !LocalAgentPasscodeGate.shared.isLocked else {
                completion(.failure(.notAllowed))
                return true
            }
            if confirmations[id]?.confirmation.draft?.tool == "send_message" {
                answerApproval(id, approved: approved, always: AIAssistantConfirmWidget.isAlways(data))
            } else if draft.tool == "send_message", draft.direct == true {
                if approved {
                    if AIAssistantConfirmWidget.isAlways(data) {
                        chooseAlways(id)
                    }
                    sendStoredDraft(id)
                } else {
                    declineDraft(id)
                }
            } else {
                completion(.failure(.notAllowed))
                return true
            }
            completion(.success("ok"))
            return true
        }
        let target = activityTarget(id, request: data)
        guard let record = history.records.first(where: { $0.id == target }), let widget = record.widget else {
            completion(.failure(.notAllowed))
            return true
        }
        if data == AIAssistantCompactWidget.toggleEarlierRequest, AIAssistantCompactWidget.isCompact(widget.html) {
            toggleEarlier(record.id)
            completion(.success("ok"))
            return true
        }
        if data == AIAssistantCompactWidget.concealEarlierRequest, AIAssistantCompactWidget.isCompact(widget.html) {
            concealEarlier(record.id)
            completion(.success("ok"))
            return true
        }
        if data == AIAssistantLiveWidget.stopRequest {
            guard AIAssistantLiveWidget.isLive(widget.html), let key = widget.data.flatMap(AIAssistantLiveWidget.key), AIAssistantLiveTranscript.isLive(key: key) else {
                completion(.failure(.notAllowed))
                return true
            }
            AIAssistantLiveTranscript.stop(key: key)
            completion(.success("ok"))
            return true
        }
        if let approved = AIAssistantConfirmWidget.answer(data) {
            guard confirmations[record.id] != nil || approvals.phase(record.id) == .deferred else {
                completion(.failure(.notAllowed))
                return true
            }
            answerApproval(record.id, approved: approved, always: AIAssistantConfirmWidget.isAlways(data))
            completion(.success("ok"))
            return true
        }
        if data == AIAssistantActivityWidget.stopRequest, activeGoalRecords.contains(record.id) {
            let chat = chatKey
            disposables.add((service.perform { $0.clearGoal(chatKey: chat) } |> deliverOnMainQueue).start(next: {
                completion(.success("ok"))
            }, error: { _ in
                completion(.failure(.failed))
            }))
            return true
        }
        if data == AIAssistantActivityWidget.stopRequest, let task = widget.data.flatMap(AIAssistantActivityWidget.task) {
            guard AIAssistantActivityWidget.isActivity(widget.html), runningTasks.contains(task) else {
                completion(.failure(.notAllowed))
                return true
            }
            disposables.add((service.perform { $0.stopTask(id: task) } |> deliverOnMainQueue).start(next: {
                completion(.success("ok"))
            }, error: { _ in
                completion(.failure(.failed))
            }))
            return true
        }
        if data == AIAssistantActivityWidget.detailsRequest, let task = widget.data.flatMap(AIAssistantActivityWidget.task) {
            guard AIAssistantActivityWidget.isActivity(widget.html), let context = chats?.context, let window = window() else {
                completion(.failure(.notAllowed))
                return true
            }
            let service = self.service
            let placeholder = LocalAgentTask(id: task, title: widget.data.flatMap(AIAssistantActivityWidget.title) ?? L.aiAssistant.chatContentsBackgroundTask, status: runningTasks.contains(task) ? .running : .finished, seconds: 0, chat: chatKey, result: nil)
            guard let modal = LoomScreens.controller(
                "ai.task",
                context: context,
                state: ["initialTask": AIAssistantTaskLoomLibrary.value(for: placeholder)],
                native: ["task": placeholder],
                onResult: { [weak self] result in
                    if let task = AIAssistantTaskLoomLibrary.task(from: result) {
                        self?.disposables.add(service.perform { $0.retryTask(id: task.id) }.start())
                    }
                }
            ) as? LoomModalController else {
                completion(.failure(.notAllowed))
                return true
            }
            showModal(with: modal, for: window)
            completion(.success("ok"))
            return true
        }
        if data == AIAssistantActivityWidget.retryRequest, widget.data.flatMap(AIAssistantActivityWidget.task) == nil, let target = widget.data.flatMap(AIAssistantActivityWidget.continueTarget) {
            guard AIAssistantActivityWidget.isActivity(widget.html), !isAnswering, history.records.last?.id == record.id, let asked = history.records.first(where: { $0.id == target }), AIAssistantChatContents.canContinue(asked) else {
                completion(.failure(.notAllowed))
                return true
            }
            continueStopped(asked)
            completion(.success("ok"))
            return true
        }
        if data == AIAssistantActivityWidget.retryRequest, let task = widget.data.flatMap(AIAssistantActivityWidget.task) {
            guard AIAssistantActivityWidget.isActivity(widget.html), !runningTasks.contains(task) else {
                completion(.failure(.notAllowed))
                return true
            }
            disposables.add((service.perform { $0.retryTask(id: task) } |> deliverOnMainQueue).start(next: {
                completion(.success("ok"))
            }, error: { _ in
                completion(.failure(.failed))
            }))
            return true
        }
        if data == AIAssistantActivityWidget.stopRequest {
            guard AIAssistantActivityWidget.isActivity(widget.html), isAnswering else {
                completion(.failure(.notAllowed))
                return true
            }
            stopAnswering()
            completion(.success("ok"))
            return true
        }
        if let text = AIAssistantHistory.widgetAsk(data) {
            completion(widgetAsk(text, from: record.id))
            return true
        }
        guard let name = widget.name else {
            completion(.failure(.notAllowed))
            return true
        }
        disposables.add(service.perform { $0.widgetRequest(name: name, data: data) }.start(next: { answer in
            completion(.success(answer))
        }, error: { error in
            if case .unavailable = error {
                completion(.failure(.timeout))
            } else {
                completion(.failure(.failed))
            }
        }))
        return true
    }

    public var isAnswering: Bool {
        return pending > 0
    }

    public var isBusy: Bool {
        return pending > 0 || !runningTasks.isEmpty
    }

    var isUsingTools: Bool {
        return pending > 0 && liveStatus != nil && !streaming.values.contains { !$0.isEmpty }
    }

    public func goalProgress(_ params: [String: Any]) {
        assert(Thread.isMainThread)
        guard let id = params["id"] as? String, let condition = params["condition"] as? String else {
            return
        }
        let status = params["status"] as? String ?? "active"
        let open = status == "active" || status == "paused"
        let known = goalCards[id] != nil
        let card: (activity: AIAssistantActivity, record: Int32)
        if let existing = goalCards[id] {
            card = existing
        } else {
            guard open else {
                return
            }
            let started = (params["started"] as? NSNumber)?.doubleValue ?? Date().timeIntervalSince1970
            let activity = AIAssistantActivity(started: started, title: AIAssistantChatContents.goalTitle(condition))
            let record = history.append(outgoing: false, text: "", widget: AIAssistantRecord.Widget(html: AIAssistantActivityWidget.html, width: 0, height: 0, data: activity.data))
            card = (activity, record.id)
            goalCards[id] = card
        }
        let turns = (params["turns"] as? NSNumber)?.intValue ?? 0
        let maxTurns = (params["max_turns"] as? NSNumber)?.intValue ?? 0
        let reason = (params["paused"] as? String) ?? (params["reason"] as? String)
        let line = (status == "paused" ? L.aiAssistant.chatContentsPausedPrefix : "") + L.aiAssistant.chatContentsTurnProgress(turns, maxTurns) + (reason.map { " · " + $0 } ?? "")
        card.activity.apply(["type": "status", "text": line, "reset": true])
        let ended = (params["finished"] as? NSNumber)?.doubleValue ?? Date().timeIntervalSince1970
        switch status {
        case "achieved":
            card.activity.finish(.done, now: ended)
        case "impossible", "exhausted", "failed":
            card.activity.finish(.failed, now: ended)
        case "stopped":
            card.activity.finish(.stopped, now: ended)
        default:
            break
        }
        if open {
            activeGoalRecords.insert(card.record)
        } else {
            activeGoalRecords.remove(card.record)
            goalCards.removeValue(forKey: id)
        }
        updateActivity(card.record, data: card.activity.data)
        if open, known {
            schedulePublish()
        } else {
            publish()
        }
    }

    static func goalTitle(_ condition: String) -> String {
        let line = condition.split(separator: "\n").first.map(String.init) ?? condition
        return AIAssistantActivityWidget.goalPrefix + (line.count > 48 ? String(line.prefix(47)) + "…" : line)
    }

    public func taskProgress(_ params: [String: Any]) {
        assert(Thread.isMainThread)
        guard let task = (params["task"] as? NSNumber)?.intValue else {
            return
        }
        let state = params["state"] as? String ?? "running"
        let known = backgroundCards[task] != nil
        let card: (activity: AIAssistantActivity, record: Int32)
        if let existing = backgroundCards[task] {
            card = existing
        } else {
            let started = (params["started"] as? NSNumber)?.doubleValue ?? Date().timeIntervalSince1970
            let activity = AIAssistantActivity(started: started, title: params["title"] as? String, task: task)
            if let record = history.records.last(where: { $0.widget?.data.flatMap(AIAssistantActivityWidget.task) == task }) {
                card = (activity, record.id)
            } else if state == "running" {
                let record = history.append(outgoing: false, text: "", widget: AIAssistantRecord.Widget(html: AIAssistantActivityWidget.html, width: 0, height: 0, data: activity.data))
                card = (activity, record.id)
            } else {
                return
            }
            backgroundCards[task] = card
        }
        if let progress = params["progress"] as? [String: Any] {
            if let details = card.activity.details(progress) {
                storeToolDetails(card.record, details)
                return
            }
            card.activity.apply(progress)
        }
        let ended = (params["ended"] as? NSNumber)?.doubleValue ?? Date().timeIntervalSince1970
        switch state {
        case "done":
            if runningTasks.contains(task) {
                AIAssistantFinishSound.play()
            }
            card.activity.finish(.done, now: ended)
        case "failed":
            card.activity.finish(.failed, now: ended)
        case "stopped":
            card.activity.finish(.stopped, now: ended)
        default:
            break
        }
        if state == "running" {
            runningTasks.insert(task)
            scheduleReconcile()
        } else {
            runningTasks.remove(task)
            backgroundCards[task] = nil
        }
        updateActivity(card.record, data: card.activity.data)
        kindPipe.putNext(())
        if known, state == "running" {
            schedulePublish()
        } else {
            publish()
        }
    }

    private func resumeTurns(_ interrupted: [TurnResume]) {
        for resume in interrupted { resumes[resume.turn] = resume }
        recoverTurns()
    }

    private func recoverTurns() {
        guard !listingTurns, !resumes.isEmpty, connection.isOnline, history.isStorageAvailable, !LocalAgentPasscodeGate.shared.isLocked else { return }
        listingTurns = true
        let chat = chatKey
        let born = generation
        disposables.add((service.perform(account: accountPeerId.toInt64()) { $0.turns(chat: chat) } |> deliverOnMainQueue).start(next: { [weak self] listed in
            guard let self, self.generation == born else { return }
            self.listingTurns = false
            self.settleTurns(listed: listed)
        }, error: { [weak self] error in
            guard let self, self.generation == born else { return }
            self.listingTurns = false
            if Self.canReconnect(error) {
                Queue.mainQueue().after(3) { [weak self] in self?.recoverTurns() }
            } else {
                self.settleTurns(listed: nil)
            }
        }))
    }

    private static func canReconnect(_ error: LocalAgentError) -> Bool {
        switch error {
        case .unavailable, .transport: return true
        default: return error.isPasscodeLocked
        }
    }

    private func settleTurns(listed: [LocalAgentTurnInfo]?) {
        let resumes = Array(self.resumes.values)
        self.resumes.removeAll()
        defer { drainOutbox() }
        for resume in resumes {
            let decision = LocalAgentTurnRecovery.decide(turn: resume.turn, listed: listed)
            if decision == .reattach {
                var resume = resume
                resume.shown = history.records.filter { $0.turn == resume.turn && !$0.outgoing && $0.kind == .text && $0.widget == nil && $0.id != resume.placeholder }.map(\.text).joined()
                let turn = resume.turn
                let afterText = resume.shown.utf8.count
                request({ client, onTranscript, onProgress, onDelta in
                    client.attach(turn: turn, afterText: afterText, onTranscript: onTranscript, onProgress: onProgress, onDelta: onDelta)
                }, resume: resume, finished: resume.finished)
                continue
            }
            if decision == .settleDone { acknowledgeQueuedTurn(resume.turn) }
            resume.finished?(nil)
            if let placeholder = resume.placeholder {
                streaming.removeValue(forKey: placeholder)
                removeRecords([placeholder])
            }
            if let id = resume.activity, let data = history.records.first(where: { $0.id == id })?.widget?.data {
                let settled = decision == .settleDone ? AIAssistantActivityWidget.settled(data, state: "done") : AIAssistantActivityWidget.interrupted(data)
                if let settled {
                    updateActivity(id, data: settled)
                }
            }
        }
        publish()
    }

    private func settleBackground(_ records: [(record: Int32, task: Int)], tasks: [LocalAgentTask]) {
        for (record, task) in records {
            guard backgroundCards[task] == nil else {
                continue
            }
            let status = tasks.first(where: { $0.id == task })?.status
            if status == .running {
                runningTasks.insert(task)
                scheduleReconcile()
                continue
            }
            let state: String
            switch status {
            case .finished:
                state = "done"
            case .stopped:
                state = "stopped"
            default:
                state = "failed"
            }
            if let data = history.records.first(where: { $0.id == record })?.widget?.data.flatMap({ AIAssistantActivityWidget.settled($0, state: state) }) {
                updateActivity(record, data: data)
            }
        }
        kindPipe.putNext(())
        publish()
    }

    public func stopAnswering() {
        stopAnswering(acknowledged: nil)
    }

    private func stopAnswering(acknowledged: (() -> Void)?) {
        assert(Thread.isMainThread)
        guard !stops.isEmpty else {
            for task in runningTasks {
                disposables.add(service.perform { $0.stopTask(id: task) }.start())
            }
            acknowledged?()
            return
        }
        let chat = chatKey
        let agent = self.agent
        let cancel: Signal<Bool, LocalAgentError>
        if let group {
            cancel = service.perform { $0.cancelGroup(chatKey: chat, group: group).map { $0 > 0 } }
        } else {
            cancel = service.perform { $0.cancel(chatKey: chat, agent: agent) }
        }
        disposables.add((cancel |> deliverOnMainQueue).start(next: { _ in
            acknowledged?()
        }, error: { _ in
            acknowledged?()
        }))
        for stop in Array(stops.values) {
            stop()
        }
    }

    private var groupBubbles: [Int32: Int] = [:]

    public func messageMenuItems(_ message: Message) -> [ContextMenuItem] {
        guard Thread.isMainThread, let group, let agent = groupBubbles[recordId(message.id)] else {
            return []
        }
        let chat = chatKey
        let service = self.service
        return [ContextMenuItem(L.aiAssistant.chatContentsStopAgent(agentName(agent)), handler: { [weak self] in
            self?.disposables.add(service.perform { $0.cancelGroup(chatKey: chat, group: group, agent: agent) }.start())
        }, itemMode: .destruct, itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_stop_poll"))]
    }

    private struct GroupBubbleKey: Hashable {
        let agent: Int
        let round: Int?
        let summary: Bool
    }

    private func requestGroup(_ body: @escaping (LocalAgentClient, @escaping (LocalAgentGroupEvent) -> Void) -> Result<LocalAgentGroupResult, LocalAgentError>, transcript: ((String) -> Void)? = nil, delivery: String? = nil, failed: (() -> Void)? = nil, finished: ((String?) -> Void)? = nil) {
        guard checkStorage() else {
            finished?(AIAssistantChats.storageUnavailableText)
            return
        }
        if pending == 0 {
            requestStarted = Date()
            startThinkingWords()
        }
        pending += 1
        let born = generation
        let startedAt = Date().timeIntervalSince1970
        let asked = history.records.last(where: { $0.outgoing })?.id
        var open: [Int: GroupBubbleKey] = [:]
        var bubbles: [GroupBubbleKey: Int32] = [:]
        var activities: [Int: AIAssistantActivity] = [:]
        var replies: [String] = []
        var firstReply: String?
        var done = false
        chats?.loadGroups()
        let announce: () -> Void = { [weak self] in
            guard let self, let firstReply else {
                return
            }
            let more = replies.count - 1
            let text = more > 0 ? firstReply + (L.aiAssistant.chatContentsMoreReplies(more)) : firstReply
            self.onIncoming?(Incoming(unread: 0, text: text))
        }
        let token = nextStop
        nextStop += 1
        let place: (GroupBubbleKey) -> Int32 = { [unowned self] key in
            if let id = bubbles[key] {
                return id
            }
            let record = self.history.append(outgoing: false, text: "", agent: key.agent, agentName: self.agentName(key.agent), round: key.round, summary: key.summary ? true : nil)
            bubbles[key] = record.id
            self.streaming[record.id] = ""
            self.groupBubbles[record.id] = key.agent
            return record.id
        }
        let close: (GroupBubbleKey, String?) -> Void = { [unowned self] key, emptyText in
            guard let id = bubbles.removeValue(forKey: key) else {
                return
            }
            self.groupBubbles.removeValue(forKey: id)
            let partial = (self.streaming.removeValue(forKey: id) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !partial.isEmpty {
                self.history.update(id: id) { $0.text = partial }
                self.bump(id)
            } else if let emptyText {
                self.history.update(id: id) {
                    $0.text = emptyText
                    $0.kind = .error
                }
                self.bump(id)
            } else {
                self.removeRecords([id])
            }
        }
        let retire: () -> Void = { [weak self] in
            guard let self else {
                return
            }
            done = true
            self.stops.removeValue(forKey: token)
            self.completeDelivery(delivery)
            self.finishRequest()
            finished?(nil)
        }
        let handle: (LocalAgentGroupEvent) -> Void = { [weak self] event in
            guard let self, !done, self.generation == born else {
                return
            }
            self.completeDelivery(delivery)
            switch event {
            case let .transcript(spoken):
                if !spoken.isEmpty {
                    transcript?(spoken)
                    self.publish()
                }
            case let .start(agent, round, summary):
                let key = GroupBubbleKey(agent: agent, round: round, summary: summary)
                open[agent] = key
                _ = place(key)
                self.kindPipe.putNext(())
                self.schedulePublish()
            case let .delta(agent, text):
                let id = place(open[agent] ?? GroupBubbleKey(agent: agent, round: nil, summary: false))
                if open[agent] == nil {
                    open[agent] = GroupBubbleKey(agent: agent, round: nil, summary: false)
                }
                let wasEmpty = self.streaming[id]?.isEmpty ?? true
                self.streaming[id, default: ""] += text
                if wasEmpty, !text.isEmpty {
                    self.kindPipe.putNext(())
                }
                self.schedulePublish()
            case let .progress(agent, progress):
                let activity = activities[agent] ?? AIAssistantActivity()
                activities[agent] = activity
                if activity.details(progress) == nil, activity.apply(progress), let headline = activity.headline {
                    self.liveStatus = self.agentName(agent) + ": " + headline
                }
            case let .reply(agent, text, round, summary):
                let exact = GroupBubbleKey(agent: agent, round: round, summary: summary)
                let key = bubbles[exact] != nil ? exact : open[agent] ?? exact
                let id = place(key)
                bubbles.removeValue(forKey: key)
                self.groupBubbles.removeValue(forKey: id)
                self.streaming.removeValue(forKey: id)
                if open[agent] == key {
                    open[agent] = nil
                }
                let reply = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if reply.isEmpty {
                    self.removeRecords([id])
                } else {
                    let name = self.agentName(agent)
                    self.history.update(id: id) {
                        $0.text = reply
                        $0.round = round
                        $0.summary = summary ? true : nil
                        $0.agentName = name
                    }
                    self.bump(id)
                    replies.append(reply)
                    if firstReply == nil {
                        firstReply = self.agentName(agent) + ": " + reply
                    }
                    self.onIncoming?(Incoming(notifies: false))
                }
                self.kindPipe.putNext(())
                self.publish()
            case let .silent(agent, round, summary):
                let exact = GroupBubbleKey(agent: agent, round: round, summary: summary)
                let key = bubbles[exact] != nil ? exact : open[agent] ?? exact
                if let id = bubbles.removeValue(forKey: key) {
                    self.groupBubbles.removeValue(forKey: id)
                    self.streaming.removeValue(forKey: id)
                    self.removeRecords([id])
                }
                if open[agent] == key {
                    open[agent] = nil
                }
                self.kindPipe.putNext(())
                self.publish()
            case let .error(agent, text):
                guard let agent else {
                    return
                }
                if let key = open.removeValue(forKey: agent) {
                    close(key, nil)
                }
                self.history.append(outgoing: false, text: AIAssistantChatContents.describe(.agent(text)), kind: .error, agent: agent, agentName: self.agentName(agent))
                self.kindPipe.putNext(())
                self.publish()
            case let .stopped(agent):
                guard let agent else {
                    return
                }
                if let key = open.removeValue(forKey: agent) {
                    close(key, nil)
                    self.history.append(outgoing: false, text: "", widget: AIAssistantActivityWidget.stopped(start: Int32(startedAt), end: Int32(Date().timeIntervalSince1970), continueAfter: nil), agent: agent, agentName: self.agentName(agent))
                }
                self.kindPipe.putNext(())
                self.publish()
            case .round, .done:
                break
            }
        }
        let stop: () -> Void = { [weak self] in
            guard let self, !done else {
                return
            }
            guard self.generation == born else {
                retire()
                return
            }
            done = true
            self.stops.removeValue(forKey: token)
            for key in Array(bubbles.keys) {
                close(key, nil)
            }
            open.removeAll()
            self.completeDelivery(delivery)
            self.finishRequest()
            self.history.append(outgoing: false, text: "", widget: AIAssistantActivityWidget.stopped(start: Int32(startedAt), end: Int32(Date().timeIntervalSince1970), continueAfter: nil))
            self.kindPipe.putNext(())
            self.publish()
            announce()
            finished?(nil)
        }
        stops[token] = stop
        kindPipe.putNext(())
        publish()
        let work = service.perform(account: accountPeerId.toInt64()) { client in
            body(client, { event in
                Queue.mainQueue().async {
                    handle(event)
                }
            })
        }
        disposables.add((work |> deliverOnMainQueue).start(next: { [weak self] _ in
            guard let self, !done else {
                return
            }
            guard self.generation == born else {
                retire()
                return
            }
            done = true
            self.stops.removeValue(forKey: token)
            for key in Array(bubbles.keys) {
                close(key, nil)
            }
            open.removeAll()
            self.completeDelivery(delivery)
            self.finishRequest()
            self.publish()
            announce()
            finished?(replies.last)
        }, error: { [weak self] error in
            guard let self, !done else {
                return
            }
            guard self.generation == born else {
                retire()
                return
            }
            if error == .stopped {
                stop()
                return
            }
            done = true
            self.stops.removeValue(forKey: token)
            for key in Array(bubbles.keys) {
                close(key, nil)
            }
            open.removeAll()
            self.finishRequest()
            if self.retryDelivery(delivery, error: error) { return }
            if error == .unavailable {
                self.showOffline(after: asked)
            } else {
                self.appendError(AIAssistantChatContents.describe(error))
            }
            announce()
            failed?()
            finished?(nil)
        }))
    }

    private func designCard(_ id: Int32, _ design: AIAssistantRecord.Design) -> AIAssistantDesignCard {
        if let card = designCards[id] {
            card.update(design, error: card.error)
            return card
        }
        let card = AIAssistantDesignCard(design: design, context: chats?.context)
        card.onAction = { [weak self] action in
            self?.designAction(id, action)
        }
        designCards[id] = card
        return card
    }

    public func designChanged(_ change: LocalAgentLoomChange, title: String, summary: String) {
        assert(Thread.isMainThread)
        guard history.isStorageAvailable else {
            return
        }
        let shown = history.records.contains { $0.design?.screen == change.id }
        applyDesign(change.id, result: change.result, error: "", on: nil)
        if AIAssistantDesignCard.moves.contains(change.action), shown {
            return
        }
        let design = AIAssistantDesignCard.design(from: change, title: title, summary: summary)
        let text = [design.request, design.summary, design.title].first { !$0.isEmpty } ?? design.screen
        let record = history.append(outgoing: false, text: L.aiAssistant.designCardText(text))
        history.update(id: record.id) { $0.design = design }
        publish()
        updateDesignKeys()
    }

    private func applyDesign(_ screen: String, result: [String: Any], error: String, on target: Int32?) {
        var changed = false
        for record in history.records where record.design?.screen == screen {
            history.update(id: record.id) { $0.design?.update(from: result) }
            if let design = history.records.first(where: { $0.id == record.id })?.design {
                designCards[record.id]?.update(design, error: record.id == target ? error : "", force: record.id == target)
            }
            bump(record.id)
            changed = true
        }
        if changed {
            publish()
        }
    }

    private func designAction(_ id: Int32, _ action: String) {
        guard let design = history.records.first(where: { $0.id == id })?.design else {
            return
        }
        if action == "history" {
            openDesignHistory(id, design)
            return
        }
        guard let call = AIAssistantDesignCard.action(action, screen: design.screen) else {
            return
        }
        performDesign(id, screen: design.screen, call.action, call.params)
    }

    private func performDesign(_ id: Int32, screen: String, _ action: String, _ params: [String: Any]) {
        LocalAgentActionService.shared.perform(action: action, params: params, chatKey: chatKey, source: "card") { [weak self] result in
            switch result {
            case let .success(value):
                self?.applyDesign(screen, result: value as? [String: Any] ?? [:], error: "", on: id)
            case let .failure(failure):
                self?.applyDesign(screen, result: [:], error: failure.text, on: id)
            }
        }
    }

    private func openDesignHistory(_ id: Int32, _ design: AIAssistantRecord.Design) {
        guard let context = chats?.context else {
            return
        }
        LocalAgentActionService.shared.perform(action: "loom_history", params: ["id": design.screen], chatKey: chatKey, source: "card") { [weak self] result in
            guard let self else {
                return
            }
            let report: [String: Any]
            switch result {
            case let .success(value):
                report = value as? [String: Any] ?? [:]
            case let .failure(failure):
                self.applyDesign(design.screen, result: [:], error: failure.text, on: id)
                return
            }
            guard let window = self.window(), let modal = LoomScreens.controller(AIAssistantDesignCard.historyScreenId, context: context, state: ["history": AIAssistantDesignCard.historyState(report, title: design.title)], onResult: { [weak self] value in
                guard let version = value.asInt else {
                    return
                }
                self?.performDesign(id, screen: design.screen, "loom_goto", ["id": design.screen, "version": version])
            }) as? LoomModalController else {
                return
            }
            showModal(with: modal, for: window)
        }
    }

    private func updateDesignKeys() {
        guard history.records.contains(where: { $0.design != nil }), let window = window(), designKeyWindow !== window else {
            return
        }
        designKeyWindow?.remove(object: designKeyToken, for: .Z, modifierFlags: [.command], forceCheckFlags: true)
        designKeyWindow?.remove(object: designKeyToken, for: .Z, modifierFlags: [.command, .shift], forceCheckFlags: true)
        designKeyWindow = window
        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            return self?.designKey("keyUndo") ?? .rejected
        }, with: designKeyToken, for: .Z, priority: .high, modifierFlags: [.command])
        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            return self?.designKey("keyRedo") ?? .rejected
        }, with: designKeyToken, for: .Z, priority: .high, modifierFlags: [.command, .shift])
    }

    private func designKey(_ name: String) -> KeyHandlerResult {
        guard isViewed, let window = designKeyWindow, window.isKeyWindow, !hasModals(window) else {
            return .rejected
        }
        if let text = window.firstResponder as? NSTextView, !text.string.isEmpty {
            return .rejected
        }
        guard let index = history.records.lastIndex(where: { $0.design != nil }), !history.records[index...].contains(where: { $0.outgoing }),
              let card = designCards[history.records[index].id] else {
            return .rejected
        }
        return card.handleKey(name) ? .invoked : .rejected
    }

    public func confirm(_ confirmation: LocalAgentConfirmation, completion: @escaping (LocalAgentPendingConfirmation.Outcome) -> Void) {
        assert(Thread.isMainThread)
        if let preview = confirmation.preview, preview.needsImageMetadata {
            let authorized = LocalAgentPasscodeGate.shared.authorizationCheck()
            preview.prepareImageMetadata { [weak self] prepared in
                DispatchQueue.main.async { [weak self] in
                    guard let self, authorized(), self.history.isStorageAvailable else {
                        completion(.declined)
                        return
                    }
                    var updated = confirmation
                    updated.preview = prepared
                    self.confirm(updated, completion: completion)
                }
            }
            return
        }
        if confirmation.handsOff {
            guard let draft = confirmation.draft, draft.peer != nil else {
                completion(.declined)
                return
            }
            let stored = confirmation.preview.flatMap { history.appendIncoming(file: $0, caption: draft.text) }
            guard confirmation.preview == nil || stored != nil else {
                completion(.declined)
                return
            }
            let record = stored ?? history.append(outgoing: false, text: draft.text)
            history.update(id: record.id) {
                $0.draft = AIAssistantRecord.Draft(chat: draft.chat, action: confirmation.actionTitle, state: .pending, peer: draft.peer, direct: true, tool: draft.tool, params: draft.params)
                $0.always = LocalAgentAlwaysStored.of(confirmation)
            }
            if !handOffs.values.map({ $0(false) }).contains(true), let last = handOffs.keys.max() {
                _ = handOffs[last]?(true)
            }
            onIncoming?(Incoming())
            publish()
            completion(.approved)
            return
        }
        let asked = Date()
        let approval = AIAssistantChatContents.approval(for: confirmation, asked: asked)
        let expires = asked.addingTimeInterval(approval == nil ? AIAssistantChatContents.confirmationTimeout : LocalAgentApprovalWindow.lifetime)
        if let draft = confirmation.draft {
            let record = confirmation.preview.flatMap { history.appendIncoming(file: $0, caption: draft.text) } ?? history.append(outgoing: false, text: draft.text)
            history.update(id: record.id) {
                $0.draft = AIAssistantRecord.Draft(chat: draft.chat, action: confirmation.actionTitle, state: .pending, peer: draft.peer, tool: approval == nil ? nil : draft.tool, params: approval == nil ? nil : draft.params)
                $0.approval = approval
                $0.always = LocalAgentAlwaysStored.of(confirmation)
            }
            confirmations[record.id] = (confirmation, completion)
            askRemotely(confirmation, record: record.id, expires: expires)
            onIncoming?(Incoming())
            kindPipe.putNext(())
            publish()
            approvals.begin(record.id, deferrable: approval != nil, expires: expires)
            return
        }
        if let preview = confirmation.preview {
            _ = history.appendIncoming(file: preview, caption: "")
        }
        let record = history.append(outgoing: false, text: "", widget: AIAssistantRecord.Widget(html: AIAssistantConfirmWidget.html, width: 0, height: 0, data: AIAssistantConfirmWidget.data(confirmation, state: .pending)))
        history.update(id: record.id) {
            $0.approval = approval
            $0.always = LocalAgentAlwaysStored.of(confirmation)
        }
        confirmations[record.id] = (confirmation, completion)
        askRemotely(confirmation, record: record.id, expires: expires)
        onIncoming?(Incoming(text: confirmation.title))
        kindPipe.putNext(())
        publish()
        approvals.begin(record.id, deferrable: approval != nil, expires: expires)
    }

    static func approval(for confirmation: LocalAgentConfirmation, asked: Date) -> AIAssistantRecord.Approval? {
        guard !confirmation.handsOff, confirmation.lockdownCategory == nil else {
            return nil
        }
        let draft = confirmation.draft.flatMap { $0.peer != nil && $0.tool != nil && $0.params != nil ? $0 : nil }
        guard confirmation.call != nil || draft != nil, confirmation.draft == nil || draft != nil else {
            return nil
        }
        return AIAssistantRecord.Approval(call: draft == nil ? confirmation.call : nil, fingerprint: LocalAgentApprovalFingerprint(confirmation), asked: Int32(asked.timeIntervalSince1970), expires: Int32(asked.addingTimeInterval(LocalAgentApprovalWindow.lifetime).timeIntervalSince1970))
    }

    private func askRemotely(_ confirmation: LocalAgentConfirmation, record id: Int32, expires: Date) {
        let pending = LocalAgentPendingConfirmation(confirmation, timeout: max(1, expires.timeIntervalSinceNow))
        guard pending.mayAskRemotely else { return }
        observeRemote(pending, record: id)
        if history.records.first(where: { $0.id == id })?.approval != nil {
            history.update(id: id) { $0.approval?.remote = pending.id }
        }
        LocalAgentRemoteConfirmation.start(pending)
    }

    private func observeRemote(_ pending: LocalAgentPendingConfirmation, record id: Int32) {
        remoteConfirmations[id] = pending
        pending.observe { [weak self] outcome, source in
            guard source == .bot else { return }
            DispatchQueue.main.async {
                guard let self else { return }
                switch outcome {
                case .approved:
                    self.answerApproval(id, approved: true)
                case .declined:
                    self.answerApproval(id, approved: false)
                case .expired, .deferred:
                    if self.confirmations[id] != nil {
                        self.resolveConfirmation(id, approved: false, state: .expired)
                    }
                }
            }
        }
    }

    private func chooseAlways(_ id: Int32) {
        let offer = confirmations[id]?.confirmation.always ?? history.records.first(where: { $0.id == id })?.always?.offer
        offer?.choose()
    }

    private func answerApproval(_ id: Int32, approved: Bool, always: Bool = false) {
        if approved, always {
            chooseAlways(id)
        }
        if confirmations[id] != nil {
            resolveConfirmation(id, approved: approved, state: approved ? .approved : .declined)
            return
        }
        guard approvals.phase(id) == .deferred, let record = history.records.first(where: { $0.id == id }) else {
            return
        }
        if record.draft != nil {
            if approved {
                sendStoredDraft(id)
            } else {
                declineDraft(id)
            }
            return
        }
        settleDeferredCard(id, approved: approved)
    }

    private func approvalShortWaitPassed(_ id: Int32, deferred: Bool) {
        guard deferred else {
            resolveConfirmation(id, approved: false, state: .expired)
            return
        }
        guard confirmations[id] != nil, let record = history.records.first(where: { $0.id == id }), let approval = record.approval else {
            approvals.settle(id)
            resolveConfirmation(id, approved: false, state: .expired)
            return
        }
        guard let pending = confirmations.removeValue(forKey: id) else {
            return
        }
        if record.draft != nil {
            history.update(id: id) { $0.draft?.direct = true }
        } else {
            updateActivity(id, data: AIAssistantConfirmWidget.data(pending.confirmation, state: .pending, expires: approval.expires, always: record.always))
        }
        let awaiting = LocalAgentAwaitingApproval(title: approval.fingerprint.title, expires: Date(timeIntervalSince1970: TimeInterval(approval.expires)))
        if let call = pending.confirmation.call {
            LocalAgentAmbientCall.shared.noteDeferred(call, awaiting)
        }
        bump(id)
        publish()
        pending.completion(.deferred)
    }

    private func approvalExpired(_ id: Int32) {
        if confirmations[id] != nil {
            resolveConfirmation(id, approved: false, state: .expired)
            return
        }
        remoteConfirmations.removeValue(forKey: id)?.settle(.expired, from: .mac)
        guard let record = history.records.first(where: { $0.id == id }) else {
            return
        }
        history.update(id: id) {
            $0.approval = nil
            if $0.draft?.state == .pending {
                $0.draft?.state = .expired
            }
        }
        if record.draft == nil, let fingerprint = record.approval?.fingerprint {
            updateActivity(id, data: AIAssistantConfirmWidget.data(LocalAgentConfirmation(title: fingerprint.title, text: fingerprint.text, actionTitle: fingerprint.action), state: .expired))
        }
        bump(id)
        publish()
    }

    private func settleDeferredCard(_ id: Int32, approved: Bool) {
        guard let record = history.records.first(where: { $0.id == id }), let approval = record.approval, approvals.settle(id) != nil else {
            return
        }
        remoteConfirmations.removeValue(forKey: id)?.settle(approved ? .approved : .declined, from: .mac)
        let fingerprint = approval.fingerprint
        history.update(id: id) { $0.approval = nil }
        updateActivity(id, data: AIAssistantConfirmWidget.data(LocalAgentConfirmation(title: fingerprint.title, text: fingerprint.text, actionTitle: fingerprint.action), state: approved ? .approved : .declined))
        bump(id)
        publish()
        let answered = Date()
        let asked = Date(timeIntervalSince1970: TimeInterval(approval.asked))
        guard approved else {
            notifyAgent(LocalAgentApprovalNote.declined(fingerprint.title, at: answered, asked: asked))
            return
        }
        guard let call = approval.call, let context = chats?.context else {
            notifyAgent(LocalAgentApprovalNote.approved(fingerprint.title, at: answered, asked: asked, result: .failure(.failed("Telegram couldn't find the approved request"))))
            return
        }
        LocalAgentActionService.shared.performApproved(call, approved: fingerprint, context: context) { [weak self] result in
            self?.notifyAgent(LocalAgentApprovalNote.approved(fingerprint.title, at: answered, asked: asked, result: result))
        }
    }

    private func settleDeferredDraft(_ id: Int32, approved: Bool, failure: String?) {
        guard let approval = history.records.first(where: { $0.id == id })?.approval, approvals.settle(id) != nil else {
            return
        }
        remoteConfirmations.removeValue(forKey: id)?.settle(approved ? .approved : .declined, from: .mac)
        history.update(id: id) { $0.approval = nil }
        let asked = Date(timeIntervalSince1970: TimeInterval(approval.asked))
        let title = approval.fingerprint.title
        if approved {
            notifyAgent(LocalAgentApprovalNote.approved(title, at: Date(), asked: asked, result: failure.map { .failure(.failed($0)) } ?? .success(["sent": true])))
        } else {
            notifyAgent(LocalAgentApprovalNote.declined(title, at: Date(), asked: asked))
        }
    }

    private func notifyAgent(_ note: String) {
        guard !isAnswering else {
            approvalNotes.append(note)
            return
        }
        ask(note, own: "", after: (history.records.last?.id ?? 0) + 1, withScreen: false)
    }

    private func flushApprovalNotes() {
        guard !isAnswering, !approvalNotes.isEmpty else {
            return
        }
        notifyAgent(approvalNotes.removeFirst())
    }

    private func restoreApprovals() {
        let now = Date()
        for record in history.records {
            guard let approval = record.approval else {
                if record.draft == nil, record.widget?.html == AIAssistantConfirmWidget.html, AIAssistantConfirmWidget.state(record.widget?.data) == .pending {
                    let expired = AIAssistantConfirmWidget.expired(record.widget?.data)
                    history.update(id: record.id) { $0.widget?.data = expired }
                }
                continue
            }
            let pending = record.draft.map { $0.state == .pending } ?? (AIAssistantConfirmWidget.state(record.widget?.data) == .pending)
            let expires = Date(timeIntervalSince1970: TimeInterval(approval.expires))
            guard pending, approvals.restore(record.id, expires: expires) else {
                let expired = AIAssistantConfirmWidget.expired(record.widget?.data)
                history.update(id: record.id) {
                    $0.approval = nil
                    if $0.draft?.state == .pending {
                        $0.draft?.state = .expired
                    }
                    if $0.draft == nil {
                        $0.widget?.data = expired
                    }
                }
                continue
            }
            let confirmation = LocalAgentConfirmation(title: approval.fingerprint.title, text: approval.fingerprint.text, actionTitle: approval.fingerprint.action)
            if record.draft != nil {
                history.update(id: record.id) { $0.draft?.direct = true }
            } else {
                history.update(id: record.id) { $0.widget?.data = AIAssistantConfirmWidget.data(confirmation, state: .pending, expires: approval.expires, always: record.always) }
            }
            if let remote = approval.remote, let draft = record.draft {
                var asked = confirmation
                asked.draft = LocalAgentConfirmation.Draft(chat: draft.chat, text: record.text, peer: draft.peer, tool: draft.tool, params: draft.params)
                asked.always = record.always?.offer
                asked.oneTime = record.always?.once
                asked.reset = record.always?.reset
                let pending = LocalAgentPendingConfirmation(asked, timeout: max(1, expires.timeIntervalSince(now)), now: now, id: remote)
                observeRemote(pending, record: record.id)
                LocalAgentRemoteConfirmation.resume(pending)
            }
        }
    }

    private func resolveConfirmation(_ id: Int32, approved: Bool, state: AIAssistantConfirmWidget.State) {
        let outcome: LocalAgentPendingConfirmation.Outcome = approved ? .approved : (state == .expired ? .expired : .declined)
        if let remote = remoteConfirmations.removeValue(forKey: id) {
            remote.settle(outcome, from: .mac)
        }
        guard let pending = confirmations.removeValue(forKey: id) else {
            return
        }
        approvals.settle(id)
        if history.records.first(where: { $0.id == id })?.approval != nil {
            history.update(id: id) { $0.approval = nil }
        }
        if pending.confirmation.draft != nil {
            let draftState: AIAssistantRecord.Draft.State
            switch state {
            case .approved:
                draftState = .sent
            case .declined:
                draftState = .declined
            default:
                draftState = .expired
            }
            history.update(id: id) { $0.draft?.state = draftState }
            bump(id)
            publish()
            pending.completion(outcome)
            return
        }
        updateActivity(id, data: AIAssistantConfirmWidget.data(pending.confirmation, state: state))
        publish()
        pending.completion(outcome)
    }

    private func widgetAsk(_ text: String?, from record: Int32) -> Result<String?, ChatCustomWidgetRequestError> {
        guard let text else {
            return .failure(.notAllowed)
        }
        let now = Date()
        if let last = widgetAsks[record], now.timeIntervalSince(last) < AIAssistantChatContents.widgetAskInterval {
            return .failure(.failed)
        }
        widgetAsks[record] = now
        return sendText(text, typed: "") == nil ? .failure(.failed) : .success("sent")
    }

    var isEmpty: Bool {
        return draft.available && draft.state.isEmpty && history.records.isEmpty
    }

    var releaseHolds: AIAssistantChatHolds {
        var holds = history.releaseHolds
        if draft.dirty { holds.insert(.unsaved) }
        if outbox.first != nil || restoringTurns { holds.insert(.working) }
        if viewers > 0 || parkedViewers > 0 {
            holds.insert(.viewed)
        }
        if pending > 0 || loadingAttachments > 0 || compactingId != nil || !runningTasks.isEmpty || !stops.isEmpty || !handOffs.isEmpty || !confirmations.isEmpty || !remoteConfirmations.isEmpty || !sendingDrafts.isEmpty || !streaming.isEmpty || !activeGoalRecords.isEmpty || !goalCards.isEmpty || !backgroundCards.isEmpty || loopPoll != nil || thinkingTimer != nil {
            holds.insert(.working)
        }
        if statusWaiting != nil || recentOfflineCard() != nil {
            holds.insert(.retry)
        }
        if !staged.isEmpty || pendingQuote != nil || clearSelection != nil {
            holds.insert(.composing)
        }
        if attachment != nil || floatingWindow != nil {
            holds.insert(.attached)
        }
        return holds
    }

    var canRelease: Bool {
        return releaseHolds.isEmpty
    }

    var historyAvailable: Bool { history.isStorageAvailable }

    var historyRecords: [AIAssistantRecord] {
        return history.records
    }

    var isBlank: Bool {
        return attachment == nil && draft.available && draft.state.isEmpty && history.isBlank
    }

    var holdsCopyKeptAside: Bool {
        return history.hasCopyKeptAside
    }

    private var agent: Int? {
        return chats?.store.conversation(conversationId)?.agent
    }

    public var allowsReplies: Bool {
        return true
    }

    private let replyRequestValue = ValuePromise<MessageId?>(nil, ignoreRepeated: false)
    private var pendingQuote: AIAssistantRecord.Quote?
    private var quotedMessages: [MessageId: Message] = [:]
    private var loadingQuotes = Set<MessageId>()

    public var replyRequest: Signal<MessageId?, NoError> {
        return replyRequestValue.get()
    }

    public func replyRequestHandled() {
        replyRequestValue.set(nil)
    }

    public static var focusMessage: ((any AccountContextProtocol, MessageId) -> Void)?

    public var canForwardMessages: Bool {
        return true
    }

    public func forwardObject(_ ids: [MessageId]) -> ShareObject? {
        guard let context = chats?.context else {
            return nil
        }
        let selected = Set(ids.map { recordId($0) })
        let records = history.records.filter { selected.contains($0.id) }
        if LocalWebWidget.blocksSending(records) {
            refuseWebWidget()
            return nil
        }
        let history = self.history
        let file: (AIAssistantRecord) -> (URL, LocalAgentFile.Kind)? = { record in
            if let attachment = record.attachment, !attachment.fileName.isEmpty {
                guard FileManager.default.fileExists(atPath: history.attachmentURL(attachment).path) else {
                    return nil
                }
                return (history.namedAttachmentURL(attachment), attachment.isImage ? .photo : (attachment.isVideo ? .video : LocalAgentFile.kind(for: attachment.name)))
            }
            if let voice = record.voice {
                let url = history.voiceURL(voice)
                return FileManager.default.fileExists(atPath: url.path) ? (url, .voice) : nil
            }
            return nil
        }
        let files = Dictionary(uniqueKeysWithValues: records.compactMap { record in file(record).map { (record.id, $0) } })
        return records.isEmpty ? nil : AIAssistantForwardObject(context, records: records, files: files)
    }

    public func keyboardCallback(messageId: MessageId, data: MemoryBuffer?) -> Bool {
        guard let data, String(data: data.makeData(), encoding: .utf8) == AIAssistantChatContents.sendToChatData else {
            return false
        }
        let id = recordId(messageId)
        if !canSendToCompanion {
            if let object = forwardObject([messageId]), let modal = AIAssistantChatContents.shareModal?(object), let window = (NSApp.keyWindow as? Window) ?? chats?.context.window {
                showModal(with: modal, for: window)
            }
            return true
        }
        guard sentToChat[id] == nil, let target = companionPeer, let object = forwardObject([messageId]) else {
            return true
        }
        sentToChat[id] = false
        bump(id)
        schedulePublish()
        _ = (object.perform(to: [target.id], threadId: nil) |> deliverOnMainQueue).start(error: { [weak self] error in
            guard let self else {
                return
            }
            self.sentToChat.removeValue(forKey: id)
            self.bump(id)
            self.schedulePublish()
            if let window = self.chats?.context.window {
                showModalText(for: window, text: error.isEmpty ? L.aiAssistant.chatContentsCouldNotSend(target.displayTitle) : error)
            }
        }, completed: { [weak self] in
            guard let self else {
                return
            }
            guard self.sentToChat[id] != nil else {
                return
            }
            self.sentToChat[id] = true
            self.bump(id)
            self.schedulePublish()
        })
        return true
    }

    public func focusExternalMessage(_ id: MessageId) -> Bool {
        guard let context = chats?.context, let focus = AIAssistantChatContents.focusMessage, id.namespace != AIAssistantRecord.Quote.selectionNamespace else {
            return false
        }
        focus(context, id)
        return true
    }

    private var currentReply: () -> MessageId? = { nil }
    private var clearReply: () -> Void = {}

    public func setReplyAccess(current: @escaping () -> MessageId?, clear: @escaping () -> Void) {
        currentReply = current
        clearReply = clear
    }

    func takeShortcutFocus() -> AIAssistantRecord.Quote? {
        guard let quote = takeQuote(currentReply()) else {
            return nil
        }
        clearReply()
        return quote
    }

    private var attachmentQuotes: Int32 = 0
    private var requestStarted: Date?

    public func quoteAttachment(kind: String, title: String) {
        let used = history.records.compactMap { $0.quote?.namespace == AIAssistantRecord.Quote.attachmentNamespace ? $0.quote?.id : nil }.max() ?? 0
        attachmentQuotes = max(attachmentQuotes, used) + 1
        let peer = speakerPeer(kind)
        let quote = AIAssistantRecord.Quote(peer: peer.id.toInt64(), namespace: AIAssistantRecord.Quote.attachmentNamespace, id: attachmentQuotes, chat: kind, author: kind, text: title)
        askAbout(quote, message: attachmentMessage(quote))
    }

    private var selectionQuotes: Int32 = 0
    private var clearSelection: (id: Int32, run: () -> Void)?

    public func askAboutSelection(peer: Peer, ids: [MessageId], clear: @escaping () -> Void) {
        guard let context = chats?.context, !ids.isEmpty else {
            return
        }
        disposables.add((context.account.postbox.messagesAtIds(ids) |> take(1) |> deliverOnMainQueue).start(next: { [weak self] messages in
            guard let self, !messages.isEmpty else {
                return
            }
            let quote = self.selectionQuote(peer: peer, messages: messages)
            self.clearSelection = (quote.id, clear)
            self.askAbout(quote, message: self.attachmentMessage(quote))
        }))
    }

    public func shareMessages(_ ids: [MessageId], comment: String) {
        guard let context = chats?.context, let peerId = ids.first?.peerId else {
            return
        }
        disposables.add((combineLatest(context.account.postbox.messagesAtIds(ids), context.account.postbox.loadedPeerWithId(peerId)) |> take(1) |> deliverOnMainQueue).start(next: { [weak self] messages, peer in
            guard let self, !messages.isEmpty else {
                return
            }
            let quote = self.selectionQuote(peer: peer, messages: messages.sorted { $0.index < $1.index })
            if comment.isEmpty {
                self.askAbout(quote, message: self.attachmentMessage(quote))
            } else {
                _ = self.sendText(comment, quote: quote)
            }
        }))
    }

    public func shareText(_ text: String) {
        _ = sendText(text, typed: "")
    }

    private func selectionQuote(peer: Peer, messages: [Message]) -> AIAssistantRecord.Quote {
        let chat = peer.displayTitle
        let selected = messages.map { message -> AIAssistantRecord.Quote.Selected in
            var text = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !message.media.isEmpty {
                text = text.isEmpty ? "[media]" : "\(text) [with media]"
            }
            return AIAssistantRecord.Quote.Selected(id: message.id.id, date: message.timestamp, author: message.author?.displayTitle ?? chat, text: text)
        }
        let used = history.records.compactMap { $0.quote?.namespace == AIAssistantRecord.Quote.selectionNamespace ? $0.quote?.id : nil }.max() ?? 0
        selectionQuotes = max(selectionQuotes, used) + 1
        let count = L.aiAssistant.chatContentsSelectedMessages(messages.count)
        return AIAssistantRecord.Quote(peer: peer.id.toInt64(), namespace: AIAssistantRecord.Quote.selectionNamespace, id: selectionQuotes, chat: chat, author: AIAssistantChatContents.multiReplyTitle, text: count, messages: AIAssistantRecord.Quote.selectionTranscript(selected))
    }

    static let multiReplyTitle = L.aiAssistant.chatContentsMultiReply

    public func dropSelection() {
        guard let quote = pendingQuote, quote.namespace == AIAssistantRecord.Quote.selectionNamespace else {
            return
        }
        pendingQuote = nil
        clearSelection = nil
        if currentReply() == AIAssistantChatContents.messageId(quote) {
            clearReply()
        }
    }

    private func attachmentMessage(_ quote: AIAssistantRecord.Quote) -> Message {
        let peer = speakerPeer(quote.author)
        let id = AIAssistantChatContents.messageId(quote)
        var peers = SimpleDictionary<PeerId, Peer>()
        peers[peer.id] = peer
        return Message(stableId: UInt32(9_000_000) + UInt32(clamping: quote.id), stableVersion: 0, id: id, globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: Int32(Date().timeIntervalSince1970), flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: peer, text: quote.text, attributes: [], media: [], peers: peers, associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    public func askAbout(_ quote: AIAssistantRecord.Quote, message: Message) {
        quotedMessages[message.id] = message
        pendingQuote = quote
        replyRequestValue.set(AIAssistantChatContents.messageId(quote))
    }

    static func messageId(_ quote: AIAssistantRecord.Quote) -> MessageId {
        return MessageId(peerId: PeerId(quote.peer), namespace: quote.namespace, id: quote.id)
    }

    private func quotedMessage(_ quote: AIAssistantRecord.Quote) -> Message? {
        let id = AIAssistantChatContents.messageId(quote)
        if let message = quotedMessages[id] {
            return message
        }
        if quote.isSynthetic {
            let message = attachmentMessage(quote)
            quotedMessages[id] = message
            return message
        }
        guard let context = chats?.context, !loadingQuotes.contains(id) else {
            return nil
        }
        loadingQuotes.insert(id)
        disposables.add((context.account.postbox.messageAtId(id) |> take(1) |> deliverOnMainQueue).start(next: { [weak self] message in
            guard let self, let message else {
                return
            }
            self.quotedMessages[id] = message
            self.publish()
        }))
        return nil
    }

    private func takeQuote(_ id: MessageId?) -> AIAssistantRecord.Quote? {
        guard let id, let quote = pendingQuote, AIAssistantChatContents.messageId(quote) == id else {
            return nil
        }
        pendingQuote = nil
        return quote
    }

    private func replyRecord(_ id: MessageId) -> Int32? {
        let record = recordId(id)
        return history.records.contains(where: { $0.id == record }) ? record : nil
    }

    private func replyPrefix(_ replyTo: Int32?) -> String {
        guard let replyTo, let record = history.records.first(where: { $0.id == replyTo }) else {
            return ""
        }
        return AIAssistantHistory.replyContext(record)
    }

    @discardableResult
    private func checkStorage() -> Bool {
        guard history.isStorageAvailable, chats?.store.isStorageAvailable != false else {
            if let window = window() {
                alert(for: window, info: AIAssistantChats.storageUnavailableText)
            }
            return false
        }
        return true
    }

    private func handleLocalCommand(_ trimmed: String) -> Bool {
        if let command = attachment?.commands.first(where: { "/" + $0.text == trimmed.lowercased() }) {
            history.append(outgoing: true, text: trimmed)
            publish()
            command.run()
            return true
        }
        if AIAssistantChatContents.resetCommands.contains(trimmed.lowercased()) {
            clearHistory()
            chats?.resetTitle(conversationId)
            appendIncoming(L.aiAssistant.chatContentsNewConversation)
            return true
        }
        if AIAssistantChatContents.helpCommands.contains(trimmed.lowercased()) {
            appendIncoming(AIAssistantChatContents.helpText)
            return true
        }
        if AIAssistantChatContents.compactCommands.contains(trimmed.lowercased()) {
            compact(manual: true)
            return true
        }
        let plan = AIAssistantPlan.command(trimmed)
        if group == nil, plan.matched, plan.task.isEmpty {
            planMode = true
            return true
        }
        return false
    }

    private func sendText(_ text: String, typed: String? = nil, replyTo: Int32? = nil, quote: AIAssistantRecord.Quote? = nil) -> MessageId? {
        guard checkStorage() else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !handleLocalCommand(trimmed) else { return nil }
        return enqueue([(trimmed, nil)], typed: typed, replyTo: replyTo, quote: quote).first.map { messageId($0.id) }
    }

    private func enqueue(_ items: [(String, AIAssistantRecord.ComposerFile?)], typed: String?, replyTo: Int32?, quote: AIAssistantRecord.Quote?, composerRevision: UUID? = nil) -> [AIAssistantRecord] {
        let planning = group == nil && planMode && items.first?.1 == nil && items.first?.0.hasPrefix("/") == false
        let records = outbox.enqueue(items, typed: typed, plan: planning, replyTo: replyTo, quote: quote, composerRevision: composerRevision)
        guard let first = records.first else {
            if let window = window() { showModalText(for: window, text: AIAssistantChats.storageUnavailableText) }
            return []
        }
        if planning { planMode = false }
        if let quote, quote.namespace == AIAssistantRecord.Quote.selectionNamespace, let clear = clearSelection, clear.id == quote.id {
            clearSelection = nil
            clear.run()
        }
        if !isMotionLab {
            chats?.touched(conversationId, text: first.text.isEmpty ? first.delivery?.file?.name ?? "" : first.text)
        }
        publish()
        Queue.mainQueue().async { [weak self] in self?.drainOutbox() }
        return records
    }

    private func drainOutbox() {
        guard !restoringTurns, !checkingDelivery, !deliveryRetryScheduled, !LocalAgentPasscodeGate.shared.isLocked, outbox.active == nil,
              connection.isOnline || isMotionLab, history.isStorageAvailable, let head = outbox.first else { return }
        if let changed = outbox.queued.first(where: { $0.delivery?.native?.change != nil }), let native = changed.delivery?.native {
            if let turn = native.turn, let change = native.change {
                applyNativeChange(changed.id, turn: turn, change: change)
            } else {
                offerToDictator(changed, after: native.after)
            }
            return
        }
        guard compactingId == nil else { return }
        if pending > 0 {
            guard connection.status?.editableTurnQueue == true, group == nil, attachment?.turnHandler == nil,
                  stops.count == 1, let parent = nativeTurns.first(where: { stops[$0.key] != nil })?.value else { return }
            if chatPeer.flatMap({ chats?.chatAgentNames($0) })?.isEmpty != false, let offer = outbox.nextNativeOffer(after: parent) {
                offerToDictator(offer.record, after: offer.after)
            }
            return
        }
        guard fileRetry != head.token else { return }
        if head.attempted, group == nil, attachment?.turnHandler == nil, !isMotionLab {
            checkingDelivery = true
            let chat = chatKey
            disposables.add((service.perform(account: accountPeerId.toInt64()) { $0.turns(chat: chat) } |> deliverOnMainQueue).start(next: { [weak self] listed in
                guard let self else { return }
                self.checkingDelivery = false
                guard self.outbox.first?.token == head.token else {
                    self.drainOutbox()
                    return
                }
                if let known = listed.first(where: { $0.clientTurn == head.token }) {
                    if known.state == "queued", head.native != nil {
                        self.updateNativeTurn(head.token, turn: known.id)
                        self.scheduleDeliveryRetry()
                    } else {
                        self.adoptTurn(known, token: head.token)
                    }
                } else if let record = self.history.records.first(where: { $0.delivery?.token == head.token }), let native = record.delivery?.native {
                    self.offerToDictator(record, after: native.after)
                } else {
                    self.beginDelivery()
                }
            }, error: { [weak self] _ in
                self?.checkingDelivery = false
                self?.scheduleDeliveryRetry()
            }))
        } else {
            beginDelivery()
        }
    }

    private func updateNativeTurn(_ token: String, turn: String) {
        guard let record = history.records.first(where: { $0.delivery?.token == token }), record.delivery?.native?.turn != turn else { return }
        history.update(id: record.id) { $0.delivery?.native?.turn = turn }
        history.flush()
    }

    private func adoptTurn(_ turn: LocalAgentTurnInfo, token: String) {
        if turn.delivered == "message" {
            completeDelivery(token)
            acknowledgeQueuedTurn(turn.id)
            return
        }
        guard outbox.claim(token) else { return }
        request({ client, onTranscript, onProgress, onDelta in
            client.attach(turn: turn.id, onTranscript: onTranscript, onProgress: onProgress, onDelta: onDelta)
        }, resume: TurnResume(turn: turn.id, activity: nil, placeholder: nil, started: nil), delivery: token)
    }

    private func acknowledgeQueuedTurn(_ id: String) {
        history.flush()
        guard !history.hasUnsavedRecords else { return }
        let chat = chatKey
        disposables.add(service.perform(account: accountPeerId.toInt64()) { $0.acknowledgeQueuedTurn(chat: chat, turn: id) }.start())
    }

    private func offerToDictator(_ record: AIAssistantRecord, after: String) {
        guard let delivery = record.delivery else { return }
        if delivery.native == nil {
            history.update(id: record.id) {
                $0.delivery?.attempted = true
                $0.delivery?.native = .init(after: after)
            }
        }
        history.flush()
        guard !history.hasUnsavedRecords else {
            scheduleDeliveryRetry()
            return
        }
        let chat = chatKey
        let title = conversationTitle
        let agent = self.agent
        let prefix = (record.quote?.context ?? "") + replyPrefix(record.replyTo)
        let past = history.turns(before: record.id, skip: Self.isProgress)
        let screen = attachment == nil ? screenContext : nil
        let attached = attachedContext() + (protectedChat?.agentScope ?? companionPeer.map(Self.chatScope) ?? "")
        checkingDelivery = true
        disposables.add((service.perform(account: accountPeerId.toInt64()) { client in
            let suffix = attached + (screen?().map { Self.floatingContext($0) } ?? "")
            return client.queueTurn(chat: chat, after: after, clientTurn: delivery.token, text: record.text, own: delivery.typed ?? record.text, prefix: prefix, suffix: suffix, agent: agent, history: past, title: title)
        } |> deliverOnMainQueue).start(next: { [weak self] turn in
            guard let self else { return }
            self.checkingDelivery = false
            if let turn {
                self.updateNativeTurn(delivery.token, turn: turn.id)
            } else {
                self.returnToLocalQueue(record.id)
            }
            self.drainOutbox()
        }, error: { [weak self] _ in
            self?.checkingDelivery = false
            self?.scheduleDeliveryRetry()
        }))
    }

    private func returnToLocalQueue(_ id: Int32) {
        if let change = history.records.first(where: { $0.id == id })?.delivery?.native?.change {
            outbox.resolveChange(id, change: change, applied: true)
        }
        history.update(id: id) { $0.delivery?.native = nil }
        history.flush()
        bump(id)
        publish()
    }

    private func applyNativeChange(_ id: Int32, turn: String, change: AIAssistantRecord.Delivery.Change) {
        let chat = chatKey
        checkingDelivery = true
        disposables.add((service.perform(account: accountPeerId.toInt64()) { client in
            client.changeQueuedTurn(chat: chat, turn: turn, revision: change.revision, text: change.text)
        } |> deliverOnMainQueue).start(next: { [weak self] result in
            guard let self else { return }
            self.checkingDelivery = false
            switch result {
            case .applied:
                self.outbox.resolveChange(id, change: change, applied: true)
            case .missing:
                self.returnToLocalQueue(id)
            case .started:
                self.outbox.resolveChange(id, change: change, applied: false)
                self.appendIncoming(L.aiAssistant.chatContentsAlreadySent)
            }
            self.bump(id)
            self.publish()
            self.drainOutbox()
        }, error: { [weak self] _ in
            self?.checkingDelivery = false
            self?.scheduleDeliveryRetry()
        }))
    }

    private func beginDelivery() {
        guard history.isStorageAvailable else { return }
        guard let head = outbox.first else { return }
        let waiting = history.records.filter { $0.delivery?.token == head.token }.map(\.id)
        let batch = outbox.begin(online: connection.isOnline || isMotionLab, compacting: compactingId != nil, pending: pending)
        guard let first = batch.first, let delivery = first.delivery else {
            if history.hasUnsavedRecords { scheduleDeliveryRetry() }
            return
        }
        forgetRecordState(Set(waiting).subtracting(batch.map(\.id)))
        for record in batch { bump(record.id) }
        if delivery.file == nil {
            deliverText(first, delivery: delivery)
        } else {
            prepareFiles(batch, token: delivery.token)
        }
    }

    private func completeDelivery(_ token: String?) {
        guard let token else { return }
        let records = history.records.filter { $0.delivery?.token == token }
        guard !records.isEmpty else { return }
        if failedFile == token { failedFile = nil }
        outbox.finish(token)
        for record in records {
            bump(record.id)
            discardComposerFile(record.delivery?.file)
        }
        publish()
        Queue.mainQueue().async { [weak self] in self?.drainOutbox() }
    }

    private func scheduleDeliveryRetry() {
        guard !deliveryRetryScheduled else { return }
        deliveryRetryScheduled = true
        Queue.mainQueue().after(3) { [weak self] in
            self?.deliveryRetryScheduled = false
            self?.drainOutbox()
        }
    }

    private func retryDelivery(_ token: String?, error: LocalAgentError) -> Bool {
        guard let token, outbox.active == token else { return false }
        if !Self.canReconnect(error), history.isStorageAvailable {
            completeDelivery(token)
            return false
        }
        for record in history.records where record.delivery?.token == token { bump(record.id) }
        outbox.release(token)
        scheduleDeliveryRetry()
        publish()
        return true
    }

    private func deliverText(_ record: AIAssistantRecord, delivery: AIAssistantRecord.Delivery) {
        let trimmed = record.text
        let typed = delivery.typed
        let replyTo = record.replyTo
        let quote = record.quote
        if group == nil, let chatPeer, let names = chats?.chatAgentNames(chatPeer), !names.isEmpty {
            if let target = AIAssistantChatAgents.kickTarget(trimmed), let agentId = AIAssistantChatAgents.match(target, agents: names) {
                publish()
                completeDelivery(delivery.token)
                confirmKick(agentId, from: chatPeer)
                return
            }
            if let addressed = AIAssistantChatAgents.addressed(trimmed, agents: names) {
                if !isMotionLab {
                    chats?.touched(conversationId, text: trimmed)
                }
                publish()
                askAgent(addressed.agent, text: (quote?.context ?? "") + replyPrefix(replyTo) + trimmed, own: typed ?? trimmed, after: record.id, delivery: delivery.token)
                return
            }
        }
        let planCommand = AIAssistantPlan.command(trimmed)
        if AIAssistantChatContents.retryCommands.contains(trimmed.lowercased()), failedPrompt == nil, hasRecoverableRequest {
            completeDelivery(delivery.token)
            recoverSavedRequest()
            return
        }
        if AIAssistantChatContents.retryCommands.contains(trimmed.lowercased()), let prompt = failedPrompt {
            completeDelivery(delivery.token)
            runPrompt(prompt)
            return
        }
        let planning = group == nil && (planCommand.matched || delivery.plan)
        let task = planCommand.matched ? planCommand.task : trimmed
        let own = typed ?? task
        let question = (quote?.context ?? "") + replyPrefix(replyTo) + task
        if !isMotionLab {
            chats?.touched(conversationId, text: trimmed)
            chats?.shortcuts.learn(trimmed, contents: self)
        }
        publish()
        if let protectedChat, protectedChat.needsNotice(shown: history.records.filter { !$0.outgoing }.map(\.text)) {
            appendIncoming(protectedChat.notice)
        }
        if planning {
            ask(question, own: own, after: record.id, plan: true, delivery: delivery.token)
        } else if trimmed.hasPrefix("/") {
            let chat = chatKey
            let agent = self.agent
            let loopCommand = trimmed.lowercased().hasPrefix("/loop")
            disposables.add((service.perform { $0.command(trimmed, chatKey: chat, agent: agent) } |> deliverOnMainQueue).start(next: { [weak self] reply in
                if let reply {
                    self?.completeDelivery(delivery.token)
                    self?.appendIncoming(reply)
                    if loopCommand {
                        self?.refreshLoops()
                    }
                } else {
                    self?.ask(question, own: own, after: record.id, delivery: delivery.token)
                }
            }, error: { [weak self] _ in
                self?.ask(question, own: own, after: record.id, delivery: delivery.token)
            }))
        } else {
            ask(question, own: own, after: record.id, continuable: true, delivery: delivery.token)
        }
    }

    public var screenContext: (() -> String?)?

    static func chatScope(_ peer: Peer) -> String {
        return "\n\n[This conversation belongs to the Telegram chat \"\(peer.displayTitle)\" (chat id \(peer.id.toInt64())). Here, there, this chat, what's going on and similar words mean that chat: read it with the telegram tools by this id, and don't look at or summarize other chats unless the user asks about them by name.]"
    }

    static func floatingContext(_ screen: String) -> String {
        return "\n\n[Asked from the floating assistant, which sits over the Telegram app. Assume the request is about what is on screen right now unless it clearly is not: the open chat, screen or modal below. Words like this, here, him, her, them, it, reply, answer, summarize, translate or send refer to it. Results the user wants delivered (messages, files, photos, polls) go into the open chat with the telegram tools (send_message, send_file and the like, using its id), not into this assistant conversation, unless they ask for them here. Telegram shows the user a confirmation card in this conversation before anything is sent as them, so act directly instead of asking first. On screen now: \(screen)]"
    }

    private func ask(_ text: String, own: String? = nil, after id: Int32, withScreen: Bool = true, plan: Bool = false, continuable: Bool = false, delivery: String? = nil, finished: ((String?) -> Void)? = nil) {
        let chat = chatKey
        let title = conversationTitle
        let agent = self.agent
        let past = history.turns(before: id, skip: AIAssistantChatContents.isProgress)
        let screen = withScreen && attachment == nil ? screenContext : nil
        let attached = attachedContext() + (protectedChat?.agentScope ?? companionPeer.map(AIAssistantChatContents.chatScope) ?? "")
        if let group {
            let groupPast = history.groupTurns(before: id, skip: AIAssistantChatContents.isProgress)
            let replyTo = replyAgent(id)
            requestGroup({ client, onEvent in
                let context = screen?().map { AIAssistantChatContents.floatingContext($0) } ?? ""
                return client.streamGroup(chatKey: chat, group: group, text: text + attached + context, own: own, history: groupPast, replyTo: replyTo, title: title, onEvent: onEvent)
            }, delivery: delivery, finished: finished)
            return
        }
        var done = finished
        if plan {
            AIAssistantPlanning.begin(chat)
            done = { [weak self] reply in
                AIAssistantPlanning.end(chat)
                if reply != nil {
                    self?.showPlan(after: id)
                }
                finished?(reply)
            }
        }
        if let turnHandler = attachment?.turnHandler {
            request({ _, _, _, _ in
                .success("")
            }, customTurn: (text, turnHandler), continueAfter: continuable && !plan ? id : nil, delivery: delivery, finished: done)
            return
        }
        request({ client, onTranscript, onProgress, onDelta in
            let context = screen?().map { AIAssistantChatContents.floatingContext($0) } ?? ""
            return client.stream(chatKey: chat, text: text + attached + context, own: own, agent: agent, history: past, title: title, plan: plan, onTranscript: onTranscript, onProgress: onProgress, onDelta: onDelta)
        }, continueAfter: continuable && !plan ? id : nil, delivery: delivery, finished: done)
    }

    private func askAgent(_ agentId: Int, text: String, own: String, after id: Int32, delivery: String? = nil) {
        let chat = chatKey
        let title = conversationTitle
        let past = history.turns(before: id, skip: AIAssistantChatContents.isProgress)
        let screen = attachment == nil ? screenContext : nil
        let attached = attachedContext()
        request({ client, onTranscript, onProgress, onDelta in
            let context = screen?().map { AIAssistantChatContents.floatingContext($0) } ?? ""
            return client.stream(chatKey: chat, text: text + attached + context, own: own, agent: agentId, history: past, title: title, onTranscript: onTranscript, onProgress: onProgress, onDelta: onDelta)
        }, replyAgent: agentId, delivery: delivery, finished: { [weak self] _ in
            self?.chats?.loadHooks()
        })
    }

    private func confirmKick(_ agentId: Int, from chat: Int64) {
        let name = agentName(agentId)
        let place = companion?.displayTitle ?? L.aiAssistant.chatContentsThisChat
        guard let window = window() ?? floatingWindow else {
            return
        }
        verifyAlert(for: window, header: L.aiAssistant.chatContentsRemoveAgentTitle(name), information: L.aiAssistant.chatContentsRemoveAgentInfo(name, place), ok: L.aiAssistant.chatContentsRemove, successHandler: { [weak self] _ in
            self?.chats?.removeAgent(agentId, fromChat: chat) { error in
                if let error {
                    self?.appendError(error)
                } else {
                    self?.appendIncoming(L.aiAssistant.chatContentsAgentRemoved(name, place))
                }
            }
        })
    }

    func announceShortcut(_ shown: String, quote: AIAssistantRecord.Quote?) -> Int32 {
        let record = history.append(outgoing: true, text: shown, quote: quote)
        chats?.touched(conversationId, text: shown)
        publish()
        return record.id
    }

    func askShortcut(_ prompt: String, shown: String, quote: AIAssistantRecord.Quote? = nil, announced: Int32? = nil, focused: Bool = false, completion: @escaping (String?) -> Void) {
        let record = announced ?? announceShortcut(shown, quote: quote)
        ask(prompt, own: "", after: record, withScreen: !focused, finished: completion)
    }

    func composeShortcut(_ prompt: String, shown: String, quote: AIAssistantRecord.Quote? = nil, announced: Int32? = nil, completion: @escaping (String?) -> Void) {
        if announced == nil {
            _ = announceShortcut(shown, quote: quote)
        }
        request({ client, _, _, onDelta in
            client.compose(prompt, onDelta: onDelta)
        }, finished: completion)
    }

    func shortcutNote(_ text: String) {
        appendIncoming(text)
    }

    private var failedPromptKey: String {
        return "ai_assistant_failed_prompt_\(conversationId)"
    }

    var hasRecoverableRequest: Bool {
        return failedPrompt == nil && AIAssistantEncryptedStorage.hasLegacyPrompt(failedPromptKey, in: history.directory)
    }

    func recoverSavedRequest() {
        guard checkStorage(), hasRecoverableRequest, let window = window() else { return }
        var destination = accountPeer.displayTitle
        if let phone = (accountPeer as? TelegramUser)?.phone, !phone.isEmpty { destination += " (\(phone))" }
        let authorized = LocalAgentPasscodeGate.shared.authorizationCheck()
        verifyAlert(for: window, header: L.aiAssistant.chatContentsRecoverRequestTitle, information: L.aiAssistant.chatContentsRecoverRequestInfo(destination), ok: L.aiAssistant.chatContentsRecover, successHandler: { [weak self] _ in
            guard let self, authorized(), self.checkStorage() else { return }
            do {
                if let prompt = try AIAssistantEncryptedStorage.recoverLegacyPrompt(self.failedPromptKey, to: self.history.directory.appendingPathComponent("failed-prompt.txt"), confirmed: true) {
                    self.inputTextRequestValue.set(prompt)
                }
            } catch {
                if let window = self.window() { alert(for: window, info: AIAssistantChats.storageUnavailableText) }
            }
        })
    }

    private var failedPrompt: String? {
        get {
            let file = history.directory.appendingPathComponent("failed-prompt.txt")
            if FileManager.default.fileExists(atPath: file.path) {
                guard let data = try? AIAssistantEncryptedStorage.read(from: file), let value = String(data: data, encoding: .utf8), !value.isEmpty else { return nil }
                return value
            }
            return nil
        }
        set {
            let file = history.directory.appendingPathComponent("failed-prompt.txt")
            guard (try? AIAssistantEncryptedStorage.write(Data((newValue ?? "").utf8), to: file)) != nil else { return }
        }
    }

    @discardableResult
    func runPrompt(_ prompt: String) -> Bool {
        guard checkStorage() else { return false }
        let chat = chatKey
        let title = conversationTitle
        let agent = self.agent
        failedPrompt = nil
        let failed: () -> Void = { [weak self] in
            self?.failedPrompt = prompt
            if let last = self?.history.records.last, AIAssistantStatusWidget.card(last) != nil {
                return
            }
            self?.appendIncoming(L.aiAssistant.chatContentsRequestKept)
        }
        if let group {
            let groupPast = history.groupTurns(skip: AIAssistantChatContents.isProgress)
            requestGroup({ client, onEvent in
                client.streamGroup(chatKey: chat, group: group, text: prompt, own: "", history: groupPast, title: title, onEvent: onEvent)
            }, failed: failed)
            return true
        }
        let past = history.turns(skip: AIAssistantChatContents.isProgress)
        request({ client, onTranscript, onProgress, onDelta in
            client.stream(chatKey: chat, text: prompt, own: "", agent: agent, history: past, title: title, onTranscript: onTranscript, onProgress: onProgress, onDelta: onDelta)
        }, failed: failed)
        return true
    }

    private func replyAgent(_ id: Int32) -> Int? {
        guard let replyTo = history.records.first(where: { $0.id == id })?.replyTo else {
            return nil
        }
        return history.records.first(where: { $0.id == replyTo })?.agent
    }

    private func snapshotMedia(_ media: Media, reusing previous: [AIAssistantRecord.ComposerFile] = []) -> AIAssistantRecord.ComposerFile? {
        let attachment = Self.attachment(media)?.1
        guard attachment != nil || Self.structured(media) != nil else {
            appendError(L.aiAssistant.chatContentsUnsupportedAttachment)
            return nil
        }
        if !previous.isEmpty {
            let encoder = PostboxEncoder()
            encoder.encodeRootObject(media)
            let data = encoder.makeData()
            if let existing = previous.first(where: { $0.media == data }) { return existing }
        }
        let name = attachment?.name ?? Self.stagedFile(media)?.name ?? ""
        let file = ChatCustomStagedFile(id: 0, url: URL(fileURLWithPath: NSTemporaryDirectory()), isImage: media is TelegramMediaImage, name: name, size: attachment?.size ?? 0, media: media)
        guard let source = snapshot(file) else {
            appendError(L.aiAssistant.chatContentsCouldNotReadFile(name))
            return nil
        }
        return source
    }

    private func enqueueMedia(_ items: [(media: Media, caption: String)], replyTo: Int32?) -> [MessageId?] {
        guard checkStorage() else { return items.map { _ in nil } }
        var files: [(String, AIAssistantRecord.ComposerFile?)] = []
        for item in items {
            guard let source = snapshotMedia(item.media) else {
                files.forEach { discardComposerFile($0.1) }
                return items.map { _ in nil }
            }
            files.append((item.caption, source))
        }
        let records = enqueue(files, typed: nil, replyTo: replyTo, quote: nil)
        guard !records.isEmpty else {
            files.forEach { discardComposerFile($0.1) }
            return items.map { _ in nil }
        }
        return records.map { messageId($0.id) }
    }

    private func fileDeliveryFailed(_ token: String, message: String) {
        guard outbox.active == token else { return }
        for record in history.records where record.delivery?.token == token { bump(record.id) }
        outbox.release(token)
        publish()
        if failedFile != token {
            failedFile = token
            appendError(message)
        }
        fileRetry = token
        Queue.mainQueue().after(30) { [weak self] in
            guard let self, self.fileRetry == token else { return }
            self.fileRetry = nil
            self.drainOutbox()
        }
    }

    private func canDeliverFiles(_ token: String) -> Bool {
        guard outbox.active == token else { return false }
        guard history.isStorageAvailable, !LocalAgentPasscodeGate.shared.isLocked else {
            outbox.release(token)
            return false
        }
        return true
    }

    private func prepareFiles(_ batch: [AIAssistantRecord], token: String) {
        let files = batch.compactMap { record in record.delivery?.file.map { (record, stagedFile($0, id: Int(record.id))) } }
        ImageDecodeClient.synchronousQueue.async { [weak self] in
            var images: [Int: CGImage] = [:]
            for (_, file) in files where file.media == nil && file.isImage && file.url.pathExtension.lowercased() != "gif" {
                if let data = try? Data(contentsOf: file.url), let image = isolatedCGImage(data: data) { images[file.id] = image }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.canDeliverFiles(token) else { return }
                var items: [(media: Media, record: AIAssistantRecord)] = []
                for (record, file) in files {
                    guard let media = file.media ?? self.stagedMedia(file, decodedImage: images[file.id]) else {
                        self.fileDeliveryFailed(token, message: L.aiAssistant.chatContentsCouldNotReadFile(file.name))
                        return
                    }
                    if let voice = media as? TelegramMediaFile, voice.isVoice, files.count == 1 {
                        self.deliverVoice(voice, record: record, token: token)
                        return
                    }
                    items.append((media, record))
                }
                self.deliverAttachments(items, token: token)
            }
        }
    }

    private func loadQueuedMedia(_ media: Media, resource: MediaResource, source: AIAssistantRecord.ComposerFile?) -> Signal<Data?, NoError> {
        if let saved = savedMedia(source) { return saved }
        let mediaBox = postbox.mediaBox
        let load = mediaBox.resourceData(resource) |> filter { $0.complete } |> take(1)
        let fetch: Signal<FetchResourceSourceType, FetchResourceError>? = resource is LocalFileMediaResource || resource is AIAssistantMediaResource ? nil : fetchedMediaResource(mediaBox: mediaBox, userLocation: .other, userContentType: .file, reference: AnyMediaReference.standalone(media: media).resourceReference(resource))
        let content = Signal<Data?, NoError> { subscriber in
            let fetching = fetch?.start(error: { _ in
                subscriber.putNext(nil)
                subscriber.putCompletion()
            })
            let loading = load.start(next: { result in
                let reader = result.reader()
                subscriber.putNext(reader.flatMap { $0.contentSize <= Int64(LocalAgentUpload.maximumBytes) ? $0.readAll() : nil })
                subscriber.putCompletion()
            })
            return ActionDisposable {
                fetching?.dispose()
                loading.dispose()
            }
        }
        return content |> take(1) |> timeout(Self.attachmentLoadTimeout, queue: Queue.concurrentDefaultQueue(), alternate: .single(nil))
    }

    private func deliverVoice(_ file: TelegramMediaFile, record: AIAssistantRecord, token: String) {
        var duration = 0
        var waveform: Data?
        for attribute in file.attributes {
            if case let .Audio(_, value, _, _, data) = attribute {
                duration = value
                waveform = data
            }
        }
        let placeholder = AIAssistantRecord.Voice(fileName: "", duration: duration, waveform: waveform, size: file.size ?? 0)
        let caption = record.text
        history.update(id: record.id) {
            if $0.voice?.fileName.isEmpty != false { $0.voice = placeholder }
        }
        if !isMotionLab {
            chats?.touched(conversationId, text: caption)
        }
        publish()
        let chat = chatKey
        let title = conversationTitle
        let agent = self.agent
        let recordId = record.id
        sendingVoices[recordId] = file
        let load = loadQueuedMedia(file, resource: file.resource, source: record.delivery?.file)
        disposables.add((load |> deliverOnMainQueue).start(next: { [weak self] audio in
            guard let self, self.canDeliverFiles(token) else { return }
            guard let audio else {
                self.fileDeliveryFailed(token, message: L.aiAssistant.chatContentsVoiceUnreadable)
                return
            }
            let existing = self.history.records.first(where: { $0.id == recordId })?.voice?.fileName
            if existing?.isEmpty != false, let name = self.history.storeVoice(audio) {
                self.history.update(id: recordId) { $0.voice?.fileName = name }
                let resource = self.mediaResource(name)
                self.restoredVoices.insert(resource.id.stringRepresentation)
                AIAssistantMediaCache.store(audio, resource: resource, mediaBox: self.postbox.mediaBox, authorized: LocalAgentPasscodeGate.shared.authorizationCheck())
            }
            self.publish()
            let transcribed: (String) -> Void = { [weak self] transcript in
                self?.history.update(id: recordId) { record in
                    if record.text.isEmpty {
                        record.text = transcript
                    }
                }
                if let self, !self.isMotionLab {
                    self.chats?.touched(self.conversationId, text: transcript)
                }
                self?.bump(recordId)
            }
            if let group = self.group {
                let groupPast = self.history.groupTurns(before: recordId, skip: AIAssistantChatContents.isProgress)
                self.requestGroup({ client, onEvent in
                    client.streamGroup(chatKey: chat, group: group, text: caption, own: caption, history: groupPast, voice: audio, title: title, onEvent: onEvent)
                }, transcript: transcribed, delivery: token)
                return
            }
            let past = self.history.turns(before: recordId, skip: AIAssistantChatContents.isProgress)
            self.request({ client, onTranscript, onProgress, onDelta in
                client.stream(chatKey: chat, text: caption, own: caption, voice: audio, agent: agent, history: past, title: title, onTranscript: onTranscript, onProgress: onProgress, onDelta: onDelta)
            }, transcript: transcribed, delivery: token)
        }))
    }

    private func deliverAttachments(_ items: [(media: Media, record: AIAssistantRecord)], token: String) {
        let replyTo = items.first?.record.replyTo
        let replyContext = (items.first?.record.quote?.context ?? "") + replyPrefix(replyTo)
        guard items.allSatisfy({ AIAssistantChatContents.attachment($0.media) != nil || AIAssistantChatContents.structured($0.media) != nil }) else {
            fileDeliveryFailed(token, message: L.aiAssistant.chatContentsUnsupportedAttachment)
            return
        }
        var remainingBytes = Int64(LocalAgentUpload.maximumBytes)
        for item in items {
            let size = Self.attachment(item.media)?.1.size ?? 0
            guard size >= 0, size <= remainingBytes else {
                fileDeliveryFailed(token, message: L.aiAssistant.chatContentsAttachmentLimit)
                return
            }
            remainingBytes -= size
        }
        var records: [Int32] = []
        var files: [(record: Int32, resource: MediaResource, attachment: AIAssistantRecord.Attachment, media: Media, source: AIAssistantRecord.ComposerFile?)] = []
        var contexts: [String] = []
        var previews: [String] = []
        for item in items {
            if let (resource, attachment) = AIAssistantChatContents.attachment(item.media) {
                let record = item.record
                history.update(id: record.id) {
                if $0.attachment?.fileName.isEmpty != false { $0.attachment = attachment }
            }
                sendingMedia[record.id] = item.media
                files.append((record.id, resource, attachment, item.media, record.delivery?.file))
                records.append(record.id)
                previews.append(attachment.name)
            } else if let structured = AIAssistantChatContents.structured(item.media) {
                let record = item.record
                history.update(id: record.id) {
                    $0.location = structured.location
                    $0.checklist = structured.checklist
                }
                records.append(record.id)
                contexts.append(structured.location?.context ?? structured.checklist?.context ?? "")
                previews.append(structured.location?.preview ?? structured.checklist.map { $0.title.isEmpty ? L.aiAssistant.chatContentsChecklist : $0.title } ?? "")
            }
        }
        let caption = items.map(\.record.text).filter { !$0.isEmpty }.joined(separator: "\n\n")
        let text = replyContext + ([caption] + contexts).filter { !$0.isEmpty }.joined(separator: "\n\n")
        chats?.touched(conversationId, text: caption.isEmpty ? previews.first ?? "" : caption)
        publish()
        let chat = chatKey
        let agent = self.agent
        let first = records.min()
        let dispatch: ([LocalAgentUpload]) -> Void = { [weak self] uploads in
            guard let self else {
                return
            }
            if let group = self.group {
                let groupPast = self.history.groupTurns(before: first, skip: AIAssistantChatContents.isProgress)
                let replyAgent = replyTo.flatMap { reply in self.history.records.first(where: { $0.id == reply })?.agent }
                let title = self.conversationTitle
                self.requestGroup({ client, onEvent in
                    client.streamGroup(chatKey: chat, group: group, text: text, own: caption, history: groupPast, replyTo: replyAgent, files: uploads, title: title, onEvent: onEvent)
                }, delivery: token)
                return
            }
            let past = self.history.turns(before: first, skip: AIAssistantChatContents.isProgress)
            self.request({ client, onTranscript, onProgress, onDelta in
                client.stream(chatKey: chat, text: text, own: caption, files: uploads, agent: agent, history: past, onTranscript: onTranscript, onProgress: onProgress, onDelta: onDelta)
            }, delivery: token)
        }
        guard !files.isEmpty else {
            dispatch([])
            return
        }
        let loads = files.map { item in
            loadQueuedMedia(item.media, resource: item.resource, source: item.source) |> map { (item.record, item.attachment, $0) }
        }
        loadingAttachments += 1
        disposables.add((combineLatest(loads) |> take(1) |> deliverOnMainQueue).start(next: { [weak self] loaded in
            guard let self else {
                return
            }
            self.loadingAttachments -= 1
            guard self.canDeliverFiles(token) else { return }
            var uploads: [LocalAgentUpload] = []
            for (recordId, attachment, data) in loaded {
                guard let data, data.count <= LocalAgentUpload.maximumBytes else {
                    self.fileDeliveryFailed(token, message: L.aiAssistant.chatContentsCouldNotLoadAttachment(attachment.name))
                    return
                }
                let previous = self.history.records.first(where: { $0.id == recordId })?.attachment?.fileName
                if previous?.isEmpty != false, let stored = self.history.storeAttachment(data, name: attachment.name) {
                    self.history.update(id: recordId) {
                        $0.attachment?.fileName = stored
                        $0.attachment?.size = Int64(data.count)
                    }
                }
                uploads.append(LocalAgentUpload(name: attachment.name, mimeType: attachment.mimeType, data: data))
            }
            guard uploads.reduce(0, { $0 + $1.data.count }) <= LocalAgentUpload.maximumBytes else {
                self.fileDeliveryFailed(token, message: L.aiAssistant.chatContentsAttachmentLimit)
                return
            }
            dispatch(uploads)
        }))
        return
    }

    private static let attachmentLoadTimeout: Double = 120
    private var loadingAttachments = 0

    static func structured(_ media: Media) -> (location: AIAssistantRecord.Location?, checklist: AIAssistantRecord.Checklist?)? {
        if let map = media as? TelegramMediaMap, map.liveBroadcastingTimeout == nil {
            var address = map.venue?.address
            if address?.isEmpty != false, let geo = map.address {
                address = [geo.street, geo.city, geo.state, geo.country].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: ", ")
            }
            return (AIAssistantRecord.Location(latitude: map.latitude, longitude: map.longitude, title: map.venue?.title, address: address), nil)
        }
        if let todo = media as? TelegramMediaTodo {
            let done = Set(todo.completions.map(\.id))
            return (nil, AIAssistantRecord.Checklist(title: todo.text, items: todo.items.map { AIAssistantRecord.Checklist.Item(id: $0.id, text: $0.text, done: done.contains($0.id)) }))
        }
        return nil
    }

    private func structuredMedia(_ record: AIAssistantRecord) -> Media? {
        if let location = record.location {
            let venue = location.title.map { MapVenue(title: $0, address: location.address, provider: nil, id: nil, type: nil) }
            return TelegramMediaMap(latitude: location.latitude, longitude: location.longitude, heading: nil, accuracyRadius: nil, venue: venue)
        }
        if let checklist = record.checklist {
            let completions = checklist.items.filter(\.done).map { TelegramMediaTodo.Completion(id: $0.id, date: record.date, completedBy: accountPeerId) }
            return TelegramMediaTodo(flags: [], text: checklist.title, textEntities: [], items: checklist.items.map { TelegramMediaTodo.Item(text: $0.text, entities: [], id: $0.id) }, completions: completions)
        }
        return nil
    }

    static func attachment(_ media: Media) -> (MediaResource, AIAssistantRecord.Attachment)? {
        if let image = media as? TelegramMediaImage, let largest = image.representations.max(by: { $0.dimensions.width * $0.dimensions.height < $1.dimensions.width * $1.dimensions.height }) {
            return (largest.resource, AIAssistantRecord.Attachment(fileName: "", name: "photo.jpg", mimeType: "image/jpeg", size: largest.resource.size ?? 0, width: largest.dimensions.width, height: largest.dimensions.height))
        }
        if let file = media as? TelegramMediaFile {
            let name = file.fileName.flatMap { $0.isEmpty ? nil : $0 } ?? fallbackName(file)
            let duration = file.isMusic ? file.duration : nil
            return (file.resource, AIAssistantRecord.Attachment(fileName: "", name: name, mimeType: file.mimeType, size: file.size ?? file.resource.size ?? 0, duration: duration))
        }
        return nil
    }

    private static func fallbackName(_ file: TelegramMediaFile) -> String {
        var ext = file.isVideo ? "mp4" : file.isMusic ? "mp3" : "bin"
        if #available(macOS 11.0, *), let preferred = UTType(mimeType: file.mimeType)?.preferredFilenameExtension {
            ext = preferred
        }
        for case let .Audio(false, _, title?, performer, _) in file.attributes where !title.isEmpty {
            let parts = [performer, title].compactMap { $0?.isEmpty == false ? $0 : nil }
            return parts.joined(separator: " - ").replacingOccurrences(of: "/", with: "-") + "." + ext
        }
        return (file.isVideo ? "video" : file.isMusic ? "audio" : "file") + "." + ext
    }

    private func mediaResource(_ name: String) -> AIAssistantMediaResource {
        AIAssistantMediaCache.resource(name)
    }

    private func removeMarkdownPage(_ id: Int32) {
        inlineMarkdownRequests.removeValue(forKey: id)?.request.cancel()
        inlineMarkdownPending.remove(id)
        advanceInlineMarkdown()
        removeMarkdownPage(MarkdownPageKey(id: id, attachment: false))
        removeMarkdownPage(MarkdownPageKey(id: id, attachment: true))
    }

    private func removeMarkdownPage(_ key: MarkdownPageKey) {
        markdownPages.removeValue(forKey: key)
        if let request = markdownPageRequests.first(where: { $0.key == key }), activeMarkdownPage == request.token {
            activeMarkdownPage = nil
            markdownPageDisposable.set(nil)
        }
        markdownPageRequests.removeAll { $0.key == key }
    }

    private func pumpMarkdownPages() {
        guard activeMarkdownPage == nil, let request = markdownPageRequests.first else { return }
        activeMarkdownPage = request.token
        markdownPageDisposable.set((request.signal |> take(1) |> deliverOnMainQueue).start(next: { [weak self] page in
            Queue.mainQueue().async { [weak self] in
                guard let self, self.activeMarkdownPage == request.token,
                      self.markdownPageRequests.first?.token == request.token else { return }
                if self.history.isStorageAvailable { self.markdownPages[request.key]?.page = page }
                self.markdownPageRequests.removeFirst()
                self.activeMarkdownPage = nil
                self.markdownPageDisposable.set(nil)
                self.bump(request.key.id)
                self.publish()
                self.pumpMarkdownPages()
            }
        }))
    }

    private func markdownPage(_ id: Int32, _ source: String, documentURL: URL? = nil, attachment: Bool = false) -> InstantPage? {
        let url = documentURL ?? URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("assistant-\(id).md")
        let key = MarkdownPageKey(id: id, attachment: attachment)
        if let cached = markdownPages[key], cached.source == source, cached.url == url {
            return cached.page
        }
        removeMarkdownPage(key)
        guard let context = chats?.context, let render = AIAssistantChats.markdownPage else { return nil }
        guard history.isStorageAvailable, markdownPageRequests.count < 64 else { return nil }
        markdownPages[key] = (source, url, nil)
        markdownPageRequests.append((key, UUID(), render(context, source, url)))
        pumpMarkdownPages()
        return nil
    }

    private func markdownAttachmentPage(_ id: Int32, _ attachment: AIAssistantRecord.Attachment) -> InstantPage? {
        guard attachment.name.lowercased().hasSuffix(".md") || attachment.mimeType.lowercased() == "text/markdown", attachment.size <= AIAssistantChatContents.inlineMarkdownLimit else {
            return nil
        }
        let url = history.attachmentURL(attachment)
        if let cached = markdownPages[MarkdownPageKey(id: id, attachment: true)], cached.url == url {
            return cached.page
        }
        guard let source = try? String(contentsOf: url, encoding: .utf8) else {
            return nil
        }
        return markdownPage(id, source, documentURL: url, attachment: true)
    }

    private static let inlineMarkdownLimit: Int64 = 256 * 1024

    private func attachmentMedia(_ attachment: AIAssistantRecord.Attachment) -> Media? {
        guard !attachment.fileName.isEmpty else {
            return nil
        }
        let resource = mediaResource("attachment:" + attachment.fileName)
        if restoredAttachments.insert(resource.id.stringRepresentation) {
            restore(resource, name: attachment.fileName)
        }
        let mediaId = resource.mediaId
        if attachment.isVideo, let width = attachment.width, let height = attachment.height, let duration = attachment.duration {
            var previews: [TelegramMediaImageRepresentation] = []
            if let thumbnail = attachment.thumbnail {
                let thumb = mediaResource("thumbnail:" + thumbnail)
                if restoredAttachments.insert(thumb.id.stringRepresentation) {
                    restore(thumb, name: thumbnail)
                }
                previews.append(TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: width, height: height), resource: thumb, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false))
            }
            return TelegramMediaFile(fileId: mediaId, partialReference: nil, resource: resource, previewRepresentations: previews, videoThumbnails: [], immediateThumbnailData: nil, mimeType: attachment.mimeType, size: attachment.size, attributes: [.FileName(fileName: attachment.name), .Video(duration: duration, size: PixelDimensions(width: width, height: height), flags: [.supportsStreaming], preloadSize: nil, coverTime: nil, videoCodec: nil)], alternativeRepresentations: [])
        }
        if let width = attachment.width, let height = attachment.height {
            return TelegramMediaImage(imageId: mediaId, representations: [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: width, height: height), resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        }
        var attributes: [TelegramMediaFileAttribute] = [.FileName(fileName: attachment.name)]
        if attachment.mimeType.hasPrefix("audio/"), let duration = attachment.duration {
            attributes.append(.Audio(isVoice: false, duration: Int(duration), title: nil, performer: nil, waveform: nil))
        }
        return TelegramMediaFile(fileId: mediaId, partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: attachment.mimeType, size: attachment.size, attributes: attributes, alternativeRepresentations: [])
    }

    struct TurnResume {
        let turn: String
        let activity: Int32?
        let placeholder: Int32?
        let started: TimeInterval?
        var shown: String = ""
        var finished: ((String?) -> Void)?
    }

    static let queuedText = L.aiAssistant.chatContentsQueued

    private func settleResumed(_ resume: TurnResume?, state: String) {
        guard let resume, let id = resume.activity, let data = history.records.first(where: { $0.id == id })?.widget?.data, let settled = AIAssistantActivityWidget.settled(data, state: state) else {
            return
        }
        updateActivity(id, data: settled)
    }

    private func request(_ body: @escaping (LocalAgentClient, @escaping (String) -> Void, @escaping ([String: Any]) -> Void, @escaping (String) -> Void) -> Result<String, LocalAgentError>, customTurn: (prompt: String, handler: AIAssistantAttachment.TurnHandler)? = nil, transcript: ((String) -> Void)? = nil, replyAgent: Int? = nil, resume: TurnResume? = nil, continueAfter: Int32? = nil, delivery: String? = nil, failed: (() -> Void)? = nil, finished: ((String?) -> Void)? = nil) {
        guard checkStorage() else {
            finished?(AIAssistantChats.storageUnavailableText)
            return
        }
        if pending == 0 {
            requestStarted = Date()
            startThinkingWords()
        }
        pending += 1
        let born = generation
        let asked = history.records.last(where: { $0.outgoing })?.id
        let reattachesActivity = resume.map { $0.activity != nil && $0.placeholder == nil } ?? false
        let placeholder = reattachesActivity ? nil : resume?.placeholder.flatMap { id in history.records.first(where: { $0.id == id }) } ?? history.append(outgoing: false, text: "", agent: replyAgent, agentName: replyAgent.map(agentName))
        if let placeholder {
            streaming[placeholder.id] = ""
        }
        var replyId: Int32? = placeholder?.id
        var shown = resume?.shown ?? ""
        let startedAt = resume?.started ?? Date().timeIntervalSince1970
        let activity = AIAssistantActivity(started: startedAt)
        var activityId: Int32? = resume?.activity
        var turnId: String? = resume?.turn
        var queued = false
        var done = false
        let token = nextStop
        nextStop += 1
        let retire: () -> Void = { [weak self] in
            guard let self else {
                return
            }
            self.completeDelivery(delivery)
            done = true
            self.nativeTurns.removeValue(forKey: token)
            self.stops.removeValue(forKey: token)
            self.handOffs.removeValue(forKey: token)
            self.finishRequest()
            finished?(nil)
        }
        let showActivity: () -> Void = { [weak self] in
            guard let self, !activity.isEmpty, self.generation == born else {
                return
            }
            self.liveStatus = activity.headline
            if let id = activityId {
                self.updateActivity(id, data: activity.data)
            } else {
                let widget = AIAssistantRecord.Widget(html: AIAssistantActivityWidget.html, width: 0, height: 0, data: activity.data)
                var converted: Int32?
                if let id = replyId {
                    let text = self.streaming.removeValue(forKey: id) ?? ""
                    shown += text
                    if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        self.history.update(id: id) {
                            $0.text = ""
                            $0.widget = widget
                        }
                        self.bump(id)
                        converted = id
                    } else {
                        self.history.update(id: id) { $0.text = text }
                        self.bump(id)
                    }
                    replyId = nil
                }
                let id = converted ?? self.history.append(outgoing: false, text: "", widget: widget).id
                activityId = id
                if let turnId {
                    self.history.update(id: id) { $0.turn = turnId }
                }
                self.kindPipe.putNext(())
            }
            self.schedulePublish()
        }
        let onProgress: ([String: Any]) -> Void = { [weak self] progress in
            Queue.mainQueue().async {
                guard self?.generation == born else {
                    return
                }
                if let details = activity.details(progress) {
                    if let id = activityId {
                        self?.storeToolDetails(id, details)
                    }
                    return
                }
                if activity.apply(progress) {
                    showActivity()
                }
            }
        }
        let onDelta: (String) -> Void = { [weak self] delta in
            Queue.mainQueue().async {
                guard let self, !done, self.generation == born else {
                    return
                }
                if let id = replyId {
                    let wasEmpty = self.streaming[id]?.isEmpty ?? true
                    self.streaming[id, default: ""] += delta
                    if wasEmpty, !delta.isEmpty {
                        self.kindPipe.putNext(())
                    }
                } else if let card = activityId, let last = self.history.records.last, last.id == card, let widget = last.widget {
                    self.history.update(id: card) {
                        $0.text = ""
                        $0.widget = nil
                    }
                    self.bump(card)
                    let moved = self.history.append(outgoing: false, text: "", widget: widget, agent: last.agent, agentName: last.agentName)
                    if let turnId {
                        self.history.update(id: moved.id) { $0.turn = turnId }
                    }
                    self.widgetMedia[moved.id] = self.widgetMedia.removeValue(forKey: card)
                    self.moveToolDetails(from: card, to: moved.id)
                    activityId = moved.id
                    replyId = card
                    self.streaming[card] = delta
                    self.kindPipe.putNext(())
                } else {
                    let record = self.history.append(outgoing: false, text: "")
                    replyId = record.id
                    if let turnId {
                        self.history.update(id: record.id) { $0.turn = turnId }
                    }
                    self.streaming[record.id] = delta
                    self.kindPipe.putNext(())
                }
                self.schedulePublish()
            }
        }
        let sink = LocalAgentTurnSink(clientTurn: delivery ?? UUID().uuidString.lowercased()) { [weak self] event in
            Queue.mainQueue().async {
                guard let self, !done, self.generation == born else {
                    return
                }
                switch event {
                case let .turn(id):
                    turnId = id
                    self.nativeTurns[token] = id
                    for record in [replyId, activityId].compactMap({ $0 }) {
                        self.history.update(id: record) { $0.turn = id }
                    }
                    self.completeDelivery(delivery)
                    self.drainOutbox()
                case .queued:
                    queued = true
                    self.liveStatus = AIAssistantChatContents.queuedText
                case .started:
                    if queued {
                        queued = false
                        self.liveStatus = nil
                    }
                }
            }
        }
        let onTranscript: (String) -> Void = { [weak self] spoken in
            Queue.mainQueue().async {
                guard let self, !spoken.isEmpty, self.generation == born else {
                    return
                }
                transcript?(spoken)
                self.publish()
            }
        }
        let stop: () -> Void = { [weak self] in
            guard let self, !done else {
                return
            }
            guard self.generation == born else {
                retire()
                return
            }
            self.completeDelivery(delivery)
            done = true
            self.nativeTurns.removeValue(forKey: token)
            self.stops.removeValue(forKey: token)
            self.handOffs.removeValue(forKey: token)
            activity.finish(.stopped)
            showActivity()
            if activity.isEmpty {
                self.settleResumed(resume, state: "stopped")
            }
            var partial = ""
            if let id = replyId {
                partial = (self.streaming.removeValue(forKey: id) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if partial.isEmpty {
                    self.removeRecords([id])
                } else {
                    self.history.update(id: id) { $0.text = partial }
                    self.bump(id)
                }
            }
            self.finishRequest()
            if activity.isEmpty && resume?.activity == nil {
                let target = continueAfter.flatMap { id in self.history.records.first(where: { $0.id == id }) }.flatMap { AIAssistantChatContents.canContinue($0) ? $0.id : nil }
                self.history.append(outgoing: false, text: "", widget: AIAssistantActivityWidget.stopped(start: Int32(startedAt), end: Int32(Date().timeIntervalSince1970), continueAfter: target))
                self.kindPipe.putNext(())
            }
            self.publish()
            finished?(nil)
        }
        var cancelCustomTurn: (() -> Void)?
        let stopWithCustom: () -> Void = {
            cancelCustomTurn?()
            cancelCustomTurn = nil
            stop()
        }
        stops[token] = stopWithCustom
        handOffs[token] = { [weak self] expectLater in
            guard let self, !done, self.generation == born, activity.dropHandedOff(expectLater: expectLater) else {
                return false
            }
            if activity.isEmpty, let id = activityId {
                activityId = nil
                self.liveStatus = nil
                self.removeRecords([id])
                self.kindPipe.putNext(())
                self.publish()
            } else {
                showActivity()
            }
            return true
        }
        kindPipe.putNext(())
        publish()
        var work: Signal<String, LocalAgentError>
        if let customTurn {
            work = Signal<String, LocalAgentError> { subscriber in
                let cancel = customTurn.handler.run(customTurn.prompt, onProgress, onDelta) { result in
                    switch result {
                    case let .success(text):
                        subscriber.putNext(text)
                        subscriber.putCompletion()
                    case let .failure(error):
                        subscriber.putError(.agent(error.message))
                    }
                }
                cancelCustomTurn = cancel
                return ActionDisposable {
                    cancel()
                }
            }
        } else {
            work = service.perform(account: accountPeerId.toInt64()) { client in
                var client = client
                client.turnSink = sink
                return body(client, onTranscript, onProgress, onDelta)
            }
        }
        #if DEBUG
        if isMotionLab {
            AIAssistantChatContents.debugTrace?("request start pending \(pending) online \(connection.isOnline) chat \(chatKey)")
            work = work |> afterNext { reply in
                AIAssistantChatContents.debugTrace?("request reply \(reply.count) chars")
            }
        }
        if let labAgent {
            work = Signal<String, LocalAgentError> { subscriber in
                subscriber.putNext(labAgent(onProgress, onDelta))
                subscriber.putCompletion()
                return EmptyDisposable
            } |> runOn(Queue.concurrentDefaultQueue())
        }
        #endif
        disposables.add((work |> deliverOnMainQueue).start(next: { [weak self] reply in
            guard let self, !done else {
                return
            }
            guard self.generation == born else {
                retire()
                return
            }
            self.completeDelivery(delivery)
            done = true
            self.nativeTurns.removeValue(forKey: token)
            self.stops.removeValue(forKey: token)
            self.handOffs.removeValue(forKey: token)
            activity.finish(.done)
            showActivity()
            if activity.isEmpty {
                self.settleResumed(resume, state: "done")
            } else {
                Queue.mainQueue().after(Double(AIAssistantActivityWidget.settleSeconds) + 0.5) { [weak self] in
                    self?.publish()
                }
            }
            let rest = !shown.isEmpty && reply.hasPrefix(shown) ? String(reply.dropFirst(shown.count)) : reply
            let text = rest.trimmingCharacters(in: .whitespacesAndNewlines)
            let silent = text.isEmpty
            if silent, let id = activityId, let data = self.history.records.first(where: { $0.id == id })?.widget?.data, let kept = AIAssistantActivityWidget.kept(data) {
                self.updateActivity(id, data: kept)
            }
            if !reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                self.onIncoming?(Incoming())
            }
            if let id = replyId {
                self.streaming.removeValue(forKey: id)
                if silent {
                    self.removeRecords([id])
                } else if AIAssistantStatusWidget.isQueuedReply(text) {
                    self.history.update(id: id) {
                        $0.text = ""
                        $0.widget = AIAssistantStatusWidget.widget(.queued, after: asked, detail: AIAssistantStatusWidget.queuedDetail(text))
                    }
                    self.bump(id)
                } else {
                    self.history.update(id: id) { $0.text = text }
                    self.bump(id)
                }
                self.finishRequest()
                self.publish()
            } else {
                self.finishRequest()
                if silent {
                    self.publish()
                } else if AIAssistantStatusWidget.isQueuedReply(text) {
                    self.history.append(outgoing: false, text: "", widget: AIAssistantStatusWidget.widget(.queued, after: asked, detail: AIAssistantStatusWidget.queuedDetail(text)))
                    self.publish()
                } else {
                    self.appendIncoming(text)
                }
            }
            finished?(reply)
        }, error: { [weak self] error in
            guard let self, !done else {
                return
            }
            guard self.generation == born else {
                retire()
                return
            }
            if error == .stopped {
                stop()
                return
            }
            done = true
            self.nativeTurns.removeValue(forKey: token)
            self.stops.removeValue(forKey: token)
            self.handOffs.removeValue(forKey: token)
            if let turnId, Self.canReconnect(error) {
                var placeholder = replyId
                if let id = replyId, let partial = self.streaming.removeValue(forKey: id), !partial.isEmpty {
                    self.history.update(id: id) { $0.text = partial }
                    self.bump(id)
                    placeholder = nil
                }
                if placeholder == nil {
                    placeholder = self.history.append(outgoing: false, text: "", agent: replyAgent, agentName: replyAgent.map(self.agentName)).id
                }
                if let placeholder {
                    self.history.update(id: placeholder) { $0.turn = turnId }
                    self.streaming[placeholder] = ""
                }
                self.history.flush()
                self.completeDelivery(delivery)
                self.resumeTurns([TurnResume(turn: turnId, activity: activityId, placeholder: placeholder, started: startedAt, finished: finished)])
                self.finishRequest()
                self.publish()
                return
            }
            activity.finish(.failed)
            showActivity()
            if activity.isEmpty {
                self.settleResumed(resume, state: "failed")
            }
            if let id = replyId {
                let partial = (self.streaming.removeValue(forKey: id) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if partial.isEmpty {
                    self.removeRecords([id])
                } else {
                    self.history.update(id: id) { $0.text = partial }
                    self.bump(id)
                }
            }
            self.finishRequest()
            if self.retryDelivery(delivery, error: error) {
                finished?(nil)
                return
            }
            if resume != nil, error == .unavailable || error == .agent(LocalAgentClient.unknownTurn) {
                self.publish()
            } else if error == .unavailable {
                self.showOffline(after: asked)
            } else {
                self.appendError(AIAssistantChatContents.describe(error))
            }
            failed?()
            finished?(nil)
        }))
    }

    private func updateActivity(_ id: Int32, data: String) {
        let details = toolDetails[id]
        history.update(id: id) {
            $0.widget?.data = data
            if let details {
                let existing = $0.widget?.io
                $0.widget?.io = AIAssistantActivity.storedIO(data, existing: existing, details: details)
            }
        }
        if let media = widgetMedia[id] {
            widgetMedia[id] = AIAssistantChatContents.media(media, chatData: Data(data.utf8))
        }
        bump(id)
    }

    private func bump(_ id: Int32) {
        versions[id, default: 0] += 1
    }

    private func removeRecords(_ ids: Set<Int32>) {
        for id in ids {
            bump(id)
        }
        forgetRecordState(ids)
        history.remove(ids: ids)
    }

    private func schedulePublish() {
        guard !publishScheduled else {
            return
        }
        publishScheduled = true
        Queue.mainQueue().after(0.05) { [weak self] in
            guard let self else {
                return
            }
            self.publishScheduled = false
            self.bumpStreaming()
            self.publish()
        }
    }

    private var publishedStreaming: [Int32: Int] = [:]
    private var publishedStatus: String?

    private func bumpStreaming() {
        let status = thinkingStatus
        let statusChanged = status != publishedStatus
        publishedStatus = status
        var published: [Int32: Int] = [:]
        for (id, text) in streaming {
            let count = text.utf8.count
            if (publishedStreaming[id] != count && liveMarkdown[id] == nil) || (statusChanged && count == 0) {
                bump(id)
            }
            published[id] = count
        }
        publishedStreaming = published
    }

    private func finishRequest() {
        pending = max(0, pending - 1)
        if pending == 0, !approvalNotes.isEmpty {
            Queue.mainQueue().async { [weak self] in
                self?.flushApprovalNotes()
            }
        }
        if pending == 0 {
            liveStatus = nil
            stopThinkingWords()
        }
        if pending == 0, let started = requestStarted {
            requestStarted = nil
            if Date().timeIntervalSince(started) >= AIAssistantFinishSound.longAnswer {
                AIAssistantFinishSound.play()
            }
        }
        kindPipe.putNext(())
        if pending == 0 {
            Queue.mainQueue().async { [weak self] in self?.drainOutbox() }
            Queue.mainQueue().after(0.5) { [weak self] in
                self?.compactIfNeeded()
            }
        }
    }

    static func describe(_ error: LocalAgentError) -> String {
        switch error {
        case .unavailable:
            return L.aiAssistant.chatContentsDictatorUnavailable
        case let .agent(message):
            if message.contains("connection to Hermes failed") || message.contains("connection to the agent failed") {
                return L.aiAssistant.chatContentsAnswerInterrupted
            }
            if message.contains("daily request limit") || message.contains("AI requests is used up") {
                return L.aiAssistant.chatContentsDailyLimit
            }
            return message
        case .transport, .stopped:
            return error.text
        }
    }

    func greetIfEmpty(_ text: String) {
        guard history.records.isEmpty else { return }
        history.append(outgoing: false, text: text)
        publish()
    }

    private func appendIncoming(_ text: String) {
        AIAssistantChatContents.append(text, to: history)
        publish()
    }

    static func append(_ text: String, to history: AIAssistantHistory) {
        let split = AIAssistantServiceNote.split(text)
        history.append(outgoing: false, text: split.body)
        if let note = split.note {
            let record = history.append(outgoing: false, text: note)
            history.update(id: record.id) { $0.service = true }
        }
    }

    private func appendError(_ text: String) {
        history.append(outgoing: false, text: text, kind: .error)
        publish()
    }

    private var statusWaiting: Int32?

    private func statusCard(_ id: Int32) -> AIAssistantStatusWidget.Card? {
        return history.records.first(where: { $0.id == id }).flatMap(AIAssistantStatusWidget.card)
    }

    private func setStatus(_ id: Int32, _ state: AIAssistantStatusWidget.State) {
        guard let card = statusCard(id), card.state.card != .settled else {
            return
        }
        updateActivity(id, data: AIAssistantStatusWidget.data(state, after: card.after, detail: card.detail))
        publish()
    }

    private func showOffline(after asked: Int32?) {
        if let existing = history.records.last(where: { record in
            AIAssistantStatusWidget.card(record).map { $0.state.card == .offline && $0.after == asked } ?? false
        }) {
            updateActivity(existing.id, data: AIAssistantStatusWidget.data(.offline, after: asked))
        } else {
            history.append(outgoing: false, text: "", widget: AIAssistantStatusWidget.widget(.offline, after: asked))
        }
        publish()
    }

    private func statusActions(_ id: Int32, card: AIAssistantStatusWidget.Card) -> ChatCustomSideAction? {
        let open = ChatCustomSideAction.Button(symbol: "macwindow", state: card.state == .opening ? .working : .ready, label: card.state == .opening ? L.aiAssistant.chatContentsOpening : L.aiAssistant.chatContentsOpenDictator, invoke: { [weak self] in
            self?.openHarness(fromStatus: id)
        })
        let retry: ChatCustomSideAction.Button
        switch card.state {
        case .offline, .opening:
            retry = ChatCustomSideAction.Button(symbol: "arrow.clockwise", state: .ready, label: L.aiAssistant.chatContentsRetry, invoke: { [weak self] in
                self?.retryStatus(id)
            })
        case .retrying:
            retry = ChatCustomSideAction.Button(symbol: "arrow.clockwise", state: .working, label: L.aiAssistant.chatContentsRetrying, invoke: {})
        case .queued:
            retry = ChatCustomSideAction.Button(symbol: "arrow.clockwise", state: .ready, label: L.aiAssistant.chatContentsRetryNow, invoke: { [weak self] in
                self?.replayStatus(id)
            })
        case .checking:
            retry = ChatCustomSideAction.Button(symbol: "arrow.clockwise", state: .working, label: L.aiAssistant.chatContentsChecking, invoke: {})
        case .replaying:
            retry = ChatCustomSideAction.Button(symbol: "stop.fill", state: .ready, label: L.aiAssistant.chatContentsStop, invoke: { [weak self] in
                self?.stopReplay(id)
            })
        case .answered, .superseded:
            return nil
        }
        return ChatCustomSideAction(buttons: [retry, open])
    }

    private func retryStatus(_ id: Int32) {
        guard let card = statusCard(id), card.state == .offline || card.state == .opening else {
            return
        }
        guard let after = card.after, let asked = history.records.first(where: { $0.id == after && $0.outgoing }) else {
            removeRecords([id])
            publish()
            return
        }
        if statusWaiting == id {
            statusWaiting = nil
        }
        setStatus(id, .retrying)
        let question = (asked.quote?.context ?? "") + replyPrefix(asked.replyTo) + asked.text
        ask(question, own: asked.text, after: asked.id, finished: { [weak self] reply in
            guard let self, reply != nil, self.statusCard(id) != nil else {
                return
            }
            self.removeRecords([id])
            self.publish()
        })
    }

    private func recentOfflineCard() -> Int32? {
        let now = Int32(Date().timeIntervalSince1970)
        guard let last = history.records.last, let card = AIAssistantStatusWidget.card(last), card.state == .offline, now - last.date < 10 * 60 else {
            return nil
        }
        return last.id
    }

    private func openHarness(fromStatus id: Int32) {
        AIAssistantService.openHarness()
        guard let card = statusCard(id), card.state == .offline || card.state == .opening else {
            return
        }
        if connection.isOnline {
            retryStatus(id)
        } else {
            statusWaiting = id
            setStatus(id, .opening)
        }
    }

    private func replayStatus(_ id: Int32) {
        guard statusCard(id)?.state == .queued else {
            return
        }
        setStatus(id, .checking)
        disposables.add((service.perform { $0.replayPending() } |> deliverOnMainQueue).start(next: { [weak self] ready in
            guard let self, self.statusCard(id)?.state == .checking else {
                return
            }
            self.setStatus(id, ready ? .replaying : .queued)
            if ready {
                DispatchQueue.main.asyncAfter(deadline: .now() + AIAssistantChatContents.replayPatience) { [weak self] in
                    if self?.statusCard(id)?.state == .replaying {
                        self?.setStatus(id, .queued)
                    }
                }
            }
        }, error: { [weak self] _ in
            if self?.statusCard(id)?.state == .checking {
                self?.setStatus(id, .queued)
            }
        }))
    }

    static let replayPatience: TimeInterval = 90

    static let loopPollInterval: TimeInterval = 10

    private var loopPoll: Foundation.Timer?
    private let loopsDisposable = MetaDisposable()

    private func refreshLoops() {
        let chat = chatKey
        loopsDisposable.set((service.perform { $0.loops(chatKey: chat) } |> deliverOnMainQueue).start(next: { [weak self] loops in
            self?.applyLoops(loops)
        }, error: { [weak self] _ in
            self?.scheduleLoopPoll(active: true)
        }))
    }

    private func applyLoops(_ loops: [LocalAgentLoop]) {
        var cards: [Int: (record: Int32, card: AIAssistantLoopWidget.Card)] = [:]
        for record in history.records {
            if let card = AIAssistantLoopWidget.card(record) {
                cards[card.id] = (record.id, card)
            }
        }
        var changed = false
        for loop in loops where cards[loop.id] == nil {
            history.append(outgoing: false, text: "", widget: AIAssistantLoopWidget.widget(loop))
            changed = true
        }
        let live = Dictionary(loops.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for (id, entry) in cards where !entry.card.ended {
            let data = AIAssistantLoopWidget.encode(live[id]?.cardData ?? LocalAgentLoop.endedData(entry.card.object, id: id))
            if history.records.first(where: { $0.id == entry.record })?.widget?.data != data {
                updateActivity(entry.record, data: data)
                changed = true
            }
        }
        if changed {
            kindPipe.putNext(())
            publish()
        }
        scheduleLoopPoll(active: !loops.isEmpty)
    }

    private func scheduleLoopPoll(active: Bool) {
        loopPoll?.invalidate()
        loopPoll = nil
        guard active else {
            return
        }
        let timer = Foundation.Timer(timeInterval: AIAssistantChatContents.loopPollInterval, repeats: false) { [weak self] _ in
            self?.refreshLoops()
        }
        RunLoop.main.add(timer, forMode: .common)
        loopPoll = timer
    }

    private func stopLoop(_ id: Int) {
        let chat = chatKey
        disposables.add((service.perform { $0.stopLoop(chatKey: chat, id: id) } |> deliverOnMainQueue).start(next: { [weak self] _ in
            self?.refreshLoops()
        }, error: { [weak self] _ in
            self?.refreshLoops()
        }))
    }

    private func stopReplay(_ id: Int32) {
        guard statusCard(id)?.state == .replaying else {
            return
        }
        let chat = chatKey
        let agent = self.agent
        disposables.add(service.perform { $0.cancel(chatKey: chat, agent: agent) }.start())
        setStatus(id, .queued)
    }

    private func settleStatusCards() {
        let recent = Array(history.records.suffix(200))
        guard recent.contains(where: { $0.widget.map { AIAssistantStatusWidget.isStatus($0.html) } ?? false }) else {
            return
        }
        let settled = AIAssistantHistory.settledStatusCards(recent, card: { AIAssistantStatusWidget.card($0)?.state.card })
        for (id, settlement) in settled {
            let after = statusCard(id)?.after
            updateActivity(id, data: AIAssistantStatusWidget.data(settlement == .answered ? .answered : .superseded, after: after))
            if statusWaiting == id {
                statusWaiting = nil
            }
        }
    }

    static let conversationIdShift: Int32 = 20

    private var messageIdBase: Int32 {
        return conversationId << AIAssistantChatContents.conversationIdShift
    }

    private func messageId(_ id: Int32) -> MessageId {
        return MessageId(peerId: AIAssistantChatContents.peerId, namespace: Namespaces.Message.Local, id: messageIdBase + id)
    }

    private func recordId(_ id: MessageId) -> Int32 {
        return id.id - messageIdBase
    }

    private func restore(_ resource: AIAssistantMediaResource, name: String) {
        let history = self.history
        let mediaBox = postbox.mediaBox
        let authorized = LocalAgentPasscodeGate.shared.authorizationCheck()
        AIAssistantChatContents.restoreQueue.async {
            guard authorized(), let data = history.storedMediaData(name) else {
                return
            }
            AIAssistantMediaCache.store(data, resource: resource, mediaBox: mediaBox, authorized: authorized)
        }
    }

    private static let restoreQueue = DispatchQueue(label: "AIAssistantChatContents.restore", qos: .userInitiated)

    private func voiceFile(_ voice: AIAssistantRecord.Voice, recordId: Int32) -> TelegramMediaFile? {
        guard !voice.fileName.isEmpty else {
            return nil
        }
        let resource = mediaResource(voice.fileName)
        if restoredVoices.insert(resource.id.stringRepresentation) {
            restore(resource, name: voice.fileName)
        }
        return TelegramMediaFile(fileId: resource.mediaId, partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "audio/ogg", size: voice.size, attributes: [.Audio(isVoice: true, duration: voice.duration, title: nil, performer: nil, waveform: voice.waveform)], alternativeRepresentations: [])
    }

    static let pageSize = 50

    private var showsEarlier = false
    private var concealing: Int32?
    static let concealTimeout: Double = 12.0

    private func concealPoint(_ records: [AIAssistantRecord]) -> Int? {
        return AIAssistantHistory.concealPoint(records, isCompact: { $0.widget.map { AIAssistantCompactWidget.isCompact($0.html) } ?? false }, isDone: { AIAssistantCompactWidget.isDone($0.widget?.data) })
    }

    private func shownRecords() -> ArraySlice<AIAssistantRecord> {
        let records = history.records
        if oldestShown == nil {
            let unread = chats?.store.conversation(conversationId)?.unread ?? 0
            oldestShown = AIAssistantHistory.firstShown(records, page: AIAssistantChatContents.pageSize, unread: Int(unread))
        }
        let start = AIAssistantHistory.shownStart(records, oldestShown: oldestShown, concealPoint: concealPoint(records), showsEarlier: showsEarlier, concealing: concealing != nil)
        return records[start...]
    }

    private func concealEarlier(_ id: Int32) {
        guard concealing == id else {
            return
        }
        concealing = nil
        bump(id)
        publish(.UpdateVisible)
    }

    private func toggleEarlier(_ id: Int32) {
        guard concealing == nil else {
            return
        }
        showsEarlier.toggle()
        if showsEarlier, let point = concealPoint(history.records) {
            let first = max(0, point - AIAssistantChatContents.pageSize)
            oldestShown = min(oldestShown ?? history.records[first].id, history.records[first].id)
        }
        bump(id)
        publish(.UpdateVisible)
    }

    private func makeMessages(requested: Set<MessageId>? = nil) -> [Message] {
        let assistant = AIAssistantChatContents.peer
        var peers = SimpleDictionary<PeerId, Peer>()
        peers[assistant.id] = assistant
        peers[accountPeer.id] = accountPeer
        let runs = thinkingRuns()
        for id in Set(runs.agents.keys).union(thinkingAgents.keys) where runs.agents[id] != thinkingAgents[id] {
            bump(id)
        }
        thinkingAgents = runs.agents
        let slice: ArraySlice<AIAssistantRecord> = requested == nil ? shownRecords() : history.records[...]
        let settled = AIAssistantChatContents.settledActivities(slice, now: Int32(Date().timeIntervalSince1970), streaming: streaming)
        if requested == nil {
            lastSettled = settled
        }
        let unmerged = runs.hidden.isEmpty && settled.isEmpty ? slice : slice.filter { !runs.hidden.contains($0.id) && !settled.contains($0.id) }[...]
        let groups = AIAssistantActivityRuns.groups(unmerged.map { record in
            AIAssistantActivityRuns.Item(id: record.id, mergeable: AIAssistantChatContents.mergesActivity(record), invisible: AIAssistantChatContents.showsNothing(record, streaming: streaming[record.id] != nil))
        })
        let anchors = AIAssistantActivityRuns.anchors(groups)
        if requested == nil {
            let shown = Set(slice.map(\.id))
            shownGroups = shownGroups.filter { shown.contains($0.key) && settled.contains($0.key) }
            for members in groups.values {
                for member in members {
                    shownGroups[member] = members
                }
            }
            activityGroups = groups
            activityAnchors = anchors
            shared.modify { current in
                var next = current
                next.activityGroups = groups
                return next
            }
        }
        let anchored = anchors.isEmpty ? unmerged : unmerged.filter { record in anchors[record.id].map { anchor in anchor == record.id } ?? true }[...]
        var widgetResults: [Int32: AIAssistantWidgetPreparation.Result] = [:]
        let records = anchored.filter { record in
            if let change = record.delivery?.native?.change, change.text == nil { return false }
            guard requested?.contains(messageId(record.id)) != false else { return false }
            guard loomGate(record) != .pending else { return false }
            guard record.widget != nil else { return true }
            let result = preparedWidgets.result(record, history: history) { [weak self] id in
                guard let self else { return }
                self.bump(id)
                self.publish()
            }
            widgetResults[record.id] = result
            switch result {
            case .pending:
                return false
            case .failed:
                return !(streaming[record.id] ?? record.text).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || record.attachment != nil || record.voice != nil
            case .legacy, .ready:
                return true
            }
        }
        func version(_ id: Int32) -> UInt32 {
            guard let members = groups[id], members.count > 1 else {
                return versions[id] ?? 0
            }
            return members.reduce(UInt32(members.count)) { $0 &+ (versions[$1] ?? 0) }
        }
        let isGroup = group != nil
        let isChat = chatPeer != nil
        func build(_ record: AIAssistantRecord, replied: Message?) -> Message {
            if record.service == true {
                return Message(stableId: UInt32(5_000_000) + UInt32(messageIdBase + record.id), stableVersion: version(record.id), id: messageId(record.id), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: record.date, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: assistant, text: "", attributes: [], media: [TelegramMediaAction(action: .customText(text: record.text, entities: [], additionalAttributes: nil))], peers: peers, associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
            }
            if let agents = runs.agents[record.id] {
                for agent in agents {
                    let peer = agentAuthor(agent, name: agentName(agent))
                    peers[peer.id] = peer
                }
            }
            var fallbackAuthor: Peer = assistant
            if let sender = record.sender {
                if let agent = sender.agent {
                    fallbackAuthor = agentAuthor(agent, name: sender.name)
                } else {
                    fallbackAuthor = AIAssistantChatContents.peer
                }
            }
            let author: Peer = record.outgoing ? accountPeer : record.speaker.map(speakerPeer) ?? record.draft.map { speakerPeer(L.aiAssistant.chatContentsToChat($0.chat)) } ?? runs.agents[record.id].map { speakerPeer(AIAssistantHistory.thinkingTitle($0.map(agentName))) } ?? (isGroup || isChat ? record.agent.map { agentAuthor($0, name: record.agentName) } : nil) ?? fallbackAuthor
            peers[author.id] = author
            var media: [Media] = []
            if let voice = record.voice, let file = voiceFile(voice, recordId: record.id) ?? (record.outgoing ? sendingVoices[record.id] : nil) {
                media.append(file)
            }
            var attachmentPage: InstantPage?
            if let attachment = record.attachment, let value = (record.outgoing ? sendingMedia[record.id] : nil) ?? attachmentMedia(attachment) {
                attachmentPage = record.outgoing || record.speaker != nil || record.draft != nil ? nil : markdownAttachmentPage(record.id, attachment)
                if attachmentPage == nil {
                    media.append(value)
                }
            }
            if let value = structuredMedia(record) {
                media.append(value)
            }
            var attributes: [MessageAttribute] = []
            if let design = record.design {
                attributes.append(ChatEmbeddedCardAttribute(designCard(record.id, design)))
            }
            if let draft = record.draft, draft.tool == "send_message" || confirmations[record.id]?.confirmation.draft?.tool == "send_message" {
                let card = AIAssistantConfirmWidget.card(for: draft, sending: sendingDrafts.contains(record.id), always: record.always)
                attributes.append(ChatAssistantWidgetAttribute(.card(card)))
            }
            var hasPreparedWidget = false
            var hidesWidget = false
            switch widgetResults[record.id] {
            case let .ready(attribute)?:
                attributes.append(attribute)
                hasPreparedWidget = true
            case .legacy?:
                if let widget = record.widget {
                    hidesWidget = AIAssistantLockdown.hides(widget)
                    if !hidesWidget, loomGate(record) != .failed, let value = widgetMedia[record.id] ?? AIAssistantChatContents.media(widget) {
                        widgetMedia[record.id] = value
                        media.append(value)
                    }
                }
            case .failed?, .pending?, nil:
                break
            }
            let streamingText = streaming[record.id]
            var text = streamingText ?? record.text
            let sending = record.delivery.map { $0.token == outbox.active } ?? false
            if let delivery = record.delivery, !sending {
                let caption = delivery.native?.change?.text ?? record.text
                attributes.append(ChatQueuedMessageAttribute(caption: caption, token: delivery.token, hasFile: delivery.file != nil))
                media.removeAll()
                text = [delivery.file?.name, caption].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")
            }
            if hidesWidget {
                text = AIAssistantLockdown.fallbackText(text)
            }
            if record.kind == .error {
                text = "⚠️ " + record.text
            } else if record.kind == .summary {
                text = ""
            } else if hasPreparedWidget {
                text = String(decoding: text.trimmingCharacters(in: .whitespacesAndNewlines).utf16.prefix(400_000), as: UTF16.self)
            } else if !record.outgoing, record.speaker == nil, record.draft == nil, streamingText?.isEmpty == true {
                text = AIAssistantChatContents.thinkingText
                attributes.append(TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 0 ..< (text as NSString).length, type: .Italic)]))
            } else if !record.outgoing, record.speaker == nil, record.draft == nil {
                let source = text.trimmingCharacters(in: .whitespacesAndNewlines)
                let arriving = streamingText != nil
                let parsed = inlineMarkdown(record.id, source: source, arriving: arriving)
                text = parsed.text
                if let page = attachmentPage {
                    attributes.append(RichTextMessageAttribute(instantPage: page, fullInstantPage: nil))
                } else if streamingText == nil, parsed.wantsPage, let page = markdownPage(record.id, source) {
                    if !(media.first is TelegramMediaWidget) {
                        text = ""
                    }
                    attributes.append(RichTextMessageAttribute(instantPage: page, fullInstantPage: nil))
                } else if !parsed.entities.isEmpty {
                    attributes.append(TextEntitiesMessageAttribute(entities: parsed.entities))
                } else if text.isEmpty, streamingText != nil, media.isEmpty {
                    text = AIAssistantChatContents.thinkingText
                    attributes.append(TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 0 ..< (text as NSString).length, type: .Italic)]))
                }
            } else if record.voice != nil, !text.isEmpty {
                attributes.append(TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 0 ..< (text as NSString).length, type: .Italic)]))
            }
            var associated = SimpleDictionary<MessageId, Message>()
            if let quote = record.quote, replied == nil, let quoted = quotedMessage(quote) {
                attributes.append(ReplyMessageAttribute(messageId: quoted.id, threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil))
                associated[quoted.id] = quoted
            }
            if growingLines.contains(record.id) {
                attributes.append(TypingDraftMessageAttribute(randomId: Int64(record.id), canStop: false, keepOnStop: true, isStopped: false))
            }
            if let replied {
                attributes.append(ReplyMessageAttribute(messageId: replied.id, threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil))
                associated[replied.id] = replied
            }
            return Message(stableId: UInt32(5_000_000) + UInt32(messageIdBase + record.id), stableVersion: version(record.id), id: messageId(record.id), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: record.date, flags: sending ? [.Unsent, .Sending] : record.outgoing ? [] : [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: author, text: text, attributes: attributes, media: media, peers: peers, associatedMessages: associated, associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        }
        let base = records.map { build($0, replied: nil) }
        if requested == nil, parsedMarkdown.count > records.count * 2 + 64 {
            let shown = Set(records.map(\.id))
            parsedMarkdown = parsedMarkdown.filter { shown.contains($0.key) }
            liveMarkdown = liveMarkdown.filter { shown.contains($0.key) }
            for id in Array(inlineMarkdownRequests.keys) where !shown.contains(id) {
                inlineMarkdownRequests.removeValue(forKey: id)?.request.cancel()
            }
            inlineMarkdownPending = inlineMarkdownPending.intersection(shown)
            advanceInlineMarkdown()
        }
        let shown = Dictionary(base.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return zip(records, base).map { record, message in
            guard let replyTo = record.replyTo else {
                return message
            }
            let target = shown[messageId(replyTo)] ?? history.records.first(where: { $0.id == replyTo }).map { build($0, replied: nil) }
            return target.map { build(record, replied: $0) } ?? message
        }
    }

    private func inlineMarkdown(_ id: Int32, source: String, arriving: Bool) -> ParsedInlineMarkdown {
        let lockdown = AIAssistantLockdown.markdownPolicy
        if let cached = parsedMarkdown[id], cached.source == source, cached.arriving == arriving, cached.lockdown == lockdown {
            return shownInlineMarkdown(id, cached)
        }
        let parsed: ParsedInlineMarkdown = (source, String(decoding: source.utf16.prefix(400_000), as: UTF16.self), [], false, arriving, lockdown)
        parsedMarkdown[id] = parsed
        if let live = liveMarkdown[id], live.behind == nil {
            liveMarkdown[id] = (live.shown, CACurrentMediaTime())
        }
        requestInlineMarkdown(id, source: source, arriving: arriving)
        return shownInlineMarkdown(id, parsed)
    }

    private func shownInlineMarkdown(_ id: Int32, _ wanted: ParsedInlineMarkdown) -> ParsedInlineMarkdown {
        guard let live = liveMarkdown[id] else {
            return wanted
        }
        let waiting = inlineMarkdownRequests[id] != nil || inlineMarkdownPending.contains(id)
        if waiting, let behind = live.behind, live.shown.lockdown == wanted.lockdown, wanted.source.hasPrefix(live.shown.source) {
            let left = behind + AIAssistantChatContents.liveMarkdownWait - CACurrentMediaTime()
            if left > 0 {
                scheduleLiveMarkdownCheck(after: left)
                return (wanted.source, live.shown.text, live.shown.entities, false, wanted.arriving, wanted.lockdown)
            }
        }
        if live.shown.text != wanted.text || live.shown.entities != wanted.entities {
            liveMarkdown.removeValue(forKey: id)
            bump(id)
        }
        return wanted
    }

    private func scheduleLiveMarkdownCheck(after delay: CFTimeInterval) {
        guard !liveMarkdownCheckScheduled else {
            return
        }
        liveMarkdownCheckScheduled = true
        Queue.mainQueue().after(delay + 0.01) { [weak self] in
            guard let self else {
                return
            }
            self.liveMarkdownCheckScheduled = false
            let now = CACurrentMediaTime()
            if self.liveMarkdown.values.contains(where: { $0.behind.map { now - $0 >= AIAssistantChatContents.liveMarkdownWait } == true }) {
                self.publish()
            }
        }
    }

    private func requestInlineMarkdown(_ id: Int32, source: String, arriving: Bool) {
        if inlineMarkdownRequests[id] != nil, arriving || liveMarkdown[id] != nil {
            inlineMarkdownPending.insert(id)
            return
        }
        inlineMarkdownRequests.removeValue(forKey: id)?.request.cancel()
        inlineMarkdownPending.remove(id)
        guard source.utf8.count <= DocumentTextPolicy.maximumInputBytes else { advanceInlineMarkdown(); return }
        guard inlineMarkdownRequests.isEmpty else { inlineMarkdownPending.insert(id); return }
        let token = UUID()
        let lockdown = parsedMarkdown[id]?.lockdown
        let request = DocumentClient.fast.importInlineMarkdown(data: Data(source.utf8), arriving: arriving, lockdown: lockdown) { [weak self] result in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.inlineMarkdownRequests[id]?.token == token else { return }
                self.inlineMarkdownRequests.removeValue(forKey: id)
                defer { self.advanceInlineMarkdown() }
                guard let wanted = self.parsedMarkdown[id], wanted.lockdown == lockdown else { return }
                let current = wanted.source == source && wanted.arriving == arriving
                let live = self.liveMarkdown[id]
                guard let result else {
                    if current, live != nil {
                        self.liveMarkdown.removeValue(forKey: id)
                        self.bump(id)
                        self.publish()
                    }
                    return
                }
                let progresses = arriving && wanted.source.hasPrefix(source) && live.map { source.utf8.count > $0.shown.source.utf8.count && source.hasPrefix($0.shown.source) } == true
                guard current || progresses else { return }
                let filtered = AIAssistantMarkdown.filteredDisplay(result)
                let entities = filtered.entities.map { entity -> MessageTextEntity in
                    let type: MessageTextEntityType
                    switch entity.type {
                    case .Bold: type = .Bold
                    case .Italic: type = .Italic
                    case .Code: type = .Code
                    case .Strikethrough: type = .Strikethrough
                    case .Spoiler: type = .Spoiler
                    case let .Pre(language): type = .Pre(language: language)
                    case let .BlockQuote(isCollapsed): type = .BlockQuote(isCollapsed: isCollapsed)
                    case let .TextUrl(url): type = .TextUrl(url: url)
                    }
                    return MessageTextEntity(range: entity.range, type: type)
                }
                let parsed: ParsedInlineMarkdown = (source, result.text, entities, result.wantsPage, arriving, lockdown)
                if current {
                    self.parsedMarkdown[id] = parsed
                }
                if arriving {
                    self.liveMarkdown[id] = (parsed, current ? nil : CACurrentMediaTime())
                } else {
                    self.liveMarkdown.removeValue(forKey: id)
                }
                self.bump(id)
                self.publish(arriving || live != nil ? .Generic : .UpdateVisible)
            }
        }
        inlineMarkdownRequests[id] = (token, request)
    }

    private func advanceInlineMarkdown() {
        guard inlineMarkdownRequests.isEmpty else { return }
        while let id = inlineMarkdownPending.min() {
            inlineMarkdownPending.remove(id)
            guard let source = parsedMarkdown[id] else { continue }
            requestInlineMarkdown(id, source: source.source, arriving: source.arriving)
            return
        }
    }

    private func unreadAnchor() -> MessageIndex? {
        let unread = chats?.store.conversation(conversationId)?.unread ?? 0
        guard unread > 0 else {
            return nil
        }
        let messages = makeMessages()
        var remaining = unread
        for (offset, message) in messages.enumerated().reversed() where message.flags.contains(.Incoming) {
            remaining -= 1
            if remaining == 0 {
                return offset > 0 ? MessageIndex(messages[offset - 1]) : nil
            }
        }
        return nil
    }

    var isTemporary: Bool {
        return chats?.store.conversation(conversationId)?.isTemporary == true
    }

    public var setupPanel: Signal<ChatCustomSetupPanel?, NoError> {
        guard !isMotionLab else {
            return .single(nil)
        }
        return service.setupStage |> map { stage in
            return stage.map(AIAssistantChatContents.setupPanel)
        }
    }

    static func setupPanel(_ stage: AIAssistantSetupStage) -> ChatCustomSetupPanel {
        return ChatCustomSetupPanel(title: stage.title, text: stage.text, progress: stage.progress, actionTitle: stage.actionTitle, action: {
            switch stage.action {
            case let .openHarness(section):
                AIAssistantService.openHarness(section: section)
            case .connect:
                AIAssistantService.openHarness(connect: true)
            }
        })
    }

    public var pasteTokenPattern: NSRegularExpression? {
        return AIAssistantPastedText.tokenPattern
    }

    public func pasteToken(for text: String) -> String? {
        guard AIAssistantPastedText.isLong(text) else {
            return nil
        }
        let id = nextPasteId
        nextPasteId += 1
        pastes[id] = text
        return AIAssistantPastedText.token(id: id, text: text)
    }

    public func pasteTokenInfo(_ token: String) -> (title: String, accessibilityLabel: String, text: String)? {
        guard let id = AIAssistantPastedText.tokenId(token), let text = pastes[id], let title = AIAssistantPastedText.tokenTitle(token) else {
            return nil
        }
        return (title, AIAssistantPastedText.accessibilityLabel(text), text)
    }

    private func expandPastes(_ text: String) -> String {
        return AIAssistantPastedText.expand(text, pastes: pastes)
    }

    public var emptyNote: (title: String, text: String)? {
        if !isMotionLab, let stage = service.currentSetupStage {
            return (stage.title, stage.text)
        }
        if embeddedNewChat != nil {
            return (L.aiAssistant.chatContentsDeveloperIntroTitle, L.aiAssistant.chatContentsDeveloperIntroText)
        }
        guard isTemporary else {
            return nil
        }
        return (L.aiAssistant.chatContentsTemporaryChat, L.aiAssistant.chatContentsTemporaryChatInfo)
    }

    private func makeView() -> MessageHistoryView {
        share()
        let entries = makeMessages().map {
            MessageHistoryEntry(message: $0, isRead: true, location: nil, monthLocation: nil, attributes: MutableMessageHistoryEntryAttributes(authorIsContact: false))
        }
        return MessageHistoryView(tag: nil, namespaces: .just(Set([Namespaces.Message.Local])), entries: entries, holeEarlier: false, holeLater: false, isLoading: false)
    }

    private let pinnedPromise = ValuePromise<[Message]>([], ignoreRepeated: false)
    private var pinnedKey = ""

    public var pinnedMessages: Signal<[Message], NoError> {
        return pinnedPromise.get()
    }

    private func updatePinned() {
        let running = history.records.compactMap { record -> (Int32, String)? in
            guard let card = AIAssistantLoopWidget.card(record), !card.ended else {
                return nil
            }
            return (record.id, LocalAgentLoop.pinnedTitle(card.object))
        }
        let key = running.map { "\($0.0):\($0.1)" }.joined(separator: "|")
        guard key != pinnedKey else {
            return
        }
        pinnedKey = key
        let assistant = AIAssistantChatContents.peer
        var peers = SimpleDictionary<PeerId, Peer>()
        peers[assistant.id] = assistant
        pinnedPromise.set(running.map { id, title in
            Message(stableId: UInt32(6_000_000) + UInt32(messageIdBase + id), stableVersion: 0, id: messageId(id), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: Int32(Date().timeIntervalSince1970), flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: assistant, text: title, attributes: [], media: [], peers: peers, associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        })
    }

    private func publish(_ type: ViewUpdateType = .Generic) {
        forgetDroppedRecords()
        settleStatusCards()
        updatePinned()
        pipe.putNext((makeView(), type))
        if previewObserved {
            previewPromise.set(currentPreview())
        }
        syncStoredPreview()
    }

    private var previewObserved = false

    private func currentPreview() -> AIAssistantPreview {
        let last = history.records.last.map { record -> [AIAssistantRecord] in
            var record = record
            if let text = streaming[record.id] {
                record.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return [record]
        }
        return last?.first.map { preparedPreview($0) } ?? AIAssistantPreview(records: [])
    }

    private func preparedPreview(_ record: AIAssistantRecord) -> AIAssistantPreview {
        guard record.kind == .text, !record.text.isEmpty, record.speaker == nil, record.sender == nil else {
            return AIAssistantPreview(records: [record])
        }
        let source = record.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let arriving = streaming[record.id] != nil
        let parsed = inlineMarkdown(record.id, source: source, arriving: arriving)
        return AIAssistantPreview(records: [record], parsedText: parsed.text)
    }

    func refreshStoredPreview() {
        syncedPreview = nil
        syncStoredPreview()
    }

    private var syncedPreview: (id: Int32, version: UInt32)?

    private func syncStoredPreview() {
        guard let chats else {
            return
        }
        guard let last = history.records.last(where: { streaming[$0.id] == nil && !AIAssistantChatContents.isProgress($0) }) else {
            if history.records.isEmpty {
                syncedPreview = nil
                chats.syncPreview(conversationId, last: nil, text: "")
            }
            return
        }
        let version = versions[last.id] ?? 0
        if let synced = syncedPreview, synced.id == last.id, synced.version == version {
            return
        }
        syncedPreview = (last.id, version)
        var text = preparedPreview(last).text
        if group != nil, !last.outgoing, let name = last.agentName, !text.isEmpty {
            text = name + ": " + text
        }
        chats.syncPreview(conversationId, last: last, text: text)
    }

    static let thinkingText = L.aiAssistant.chatContentsThinking

    static let welcomeText = L.aiAssistant.chatContentsWelcome
}
