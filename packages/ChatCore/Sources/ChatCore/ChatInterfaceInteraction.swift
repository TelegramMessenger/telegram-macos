import InstantPageRendering
import TelegramCore
import Foundation; import LoomUI; import PlatformServices
import SwiftSignalKit
import TelegramScreenBackend
import TelegramEngineBackend
import TelegramContext
import TelegramUtils
import InAppSettings
import ChatModeTypes
import ChatHistoryModel
import TelegramMedia
import AppAnalytics
import FeatureNavigation
import HiddenChats
import InputDataUI
import LoomCore
import DraftSaves
private struct ComposerAnalyticsScopeReference {
    weak var scope: AnalyticsScope?
}

private struct ComposerAnalyticsScopeState {
    var revision: UInt64 = 0
    var scopes: [ComposerAnalyticsScopeReference] = []
}

struct SavedDraft: Equatable {
    var input = ChatTextInputState(), reply: EngineMessageReplySubject?, post: ChatInterfaceState.ChannelSuggestPost?

    static func == (lhs: SavedDraft, rhs: SavedDraft) -> Bool {
        lhs.input.inputText == rhs.input.inputText && lhs.input.messageTextEntities() == rhs.input.messageTextEntities() && lhs.reply == rhs.reply && lhs.post == rhs.post
    }
}

extension SavedDraft {
    init(_ state: ChatInterfaceState) {
        self.init(input: state.inputState, reply: state.replyMessageId, post: state.draftOffer)
    }
}

public struct ChatMediaReplacementRequest {
    fileprivate let id: UUID
    fileprivate let messageId: EngineMessage.Id
    fileprivate let journey: AnalyticsMediaEditJourney?
    fileprivate let token: Int?
}

public final class ReplyMarkupInteractions {
    public let proccess:(ReplyMarkupButton, @escaping(Bool)->Void) -> Void
    
    public init(proccess:@escaping (ReplyMarkupButton, @escaping(Bool)->Void)->Void) {
        self.proccess = proccess
    }
    
}

public struct ChatPresentationUpdate: Equatable {
    public let value: ChatPresentationInterfaceState
    public let animated: Bool
}

public final class ChatFilePicks {
    private final class Pick {
        let work = MetaDisposable(), cancelled: () -> Void, deliver: ([PickedFile?]) -> Void
        var files: [PickedFile?]?, isLate = false

        init(cancelled: @escaping () -> Void, deliver: @escaping ([PickedFile?]) -> Void) { (self.cancelled, self.deliver) = (cancelled, deliver) }
    }

    public static var patience = 2.0
    private var picks: [Pick] = []
    fileprivate var isPending: Bool { !picks.isEmpty }

    public init() {}

    deinit { cancel() }

    public func add(_ urls: [URL], for window: PlatformWindow, cancelled: @escaping () -> Void, deliver: @escaping ([PickedFile?]) -> Void) {
        let pick = Pick(cancelled: cancelled, deliver: deliver)
        picks.append(pick)
        let checked = pickedFiles(urls, temporaryDropRoot: Platform.current.pasteboard.temporaryDropRoot) |> deliverOnMainQueue |> beforeNext { pick.files = $0 } |> afterDisposed { [weak self] in
            if pick.files == nil { self?.cancel() }
        }
        pick.work.set(pendingToast(checked, for: window, delay: 0.3, cancelOnDismiss: false, shouldPresent: { [weak self] in self?.picks.first === pick }).start(next: { [weak self] _ in self?.deliver() }))
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.patience) { [weak self] in
            pick.isLate = true
            self?.deliver()
        }
    }

    @discardableResult
    public func cancel() -> Bool {
        let stopped = picks
        picks.removeAll()
        stopped.forEach { $0.work.dispose(); $0.cancelled() }
        return !stopped.isEmpty
    }

    private func deliver() {
        while let index = picks.firstIndex(where: { $0.files != nil }), picks[..<index].allSatisfy(\.isLate), let files = picks[index].files {
            picks.remove(at: index).deliver(files)
        }
    }
}

public extension ChatInteraction {
    func pickFiles(_ urls: [URL], journey: AnalyticsMediaJourney? = nil, then: @escaping ([URL]) -> Void) {
        guard !urls.isEmpty else { journey?.fail(.emptySelection); return }
        filePicks.add(urls, for: context.window, cancelled: { journey?.discard() }) { [context] files in
            let read = files.compactMap { $0 }.filter { !$0.isEmpty }, refused = zip(urls, files).filter { $1?.isEmpty != false }.map { (url: $0, file: $1) }
            let large = read.filter { AppActions.perform(.featureFileSizeLimitExceed, context, $0.size) == false }
            let fits = read.filter { !large.contains($0) }.map(\.url)
            let blocker: AnalyticsMediaJourney.Spec.LastBlocker = large.isEmpty ? .fileUnavailable : .sizeLimit
            if fits.isEmpty { journey?.fail(blocker) } else if fits.count < urls.count { journey?.blocked(blocker) }
            then(fits)
            for text in refusedFilesTexts(refused) { LoomAppUI.infoAbove(text, for: context.window) }
            if let large = large.last { AppActions.perform(.featureShowFileLimit, context, large.size) }
        }
    }
}

public final class ChatInteraction {

    public var hidesCustomHeaderActions = false
    public var assistantLayout = false
    public var hiddenChatsFloor: Int32?

    public var visibleAttachItems: [AttachMenuBot] {
        let items = presentation.attachItems
        guard !items.isEmpty else { return [] }
        let hiddenChats = HiddenChatsContext.context(for: context.account).current
        return items.filter { hiddenChats.allowsActivity(from: $0.peer.id) }
    }

    public var recordingMode: RecordingStateSettings { assistantLayout ? .voice : FastSettings.recordingState }
    
    public var chatLocation: ChatLocation { presentation.chatLocation }
    
    public var isMonoforum: Bool { presentation.isMonoforum }
    
    public func threadInfo(_ peerId: EnginePeer.Id, holder: Atomic<ChatLocationContextHolder?>) -> ThreadInfo? {
        guard (self.presentation.isTopicMode && peerId == self.peerId) || mode.isSavedMessagesThread || self.presentation.monoforumState != nil,
              case let .thread(data) = chatLocation, data.threadId != EngineRawMessage.newTopicThreadId else { return nil }
        return .init(message: data, isChannelPost: false, isMonoforumPost: data.isMonoforumPost, contextHolder: holder)
    }
    
    public var mode: ChatMode { presentation.chatMode }
    public var peerId: EnginePeer.Id { chatLocation.peerId }
    
    public var activitySpace: PeerActivitySpace {
        return .init(peerId: peerId, category: mode.activityCategory(chatLocation.threadId))
    }
    
    public var peer: EngineRawPeer? { presentation.peer }
    
    public let context: any AccountContextProtocol
    public let compactListHeaders = ChatCompactListHeaderCache()
    public var compactWarningLayoutsStorage: AnyObject?
    public var interactionContext: any AccountContextProtocol { context }
    public let isLogInteraction:Bool
    public let disableSelectAbility: Bool
    public var isMemberTagPreview = false
    public let isGlobalSearchMessage: Bool
    public let isPeerSavedMessages: Bool
    public let bottomInset = Atomic(value: CGFloat(ChatPresentationDocument.historyHeader.initial("initialBottomInset")?.asInt ?? 0))
    public let readingSpace: Atomic<CGFloat> = Atomic(value: 0)
    public var inheritedAnalyticsContext: AnalyticsContext?
    public var reportFeedEvent: ((EngineMessage.Id, EngineFeedAction) -> Void)?
    public var feedEventDestination: ((EngineMessage.Id) -> ((EngineFeedAction) -> Void)?)?

    private var messageWaits: [EngineMessage.Id: MetaDisposable] = [:]

    public func messageWait<T, E>(_ signal: Signal<T, E>, on messageId: EngineMessage.Id, progress current: LoomSpinnerBinding? = LoomSpinnerBinding.current) -> Signal<T, E>? {
        guard messageWaits[messageId] == nil else { return nil }
        let progress = current ?? messageProgress(messageId)
        let waiting = withLoomSpinner(signal, progress: progress, window: context.window, delay: LoomSpinnerBinding.control)
        return Signal { [weak self] subscriber in
            let work = MetaDisposable()
            self?.messageWaits[messageId] = work
            let release: () -> Void = { [weak self] in
                if self?.messageWaits[messageId] === work { self?.messageWaits[messageId] = nil }
            }
            work.set(waiting.start(next: { subscriber.putNext($0) }, error: { error in
                release()
                subscriber.putError(error)
            }, completed: {
                release()
                subscriber.putCompletion()
            }))
            return ActionDisposable {
                work.dispose()
                if Thread.isMainThread { release() } else { Queue.mainQueue().async(release) }
            }
        }
    }

    private func open(_ url: String, confirm: Bool = false) {
        inAppLink.execute(inApp(for: url as NSString, context: context, openInfo: openInfo, hashtag: modalSearch, command: sendPlainText, applyProxy: applyProxy, confirm: confirm), nil)
    }

    public func processMessageLink(_ link: Any, messageId: EngineMessage.Id) {
        let destination = self.feedEventDestination?(messageId) ?? self.reportFeedEvent.map { report in
            { action in report(messageId, action) }
        }
        if let link = link as? inAppLink, let destination, let execute = inAppLink.executeTracked {
            execute(link, destination)
        } else {
            LinkHooks.openLink(link)
        }
    }
    private var mediaEditJourney: AnalyticsMediaEditJourney?
    private var mediaReplacementId: UUID?
    private var mediaEditSessionId = UUID()
    private var mediaEditSubmissionId: UUID?
    private var deferredSendRevision = UUID()
    private var replyRevision = UUID()
    private var attachmentReads = Atomic(value: 0)
    public let filePicks = ChatFilePicks()
    private let composerAnalyticsScopes = Atomic(value: ComposerAnalyticsScopeState())
    private let forwardSelection = ChatForwardSelection()
    private let composerForwardPreparation = ChatForwardSendPreparation()
    private let quickForwardAction = ChatQuickForwardAction()

    public func quickForward(_ object: ChatHistoryForwardMessagesObject, peerId: EnginePeer.Id, threadId: Int64?, analyticsContext: AnalyticsContext, action: ChatDeferredSendAction) {
        quickForwardAction.start(context: context, peerId: peerId, threadId: threadId, analyticsContext: analyticsContext, isCurrent: { action.takeIfCurrent() }, request: {
            object.chatHistoryPerformObserved(to: peerId, threadId: threadId)
        })
    }

    public func invalidateDeferredSendActions(includingDocumentPastes: Bool = true) {
        if includingDocumentPastes { invalidateDocumentPastes() }
        deferredSendRevision = UUID()
        composerForwardPreparation.reset()
    }

    public func captureDocumentPasteAction() -> ChatDeferredSendAction {
        ChatDeferredSendAction { [weak self, attachmentReads] in self?.attachmentReads === attachmentReads }
    }

    public func invalidateDocumentPastes() { attachmentReads = Atomic(value: 0); filePicks.cancel() }

    public func readingAttachment<T>(_ source: Signal<T, NoError>, journey: AnalyticsMediaJourney? = nil) -> Signal<T, NoError> {
        let reads = attachmentReads
        return deferred { [weak self] in
            _ = reads.modify { $0 + 1 }
            return source |> deliverOnMainQueue |> filter { [weak self] _ in
                guard self?.attachmentReads === reads else { journey?.discard(); return false }
                return true
            } |> afterDisposed { _ = reads.modify { $0 - 1 } }
        }
    }

    public func captureDeferredSendAction() -> ChatDeferredSendAction {
        let revision = deferredSendRevision
        let richDraftRevision = ChatInteraction.globalRichTextDrafts.captureRevision(for: richTextDraftKey)
        return ChatDeferredSendAction { [weak self] in
            guard let self else { return false }
            return self.deferredSendRevision == revision && richDraftRevision.isValid
        }
    }

    public var isPreparingForwardSend: Bool { composerForwardPreparation.isPending }

    public func prepareForwardSend<Value>(onInvalidated: @escaping () -> Void, request: @escaping () -> Signal<Value, NoError>) -> Signal<Value, NoError> {
        let action = captureDeferredSendAction()
        return composerForwardPreparation.prepare(isCurrent: { action.isAvailable }, invalidated: onInvalidated, request: request)
    }

    public func beginMediaReplacement(entry: AnalyticsMediaEditJourney.Spec.EntryPoint, mode: AnalyticsMediaEditJourney.Spec.MediaMode, context: AnalyticsContext? = nil) -> ChatMediaReplacementRequest? {
        guard let state = presentation.interfaceState.editState else { return nil }
        let id = UUID()
        mediaReplacementId = id
        let journey = mediaEditAnalyticsJourney(entry: entry, mode: mode, context: context)
        let token = journey?.beginReplacement(entry: entry, mode: mode)
        if mediaEditSubmissionId != nil {
            mediaEditSubmissionId = nil
            editDisposable.set(nil)
            update { $0.updatedInterfaceState { $0.updatedEditState { $0?.withUpdatedLoadingState(.none) } } }
        }
        return ChatMediaReplacementRequest(id: id, messageId: state.message.id, journey: journey, token: token)
    }

    private var isHistoryThreadOrScheduled: Bool {
        switch mode {
        case .history, .thread, .scheduled: return true
        default: return false
        }
    }

    private func mediaEditAnalyticsJourney(entry: AnalyticsMediaEditJourney.Spec.EntryPoint, mode: AnalyticsMediaEditJourney.Spec.MediaMode, context: AnalyticsContext?) -> AnalyticsMediaEditJourney? {
        guard let state = presentation.interfaceState.editState else { return nil }
        let context = Analytics.shared.captureContext(engine: interactionContext.engine, peerId: peerId, inherited: context ?? captureAnalyticsContext()).restricting(peerId: state.message.id.peerId)
        if context.isExcluded || context.scope?.isValid != true {
            mediaEditJourney?.discard()
        }
        if mediaEditJourney == nil, isHistoryThreadOrScheduled {
            mediaEditJourney = AnalyticsMediaEditJourney(context: context, entry: entry, mode: mode)
        }
        return mediaEditJourney
    }

    public func rejectMediaReplacement(entry: AnalyticsMediaEditJourney.Spec.EntryPoint, mode: AnalyticsMediaEditJourney.Spec.MediaMode, context: AnalyticsContext, reason: AnalyticsMediaEditJourney.Spec.LastBlocker) {
        mediaEditAnalyticsJourney(entry: entry, mode: mode, context: context)?.rejectedReplacement(entry: entry, reason: reason)
    }

    public func failMediaReplacement(_ request: ChatMediaReplacementRequest?, reason: AnalyticsMediaEditJourney.Spec.LastBlocker) {
        guard let request, isCurrentMediaReplacement(request) else { return }
        mediaReplacementId = nil
        if let token = request.token { request.journey?.failedReplacement(token, reason: reason) }
    }

    public func applyMediaReplacement(_ media: EngineRawMedia, request: ChatMediaReplacementRequest?, editedData: OpaqueEditedImageData? = nil) {
        guard let request, isCurrentMediaReplacement(request) else { return }
        mediaReplacementId = nil
        update { $0.updatedInterfaceState { $0.updatedEditState { $0?.withUpdatedMedia(media, editedData: editedData) } } }
        if let token = request.token { request.journey?.appliedReplacement(token) }
    }

    public func isCurrentMediaReplacement(_ request: ChatMediaReplacementRequest?) -> Bool {
        guard let request else { return false }
        return request.id == mediaReplacementId && presentation.interfaceState.editState?.message.id == request.messageId
    }

    public func cancelMediaReplacement(_ request: ChatMediaReplacementRequest?) {
        guard let request, request.id == mediaReplacementId else { return }
        mediaReplacementId = nil
        if let token = request.token { request.journey?.cancelledSelection(token) }
    }

    public func discardMediaReplacement(_ request: ChatMediaReplacementRequest?) {
        guard let request, request.id == mediaReplacementId else { return }
        mediaReplacementId = nil
        request.journey?.discard()
    }

    public func beginMediaEditSubmission(context: AnalyticsContext, scheduled: Bool, keepsEditingOnFailure: Bool, media: RequestEditMessageMedia) -> (UUID, AnalyticsMediaEditSubmission?) {
        let id = UUID()
        mediaEditSubmissionId = id
        let journey = mediaEditJourney
        if !keepsEditingOnFailure { mediaEditJourney = nil }
        mediaReplacementId = nil
        guard context.scope?.isValid == true, !context.isExcluded, media != .keep, media == presentation.interfaceState.editState?.editMedia else {
            journey?.discard()
            return (id, nil)
        }
        return (id, journey?.beginSubmission(scheduled: scheduled, allowsRetry: keepsEditingOnFailure))
    }

    public func isCurrentMediaEditSubmission(_ id: UUID) -> Bool { mediaEditSubmissionId == id }

    public func blockMediaEdit(_ reason: AnalyticsMediaEditJourney.Spec.LastBlocker) {
        mediaEditJourney?.blocked(reason)
    }

    public func captureAnalyticsContext(sourcePeerId: EnginePeer.Id? = nil) -> AnalyticsContext {
        let revision = composerAnalyticsScopes.with { $0.revision }
        let context = Analytics.shared.captureContext(engine: interactionContext.engine, peerId: peerId, inherited: inheritedAnalyticsContext)
        let restricted = restrictComposerAnalyticsContext(context)
        return rememberComposerAnalyticsContext(sourcePeerId.map { restricted.restricting(peerId: $0) } ?? restricted, revision: revision)
    }

    public func captureAnalyticsContext(inherited: AnalyticsContext) -> AnalyticsContext {
        let revision = composerAnalyticsScopes.with { $0.revision }
        let current = captureAnalyticsContext()
        guard !current.isExcluded, current.scope?.isValid == true else { return current }
        return rememberComposerAnalyticsContext(Analytics.shared.captureContext(engine: interactionContext.engine, peerId: peerId, inherited: inherited), revision: revision)
    }

    private func restrictComposerAnalyticsContext(_ context: AnalyticsContext) -> AnalyticsContext {
        guard !presentation.effectiveInput.hasExcludedAnalytics else { return Analytics.shared.unresolvedContext() }
        var context = context
        context = restrictRichTextDraftAnalyticsContext(context)
        if let peer = peer {
            context = context.restricting(peerId: peer.id)
        }
        let interfaceState = presentation.interfaceState
        if let reply = interfaceState.replyMessageId {
            context = context.restricting(peerId: reply.messageId.peerId)
            guard let message = interfaceState.replyMessage, message.id == reply.messageId, !message.containsSecretMedia else {
                return Analytics.shared.unresolvedContext()
            }
            context = context.restricting(peerId: message.id.peerId)
        }
        let forwardIds = Set(interfaceState.forwardMessageIds)
        for messageId in forwardIds {
            context = context.restricting(peerId: messageId.peerId)
        }
        if !forwardIds.isEmpty {
            var resolvedIds = Set<EngineMessage.Id>()
            for message in interfaceState.forwardMessages {
                guard !message.containsSecretMedia else { return Analytics.shared.unresolvedContext() }
                context = context.restricting(peerId: message.id.peerId)
                resolvedIds.insert(message.id)
            }
            guard resolvedIds == forwardIds else { return Analytics.shared.unresolvedContext() }
        }
        if let message = interfaceState.editState?.message {
            guard !message.containsSecretMedia else { return Analytics.shared.unresolvedContext() }
            context = context.restricting(peerId: message.id.peerId)
        }
        return context
    }

    private func rememberComposerAnalyticsContext(_ context: AnalyticsContext, revision: UInt64) -> AnalyticsContext {
        let current = composerAnalyticsScopes.modify { state in
            var state = state
            state.scopes.removeAll { $0.scope == nil }
            if state.revision == revision, let scope = context.scope, !state.scopes.contains(where: { $0.scope === scope }) {
                state.scopes.append(.init(scope: scope))
            }
            return state
        }
        if current.revision != revision { context.scope?.exclude() }
        return context
    }

    private func revokePrivateComposerAnalytics() {
        guard restrictComposerAnalyticsContext(Analytics.shared.privacyContext(peerId: peerId)).isExcluded else { return }
        var scopes: [AnalyticsScope] = []
        _ = composerAnalyticsScopes.modify { state in
            var state = state
            state.revision &+= 1
            scopes = state.scopes.compactMap { $0.scope }
            state.scopes.removeAll()
            return state
        }
        for scope in scopes { scope.exclude() }
    }

    public func makeMediaAnalyticsJourney(context: AnalyticsContext?, entry: AnalyticsMediaJourney.Spec.EntryPoint, mode: AnalyticsMediaJourney.Spec.MediaMode, via: AnalyticsValues.Via? = nil, source: AnalyticsScreen? = nil) -> AnalyticsMediaJourney? {
        guard let context = context, presentation.interfaceState.editState == nil else { return nil }
        let origin = captureAnalyticsContext(inherited: context)
        guard origin.scope?.isValid == true, isHistoryThreadOrScheduled else { return nil }
        return AnalyticsMediaJourney(context: origin, entry: entry, mode: mode, via: via, source: source)
    }
    private let modifyDisposable:MetaDisposable = MetaDisposable()
    private let draftReading = MetaDisposable(), leftDrafts = DisposableSet()
    private var editLeftAt: TimeInterval = -1
    private var givenDraft: ChatTextInputState?
    private weak var heir: ChatInteraction?
    private var drafts = DraftSaves(stored: SavedDraft())
    private let startBotDisposable:MetaDisposable = MetaDisposable()
    private var isStartingBot = false, pendingReplies: [UUID: EngineMessageReplySubject] = [:]
    private let requestSessionId:MetaDisposable = MetaDisposable()
    public let editDisposable = MetaDisposable()
    
    private typealias StoredDraft = (owner: ObjectIdentifier, key: ChatRichTextDraftKey, state: ChatInterfaceState, isTaken: Bool, previous: SavedDraft)
    private static let storedDrafts = ValuePipe<StoredDraft>()
    private var missedDraft: StoredDraft?, isRestored = false
    private let composerUpdates = MetaDisposable()
    private var savesComposer = true

    public init(chatLocation: ChatLocation, context: any AccountContextProtocol, mode: ChatMode = .history, isLogInteraction: Bool = false, disableSelectAbility: Bool = false, isGlobalSearchMessage: Bool = false, isPeerSavedMessages: Bool = false) {
        self.context = context
        self.disableSelectAbility = disableSelectAbility || mode == .preview
        self.isLogInteraction = isLogInteraction
        self.isGlobalSearchMessage = isGlobalSearchMessage
        self.isPeerSavedMessages = isPeerSavedMessages
        var initial = ChatPresentationInterfaceState(chatLocation: chatLocation, chatMode: mode)
        let composer = mode.customChatContents as? ChatCustomComposer
        if let composer {
            initial = initial.withUpdatedEffectiveInputState(composer.composerInput)
        }
        self._presentation = Atomic(value: initial)
        self.publisher = ChatPresentationPublisher(initial: initial)
        
        if let composer {
            composerUpdates.set(composer.composerInputUpdates.start(next: { [weak self] input in
                guard let self, self.presentation.interfaceState.inputState != input else { return }
                self.update(animated: false) { $0.withUpdatedEffectiveInputState(input) }
            }))
        } else {
            composerUpdates.set(Self.storedDrafts.signal().start(next: { [weak self] in self?.follow($0) }))
        }
    }

    public func submitRecording(_ media: Signal<[MediaSenderContainer], NoError>, analyticsContext: AnalyticsContext, request: AnalyticsRecordingRequest?) {
        let schedule = recordingSchedule, id = UUID()
        recordingSchedule = nil
        let send = pendingRecordingSend?() ?? { [weak self] in self?.sendRecordingMediaObserved($0, analyticsContext: $1, request: $2, schedule: $3) ?? $2?.end() }
        pendingReplies[id] = presentation.interfaceState.replyMessageId
        _ = (media |> deliverOnMainQueue).start(next: { send($0, analyticsContext, request, schedule) }, completed: { [weak self] in self?.pendingReplies[id] = nil })
    }
    
    private let _presentation: Atomic<ChatPresentationInterfaceState>
    private let publisher: ChatPresentationPublisher

    public var presentationUpdates: Signal<ChatPresentationUpdate, NoError> {
        publisher.fullSignal |> filter { [weak self] update in
            self?.presentation == update.value
        }
    }

    public var chatLocationUpdates: Signal<ChatPresentationSliceUpdate<ChatLocation>, NoError> {
        return publisher.locationSignal |> filter { [weak self] update in
            self?.presentation.chatLocation == update.value
        }
    }

    public var effectiveInputUpdates: Signal<ChatPresentationSliceUpdate<ChatTextInputState>, NoError> {
        return publisher.inputSignal |> filter { [weak self] update in
            self?.presentation.effectiveInput == update.value
        }
    }

    public var presentation:ChatPresentationInterfaceState {
        return _presentation.with { $0 }
    }
    
    public func update(animated:Bool = true, _ f:(ChatPresentationInterfaceState)->ChatPresentationInterfaceState)->Void {
        let oldValue = self.presentation
        var newValue = f(oldValue)
        if newValue.sendPaidMessageStars != oldValue.sendPaidMessageStars || newValue.peer?.id != oldValue.peer?.id {
            let alwaysPaidMessage = newValue.sendPaidMessageStars.flatMap { FastSettings.needConfirmPaid(newValue.peer?.id ?? peerId, price: Int($0.value)) } ?? false
            newValue = newValue.withUpdatedAlwaysPaidMessage(alwaysPaidMessage)
        }
        if let appliedAIEditorDraft {
            let input = newValue.effectiveInput
            if input.inputText != appliedAIEditorDraft.inputText || input.attributes != appliedAIEditorDraft.attributes ||
                newValue.interfaceState.editState != nil || newValue.chatLocation != oldValue.chatLocation || newValue.chatMode != oldValue.chatMode {
                self.appliedAIEditorDraft = nil
            }
        }
        _ = _presentation.swap(newValue)
        if oldValue.interfaceState.timestamp != newValue.interfaceState.timestamp {
            drafts.didStore(SavedDraft(newValue.interfaceState))
        } else if drafts.isTaken, SavedDraft(oldValue.interfaceState) != SavedDraft(newValue.interfaceState) {
            drafts.isTaken = false
        }
        if savesComposer, let composer = mode.customChatContents as? ChatCustomComposer, oldValue.interfaceState.inputState != newValue.interfaceState.inputState {
            composer.composerInput = newValue.interfaceState.inputState
        }
        revokePrivateComposerAnalytics()
        let changesChat = oldValue.chatLocation != presentation.chatLocation || oldValue.chatMode != presentation.chatMode
        let changesMediaTarget = changesChat || oldValue.interfaceState.editState?.message.id != presentation.interfaceState.editState?.message.id
        if changesMediaTarget || oldValue.interfaceState.replyMessageId != newValue.interfaceState.replyMessageId { replyRevision = UUID() }
        if !chatHasSameDeferredSendState(oldValue, presentation) {
            invalidateDeferredSendActions(includingDocumentPastes: changesMediaTarget)
        }
        if savesComposer, storesDraft, changesChat ? presentation.interfaceState.editState != nil : oldValue.interfaceState.editState != presentation.interfaceState.editState { ChatUnfinishedEdits.keep(presentation.interfaceState.editState, in: editPlace, of: context.account.postbox) }
        if changesChat || oldValue.selectionState?.selectedIds != presentation.selectionState?.selectedIds
            || (oldValue.reportMode != nil) != (presentation.reportMode != nil) {
            forwardSelection.reset()
        }
        if changesMediaTarget {
            mediaEditSessionId = UUID()
            mediaEditSubmissionId = nil
            mediaReplacementId = nil
            mediaEditJourney?.endEditing()
            mediaEditJourney = nil
        }
        let value = presentation
        if oldValue != value {
            let animated = animated && canAnimateUpdates()
            publisher.publish(.init(value: value, animated: animated))
        }
    }
    
    public var withToggledSelectedMessage:((ChatPresentationInterfaceState)->ChatPresentationInterfaceState)->Void = { _ in }
    
    public struct Schedule {
        public var date: Date
        public var repeatPeriod: Int32?
        public init(date: Date, repeatPeriod: Int32? = nil) {
            self.date = date
            self.repeatPeriod = repeatPeriod
        }
    }
    
    public var setupReplyMessage: (EngineRawMessage?, EngineMessageReplySubject?) -> Void = { _, _ in}
    public var deleteMessages: ([EngineMessage.Id], (() -> ModalMorphRegion?)?) -> Void = {_, _ in }
    public var forwardMessages: ([EngineRawMessage]) -> Void = {_ in}
    public var presentForwardingPicker: (([EngineRawMessage], AnalyticsContext, AnalyticsFlows.ChatForwardPicker.EntryPoint?, AnalyticsForwardPickerJourney?) -> Void)?
    public func forwardMessagesObserved(_ messages: [EngineRawMessage], analyticsContext: AnalyticsContext, entry: AnalyticsFlows.ChatForwardPicker.EntryPoint? = nil, journey: AnalyticsForwardPickerJourney? = nil) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext).restricting(messages: messages)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        guard let presentForwardingPicker else {
            journey?.discard()
            forwardMessages(messages)
            return
        }
        if entry == nil { journey?.discard() } else { journey?.restrict(to: origin) }
        presentForwardingPicker(messages, origin, entry, entry == nil ? nil : journey)
    }
    public var reportMessages:(ReportReasonValue, [EngineMessage.Id]) -> Void = { _, _ in }
    public var sendMessage: (Bool, Schedule?, AvailableMessageEffects.MessageEffect?) -> Void = { _, _, _ in }
    public private(set) var appliedAIEditorDraft: ChatTextInputState?

    public func applyAIEditorDraft(_ draft: ChatTextInputState, send: Bool) {
        update { $0.withUpdatedEffectiveInputState(draft) }
        if alwaysUseAIEditorPeerId != nil, presentation.interfaceState.editState == nil {
            appliedAIEditorDraft = presentation.effectiveInput
        }
        if send { sendMessage(false, nil, presentation.messageEffect) }
    }

    public var alwaysUseAIEditorPeerId: EnginePeer.Id? {
        isHistoryThreadOrScheduled && peerId.namespace != Namespaces.Peer.SecretChat ? peerId : nil
    }
    public var sendMessageWithAnalytics: ((Bool, Schedule?, AvailableMessageEffects.MessageEffect?, AnalyticsMediaSubmission?, Int) -> Void)?
    public func sendMessageObserved(_ silent: Bool, _ schedule: Schedule?, _ effect: AvailableMessageEffects.MessageEffect?, submission: AnalyticsMediaSubmission?, part: Int) {
        let origin = captureAnalyticsContext(inherited: submission?.context ?? Analytics.shared.unresolvedContext())
        submission?.restrict(to: origin)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        if let sendMessageWithAnalytics { return sendMessageWithAnalytics(silent, schedule, effect, submission, part) }
        submission?.discard()
        sendMessage(silent, schedule, effect)
    }
    public var sendPlainText: (String) -> Void = {_ in}
    
    public func focusDraftReply(_ reply: EngineMessageReplySubject, loaded: EngineRawMessage?) {
        let id = reply.messageId, target = ChatFocusTarget(messageId: id, quote: reply.quote)
        let matches: (ChatInterfaceState) -> Bool = { $0.replyMessageId == reply && $0.editState == nil }
        guard matches(presentation.interfaceState) else { return }
        guard mode == .history, id.peerId != peerId, peerId.namespace == Namespaces.Peer.CloudUser,
              id.peerId.namespace == Namespaces.Peer.CloudUser, id.namespace == Namespaces.Message.Cloud,
              loaded?.id == id, hiddenChatsFloor == nil else { return focusMessageId(nil, target, .CenterEmpty) }
        let current = { [weak self, replyRevision] in
            guard let self, self.replyRevision == replyRevision, matches(self.presentation.interfaceState), self.context.openChatLocation == self.chatLocation else { return false }
            let visibility = HiddenChatsContext.context(for: self.context.account).current
            return self.hiddenChatsFloor == nil && !visibility.isPrivate && visibility.isVisible(id.peerId) && visibility.isVisible(self.peerId)
        }
        guard current() else { return focusMessageId(nil, target, .CenterEmpty) }
        _ = messageWait(context.engine.chatMessages([id]) |> deliverOnMainQueue, on: id)?.start(next: { [weak self] messages in
            guard let self, current() else { return }
            guard let message = messages.first, message.id == id, let peer = message.peers[id.peerId], !peer.isDeleted,
                  !message.containsSecretMedia, message.restrictedText(self.context.contentSettings) == nil else { return self.focusMessageId(nil, target, .CenterEmpty) }
            self.context.openChat(.peer(id.peerId), focus: target, additional: true, canPresent: current)
        })
    }

    public var focusMessageId: (EngineMessage.Id?, ChatFocusTarget, TableScrollState) -> Void = { _, _, _  in}
    public var focusPinnedMessageId: (EngineMessage.Id) -> Void = { _ in}
    public var sendMedia:([MediaSenderContainer]) -> Void = {_ in}
    public var sendMediaWithJourney: (([MediaSenderContainer], AnalyticsMediaJourney?, AnalyticsContext?) -> Void)?
    public var recordingSchedule: Schedule?
    public var locationSchedule: Schedule?
    public func withScheduleDate(_ action: @escaping (Schedule?) -> Void) {
        guard mode == .scheduled else { return action(nil) }
        showDateSelector(context: context, mode: .schedule(peerId), analyticsContext: captureAnalyticsContext(), selectedAt: { action(Schedule(date: $0, repeatPeriod: $1)) })
    }
    public typealias RecordingSend = ([MediaSenderContainer], AnalyticsContext, AnalyticsRecordingRequest?, Schedule?) -> Void
    public var sendRecordingMediaWithAnalytics: RecordingSend?
    public var pendingRecordingSend: (() -> RecordingSend)?
    public func sendRecordingMediaObserved(_ media: [MediaSenderContainer], analyticsContext: AnalyticsContext, request: AnalyticsRecordingRequest?, schedule: Schedule? = nil) {
        let origin = captureAnalyticsContext(inherited: analyticsContext)
        request?.restrict(to: origin)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        if let sendRecordingMediaWithAnalytics { return sendRecordingMediaWithAnalytics(media, origin, request, schedule) }
        request?.end()
        sendMediaObserved(media, journey: nil, analyticsContext: origin)
    }
    public func sendMediaObserved(_ media: [MediaSenderContainer], journey: AnalyticsMediaJourney?, analyticsContext: AnalyticsContext? = nil) {
        let origin = captureAnalyticsContext(inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
        journey?.restrict(to: origin)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        if let sendMediaWithJourney { return sendMediaWithJourney(media, journey, origin) }
        journey?.discard()
        sendMedia(media)
    }
    public var sendCreatedStickerWithAnalytics: ((TelegramMediaFile, AnalyticsContext, AnalyticsStickerSendRequest?) -> Void)?
    public var sendAppFile:(TelegramMediaFile, Bool, String?, Bool, EngineItemCollectionId?, ChatTextInputState?, ChatInteraction.Schedule?) -> Void = { _,_, _, _, _, _, _ in}
    public var sendAppFileWithContext: ((TelegramMediaFile, Bool, String?, Bool, EngineItemCollectionId?, ChatTextInputState?, Schedule?, AvailableMessageEffects.MessageEffect?, AnalyticsContext) -> Void)?
    public func sendAppFileObserved(_ file: TelegramMediaFile, _ silent: Bool, _ query: String?, _ scheduled: Bool, _ collectionId: EngineItemCollectionId?, _ caption: ChatTextInputState?, _ schedule: Schedule?, effect: AvailableMessageEffects.MessageEffect? = nil, analyticsContext: AnalyticsContext) {
        let origin = captureAnalyticsContext(inherited: analyticsContext)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        if let sendAppFileWithContext { return sendAppFileWithContext(file, silent, query, scheduled, collectionId, caption, schedule, effect, origin) }
        sendAppFile(file, silent, query, scheduled, collectionId, caption, schedule)
    }
    public var sendMedias:([EngineRawMedia], ChatTextInputState, Bool, ChatTextInputState?, Bool, Schedule?, Bool, AvailableMessageEffects.MessageEffect?, Bool) -> Void = {_,_,_,_,_,_,_,_, _ in}
    public var sendMediasWithAnalytics: (([EngineRawMedia], ChatTextInputState, Bool, ChatTextInputState?, Bool, Schedule?, Bool, AvailableMessageEffects.MessageEffect?, Bool, AnalyticsMediaSubmission?, Int, Set<Int>) -> Void)?
    public func sendMediasObserved(_ medias: [EngineRawMedia], _ caption: ChatTextInputState, _ collage: Bool, _ additionalText: ChatTextInputState?, _ silent: Bool, _ schedule: Schedule?, _ spoiler: Bool, _ effect: AvailableMessageEffects.MessageEffect?, _ leadingText: Bool, submission: AnalyticsMediaSubmission?, part: Int, spoilerIndices: Set<Int> = []) {
        let origin = captureAnalyticsContext(inherited: submission?.context ?? Analytics.shared.unresolvedContext())
        submission?.restrict(to: origin)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        if let sendMediasWithAnalytics { return sendMediasWithAnalytics(medias, caption, collage, additionalText, silent, schedule, spoiler, effect, leadingText, submission, part, spoilerIndices) }
        submission?.discard()
        sendMedias(medias, caption, collage, additionalText, silent, schedule, spoiler, effect, leadingText)
    }
    public var focusInputField:()->Void = {}
    public var openInfo:(EnginePeer.Id, Bool, EngineMessage.Id?, ChatInitialAction?) -> Void = {_,_,_,_  in}
    public var openInfoWithAnalytics: ((EnginePeer.Id, Bool, EngineMessage.Id?, ChatInitialAction?, AnalyticsContext) -> Void)?
    public func openInfoObserved(_ peerId: EnginePeer.Id, _ toChat: Bool, _ postId: EngineMessage.Id?, _ action: ChatInitialAction?, analyticsContext: AnalyticsContext) {
        let inherited = Analytics.shared.captureContext(engine: interactionContext.engine, peerId: peerId, inherited: analyticsContext)
        let current = captureAnalyticsContext(inherited: inherited)
        let origin = inherited.isExcluded ? inherited : current
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        guard let openInfoWithAnalytics else { return openInfo(peerId, toChat, postId, action) }
        openInfoWithAnalytics(peerId, toChat, postId, action, origin)
    }
    public func openInfoFromMessage(_ peerId: EnginePeer.Id, _ toChat: Bool, _ postId: EngineMessage.Id?, _ action: ChatInitialAction?, message: EngineRawMessage?) {
        let origin = message.flatMap { $0.containsSecretMedia ? nil : captureAnalyticsContext(sourcePeerId: $0.id.peerId) } ?? Analytics.shared.unresolvedContext()
        openInfoObserved(peerId, toChat, postId, action, analyticsContext: origin)
    }
    public var beginEditingMessage:(EngineRawMessage?) -> Void = {_ in}
    public var requestMessageActionCallback:(EngineMessage.Id, Bool, (requiresPassword: Bool, data: EngineMemoryBuffer)?) -> Void = {_,_,_  in}
    public var inlineAudioPlayer:(APController) -> Void = {_ in}
    public var movePeerToInput:(EngineRawPeer) -> Void = {_ in}
    public var sendInlineResult:(ChatContextResultCollection,ChatContextResult) -> Void = {_,_  in}
    public var scrollToLatest:(Bool)->Void = {_ in}
    public var shareSelfContact:(EngineMessage.Id?)->Void = {_ in}
    public var modalSearch:(String)->Void = {_ in }
    public var sendCommand:(ChatInputCommand)->Void = {_ in }
    public var switchInlinePeer:(EnginePeer.Id, ChatInitialAction)->Void = {_,_  in}
    public var presentPreviewSender:([URL], Bool, Updated_ChatTextInputState?, AnalyticsContext)->Void = {_,_,_,_ in}
    public var presentPreviewSenderWithJourney: (([URL], Bool, Updated_ChatTextInputState?, AnalyticsContext, AnalyticsMediaJourney?) -> Void)?
    public func showPreviewSender(_ urls: [URL], _ asMedia: Bool, _ caption: Updated_ChatTextInputState?, analyticsContext: AnalyticsContext? = nil, journey: AnalyticsMediaJourney? = nil, taken: (([URL]) -> Bool)? = nil) {
        let origin = captureAnalyticsContext(inherited: analyticsContext ?? captureAnalyticsContext())
        journey?.restrict(to: origin)
        pickFiles(urls, journey: journey) { [weak self] files in
            guard let self else { journey?.discard(); return }
            let presentation = origin.beginPresentation()
            defer { presentation.end() }
            if files.isEmpty {
                if let caption { self.appendText(caption) }
            } else if taken?(files) != true {
                if let present = self.presentPreviewSenderWithJourney { return present(files, asMedia, caption, origin, journey) }
                journey?.discard()
                self.presentPreviewSender(files, asMedia, caption, origin)
            }
        }
    }
    public func showPreviewSender(of made: Signal<[URL], NoError>, _ asMedia: Bool, _ caption: Updated_ChatTextInputState? = nil, analyticsContext: AnalyticsContext?, journey: AnalyticsMediaJourney?) {
        journey?.preparing()
        _ = (analyticsContext ?? Analytics.shared.unresolvedContext()).preservingPresentation(readingAttachment(made, journey: journey)).start(next: { [weak self] urls in
            guard !urls.isEmpty else { journey?.fail(.preparation); return }
            self?.showPreviewSender(urls, asMedia, caption, analyticsContext: analyticsContext, journey: journey)
        })
    }
    public var setChatMessageAutoremoveTimeout:(Int32?)->Void = {_ in}
    public var toggleNotifications:(Bool?)->Void = { _ in }
    public var removeAndCloseChat:()->Void = {}
    public var joinChannel:()->Void = {}
    public var returnGroup:()->Void = {}
    public var unblock:()->Void = {}
    public var updatePinned:(EngineMessage.Id, Bool, Bool, Bool)->Void = {_,_,_,_ in}
    public var reportBotInvitationSpam: () -> Void = {}
    public var reportSpamAndClose:()->Void = {}
    public var dismissPeerStatusOptions:()->Void = {}
    public var toggleSidebar:()->Void = {}
    public var mentionPressed:()->Void = {}
    public var calendarBounds: () -> (first: Int32?, last: Int32?) = { (nil, nil) }
    public var jumpToDate:(Date)->Void = {_ in}
    public var onRecordingStart: (_ locked: Bool, _ dictate: Bool, _ via: AnalyticsValues.Via?) -> Void = { _, _, _ in }
    public func startRecording(locked: Bool, dictate: Bool = false, via: AnalyticsValues.Via? = nil) {
        onRecordingStart(locked, dictate, via)
    }
    public var openProxySettings: ()->Void = {}
    public var sendLocation: (PlatformCoordinate, MapVenue?) -> Void = {_, _ in}
    public var clearMentions:()->Void = {}
    public var reactionPressed:()->Void = {}
    public var pollVotePressed:()->Void = {}
    public var showToaster:(String)->Void = { _ in }
    public var showRestrictionToast:(String)->Void = { _ in }
    public var removeToaster:()->Void = {}
    public var clearReactions:()->Void = {}
    public func checkAttachmentPermission(_ kind: ChatAttachmentPicker, in window: PlatformWindow, journey: AnalyticsMediaJourney? = nil) -> Bool {
        if presentation.canAttach(kind) { return true }
        journey?.fail(.permission)
        if let text = presentation.attachRestrictionText(kind) { LoomAppUI.toast(text, for: window) }
        return false
    }

    public var attachFiles:(ChatAttachmentPicker)->Void = { _ in }
    public var attachPicture:()->Void = {}
    public var updateEditingMessageMedia:([String]?, Bool) -> Void = { _, _ in}
    public var editEditingMessagePhoto:(TelegramMediaImage) -> Void = { _ in}
    public var updateSearchRequest: (SearchMessagesResultState)->Void = { _ in }
    public var searchPeerMessages: (EngineRawPeer) -> Void = { _ in }
    public var vote:(EngineMessage.Id, [Data], Bool) -> Void = { _, _, _ in }
    public var closePoll:(EngineMessage.Id) -> Void = { _ in }
    public var addPollOption: (EngineMessage.Id, TelegramMediaPollOption, @escaping (Bool) -> Void) -> Void = { _, _, _ in }
    public var deletePollOption:(EngineMessage.Id, Data) -> Void = { _, _ in }
    public var addContact:()->Void = {}
    public var blockContact: ()->Void = {}
    public var openScheduledMessages: ()->Void = {}
    public var openBank: (String)->Void = { _ in }
    public var getGradientOffsetRect:()->NSRect = {  return .zero }
    public var markAdAction:(Data, Bool)->Void = { _, _ in }
    public var contextHolder:()->Atomic<ChatLocationContextHolder?> = { Atomic(value: nil) }

    public var voiceSendFlight: ChatVoiceSendFlight?
    public var voiceTranscriptionStorage: (any ChatVoiceDictation)?
    public var sendFlight: (any ChatSendFlight)?
    public var walletTransferAnimationStorage: AnyObject?
    
    public var freezeAccountAlert:()->Void = { }
    
    public var openFocusedMedia:(Int32?)->Void = { _ in return }
    
    public var back:()->Void = { }
    
    public var openPinnedMessages: (EngineMessage.Id)->Void = { _ in }
    public var unpinAllMessages: ()->Void = {}
    public weak var pinnedMessagesOpener: ChatInterfaceController?

    public var showsPinnedMessageSource: Bool { mode == .pinned && pinnedMessagesOpener != nil }

    public func showPinnedMessage(_ id: EngineMessage.Id) {
        guard mode == .pinned, let opener = pinnedMessagesOpener else { return }
        opener.navigationController?.back()
        opener.chatInteraction.focusMessageId(nil, .init(messageId: id, string: nil), .CenterEmpty)
    }

    public var scrollToTheFirst: () -> Void = {}
    public var openReplyThread:(EngineMessage.Id, Bool, Bool, ReplyThreadMode)->Void = {  _, _, _, _ in }
    
    public enum TranscriptTap { case button, expand, fold }
    public var transcribeAudio: (EngineRawMessage, TranscriptTap) -> Void = { _, _ in }
    public var joinGroupCall:(CachedChannelData.ActiveCall, String?)->Void = { _, _ in }
    
    public var runEmojiScreenEffect:(String, EngineRawMessage, Bool, Bool)->Void = { _, _, _, _ in }
    public var runPremiumScreenEffect:(EngineRawMessage, Bool, Bool)->Void = { _, _, _ in }
    public var runReactionEffect:(MessageReaction.Reaction, EngineMessage.Id, Bool)->Void = { _, _, _ in }
    
    public var toggleSendAs: (EnginePeer.Id)->Void = { _ in }
    
    public var showDeleterSetup: () -> String? = { nil }
    
    public var showEmojiUseTooltip:()->Void = { }
    public var restartTopic: ()->Void = { }
    public var openSetPeerAvatar: ()->Void = { }
    public var revealMedia:(EngineRawMessage)->Void = { _ in }
    public var toggleTranslate:()->Void = { }
    public var hideTranslation:()->Void = { }
    public var openChatPeerStories: (EngineMessage.Id, EnginePeer.Id, ((Signal<Never, NoError>)->Void)?)->Void = { _, _, _ in }
    public var doNotTranslate:(String)->Void = { _ in }
    public var translateTo:(String)->Void = { _ in }
    public var setTranslateTone:(TranslationTone)->Void = { _ in }
    public var enableTranslatePaywall:()->Void = { }
    public var summarize:(EngineRawMessage)->Void = { _ in }
    public var clearSummarize:(EngineMessage.Id)->Void = { _ in }
    public var openPendingRequests:()->Void = { }
    public var dismissPendingRequests:([EnginePeer.Id])->Void = { _ in }
    public var setupChatThemes:()->Void = { }
    public var closeChatThemes:()->Void = { }
    public var appendAttributedText:(Updated_ChatTextInputState)->Void = { _ in }
    public var setLocationTag:(EngineHistoryViewInputTag?)->Void = { _ in }
    public var revealFactCheck:(EngineMessage.Id)->Void = { _ in }
    public var togglePollSolution:(EngineMessage.Id)->Void = { _ in }

    public var hashtag:(String)->Void = { _ in }
    
    public var sendMessageMenu:(Bool)->Signal<ChatSendMenuFacts?, NoError> = { _ in .single(nil) }
    
    public var removeAd:(Data)->Void = { _ in }
    
    public var canAnimateUpdates:()->Bool = { true }
    
    public var boostToUnrestrict:(BoostChannelSource)->Void = { _ in }
    public var messageProgress: (EngineMessage.Id) -> LoomSpinnerBinding? = { _ in nil }
    
    public var toggleUnderMouseMessage:()->Void = { }
    
    public var showStory: (EngineMessage.Id, EngineStoryId, AnalyticsContext?) -> Void = { _, _, _ in }
    public func openStory(_ messageId: EngineMessage.Id, _ storyId: EngineStoryId) { showStory(messageId, storyId, nil) }
    public func openStoryObserved(_ messageId: EngineMessage.Id, _ storyId: EngineStoryId, analyticsContext: AnalyticsContext) {
        let inherited = Analytics.shared.captureContext(engine: interactionContext.engine, peerId: messageId.peerId, inherited: analyticsContext).restricting(peerId: storyId.peerId)
        let current = captureAnalyticsContext(inherited: inherited)
        let origin = inherited.isExcluded ? inherited : current
        origin.withChatPresentation { showStory(messageId, storyId, origin) }
    }
    
    public var sendMessageShortcut:(ShortcutMessageList.Item)->Void = { _ in }
    
    public var replyToAnother:(EngineMessageReplySubject, Bool)->Void = { _, _ in }
    
    public var interactionEnqueueCodeSyntax: (CodeSyntaxKey, SyntaxterTheme) -> Void = { _, _ in }
    
    public var openPhoneNumberContextMenu: (String)->Void = { _ in }
    public var openTonAddressContextMenu: (String)->Void = { _ in }
    
    public var toggleQuote: (QuoteMessageIndex)->Void = { _ in }
    public var spoilerRevealed: (EngineMessage.Id)->Void = { _ in }

    public func revealSpoiler(_ messageId: EngineMessage.Id) {
        update { $0.updatedInterfaceState { $0.withRevealedSpoiler(messageId) } }
        spoilerRevealed(messageId)
    }
    public var toggleDetails: (DetailsMessageIndex)->Void = { _ in }

    public var markAdAsSeen:(Data)->Void = { _ in }
    
    public var openMonoforum:(EnginePeer.Id)->Void = { peerId in }
    public var toggleMonoforumState:()->Void = { }
    public var monoforumMenuItems: (EngineChatList.Item?) -> [ContextMenuItem] = { _ in [] }

    public var sendGift: ((() -> ModalMorphRegion?)?) -> Void = { _ in }
    public var diceRoll:()->Void = { }
    public var sendDiceWithStake:(Int64)->Void = { _ in }

    public var updateChatLocationThread:(Int64?)->Void = { _ in }
    
    public var appendTask:(EngineRawMessage)->Void = { _ in }
    
    public func chatLocationInput(_ message: EngineRawMessage) -> EngineChatLocationInput {
        if mode.isThreadMode, chatLocation.threadMsgId == message.id {
            return context.chatLocationInput(for: .peer(message.id.peerId), contextHolder: contextHolder())
        } else {
            return context.chatLocationInput(for: self.chatLocation, contextHolder: contextHolder())
        }
    }
    
    public func suggestPost() {
        update { $0.updatedInterfaceState { $0.withUpdatedSuggestPost(.init(amount: nil, date: nil, mode: .new)) } }
        if let data = presentation.interfaceState.suggestPost { editPostSuggestion(data) }
    }

    public static func suggestionMode(_ mode: ChatInterfaceState.ChannelSuggestPost.Mode) -> String {
        switch mode {
        case .new: return "new"
        case .edit: return "edit"
        case .suggest: return "suggest"
        }
    }
    public func editPostSuggestion(_ data: ChatInterfaceState.ChannelSuggestPost) {
        LoomScreens.open("chat.edit_post_suggestion", context: interactionContext, state: [
            "peerId": .string(String(peerId.toInt64())), "mode": .string(Self.suggestionMode(data.mode)),
            "date": data.date.map { .int(Int($0)) } ?? .null,
            "opening": data.amount.map { .record(["currency": .string($0.currency.stringValue), "amount": .int(Int($0.amount.value)), "nanos": .int(Int($0.amount.nanos))]) } ?? .null,
        ], presentation: .modal, onResult: { [weak self] result in
            guard case let .record(fields) = result, let amount = fields["amount"]?.asInt,
                  let nanos = fields["nanos"]?.asInt.flatMap(Int32.init(exactly:)), let currency = fields["currency"]?.asString else { return }
            let post = ChatInterfaceState.ChannelSuggestPost(
                amount: .init(amount: .init(value: Int64(amount), nanos: nanos), currency: .init(currency)),
                date: fields["date"]?.asInt.flatMap(Int32.init(exactly:)), mode: data.mode
            )
            self?.update { $0.updatedInterfaceState { $0.withUpdatedSuggestPost(post) } }
        })
    }
    
    public var unarchive: ()->Void = { }
    
    public var closeAfterPeek:(Int32)->Void = { _ in }
    
    public let loadingMessage: Promise<Bool> = Promise()

    private static let globalRichTextDrafts = ChatRichTextDraftStore<InstantPage, AnalyticsContext>()
    private var richTextDraftKey: ChatRichTextDraftKey { richTextDraftKey(threadId: chatLocation.threadId) }
    private func richTextDraftKey(threadId: Int64?) -> ChatRichTextDraftKey {
        let isWelcome = if case .welcomeMessages = mode.customChatContents?.kind { true } else { false }
        return ChatRichTextDraftKey(accountId: context.account.id.int64, peerId: peerId.toInt64(), threadId: threadId, isWelcome: isWelcome, isCustomEditor: mode.customChatContents != nil || mode.customChatLink != nil, isWithoutHistory: self.hiddenChatsFloor != nil, assistantConversation: (mode.customChatContents as? ChatCustomComposer)?.conversationId)
    }
    private let richTextDraftPromise = ValuePromise<InstantPage?>(nil, ignoreRepeated: false)
    private var persistentRichTextDraftId: EngineDataBuffer? { persistentRichTextDraftId(threadId: chatLocation.threadId) }
    private func persistentRichTextDraftId(threadId: Int64?) -> EngineDataBuffer? {
        guard mode.customChatContents == nil, mode.customChatLink == nil else { return nil }
        let id = EngineDataBuffer(length: 16)
        id.setInt64(0, value: peerId.toInt64())
        id.setInt64(8, value: threadId ?? 0)
        return id
    }
    public var richTextDraft: InstantPage? { ChatInteraction.globalRichTextDrafts.value(for: richTextDraftKey) }
    public var richTextDraftSignal: Signal<InstantPage?, NoError> { richTextDraftPromise.get() }
    public var flushRichTextDraft: (() -> Void)?
    public var storePendingRichTextDraft: (() -> Void)?
    public var storePendingRichTextEditorDraft: (() -> Void)?
    private var unshownPersistentRichTextDraftKey: ChatRichTextDraftKey?
    private func restrictRichTextDraftAnalyticsContext(_ context: AnalyticsContext) -> AnalyticsContext {
        guard let draft = ChatInteraction.globalRichTextDrafts.entry(for: richTextDraftKey) else { return context }
        guard let origin = draft.origin, !origin.isExcluded, origin.scope?.isValid == true else { return Analytics.shared.unresolvedContext() }
        guard !context.isExcluded, let scope = context.scope else { return context }
        guard scope.isValid else { return Analytics.shared.unresolvedContext() }
        return Analytics.shared.captureContext(engine: interactionContext.engine, peerId: peerId, inherited: origin)
    }
    public func setRichTextDraft(_ page: InstantPage?, analyticsContext: AnalyticsContext? = nil, persist: Bool = true) {
        let origin = page == nil ? nil : captureAnalyticsContext(inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
        if ChatInteraction.globalRichTextDrafts.set(page, for: richTextDraftKey, origin: origin) { invalidateDeferredSendActions() }
        revokePrivateComposerAnalytics()
        richTextDraftPromise.set(page)
        if persist, page != nil || unshownPersistentRichTextDraftKey != richTextDraftKey {
            unshownPersistentRichTextDraftKey = nil
            storePersistentRichTextDraft(page, threadId: chatLocation.threadId)
        }
    }
    public func storeRichTextDraftSnapshot(_ page: InstantPage, threadId: Int64?) {
        let key = richTextDraftKey(threadId: threadId)
        guard let existing = ChatInteraction.globalRichTextDrafts.entry(for: key), ChatInteraction.globalRichTextDrafts.set(page, for: key, origin: existing.origin) else { return }
        invalidateDeferredSendActions()
        storePersistentRichTextDraft(page, threadId: threadId)
    }
    public func persistRichTextDraft(_ page: InstantPage?) {
        guard unshownPersistentRichTextDraftKey != richTextDraftKey else { return }
        storePersistentRichTextDraft(page, threadId: chatLocation.threadId)
    }
    public func reloadRichTextDraft() { richTextDraftPromise.set(richTextDraft) }
    public func loadPersistentRichTextDraft() {
        if let composer = mode.customChatContents as? ChatCustomComposer {
            guard richTextDraft == nil, context.appConfiguration.isRichTextEditorEnabled, let data = composer.composerDocument,
                  let page = ChatRichTextDraftEntry.assistantPage(from: data) else { return }
            setRichTextDraft(page, persist: false)
            return
        }
        guard hiddenChatsFloor == nil, richTextDraft == nil, let id = persistentRichTextDraftId else { return }
        let key = richTextDraftKey
        _ = (context.engine.data.get(TelegramEngine.EngineData.Item.ItemCache.Item(collectionId: ApplicationSpecificItemCacheCollectionId.richTextComposerDraft, id: id))
        |> deliverOnMainQueue).start(next: { [weak self] entry in
            guard let self, self.richTextDraftKey == key, let page = entry?.get(ChatRichTextDraftEntry.self)?.page else { return }
            guard self.context.appConfiguration.isRichTextEditorEnabled, self.presentation.effectiveInput.inputText.isEmpty else {
                self.unshownPersistentRichTextDraftKey = key
                return
            }
            guard ChatInteraction.globalRichTextDrafts.value(for: key) == nil else { return }
            self.unshownPersistentRichTextDraftKey = nil
            if ChatInteraction.globalRichTextDrafts.set(page, for: key) { self.invalidateDeferredSendActions() }
            self.richTextDraftPromise.set(page)
        })
    }
    public func storeAssistantDocument(_ page: InstantPage?, in composer: ChatCustomComposer) -> Bool {
        guard let page else { return composer.storeComposerDocument(nil, media: []) }
        guard let data = ChatRichTextDraftEntry.assistantDocument(page) else { return false }
        if composer.composerDocument == data { return true }
        return composer.storeComposerDocument(data, media: page.blocks.flatMap(page.attachedMedia))
    }

    private func storePersistentRichTextDraft(_ page: InstantPage?, threadId: Int64?) {
        if let composer = mode.customChatContents as? ChatCustomComposer {
            _ = storeAssistantDocument(page, in: composer)
            return
        }
        guard hiddenChatsFloor == nil, let id = persistentRichTextDraftId(threadId: threadId) else { return }
        if let page {
            _ = context.engine.itemCache.put(collectionId: ApplicationSpecificItemCacheCollectionId.richTextComposerDraft, id: id, item: ChatRichTextDraftEntry(page: page)).start()
        } else {
            _ = context.engine.itemCache.remove(collectionId: ApplicationSpecificItemCacheCollectionId.richTextComposerDraft, id: id).start()
        }
    }

    public func excludeRichTextDraftAnalytics() {
        guard let draft = ChatInteraction.globalRichTextDrafts.entry(for: richTextDraftKey) else { return }
        draft.origin?.scope?.exclude()
        if ChatInteraction.globalRichTextDrafts.set(draft.value, for: richTextDraftKey, origin: Analytics.shared.unresolvedContext()) { invalidateDeferredSendActions() }
        revokePrivateComposerAnalytics()
    }
    
    public var hasSetDestructiveTimer: Bool { presentation.hasSetDestructiveTimer }
    
    public var peerIsAccountPeer: Bool {
        return self.presentation.currentSendAsPeerId == nil || self.presentation.currentSendAsPeerId == self.context.peerId
    }
    
    public static let maxInput:Int32 = 50000
    public var messageLengthLimit: Int32 { Int32(context.limit(.messageLength)) }
    public var maxInputCharacters: Int32 {
        let presentation = self.presentation
        guard presentation.state != .normal, let editState = presentation.interfaceState.editState else { return ChatInteraction.maxInput }
        guard editState.hasCaptionedMedia else { return messageLengthLimit }
        return Int32(context.limit(.captionLength))
    }

    public func applyProxy(_ server:ProxyServerSettings) -> Void {
        showProxy(server, context: context)
    }
    
    public func call(isVideo: Bool = false) {
        
        guard !context.isFrozen else {
            context.freezeAlert()
            return
        }
        
        if let peer = presentation.peer {
            let peerId = (peer as? TelegramSecretChat)?.regularPeerId ?? peer.id
            requestSessionId.set(ChatNavigationHooks.startPhoneCall(context, peerId, isVideo))
        }
    }
    
    public func startBot(_ payload:String? = nil) {
        guard !isStartingBot, presentation.peer?.restrictionText(presentation.contentSettings) == nil else { return }
        isStartingBot = true

        let engine = context.engine
        let botPeerId = self.peerId
        let contentSettings = context.contentSettings
        let start = engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: botPeerId))
        |> mapToSignal { peer -> Signal<Void, NoError> in
            guard peer?._asPeer().restrictionText(contentSettings) == nil else {
                return .complete()
            }
            return engine.messages.requestStartBot(botPeerId: botPeerId, payload: payload)
        }
        let allowed: Signal<Bool, NoError> = presentation.isBlocked == true ? context.setBlocked(peerId, false) : .single(true)
        let request = allowed |> mapToSignal { allowed in allowed ? start |> map { _ in true } |> then(.single(true)) : .single(false) }
        startBotDisposable.set((request |> take(1) |> deliverOnMainQueue).start(next: { [weak self] started in
            self?.isStartingBot = false
            if started { self?.update({$0.updatedInitialAction(nil)}) }
        }))
    }
    
    public func clearInput() {
        self.update({$0.withUpdatedEffectiveInputState(ChatTextInputState())})
    }
    public func clearContextQuery() {
        guard case let .contextRequest(addressName, _) = presentation.inputContext else { return }
        update { $0.withUpdatedEffectiveInputState(ChatTextInputState(inputText: "@" + addressName + " ")) }
    }
    
    public func canSendScheduledMessage(_ message: EngineRawMessage, allowPaid: Bool = false) -> Bool {
        guard mode == .scheduled, !context.isFrozen, let peer = presentation.peer else { return false }
        return message.id.peerId == peer.id && message.id.namespace == Namespaces.Message.ScheduledCloud
            && message.flags.intersection([.Failed, .Unsent, .Sending]).isEmpty
            && !message.media.contains(where: { $0 is TelegramMediaAction })
            && (allowPaid || !message.attributes.contains(where: { ($0 as? SuggestedPostMessageAttribute)?.amount != nil }))
            && peer.canSendMessage(media: message.media.first, threadData: presentation.threadInfo, cachedData: presentation.cachedData)
    }

    public func selectionMessages(_ ids: Set<EngineMessage.Id>, allowPaid: Bool = false) -> Signal<([EngineRawMessage], Bool), NoError> {
        let messages = getMessages(Array(ids), false)
        guard mode == .scheduled, !ids.isEmpty else { return messages |> map { ($0, false) } }
        return combineLatest(messages, context.account.pendingUpdateMessageManager.updatingMessageMedia) |> deliverOnMainQueue
        |> map { [weak self] messages, editing in
            let complete = messages.count == ids.count && Set(messages.map(\.id)) == ids
            return (messages, complete && ids.isDisjoint(with: editing.keys) && messages.allSatisfy { self?.canSendScheduledMessage($0, allowPaid: allowPaid) == true })
        }
    }

    public func sendScheduledNow(targets: Set<EngineMessage.Id>? = nil, single: Bool = false, confirmed: Bool = false) {
        let selection = presentation.selectionState?.selectedIds
        guard mode == .scheduled, presentation.reportMode == nil, targets == nil || selection == nil,
              let ids = targets ?? selection, !ids.isEmpty, !single || targets?.count == 1 else { return }
        _ = (selectionMessages(ids, allowPaid: single) |> take(1)).start(next: { [weak self] messages, allowed in
            guard let self, self.presentation.selectionState?.selectedIds == selection, self.presentation.reportMode == nil else { return }
            guard allowed, targets != nil || self.presentation.canSendSelectionNow else { return self.showRestrictionToast(L.unscoped.unknownError) }
            let state = self.presentation, data = state.cachedData as? CachedChannelData
            let result = sendPresentationSpec("scheduledSend", [
                "restricted": .bool((state.peer as? TelegramChannel)?.isRestrictedBySlowmode == true), "boosted": .bool(canBypassChatRestrictions(data)),
                "confirm": .bool(!single && !confirmed), "processing": .bool(single && !confirmed && messages.first?.pendingProcessingAttribute != nil),
                "pending": .bool(state.header.hasPendingSend), "until": .int(Int(data?.slowModeValidUntilTimestamp ?? 0)), "now": .int(Int(self.context.timestamp)),
                "groups": .list(messages.map { $0.groupingKey.map { .string(String($0)) } ?? .null })
            ])
            if let question = result?["ask"]?.asString {
                return LoomAppUI.ask(question, title: result?["title"]?.asString, ok: result?["ok"]?.asString, for: self.context.window) { [weak self] answer in
                    guard answer.ok, let self, self.presentation.selectionState?.selectedIds == selection else { return }
                    self.sendScheduledNow(targets: targets, single: single, confirmed: true)
                }
            }
            guard result?["send"] == .bool(true) else { return self.showRestrictionToast(result?["text"]?.asString ?? L.unscoped.unknownError) }
            if selection != nil { self.update { $0.withoutSelectionState() } }
            self.context.sayIfRefused(self.context.engine.messages.sendScheduledMessagesNow(messageIds: messages.sorted { $0.index < $1.index }.map(\.id)))
        })
    }

    public func forwardSelectedMessages() {
        guard let ids = presentation.selectionState?.selectedIds, !ids.isEmpty else { return }
        var origin = captureAnalyticsContext()
        for id in ids { origin = origin.restricting(peerId: id.peerId) }
        forwardSelection.load(ids: ids, analyticsContext: origin, trackForwarding: presentation.reportMode == nil,
                              request: { context.engine.chatMessages(Array(ids)) }) { [weak self] messages, journey in
            guard let self, self.presentation.selectionState?.selectedIds == ids else { journey?.discard(); return }
            self.forwardMessagesObserved(messages, analyticsContext: origin, entry: .messageSelection, journey: journey)
        }
    }
    
    public func deleteSelectedMessages(morphRegion: (() -> ModalMorphRegion?)? = nil) {
        guard let ids = presentation.selectionState?.selectedIds else { return }
        deleteMessages(Array(ids), morphRegion)
    }
    
    public func updateInput(with text:String) {
        if presentation.state == .normal { update { $0.withUpdatedEffectiveInputState(ChatTextInputState(inputText: text)) } }
    }

    @discardableResult public func appendTextObserved(_ text: Updated_ChatTextInputState, selectedRange: Range<Int>? = nil, analyticsContext: AnalyticsContext) -> Range<Int> {
        let origin = captureAnalyticsContext(inherited: analyticsContext)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        let input = origin.isExcluded || origin.scope?.isValid != true ? text.excludingAnalytics : text
        return appendText(input, selectedRange: selectedRange)
    }

    @discardableResult public func appendText(_ text: Updated_ChatTextInputState, selectedRange:Range<Int>? = nil) -> Range<Int> {
        let presentation = self.presentation
        let input = presentation.effectiveInput.textInputState()
        let selection = selectedRange ?? input.selectionRange
        let length = input.length
        let selectedRange = min(selection.lowerBound, length) ..< min(selection.upperBound, length)
        let chatState = presentation.state
        guard chatState == .normal || chatState == .editing else {
            return selectedRange.lowerBound ..< selectedRange.lowerBound
        }

        let updated = input.inserting(text, replacing: selectedRange)
        let inserted = selectedRange.lowerBound ..< selectedRange.lowerBound + text.length
        let state = ChatTextInputState(inputText: updated.string, selectionRange: inserted.upperBound ..< inserted.upperBound, attributes: updated.attributes)
        self.update({$0.withUpdatedEffectiveInputState(state)})
        return inserted
    }

    public func appendText(_ text:String, selectedRange:Range<Int>? = nil) -> Range<Int> {
        return self.appendText(Updated_ChatTextInputState(string: text), selectedRange: selectedRange)
    }

    public func cancelEditing(_ force: Bool = false, userInitiated: Bool = false) {
        let analyticsContext = captureAnalyticsContext()
        let analyticsPresentation = analyticsContext.beginPresentation()
        defer { analyticsPresentation.end() }
        guard let editState = presentation.interfaceState.editState else { return }
        if !force, editState.loadingState != .none {
            if userInitiated { mediaEditJourney?.cancelSubmission() }
            mediaEditSubmissionId = nil
            editDisposable.set(nil)
            update { $0.updatedInterfaceState { $0.updatedEditState { $0?.withUpdatedLoadingState(.none) } } }
            return
        }
        let sessionId = mediaEditSessionId
        let discard = { [weak self] in
            guard let self, self.mediaEditSessionId == sessionId else { return }
            if !force, userInitiated { self.mediaEditJourney?.cancel() }
            self.update { $0.withoutEditMessage().updatedUrlPreview(nil) }
        }
        guard !force, editState.editMedia != .keep || (!editState.inputState.inputText.isEmpty && editState.hasUnsavedChanges) else { return discard() }
        let spec = ChatPresentationDocument.actions.record("editCancel")
        LoomAppUI.ask(spec?["text"]?.asString ?? "", ok: spec?["ok"]?.asString, cancel: spec?["cancel"]?.asString, for: context.window) { answer in
            guard answer.ok else { return }
            analyticsContext.withChatPresentation(discard)
        }
    }

    public func leaveEditOfGoneMessage() -> Bool {
        guard let edit = presentation.interfaceState.editState else { return false }
        cancelEditing(true)
        editLeftAt = ProcessInfo.processInfo.systemUptime
        guard edit.hasNewText else { return false }
        let state = presentation.interfaceState
        if storesDraft, drafts.canTake(over: SavedDraft(state), isCleared: false) { takeDraft(of: peerId, threadId: chatLocation.threadId, unless: state.inputState.inputText) }
        takeDraft(edit.inputState)
        return true
    }

    public func holdsSending() -> Bool {
        let now = ProcessInfo.processInfo.systemUptime, holds = now - editLeftAt < 1
        if holds { editLeftAt = now }
        return holds || filePicks.isPending || attachmentReads.with { $0 > 0 }
    }

    public func invokeInitialAction(includeAuto: Bool = false, animated: Bool = true, action: ChatInitialAction? = nil) {
        guard let action = action ?? presentation.initialAction else { return }

        func clearInitialAction(animated: Bool = true) {
            update(animated: animated) { $0.withoutInitialAction() }
        }

        switch action {
        case let .start(parameter, behavior):
            guard !includeAuto || ChatBotForumControls.startsBotAutomatically(behavior: behavior, historyCount: presentation.historyCount) else {
                return
            }
            startBot(parameter)
            clearInitialAction()
        case let .inputText(text, behavior):
            guard !includeAuto || behavior == .automatic else { return }
            update { $0.updatedInterfaceState { $0.withUpdatedDraft(text) } }
            clearInitialAction()
        case let .files(list, behavior):
            guard !includeAuto || behavior == .automatic else { return }
            showPreviewSender(list.map { URL(fileURLWithPath: $0) }, true, nil)
            clearInitialAction()
        case let .forward(messageIds, options, comment, _):
            update(animated: animated) {
                $0.updatedInterfaceState { $0.withUpdatedForwardMessageIds(messageIds, options: options).withUpdatedDraft(comment) }.withoutInitialAction()
            }
        case let .reply(subject, _):
            update(animated: animated) {
                $0.updatedInterfaceState { $0.withUpdatedReplyMessageId(subject) }.withoutInitialAction()
            }
        case let .openMedia(timemark):
            openFocusedMedia(timemark)
            clearInitialAction()
        case let .selectToReport(reason):
            update(animated: animated) {
                $0.withSelectionState().withoutInitialAction().withUpdatedRepotMode(reason)
            }
        case let .attachBot(botname, payload, _):
            let analyticsContext = captureAnalyticsContext()
            let context = self.context
            let peerId = self.peerId
            let analyticsPresentation = analyticsContext.beginPresentation()
            defer { analyticsPresentation.end() }
            let replyId = presentation.interfaceState.replyMessageId?.messageId
            let threadId = presentation.chatLocation.threadId
            clearInitialAction()
            chatOpenAttachBot(context: context, peerId: peerId, threadId: threadId, replyId: replyId, botname: botname, payload: payload, analyticsContext: analyticsContext)
        case let .openWebview(botPeer, botApp, result):
            let analyticsContext = captureAnalyticsContext().restricting(peerId: botPeer.id)
            let context = self.context
            let peerId = self.peerId
            let analyticsPresentation = analyticsContext.beginPresentation()
            defer { analyticsPresentation.end() }
            clearInitialAction(animated: animated)
            ChatNavigationHooks.openBrowserTabObserved(context, .straight(bot: .init(botPeer.peer), peerId: peerId, title: botApp.title, result: result), analyticsContext: analyticsContext)
        case .makeWebview, .openTopic, .direct, .album:
            clearInitialAction(animated: animated)
        case let .joinVoiceChat(joinHash):
            update(animated: animated, {
                $0.updatingHeader { $0.groupCall?.joinHash = joinHash }.withoutInitialAction()
            })

            let peerId = self.peerId
            let context = self.context
            let isChannel = self.peer?.isChannel == true

            let join:(ChatInteraction?, GroupCallPanelData)->Void = { interaction, data in
                if let call = data.info {
                    interaction?.joinGroupCall(CachedChannelData.ActiveCall(id: call.id, accessHash: call.accessHash, title: call.title,
                        scheduleTimestamp: call.scheduleTimestamp, subscribedToScheduled: call.subscribedToScheduled, isStream: call.isStream), joinHash)
                }
            }
            let joinCall:(GroupCallPanelData)->Void = { [weak self] data in
                if data.joinedPeerId != peerId, let peer = self?.peer {
                    LoomScreens.present("calls.joinvoicechat", context: context, state: ["callTitle": data.info?.title.map { .string($0) } ?? .null,
                        "peerId": .string(String(peer.id.toInt64())), "participants": .int(data.participantCount)], window: context.window, onResult: { [weak self] _ in join(self, data) })
                } else {
                    join(self, data)
                }
            }
            let call: Signal<GroupCallPanelData?, GetCurrentGroupCallError> = context.engine.calls.updatedCurrentPeerGroupCall(peerId: peerId) |> mapToSignalPromotingError { call -> Signal<GroupCallSummary?, GetCurrentGroupCallError> in
                if let call = call {
                    return context.engine.calls.getCurrentGroupCall(reference: .id(id: call.id, accessHash: call.accessHash), peerId: peerId)
                } else {
                    return .single(nil)
                }
            } |> mapToSignal { data in
                if let data = data {
                    return AppActions.perform(.chatInterfaceMakeGroupCallPanelData, context, (peerId, isChannel, data)) ?? .single(nil)
                } else {
                    return .single(nil)
                }
            }
            _ = pendingToast(call, for: context.window).start(next: {  data in
                if let data = data {
                    joinCall(data)
                } else {
                    LoomAppUI.info(ChatPresentationDocument.actions.text("voiceChatUnavailable"), for: context.window)
                }
            })
        case .ad, .source, .closeAfter, .pollOption:
            break
        }
    }

    public func openWebviewFromMenu(buttonText: String, url: String) {
        if let bot = peer {
            ChatNavigationHooks.openBrowserTab(context, .webapp(bot: .init(bot), peerId: peerId, buttonText: buttonText, url: url, payload: nil, threadId: nil, replyTo: nil, fromMenu: true), nil)
        }
    }
    
    public func loadAndOpenInlineWebview(botId: EnginePeer.Id, url: String) {
        _ = (context.engine.loadedChatPeer(botId) |> deliverOnMainQueue).start(next: { [weak self] peer in
            self?.openWebview(bot: peer, buttonText: "", url: url, simple: true, inline: true)
        })
        
    }
    
    public func openEditReplies() { LoomScreens.open("business.quickreplies", context: context, presentation: .push) }
    
    func openWebview(bot:EngineRawPeer, buttonText: String, url: String, simple: Bool, inline: Bool) {
        let tab: ChatBrowserTab
        if simple {
            tab = .simple(bot: .init(bot), url: url, buttonText: buttonText, source: inline ? .inline(startParam: nil) : .generic)
        } else {
            tab = .webapp(bot: .init(bot), peerId: peerId, buttonText: buttonText, url: url, payload: nil, threadId: presentation.chatLocation.threadId,
                          replyTo: presentation.interfaceState.replyMessageId?.messageId, fromMenu: false)
        }
        ChatNavigationHooks.openBrowserTab(context, tab, nil)
    }
    
    func allowMessageButtonAction(_ message: EngineRawMessage) -> Bool {
        let isSuspicious = presentation.peerStatus?.peerStatusSettings?.flags.isDisjoint(with: .suspiciousPeer) == false
        return !message.flags.contains(.Incoming) || presentation.peer?.isUser != true || !isSuspicious
    }

    public func processBotKeyboard(with keyboardMessage:EngineRawMessage) ->ReplyMarkupInteractions {
        return messageButtonInteractions(with: keyboardMessage, flags: keyboardMessage.replyMarkup?.flags)
    }

    public func processRichTextButton(_ button: ReplyMarkupButton, in message: EngineRawMessage) {
        guard !isLogInteraction else { return }
        messageButtonInteractions(with: message, flags: [.inline]).proccess(button, { _ in })
    }

    private func messageButtonInteractions(with keyboardMessage: EngineRawMessage, flags: ReplyMarkupMessageFlags?) -> ReplyMarkupInteractions {
        if let flags, !isLogInteraction {
            let context = self.context
            let threadId = self.chatLocation.threadId
            let callbackTargetMessageId = keyboardMessage.callbackTargetMessageId
            return ReplyMarkupInteractions(proccess: { [weak self] (button, progress) in
                guard let strongSelf = self, !flags.contains(.inline) || strongSelf.allowMessageButtonAction(keyboardMessage) else { return }
                let closeOneTimeKeyboard = { [weak strongSelf] in
                    guard flags.contains(.once) else { return }
                    strongSelf?.update({$0.updatedInterfaceState({$0.withUpdatedMessageActionsState({$0.withUpdatedClosedButtonKeyboardMessageId(keyboardMessage.id)})})})
                }
                let send = { [weak strongSelf] (text: String, media: AnyMediaReference?) in
                    guard let strongSelf else { return }
                    let replyId = strongSelf.presentation.interfaceState.messageActionsState.processedSetupReplyMessageId
                    let attributes: [EngineMessage.Attribute] = strongSelf.presentation.sendPaidMessageStars.map { [PaidStarsMessageAttribute(stars: $0, postponeSending: false)] } ?? []
                    _ = (Sender.enqueue(messages: [EnqueueMessage.message(text: text, attributes: attributes, inlineStickers: [:], mediaReference: media, threadId: threadId, replyToMessageId: replyId.flatMap { .init(messageId: $0, quote: nil, innerSubject: nil) }, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])], context: strongSelf.context, peerId: strongSelf.peerId) |> deliverOnMainQueue).start(next: { [weak strongSelf] _ in
                        strongSelf?.scrollToLatest(true)
                    })
                }
                switch button.action {
                case let .url(url):
                    strongSelf.open(url, confirm: true)
                case .text:
                    let count = chatPaidMessageTextCount(ChatTextInputState(inputText: button.title))
                    confirmChatPaidMessages(strongSelf, count: count, analyticsContext: strongSelf.captureAnalyticsContext(), invoke: { send(button.title, nil) })
                case .requestPhone:
                    FastSettings.requstPermission(with: .contact, in: strongSelf.context, success: { [weak strongSelf] in
                        strongSelf?.shareSelfContact(nil)
                        closeOneTimeKeyboard()
                    })
                    return
                case .requestMap:
                    guard strongSelf.checkAttachmentPermission(.location, in: context.window) else { return }
                    strongSelf.showLocationPicker(select: { map in
                        send("", .standalone(media: map))
                        closeOneTimeKeyboard()
                    })
                    return
                case .openWebApp:
                    strongSelf.requestMessageActionCallback(callbackTargetMessageId, true, nil)
                case let .callback(requiresPassword, data):
                    strongSelf.requestMessageActionCallback(callbackTargetMessageId, false, (requiresPassword: requiresPassword, data: data))
                case let .switchInline(samePeer: same, query: query, peerTypes):
                    let text = "@\(keyboardMessage.inlinePeer?.username ?? keyboardMessage.author?.username ?? "") \(query)"
                    if same {
                        strongSelf.updateInput(with: text)
                    } else {
                        LoomScreens.present("share.modal", context: context, native: ["request": ShareRequest.chat(peerTypes) { [context] in
                            context.pushChat($0, action: .inputText(text: .init(inputText: text), behavior: .automatic))
                        }], window: context.window)
                    }
                case .payment:
                    if let invoice = keyboardMessage.anyMedia as? TelegramMediaInvoice {
                        let origin = strongSelf.captureAnalyticsContext(sourcePeerId: keyboardMessage.id.peerId)
                        openChatMessagePayment(context: context, messageId: keyboardMessage.id, invoice: invoice, analyticsContext: origin)
                    }
                case let .urlAuth(url, buttonId):
                    let context = strongSelf.context
                    _ = strongSelf.messageWait(context.engine.messages.requestMessageActionUrlAuth(subject: .message(id: callbackTargetMessageId, buttonId: buttonId)), on: keyboardMessage.id)?.start(next: { result in
                        switch result {
                        case let .accepted(url):
                            if let url { strongSelf.open(url) }
                        case .default:
                            strongSelf.open(url, confirm: true)
                        case let .request(domain, bot, clientData, flags, matchCodes, userIdHint):
                            context.confirmLogin(.init(domain: domain, bot: EnginePeer(bot), clientData: clientData, flags: flags, subject: .message(id: callbackTargetMessageId, buttonId: buttonId), matchCodes: matchCodes, userIdHint: userIdHint))
                        }
                    })
                case let .setupPoll(isQuiz):
                    strongSelf.showPoll(.setup(isQuiz: isQuiz))
                case let .openUserProfile(peerId: peerId):
                    strongSelf.openInfo(peerId, false, nil, nil)
                case let .openWebView(hashUrl, simple):
                    guard let bot = keyboardMessage.inlinePeer ?? keyboardMessage.author else { break }
                    strongSelf.openWebview(bot: bot, buttonText: button.title, url: hashUrl, simple: simple, inline: false)
                case let .requestPeer(peerType, buttonId, maxQuantity):
                    LoomPeerPicker.selectSpecificPeer(context: context, peerType: peerType, messageId: keyboardMessage.id, buttonId: buttonId, maxQuantity: maxQuantity)
                case let .copyText(payload):
                    Platform.current.pasteboard.copy(payload)
                    LoomAppUI.toast(ChatPresentationDocument.actions.text("linkCopied"), for: context.window)
                default:
                    break
                }
                closeOneTimeKeyboard()
            })
        } else if let attribute = keyboardMessage.suggestPostAttribute, !isLogInteraction {
            let schedulingAnalyticsContext = captureAnalyticsContext().restricting(peerId: keyboardMessage.id.peerId)
            let context = self.context, peer = presentation.peer, amount = attribute.amount
            return ReplyMarkupInteractions(proccess: { [weak self] button, progress in
                guard case let .url(url) = button.action else { return }
                switch url {
                case SuggestedPostMessageAttribute.commandApprove:
                    func approve(timestamp: Int32? = nil) {
                        _ = context.engine.messages.monoforumPerformSuggestedPostAction(id: keyboardMessage.id, action: .approve(timestamp: timestamp)).start()
                    }
                    if let peer, !peer.groupAccess.canPostMessages { return approve() }
                    let comission = context.appConfiguration.getGeneralValue("ton_suggested_post_commission_permille", orElse: 850)
                    var facts: [String: Value] = [
                        "percent": .string("\(comission.decemial.string)%"),
                        "author": .string(keyboardMessage.author?.displayTitle ?? ""),
                    ]
                    if let amount {
                        switch amount.currency {
                        case .ton:
                            facts["currency"] = .string("ton")
                            facts["ton"] = .string(suggestedPostTonShare(amount.amount.value, share: comission.decemial / 100.0))
                        case .stars:
                            facts["currency"] = .string("stars")
                            facts["stars"] = .int(Int(amount.amount.totalValue))
                        }
                    }
                    let spec = ChatPresentationDocument.actions.record("suggestPublish", facts)

                    if attribute.timestamp == nil {
                        showDateSelector(
                            context: context,
                            mode: .publishDate(title: spec?["acceptTitle"]?.asString ?? "", doneTitleKey: "Chat.SuggestPost.Publish.DateConfirm", info: spec?["info"]?.asString ?? "", action: spec?["now"]?.asString ?? "", callback: {
                                schedulingAnalyticsContext.withChatPresentation { approve() }
                            }),
                            analyticsContext: schedulingAnalyticsContext,
                            selectedAt: { date, _ in approve(timestamp: Int32(date.timeIntervalSince1970)) }
                        )
                    } else {
                        LoomAppUI.ask(spec?["confirmText"]?.asString ?? "", title: spec?["confirmTitle"]?.asString, ok: spec?["confirmOk"]?.asString, for: context.window) { answer in if answer.ok { approve() } }
                    }

                case SuggestedPostMessageAttribute.commandDecline:
                    LoomScreens.open("chat.declinesuggestpost", context: context, presentation: .modal, onResult: { result in
                        let comment = result.asString ?? ""
                        _ = context.engine.messages.monoforumPerformSuggestedPostAction(id: keyboardMessage.id, action: .reject(comment: comment.isEmpty ? nil : comment)).start()
                    })

                case SuggestedPostMessageAttribute.commandChanges:
                    self?.beginEditingMessage(keyboardMessage)
                default:
                    break
                }
            })
            
        }

        return ReplyMarkupInteractions(proccess: { _, _ in })
    }
    
    public var editPlace: SubmittedEdit.Place { .init(account: context.peerId, location: chatLocation, mode: mode) }

    private var savedInterfaceState: ChatInterfaceState {
        let state = presentation.interfaceState
        return state.editState == nil ? state.withUpdatedInputState(drafts.draft(field: SavedDraft(state)).input) : state
    }

    public var storesDraft: Bool { hiddenChatsFloor == nil && mode != .pinned && mode.customChatContents == nil && mode.customChatLink == nil }

    public var hasUnsavedDraft: Bool { storesDraft && drafts.isUnsaved(SavedDraft(savedInterfaceState)) }

    public var losesInput: Bool {
        guard let contents = mode.customChatContents, !(contents is ChatCustomComposer) else { return false }
        let state = presentation.interfaceState
        return !state.inputState.inputText.isEmpty || state.editState.map { $0.loadingState == .none && $0.hasUnsavedChanges } == true
    }

    public func setSending(_ isSending: Bool) { drafts.isSending = isSending }

    public func didLoadDraft(_ state: ChatInterfaceState?) { drafts.didStore(SavedDraft(state ?? .init())) }

    public func readStoredDraft(scrollState: ChatInterfaceHistoryScrollState? = nil, isFree: @escaping () -> Bool) {
        guard storesDraft else { return }
        let threadId = chatLocation.threadId
        draftReading.set((context.engine.peers.getOpaqueChatInterfaceState(peerId: peerId, threadId: threadId) |> deliverOnMainQueue).start(next: { [weak self] stored in
            guard let self, self.storesDraft, self.chatLocation.threadId == threadId, isFree(), !self.isPreparingForwardSend else { return }
            let state = self.presentation.interfaceState, field = SavedDraft(state), input = stored?.synchronizeableInputState
            if input == nil, !self.drafts.isTaken, !self.savedInterfaceState.inputState.inputText.isEmpty { return self.saveState(scrollState: scrollState) }
            guard self.richTextDraft == nil, state.editState == nil, state.forwardMessageIds.isEmpty, state.suggestPost == nil || state.synchronizeableInputState != nil, self.drafts.canTake(over: field, isCleared: input == nil && !field.input.inputText.isEmpty) else { return }
            let taken = state.withUpdatedSynchronizeableInputState(input)
            let own = stored?.opaqueData.flatMap { try? EngineDecoder.decode(ChatInterfaceState.self, from: $0) }
            guard SavedDraft(taken) != field else { return }
            self.update(animated: false) { $0.updatedInterfaceState { _ in taken } }
            self.drafts.didStore(SavedDraft(taken), isTaken: !taken.inputState.inputText.isEmpty && own?.inputState.inputText != taken.inputState.inputText)
        }))
    }

    public func giveDraft(to next: ChatInteraction) {
        _ = leaveEditOfGoneMessage()
        (heir, next.givenDraft) = (next, storesDraft ? presentation.interfaceState.inputState : nil)
        setSendWindowText { nil }
        update(animated: false) { $0.updatedInterfaceState { $0.withUpdatedDraft(.init()).withUpdatedReplyMessageId(nil) } }
        saveState()
    }

    private func takeDraft(_ draft: ChatTextInputState) {
        let own = presentation.interfaceState.inputState, above = draft.textInputState().appending(.init(string: "\n"))
        guard !draft.inputText.isEmpty, !own.inputText.hasPrefix(draft.inputText) else { return }
        let joined = own.inputText.isEmpty ? draft : above.appending(own.textInputState()).textInputState()
        update(animated: false) { $0.updatedInterfaceState { $0.withUpdatedDraft(joined.withUpdatedRange(joined.inputText.length ..< joined.inputText.length)) } }
        saveState()
    }

    public func takeDraft() {
        guard storesDraft else { return }
        takeDraft(givenDraft ?? .init())
        givenDraft = nil
        guard let group = presentation.formerGroup, chatLocation.threadId == nil else { return }
        takeDraft(of: group) { [peers = context.engine.peers] in
            _ = peers.setOpaqueChatInterfaceState(peerId: group, threadId: nil, state: .init(opaqueData: nil, historyScrollMessageIndex: nil, mediaDraftState: nil, synchronizeableInputState: nil)).startStandalone()
        }
    }

    private func takeDraft(of peerId: EnginePeer.Id, threadId: Int64? = nil, unless known: String? = nil, then: @escaping () -> Void = {}) {
        leftDrafts.add((context.engine.peers.getOpaqueChatInterfaceState(peerId: peerId, threadId: threadId) |> deliverOnMainQueue).start(next: { [weak self] stored in
            guard let self, let left = stored?.synchronizeableInputState, left.text != known else { return }
            self.takeDraft(ChatInterfaceState().withUpdatedSynchronizeableInputState(left).inputState)
            then()
        }))
    }

    private func share(_ state: ChatInterfaceState, previous: SavedDraft) { Self.storedDrafts.putNext((ObjectIdentifier(self), richTextDraftKey, state, drafts.isTaken, previous)) }

    private func follow(_ draft: StoredDraft) {
        guard draft.owner != ObjectIdentifier(self), draft.key == richTextDraftKey, storesDraft else { return }
        guard isRestored else { return missedDraft = draft }
        guard richTextDraft == nil, !isPreparingForwardSend else { return }
        missedDraft = drafts.sendWindow() == nil ? nil : draft
        if missedDraft == nil, drafts.stored == draft.previous, drafts.stored == SavedDraft(presentation.interfaceState) { adopt(draft) }
    }

    public func didRestore() {
        isRestored = true
        if let missedDraft, !hasUnsavedDraft { adopt(missedDraft) }
        missedDraft = nil
    }

    private func adopt(_ draft: StoredDraft) {
        draftReading.set(nil)
        modifyDisposable.set(nil)
        update(animated: false) { $0.updatedInterfaceState { own in
            let taken = draft.state.withoutEditMessage().updatedEditState { _ in own.editState }
            return own.suggestPost == own.draftOffer ? taken : taken.withUpdatedSuggestPost(own.suggestPost)
        } }
        drafts.didStore(SavedDraft(draft.state), isTaken: draft.isTaken)
    }

    public func cancelSendWindow() {
        let field = SavedDraft(presentation.interfaceState), missed = field == drafts.stored || field != SavedDraft(savedInterfaceState) ? missedDraft : nil
        setSendWindowText { nil }
        if let missed { adopt(missed) }
        heir?.takeDraft(presentation.interfaceState.inputState)
    }

    public func setSendWindowText(_ text: @escaping () -> ChatTextInputState?) {
        missedDraft = nil
        drafts.sendWindow = { text().map { SavedDraft(input: $0) } }
        if savedInterfaceState.inputState.inputText.isEmpty { saveState(false) }
    }

    public func saveState(_ force:Bool = true, scrollState: ChatInterfaceHistoryScrollState? = nil, until deadline: DispatchTime? = nil, detached: Bool = false) {
        guard hiddenChatsFloor == nil, mode != .pinned else { return }
        if deadline != nil {
            storePendingRichTextDraft?()
            storePendingRichTextEditorDraft?()
        }
        
        if mode.customChatContents != nil || mode.customChatLink != nil {
            if force { (mode.customChatContents as? ChatCustomComposer)?.flushComposer() }
            return
        }
        
        let peerId = self.peerId, threadId = chatLocation.threadId, context = self.context
        let interfaceState = savedInterfaceState.withUpdatedTimestamp(Int32(Date().timeIntervalSince1970)).withUpdatedHistoryScrollState(scrollState)
        let draft = SavedDraft(interfaceState)
        
        let store: (SynchronizeableChatInputState?) -> Signal<Never, NoError> = { input in
            return context.engine.peers.setOpaqueChatInterfaceState(peerId: peerId, threadId: threadId, state: .init(opaqueData: try? EngineEncoder.encode(interfaceState), historyScrollMessageIndex: interfaceState.historyScrollMessageIndex, mediaDraftState: nil, synchronizeableInputState: input))
        }
        var s:Signal<Never, NoError> = deferred { [weak self] in
            if let self, self.chatLocation.threadId == threadId {
                let previous = self.drafts.stored
                self.drafts.didStore(draft, isTaken: self.drafts.isTaken)
                self.share(interfaceState, previous: previous)
            }
            return store(interfaceState.synchronizeableInputState)
        }

        switch drafts.next(draft, isEmpty: draft.input.inputText.isEmpty, force: force, now: ProcessInfo.processInfo.systemUptime) {
        case .cancel: return modifyDisposable.set(nil)
        case .nothing, _ where missedDraft != nil && draft == drafts.stored: return
        case .keep:
            guard isRestored else { return }
            let kept = draft.input.inputText.isEmpty || drafts.isTaken ? nil : interfaceState.synchronizeableInputState
            s = context.engine.peers.getOpaqueChatInterfaceState(peerId: peerId, threadId: threadId) |> mapToSignal { store($0?.synchronizeableInputState ?? kept) }
            if mode != .preview { share(interfaceState, previous: drafts.stored) }
        case let .save(wait): if wait > 0 { s = s |> delay(wait, queue: Queue.mainQueue()) }
        }
        
        draftReading.set(nil)
        modifyDisposable.set(nil)
        let semaphore = DispatchSemaphore(value: 0)
        
        let disposable = s.start(completed: { semaphore.signal() })
        modifyDisposable.set(detached ? nil : disposable)

        if let deadline { _ = semaphore.wait(timeout: deadline) }
    }

    deinit {
        finishSession()
    }

    private func finishSession() {
        if let reply = presentation.interfaceState.replyMessageId, pendingReplies.values.contains(reply) { update { $0.updatedInterfaceState { $0.withUpdatedReplyMessageId(nil) } } }
        if isRestored, hasUnsavedDraft { saveState() }
        let works = messageWaits.values
        messageWaits.removeAll()
        works.forEach { $0.dispose() }
        composerUpdates.dispose()
        savesComposer = false
        invalidateDeferredSendActions()
        forwardSelection.reset()
        quickForwardAction.reset()

        startBotDisposable.dispose()
        requestSessionId.dispose()
        editDisposable.dispose()
        draftReading.dispose()
        leftDrafts.dispose()
        update { _ in ChatPresentationInterfaceState(chatLocation: self.chatLocation, chatMode: self.mode) }
        voiceTranscriptionStorage?.dismiss(animated: false, keepsRecording: false)
        voiceTranscriptionStorage = nil
    }

    public func endEmbeddedSession() {
        finishSession()
        sendMessageWithAnalytics = nil
        sendPlainText = { _ in }
        focusMessageId = { _, _, _ in }
        sendMedia = { _ in }
        sendMediaWithJourney = nil
        (sendRecordingMediaWithAnalytics, pendingRecordingSend) = (nil, nil)
        sendCreatedStickerWithAnalytics = nil
        sendAppFileWithContext = nil
        sendAppFile = { _, _, _, _, _, _, _ in }
        sendMedias = { _, _, _, _, _, _, _, _, _ in }
        sendMediasWithAnalytics = nil
        openInfo = { _, _, _, _ in }
        openInfoWithAnalytics = nil
        presentPreviewSender = { _, _, _, _ in }
        presentPreviewSenderWithJourney = nil
        attachFiles = { _ in }
        vote = { _, _, _ in }
        closePoll = { _ in }
        runReactionEffect = { _, _, _ in }
        toggleSendAs = { _ in }
        revealMedia = { _ in }
        appendAttributedText = { _ in }
        messageProgress = { _ in nil }
    }

    public func getMessages(_ messageIds: [EngineMessage.Id], _ album: Bool) -> Signal<[EngineRawMessage], NoError> {
        mode.customChatContents?.messagesAtIds(messageIds, album: album) ?? context.engine.chatMessages(messageIds, album: album)
    }
}

extension TelegramEngine {
    public func chatMessages(_ ids: [EngineMessage.Id], album: Bool = false) -> Signal<[EngineRawMessage], NoError> {
        if album {
            return combineLatest(ids.map { data.get(EngineData.Item.Messages.MessageGroup(id: $0)) }) |> map { $0.flatMap { $0.map { $0._asMessage() } } }
        }
        return data.get(EngineData.Item.Messages.Messages(ids: Set(ids))) |> map { messages in
            ids.compactMap { messages[$0]?._asMessage() }
        }
    }

    public func chatLiveEdge(peerId: EnginePeer.Id, above newest: EngineMessage.Index) -> Signal<[EngineRawMessageHistoryEntry], NoError> {
        loomReadLiveEdge(peerId: peerId, above: newest)
    }

    public func loadedChatPeer(_ id: EnginePeer.Id) -> Signal<EngineRawPeer, NoError> {
        data.get(EngineData.Item.Peer.Peer(id: id)) |> mapToSignal { peer in
            guard let peer else { return .never() }
            return .single(peer._asPeer())
        }
    }
}

public struct ChatSendMenuFacts {
    public let facts: [String: Value]
    public let actions: [String: () -> Void]
    public let topWindow: PlatformWindow?

    public init(facts: [String: Value], actions: [String: () -> Void], topWindow: PlatformWindow? = nil) {
        self.facts = facts
        self.actions = actions
        self.topWindow = topWindow
    }
}

public func chatSendMenuMode(_ mode: ChatMode) -> String {
    switch mode {
    case .history:
        return "history"
    case .thread:
        return "thread"
    default:
        return "other"
    }
}

public func sendMessageMenuFacts(chatInteraction: ChatInteraction, analyticsContext: AnalyticsContext? = nil, send: @escaping (Bool, ChatInteraction.Schedule?) -> Void) -> ChatSendMenuFacts? {
    let schedulingAnalyticsContext = chatInteraction.captureAnalyticsContext(inherited: analyticsContext ?? chatInteraction.captureAnalyticsContext())
    let getAnalyticsContext = { [weak chatInteraction] in
        guard let chatInteraction else { return Analytics.shared.unresolvedContext() }
        return chatInteraction.captureAnalyticsContext(inherited: schedulingAnalyticsContext)
    }
    let analyticsPresentation = getAnalyticsContext().beginPresentation()
    defer { analyticsPresentation.end() }
    let deferredSendAction = chatInteraction.captureDeferredSendAction()
    let presentation = chatInteraction.presentation
    let context = chatInteraction.context
    let sendIfCurrent: (Bool, ChatInteraction.Schedule?) -> Void = { silent, schedule in
        guard deferredSendAction.takeIfCurrent() else { return }
        let presentation = getAnalyticsContext().beginPresentation()
        defer { presentation.end() }
        send(silent, schedule)
    }

    guard let peer = presentation.peer, presentation.slowMode?.hasLocked != true, presentation.state == .normal else {
        return nil
    }

    let facts: [String: Value] = [
        "send": .bool(true),
        "isSelf": .bool(peer.id == context.account.peerId),
        "mode": .string(chatSendMenuMode(chatInteraction.mode)),
        "secret": .bool(peer.isSecretChat),
        "paid": .bool(presentation.sendPaidMessageStars != nil),
        "whenOnline": .bool(presentation.canScheduleWhenOnline),
    ]
    let actions: [String: () -> Void] = [
        "silent": {
            sendIfCurrent(true, nil)
        },
        "online": {
            sendIfCurrent(false, .init(date: scheduleWhenOnlineDate))
        },
        "schedule": {
            guard deferredSendAction.isAvailable else { return }
            let presentation = getAnalyticsContext().beginPresentation()
            defer { presentation.end() }
            showDateSelector(context: context, mode: .schedule(peer.id), analyticsContext: schedulingAnalyticsContext, selectedAt: { date, repeatPeriod in
                sendIfCurrent(false, .init(date: date, repeatPeriod: repeatPeriod))
            })
        },
    ]
    return ChatSendMenuFacts(facts: facts, actions: actions)
}
