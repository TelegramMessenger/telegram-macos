import DocumentXPC
import Cocoa
import ImageDecodeXPC
import HostedRows
import LoomAppKit; import ColorEquality
import ColorPalette
import TelegramCore
import Postbox
import SwiftSignalKit
import OnDeviceSpeech
import LoomCore
import LoomUI
import InAppSettings
import ThemeSettings
import SceneEffects
import TelegramMedia
import FoundationUtils
import ChatHeaderPanels
import ChatHistoryModel
import ChatModeTypes
import InputDataUI
import InputTextView

import TelegramCallsCore
import TelegramContext
import TelegramTheme
import TelegramUtils
import Strings
import InputView
import AppAnalytics
import HiddenChats
import ChatHistoryPosition

private var nextClientId: Int32 = 1

private func cachedPeerDataIsEqual(_ lhs: CachedPeerData?, _ rhs: CachedPeerData?) -> Bool {
    if let lhs, let rhs {
        return lhs.isEqual(to: rhs)
    }
    return (lhs == nil) == (rhs == nil)
}

private struct ChatPresentationCacheEntry {
    let base: TelegramPresentationTheme
    weak var global: TelegramPresentationTheme?
    let result: TelegramPresentationTheme
    let emoticonThemes: [(ChatTheme, TelegramPresentationTheme)]
    let wallpaper: ThemeWallpaper?
    let liteMode: LiteMode
    let scaleFactor: CGFloat

    func result(base: TelegramPresentationTheme, global: TelegramPresentationTheme, emoticonThemes: [(ChatTheme, TelegramPresentationTheme)]?, wallpaper: ThemeWallpaper?, liteMode: LiteMode, scaleFactor: CGFloat) -> TelegramPresentationTheme? {
        guard self.base === base, self.global === global, self.liteMode == liteMode, self.scaleFactor == scaleFactor, self.result.backgroundSize == base.backgroundSize, self.wallpaper == wallpaper else {
            return nil
        }
        if let emoticonThemes {
            if emoticonThemes.count != self.emoticonThemes.count {
                return nil
            }
            for (l, r) in zip(emoticonThemes, self.emoticonThemes) where l.1 !== r.1 || l.0 != r.0 {
                return nil
            }
        }
        return self.result
    }
}

private func chatPresentation(_ base: TelegramPresentationTheme, emoticonThemes: [(ChatTheme, TelegramPresentationTheme)]?, wallpaper: ThemeWallpaper?, cache: inout ChatPresentationCacheEntry?, make: (TelegramPresentationTheme?) -> TelegramPresentationTheme) -> TelegramPresentationTheme {
    let global = theme
    let liteMode = TelegramPresentationTheme.currentLiteMode()
    let scaleFactor = System.backingScale
    if let cached = cache?.result(base: base, global: global, emoticonThemes: emoticonThemes, wallpaper: wallpaper, liteMode: liteMode, scaleFactor: scaleFactor) {
        return cached
    }
    let result = make(cache?.result)
    cache = ChatPresentationCacheEntry(base: base, global: global, result: result, emoticonThemes: emoticonThemes ?? [], wallpaper: wallpaper, liteMode: liteMode, scaleFactor: scaleFactor)
    return result
}

func hiddenChatsVisibleHistory(context: any AccountContextProtocol, peerId: PeerId, threadId: Int64?, floor: Int32) -> Signal<[Message], NoError> {
    let hiddenChatsContext = HiddenChatsContext.context(for: context.account)
    return combineLatest(context.account.viewTracker.aroundMessageHistoryViewForLocation(.peer(peerId: peerId, threadId: threadId), index: .upperBound, anchorIndex: .upperBound, count: 32, fixedCombinedReadStates: nil) |> filter { !$0.0.isLoading }, hiddenChatsContext.mainMessages(peerId: peerId))
    |> map { view, main -> [Message] in
        var ids = Set<MessageId>()
        return (view.0.entries.map(\.message) + main.filter { threadId == nil || $0.threadId == threadId }).filter { message in
            return hiddenChatsContext.isVisibleWithoutHistory(message, floor: floor) && ids.insert(message.id).inserted
        }
    }
}

private extension TelegramEngine {
    func discussionReadId(_ peerId: PeerId) -> Signal<MessageId?, NoError> {
        let key = PostboxViewKey.combinedReadState(peerId: peerId, handleThreads: false)
        return account.postbox.combinedView(keys: [key]) |> map { views -> MessageId? in
            guard let state = (views.views[key] as? CombinedReadStateView)?.state else { return nil }
            for (namespace, value) in state.states where namespace == Namespaces.Message.Cloud {
                if case let .idBased(id, _, _, _, _) = value { return MessageId(peerId: peerId, namespace: namespace, id: id) }
            }
            return nil
        } |> distinctUntilChanged
    }
}

public final class ChatController<Context: AccountContextProtocol>: NSObject, LoomPageSession, ChatHistoryGroupResolver, ChatInterfaceController {
    public let context: Context
    public private(set) weak var page: LoomScreenController?
    public static func binding(_ controller: LoomScreenHost?) -> ChatController<Context>? { (controller as? LoomScreenController)?.pageSession as? Self }
    public var navigationController: LoomNavigationHost? { page?.navigationController }
    var window: Window? { page?.window }
    public func isLoaded() -> Bool { page?.isLoaded() == true }
    var analyticsScreen: AnalyticsScreen? { page?.analyticsScreen }
    private(set) var appliedInitialHistory = false
    private var chatView: ChatControllerView?

    public var chatHistory: ChatLoomHistoryModel { genericView.history }
    public var genericView: ChatControllerView {
        if let chatView { return chatView }
        page?.loadViewIfNeeded()
        guard let chatView else { preconditionFailure("Chat view was not installed") }
        return chatView
    }
    weak var savedDirectory: ForumSidebarSession<Context>?
    var forumSidebarController: LoomScreenController?
    var inheritedSidebarOpen = false
    let sidebarFocusDisposable = MetaDisposable()
    let forumMemberSelectionDisposable = MetaDisposable()
    var entertainmentUpdateScheduled = false
    enum WallpaperResult : Equatable {
        case result(Wallpaper?)
        case loading 
    }
    struct WallpaperTuple : Equatable {
        var wallpaper: Wallpaper?
        var appearance: Appearance
        init(_ wallpaper: Wallpaper? = nil, _ appearance: Appearance) {
            self.wallpaper = wallpaper
            self.appearance = appearance
        }
    }
    struct ThemeTuple : Equatable {
        let theme: TelegramPresentationTheme
        let emoticon: ChatTheme?
        let baseTheme: TelegramPresentationTheme
        let temp: Bool
    }
    private struct PeerViewTuple : Equatable {
        var peer: Peer
        var monoforumPeer: Peer?
        var cachedData: CachedPeerData?
        static func ==(lhs: PeerViewTuple, rhs: PeerViewTuple) -> Bool {
            return cachedPeerDataIsEqual(lhs.cachedData, rhs.cachedData) && lhs.peer.isEqual(rhs.peer)
        }
    }

    private var chatAgentScreen: LoomScreenReport {
        if mode.customChatContents?.kind.isAIAssistant == true {
            return LoomScreenReport(kind: "ai_assistant", title: L.chat.controllerAIAssistant)
        }
        guard let page, page.isLoaded() else {
            return LoomScreenReport(kind: "chat", subjectId: chatLocation.peerId.toInt64())
        }
        let table = genericView.history
        let range = table.visibleRows()
        var messages: [LoomScreenReport.ItemRef] = []
        if range.location != NSNotFound {
            for index in range.location ..< range.location + range.length {
                if let item = table.item(at: index) as? ChatHistoryMessageRow, let message = item.message, message.id.namespace == Namespaces.Message.Cloud {
                    messages.append(LoomScreenReport.ItemRef(container: message.id.peerId.toInt64(), group: message.id.namespace, id: message.id.id))
                }
            }
        }
        return LoomScreenReport(kind: "chat", subjectId: chatLocation.peerId.toInt64(), visibleItems: messages, visibleText: LoomScreenReport.visibleTexts(in: page.view, skipping: [table.view]))
    }

    public func toggleSelection() {
        chatInteraction.update { state in
            state.isSelecting ? state.withoutSelectionState().withUpdatedRepotMode(nil) : state.withSelectionState()
        }
        context.window.applyResponderIfNeeded()
    }

    public var swipeBackUsesDistanceThreshold: Bool {
        mode == .history && context.layout == .single
    }

    public var chatLocation: ChatLocation {
        return chatInteraction.chatLocation
    }
    let peerView = Promise<PeerView>()

    let emojiEffects: EmojiScreenEffect
    lazy var reactionLanding = ChatDrawnReactionLanding(environment: .live(reactions: context.reactions, effects: emojiEffects, item: { [weak self] stableId in
        guard let self, self.isLoaded() else { return nil }
        return self.genericView.history.item(stableId: stableId)
    }, list: { [weak self] in
        guard let self, self.isLoaded() else { return nil }
        return self.genericView.loomHistoryList.list
    }))

    let queue: Queue = .init(name: "messagesViewQueue", qos: .userInitiated)

    typealias InitialThreadView = (MessageHistoryView, ViewUpdateType, InitialMessageHistoryData?)
    let commentsOpeningView = Atomic<Promise<InitialThreadView>?>(value: nil)

    static var initialHistoryCount: Int { 50 }

    func hiddenChatsAllowCommentsPreload(_ location: ChatLocation) -> Bool {
        chatInteraction.hiddenChatsFloor == nil && !HiddenChatsContext.context(for: context.account).current.opensWithoutHistory(location.peerId)
    }

    public func applyHiddenChatsCommentsFloor() {
        guard !hiddenChatsAllowCommentsPreload(chatLocation) else { return }
        _ = commentsOpeningView.swap(nil)
        chatInteraction.hiddenChatsFloor = HiddenChatsContext.context(for: context.account).historyFloor(for: chatLocation.peerId, now: context.timestamp)
    }

    var heavyScrollWork: ((ScrollPosition) -> Void)?
    private var heavyScrollPosition: ScrollPosition?
    private var heavyScrollDue: CFTimeInterval = 0
    private var heavyScrollScheduled = false
    private var heavyScrollGeneration = 0

    func scheduleHeavyScroll(_ position: ScrollPosition) {
        heavyScrollPosition = position
        heavyScrollDue = CACurrentMediaTime() + 0.1
        guard !heavyScrollScheduled else { return }
        heavyScrollScheduled = true
        let generation = heavyScrollGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.fireHeavyScroll(generation)
        }
    }

    private func fireHeavyScroll(_ generation: Int) {
        guard generation == heavyScrollGeneration else { return }
        let wait = heavyScrollDue - CACurrentMediaTime()
        if wait > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
                self?.fireHeavyScroll(generation)
            }
            return
        }
        heavyScrollScheduled = false
        guard let position = heavyScrollPosition else { return }
        heavyScrollPosition = nil
        heavyScrollWork?(position)
    }

    func cancelHeavyScroll() {
        heavyScrollGeneration &+= 1
        heavyScrollScheduled = false
        heavyScrollPosition = nil
    }

    let historyDisposable:MetaDisposable = MetaDisposable()
    let presentationUpdatesDisposable = MetaDisposable()

    let updatedChannelParticipants:MetaDisposable = MetaDisposable()
    let appearanceSubscriptions = MetaDisposable()
    let messageActionCallbackDisposable:MetaDisposable = MetaDisposable()
    let messagesActionDisposable:MetaDisposable = MetaDisposable()
    let unblockDisposable:MetaDisposable = MetaDisposable()
    let updatePinnedDisposable = DisposableDict<MessageId>()
    let tonAddressMenuDisposable = MetaDisposable()
    let reportPeerDisposable:MetaDisposable = MetaDisposable()
    let focusMessageDisposable:MetaDisposable = MetaDisposable()
    var messageFocusRequestId = 0
    let chatUnreadMentionCountDisposable:MetaDisposable = MetaDisposable()
    let navigationActionDisposable:MetaDisposable = MetaDisposable()
    let messageIndexDisposable: MetaDisposable = MetaDisposable()
    let dateDisposable:MetaDisposable = MetaDisposable()
    let interactiveReadingDisposable: MetaDisposable = MetaDisposable()
    let interactiveReadReactionsDisposable: MetaDisposable = MetaDisposable()
    var interactiveReadEnabled = false
    var swipeRevealItem: HostedRowItem?
    let replyMessageDisposable = MetaDisposable()
    let deleteChatDisposable: MetaDisposable = MetaDisposable()
    let loadSelectionMessagesDisposable: MetaDisposable = MetaDisposable()
    private var lockdownObservers: [NSObjectProtocol] = []
    let updateMediaDisposable = MetaDisposable()
    let editCurrentMessagePhotoDisposable = MetaDisposable()
    let editedMessageRemovalDisposable = MetaDisposable()
    var editingSessionId: Int = 0
    let failedMessageEventsDisposable = MetaDisposable()
    let newTopicEventsDisposable = MetaDisposable()
    let selectMessagePollOptionDisposables: DisposableDict<MessageId> = DisposableDict()
    var codeSyntaxHighlightDisposables: [CodeSyntaxKey: Disposable] = [:]
    private var captureExclusionToken: CaptureExclusionManager.Token?
    private weak var captureExclusionWindow: NSWindow?
    var isCaptureProtected: Bool = false

    let slowModeDisposable = MetaDisposable()
    let forwardMessagesDisposable = MetaDisposable()
    let shiftSelectedDisposable = MetaDisposable()
    let updateUrlDisposable = MetaDisposable()
    let peekDisposable = MetaDisposable()
    let loadThreadDisposable = MetaDisposable()
    let updateChatLocationThreadDisposable = MetaDisposable()
    let recordActivityDisposable = MetaDisposable()
    let inputSwapDisposable = MetaDisposable()
    let presentationDisposable = DisposableSet()



    let searchState: ValuePromise<SearchMessagesResultState> = ValuePromise(SearchMessagesResultState("", []), ignoreRepeated: true)

    let topVisibleMessageRange = ValuePromise<ChatTopVisibleMessageRange?>(nil, ignoreRepeated: true)
    let dismissedPinnedIds = ValuePromise<ChatDismissedPins>(ChatDismissedPins(ids: [], tempMaxId: nil), ignoreRepeated: true)
    let customPinnedIndex = ValuePromise<Int>(0, ignoreRepeated: true)
    let customPinnedIndexValue = Atomic<Int>(value: 0)

    let visibleMessageRange = Atomic<VisibleMessageRange?>(value: nil)

    let chatThemeValue: Promise<(ChatTheme?, TelegramPresentationTheme)> = Promise((nil, theme))
    private var presentationEmoticonCache: ChatPresentationCacheEntry?
    private var presentationWallpaperCache: ChatPresentationCacheEntry?
    let chatThemeTempValue: Promise<(ChatTheme?, TelegramPresentationTheme)?> = Promise(nil)

    public var chatInteraction:ChatInteraction

    let nextTransaction = Atomic<(() -> Void)?>(value: nil)
    private var documentWarmth: DocumentCancellation?
    private var contactWarmth: DocumentCancellation?
    var agentSendBypass = false
    var agentSend: (token: Int, disposable: MetaDisposable, glow: ChatAgentGlow?)?
    var agentSendToken = 0
    var agentGlowText: (text: String, until: CFTimeInterval)?
    private var agentOpenReported = false

    public var pendingReadyInputs: [String] {
        page?.loomView?.runtime.value(of: "pendingInputs")?.asList?.compactMap(\.asString) ?? []
    }

    func readyInput(_ name: String) {
        guard let page, !page.didSetReady else { return }
        page.handle("readyInput", [.string(name)])
    }

    var currentPeerView: PeerView?

    let location:Promise<ChatHistoryLocationInput> = Promise()
    let _locationValue:Atomic<ChatHistoryLocationInput?> = Atomic(value: nil)
    var locationValue:ChatHistoryLocationInput? {
        return _locationValue.with { $0 }
    }

    func setLocation(_ location: ChatHistoryLocationInput) {
        if let current = self.locationValue, current.chatLocation != location.chatLocation || current.tag != location.tag {
            self.cancelMessageFocus()
        }
        if self.locationValue?.chatLocation != location.chatLocation {
            self.stopInteractiveReading()
            _ = self.visibleMessageRange.swap(nil)
        }
        _ = _locationValue.swap(location)
        self.location.set(.single(location))
    }

    func setLocation(_ location: ChatHistoryLocation, chatLocation: ChatLocation? = nil) {
        let currentLocation = self.locationValue
        let chatLocation = chatLocation ?? currentLocation?.chatLocation
        if let chatLocation {
            let keptMessageIds: Set<MessageId>
            if case .Navigation = location, let historyView = self.historyView,
               historyView.locationInput.chatLocation == chatLocation, historyView.locationInput.tag == currentLocation?.tag {
                keptMessageIds = Set(historyView.originalView?.entries.map { $0.message.id } ?? [])
            } else {
                keptMessageIds = []
            }
            let input = ChatHistoryLocationInput(content: location, chatLocation: chatLocation, tag: currentLocation?.tag, id: self.takeNextHistoryLocationId(), keptMessageIds: keptMessageIds)
            self.setLocation(input)
        }
    }

    var chatLocationValue: Signal<ChatLocation, NoError> {
        return self.location.get() |> map { $0.chatLocation }
    }

    private var nextHistoryLocationId: Int32 = 1
    func takeNextHistoryLocationId() -> Int32 {
        let id = self.nextHistoryLocationId
        self.nextHistoryLocationId += 5
        return id
    }

    private let maxVisibleIncomingMessageIndex = ValuePromise<MessageIndex>(ignoreRepeated: true)

    let chatLocationContextHolder: Atomic<ChatLocationContextHolder?>

    let initialDataHandler:Promise<ChatHistoryCombinedInitialData> = Promise()

    let previousView = Atomic<ChatHistoryView?>(value: nil)
    private let liveEdgeHeldBack = Promise<[MessageHistoryEntry]>([])

    private func readLiveEdge(above newest: MessageIndex, completion: @escaping ([MessageHistoryEntry]) -> Void) {
        _ = (context.engine.chatLiveEdge(peerId: chatLocation.peerId, above: newest) |> deliverOnMainQueue).start(next: completion)
    }

    /// Stored on the controller (not a `viewDidLoad` local) so we can null
    /// its contents from `cleanup()` and release the held `Appearance`
    /// immediately. The big `combineLatest → mapToQueue` closure captures
    /// this Atomic; even after `historyDisposable.dispose()`, that closure
    /// can linger briefly on its dispatch queue and keep the Appearance
    /// alive. Setting the Atomic to `nil` in cleanup breaks the chain
    /// independent of when the closure finally deallocates.
    let previousAppearance: Atomic<Appearance?> = Atomic(value: nil)

    let botCallbackAlertMessage = Promise<(String?, Bool)>((nil, false))

    var selectTextController:ChatSelectText!

    private let visibility = ValuePromise(true, ignoreRepeated: true)
    private var imageDecodeConsumer: ImageDecodeConsumer?
    var imageDecodeVisibilityObservers: [NSObjectProtocol] = []
    var imageDecodeVisible = false

    var contextQueryState: (ChatPresentationInputQuery?, Disposable)?
    var urlPreviewQueryState: (String?, Disposable)?


    var afterNextTransaction:(()->Void)?

    var textSendFlight: ChatTextSendFlight?
    let alwaysUseAIRequestDisposable = MetaDisposable()
    var alwaysUseAISettings: ChatAIEditorSettings?
    var alwaysUseAIRequestId: UUID?
    var alwaysUseAIFailedDraft: ChatTextInputState?
    var alwaysUseAIAnimation: ChatAIRewriteAnimation?
    var alwaysUseAIPreviewDraft: ChatTextInputState?

    func stopAlwaysUseAIAnimation() {
        alwaysUseAIPreviewDraft = nil
        guard isLoaded() else { return }
        let inputView = genericView.inputView
        inputView.sendButton.setAIRewriteInProgress(false)
        guard let animation = alwaysUseAIAnimation else { return }
        animation.stop()
        alwaysUseAIAnimation = nil
        if inputView.aiRewriteHeightFloor > 0 {
            inputView.aiRewriteHeightFloor = 0
            inputView.inputDidUpdateLayout(animated: false)
        }
    }

    func cancelAlwaysUseAIRequest() {
        alwaysUseAIRequestId = nil
        alwaysUseAIRequestDisposable.set(nil)
        alwaysUseAIFailedDraft = nil
        stopAlwaysUseAIAnimation()
    }
    weak var videoRecorderModal: LoomScreenModal?

    let adMessages: ChatAdData?

    var liveTranslate: ChatLiveTranslateContext?
    var stories: PeerExpiringStoryListContext?
    var themeSelector: LoomScreenController?
    var themeSelectorPreviewID: UUID?

    typealias State = ChatControllerState
    typealias HistoryOverlay = ChatHistoryOverlay
    private let stateStore = ChatStateStore()
    var uiState: Atomic<State> { stateStore.current }

    var groupsInCommon: GroupsInCommonContext?

    func updateState(_ f:(State)->State) -> Void {
        stateStore.update(f)
    }

    func mutateState(_ f: (inout State) -> Void) {
        updateState { state in
            var state = state
            f(&state)
            return state
        }
    }

    func cachedPresentation(_ base: TelegramPresentationTheme, withEmoticonThemes emoticonThemes: [(ChatTheme, TelegramPresentationTheme)]) -> TelegramPresentationTheme {
        return chatPresentation(base, emoticonThemes: emoticonThemes, wallpaper: nil, cache: &presentationEmoticonCache) { _ in base.withUpdatedEmoticonThemes(emoticonThemes) }
    }

    func cachedPresentation(_ base: TelegramPresentationTheme, withWallpaper wallpaper: ThemeWallpaper) -> TelegramPresentationTheme {
        return chatPresentation(base, emoticonThemes: nil, wallpaper: wallpaper, cache: &presentationWallpaperCache) { base.withUpdatedWallpaper(wallpaper, retainingBackgroundFrom: $0) }
    }

    private var assistantPresentationCache: (colors: ColorPalette, bubbled: Bool, wallpaper: ThemeWallpaper, fontSize: CGFloat, result: TelegramPresentationTheme)?

    func assistantPresentation(_ base: TelegramPresentationTheme) -> TelegramPresentationTheme {
        if let cache = assistantPresentationCache, cache.colors === base.colors, cache.bubbled == base.bubbled, cache.wallpaper == base.wallpaper, cache.fontSize == base.fontSize {
            return cache.result
        }
        let result = base.assistantChatPresentation()
        assistantPresentationCache = (base.colors, base.bubbled, base.wallpaper, base.fontSize, result)
        return result
    }

    let transcribeDisposable = DisposableDict<MessageId>()
    var localVoiceTranscriptionRequests: [MessageId: MetaDisposable] = [:]

    let messageProcessingManager = ChatMessageThrottledProcessingManager()
    let unsupportedMessageProcessingManager = ChatMessageThrottledProcessingManager()
    let reactionsMessageProcessingManager = ChatMessageThrottledProcessingManager(submitInterval: 4.0)
    let messageMentionProcessingManager = ChatMessageThrottledProcessingManager(delay: 0.2, submitInterval: 0.0)
    let messageReactionsMentionProcessingManager = ChatMessageThrottledProcessingManager(delay: 0.2, submitInterval: 0.0)
    let refreshStoriesProcessingManager = ChatMessageThrottledProcessingManager()
    let extendedMediaProcessingManager = ChatMessageVisibleThrottledProcessingManager()
    let seenLiveLocationProcessingManager = ChatMessageThrottledProcessingManager()
    let refreshMediaProcessingManager = ChatMessageThrottledProcessingManager()
    let factCheckProcessingManager = ChatMessageThrottledProcessingManager(submitInterval: 1.0)
    var readMetricsManager: MessageReadMetricsManager?
    public var newsRecommendationVisit: NewsRecommendationVisit?
    public var isAdditionalChat = false
    var feedEventSurface: EngineFeedSurface {
        if self.chatInteraction.peerId == self.context.account.peerId {
            return .saved
        }
        if self.mode.isThreadMode {
            return .discussion
        }
        if let channel = self.chatInteraction.peer as? TelegramChannel, case .broadcast = channel.info {
            return .channel
        }
        return .chat
    }

    var historyState:ChatHistoryState = ChatHistoryState() {
        didSet {
            assert(Thread.isMainThread)
            genericView.updateScroller(historyState)
        }
    }

    func cancelMessageFocus() {
        messageFocusRequestId &+= 1
        focusMessageDisposable.set(nil)
        messageIndexDisposable.set(nil)
        navigationActionDisposable.set(nil)
        dateDisposable.set(nil)
        chatInteraction.loadingMessage.set(.single(false))
    }

    public func clearReplyStack() {
        self.historyState = historyState.withClearReplies()
    }

    var sentPromptKeepsPlace: Bool {
        let model = genericView.history
        guard model.liftsSentPrompts, historyState.reply() == nil else {
            return false
        }
        guard previousView.with({ $0?.originalView?.laterId }) == nil else {
            return false
        }
        return model.positionBridge.keepsSentPromptPlace
    }

    public func scrollup(force: Bool = false) -> Void {

        assert(Thread.isMainThread)

        chatInteraction.update({ $0.withUpdatedTempPinnedMaxId(nil) })

        self.cancelMessageFocus()

        if let reply = historyState.reply() {

            chatInteraction.focusMessageId(nil, .init(messageId: reply, string: nil), .CenterEmpty)
            historyState = historyState.withRemovingReplies(max: reply)
        } else {
            let laterId = previousView.with { $0?.originalView?.laterId }
            if laterId != nil {

                let history: ChatHistoryLocation = .Scroll(index: MessageHistoryAnchorIndex.upperBound, anchorIndex: MessageHistoryAnchorIndex.upperBound, sourceIndex: MessageHistoryAnchorIndex.upperBound, scrollPosition: .down(!force), count: requestCount, animated: true)

                let historyView = preloadedChatHistoryViewForLocation(history, context: context, chatLocation: chatLocation, chatLocationContextHolder: chatLocationContextHolder, tag: locationValue?.tag, additionalData: [])

                let signal = historyView
                    |> mapToSignal { historyView -> Signal<Bool, NoError> in
                        switch historyView {
                        case .Loading:
                            return .single(true)
                        case let .HistoryView(view, _, _, _):
                            return .single(view.holeEarlier || view.laterId != nil || view.isLoading)
                        }
                    } |> take(until: { index in
                        return SignalTakeAction(passthrough: !index, complete: !index)
                    })

                messageIndexDisposable.set(pendingToast(signal, for: context.window).start(next: { [weak self] _ in
                    self?.setLocation(history)
                }))
            } else {
                genericView.history.scroll(to: .down(!force))
            }

        }

    }

    func loadPositionWindow(_ target: WindowTarget) -> Bool {
        let view = previousView.with { $0?.originalView }
        switch target {
        case .newest:
            guard view?.laterId != nil else { return false }
            setLocation(.Scroll(index: .upperBound, anchorIndex: .upperBound, sourceIndex: .upperBound, scrollPosition: .down(true), count: requestCount, animated: true))
            return true
        case .oldest:
            guard view?.earlierId != nil else { return false }
            setLocation(.Scroll(index: .lowerBound, anchorIndex: .lowerBound, sourceIndex: .lowerBound, scrollPosition: .up(true), count: requestCount, animated: true))
            return true
        case .around:
            return false
        }
    }

    var requestCount: Int {
        return 30
    }

    private var appearAnimationsObserver: CFRunLoopObserver?

    private func removeOffscreenAppearAnimationsBeforeCommit() {
        guard appearAnimationsObserver == nil else {
            return
        }
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue | CFRunLoopActivity.exit.rawValue, false, 1999999, { [weak self] _, _ in
            guard let self else {
                return
            }
            self.appearAnimationsObserver = nil
            autoreleasepool {
                ChatController.removeAppearAnimations(in: self.genericView.view)
            }
        })
        appearAnimationsObserver = observer
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }

    private static func removeAppearAnimations(in view: NSView) {
        if let layer = view.layer, !NSStringFromClass(type(of: view)).hasPrefix("NS") {
            removeAppearAnimations(in: layer)
        }
        for subview in view.subviews {
            removeAppearAnimations(in: subview)
        }
    }

    private static func removeAppearAnimations(in layer: CALayer) {
        for key in layer.animationKeys() ?? [] {
            guard let animation = layer.animation(forKey: key) else {
                continue
            }
            if animation.isRemovedOnCompletion, animation.delegate == nil, animation.repeatCount == 0, animation.repeatDuration == 0, !animation.autoreverses {
                layer.removeAnimation(forKey: key)
            }
        }
        for sublayer in layer.sublayers ?? [] where !(sublayer.delegate is NSView) {
            removeAppearAnimations(in: sublayer)
        }
    }

    private var hasPhotos: Bool = false
    private let historyPeer = Atomic<Peer?>(value: nil)
    func updateHasPhotos(_ theme: TelegramPresentationTheme) {
        if let peer = self.chatInteraction.peer ?? self.historyPeer.with({ $0 }) {
            let peerAccept = peer.isGroup || peer.isChannel || peer.isSupergroup || peer.id == context.peerId || peer.id == repliesPeerId || mode.isSavedMessagesThread || peer.id == verifyCodePeerId
                || peer is TelegramUser && ChatHistoryMetrics.current.wideAvatarsInPrivateChats
            self.hasPhotos = peerAccept && theme.bubbled
        } else {
            self.hasPhotos = false
        }
        genericView.loomHistoryList.floatingAvatars.isEnabled = hasPhotos
    }

    func updateHistoryEmptyItem() {
        genericView.updateEmptyHistory(previousView.with { $0?.theme ?? theme })
    }

    public func pageResized(_ size: NSSize) {
        sizeValue.set(size)
        chatView?.loomHistoryList.floatingAvatars.invalidate(animated: false)
    }

    public func pageLoaded() {
        guard let page, chatView == nil else { return }
        Platform.current.glass.beginRecording()
        let surface = ChatControllerView(frame: page.bounds, chatInteraction: chatInteraction, page: page)
        surface.view.autoresizingMask = [.width, .height]
        chatView = surface
        page.view.assistantContextProvider = nil
        page.loomView?.assistantContextProvider = nil
        page.updateLocalizationAndTheme(theme: appAppearance.presentation)
        configureChatView()

        let previousView = self.previousView
        let context = self.context
        let atomicSize = page.atomicSize
        let drawsHistoryText = genericView.loomHistoryList.list.drawnRows != nil
        let chatInteraction = self.chatInteraction
        let mode = self.mode

        let peerId: PeerId = self.chatInteraction.peerId

        let chatLocation:()->ChatLocation = { [weak self] in
            guard let self else {
                return .peer(peerId)
            }
            return self.chatLocation
        }

        let makeThreadId64: (Bool)->Int64? = { [weak chatInteraction] forward in
            guard let chatInteraction else {
                return nil
            }
            let chatLocationValue = chatInteraction.chatLocation
            var threadId = chatLocationValue.threadId
            if forward, threadId == nil {
                threadId = chatInteraction.presentation.interfaceState.replyMessage?.threadId
            }
            if threadId == nil, chatInteraction.presentation.threadedBot {
                threadId = Message.newTopicThreadId
            }
            return threadId
        }

        let makePeerId:()->PeerId = { [weak self] in
            guard let self else {
                return peerId
            }
            return self.chatInteraction.peerId
        }

        let threadId64: ()->Int64? = {
            return makeThreadId64(false)
        }
        let customChatContents = chatInteraction.mode.customChatContents
        let plainLayout = prefersPlainLayout
        let plainContent = plainLayout || customChatContents?.kind.isAIAssistant == true
        chatInteraction.hidesCustomHeaderActions = plainLayout
        chatInteraction.assistantLayout = customChatContents?.kind.isAIAssistant == true

        let takeReplyId:()->EngineMessageReplySubject? = { [weak self] in
            guard let self else {
                return nil
            }
            let presentation = self.chatInteraction.presentation
            var reply = presentation.interfaceState.replyMessageId

            switch presentation.interfaceState.suggestPost?.mode {
            case let .edit(id), let .suggest(id):
                reply = .init(messageId: id, quote: nil, innerSubject: nil)
            default:
                break
            }

            if reply == nil {
                reply = makeThreadReplySubject(peerId: makePeerId(), threadId: threadId64(), isMonoforum: presentation.isMonoforum)
            }
            return reply
        }
        let takePaidMessageStars:()->StarsAmount? = { [weak self] in
            return self?.chatInteraction.presentation.sendPaidMessageStars
        }
        let messages = context.engine.messages
        if case let .thread(message) = self.chatLocation, message.isForumPost {
            presentationDisposable.add(messages.keepMessageCountersSyncrhonized(peerId: message.peerId, threadId: message.threadId).startStrict())
        } else if self.chatLocation.peerId == context.account.peerId {
            let counters = self.chatLocation.threadId.map { messages.keepMessageCountersSyncrhonized(peerId: context.account.peerId, threadId: $0) }
                ?? messages.keepMessageCountersSyncrhonized(peerId: context.account.peerId)
            presentationDisposable.add(counters.startStrict())
            presentationDisposable.add(context.engine.stickers.refreshSavedMessageTags(subPeerId: self.chatLocation.threadId.flatMap(PeerId.init)).startStrict())
        }

        var speedToastUntil = 0.0
        presentationDisposable.add((context.account.network.networkSpeedLimitedEvents
        |> deliverOnMainQueue).start(next: { [weak self] event in
            guard let self, CFAbsoluteTimeGetCurrent() > speedToastUntil, self.interactiveReadEnabled, self.page?.isOnScreen == true,
                  self.navigationController?.controller === self.page, self.genericView.window === context.window,
                  Platform.current.application.isActive, context.window.isKeyWindow, context.window.occlusionState.contains(.visible),
                  !LoomModals.has(in: context.window), !LoomPopovers.has(in: context.window) else { return }
            let direction: String
            let factor: Int32
            switch event {
            case let .download(.message(id)):
                guard self.visibleMessageIdsForReading([id]).contains(id) else { return }
                direction = "download"
                factor = context.appConfiguration.getGeneralValue("upload_premium_speedup_download", orElse: 10)
            case .upload:
                direction = "upload"
                factor = context.appConfiguration.getGeneralValue("upload_premium_speedup_upload", orElse: 10)
            }
            guard case let .record(toast)? = ChatControllerToasts.output(["kind": .string("speedLimit"), "event": .string(direction), "factor": .int(Int(factor))]),
                  let title = toast["title"]?.asString, let text = toast["text"]?.asString,
                  let seconds = toast["seconds"]?.asDouble, context.account.network.claimNetworkSpeedLimitToast(for: event) else { return }
            speedToastUntil = CFAbsoluteTimeGetCurrent() + seconds
            _ = LoomToast.present(ToastRequest(text: text, title: title, seconds: seconds, callback: { _ in
                AppActions.perform(.featureShowPremiumBoardingPrompt, context, (context.window, .uploadLimit, true, nil, nil))
            }), for: context.window)
        }))

        if chatInteraction.peerId.namespace == Namespaces.Peer.CloudChannel {
            presentationDisposable.add((context.engine.slowModePendingMessages(chatInteraction.peerId) |> deliverOnMainQueue).start(next: { [weak self] ids in
                self?.chatInteraction.update { $0.updateSlowMode { $0?.withUpdatedSendingIds(ids) } }
            }))
        }

        genericView.history.emptyChecker = { [weak self] items in

            let hasContent = items.contains(where: { item in
                if item is ChatCompactAssistantWidgetItem { return true }
                if let item = item as? ChatHistoryMessageRow, let message = item.message {
                    if let action = message.extendedMedia as? TelegramMediaAction {
                        switch action.action {
                        case .groupCreated:
                            return coreMessageMainPeer(message)?.groupAccess.isCreator == false
                        case .groupMigratedToChannel, .channelMigratedFromGroup:
                            return false
                        default:
                            return true
                        }
                    }
                    return true
                }
                return false
            })

            return !hasContent && self?.genericView.historyLoading != true
        }

        genericView.history.delegate = self

        switch chatLocation() {
        case let .peer(peerId):
            self.peerView.set(context.account.viewTracker.peerView(peerId, updateData: true))
            let _ = context.engine.peers.checkPeerChatServiceActions(peerId: peerId).start()
        case let .thread(data):
            let peerId = mode.isSavedMessagesThread ? PeerId(data.threadId) : data.peerId
            self.peerView.set(context.account.viewTracker.peerView(peerId))
        }

        let isSavedMessagesThread = self.mode.isSavedMessagesThread
        let copyProtectionEnabled = self.peerView.get()
        |> map { view -> Bool in
            guard !isSavedMessagesThread,
                  let peer = view.peers[view.peerId] else {
                return false
            }
            if let cachedUserData = view.cachedData as? CachedUserData {
                return cachedUserData.flags.contains(.copyProtectionEnabled) || cachedUserData.flags.contains(.myCopyProtectionEnabled)
            }
            return peer.isCopyProtectionEnabled
        }
        |> distinctUntilChanged
        |> deliverOnMainQueue
        presentationDisposable.add(copyProtectionEnabled.start(next: { [weak self] enabled in
            self?.genericView.updateCopyProtection(enabled)
        }))

        let currentAccountPeer = self.context.engine.loadedChatPeer(self.context.account.peerId)
        |> map { peer in
            return [SendAsPeer(peer: .init(peer), subscribers: nil, isPremiumRequired: false)]
        }

        let supportsSendAs = self.mode.customChatContents == nil

        let signal: Signal<[SendAsPeer]?, NoError> = peerView.get()
        |> filter { $0.cachedData != nil }
        |> map { peerView -> TelegramChannel? in
            if !supportsSendAs {
                return nil
            }
            guard let channel = peerViewMainPeer(peerView) as? TelegramChannel else { return nil }
            if channel.isSupergroup || channel.isGigagroup {
                let hasDiscussion = (peerView.cachedData as? CachedChannelData)?.linkedDiscussionPeerId.peerId != nil
                return channel.addressName != nil || hasDiscussion ? channel : nil
            } else if case let .broadcast(info) = channel.info, info.flags.contains(.messagesShouldHaveProfiles), channel.isAdmin {
                return channel
            }
            return nil
        } |> distinctUntilChanged |> mapToSignal { channel in
            if let channel = channel {
                return combineLatest(currentAccountPeer, context.engine.peers.sendAsAvailablePeers(peerId: peerId)) |> map { current, peers in
                    var items:[SendAsPeer] = []
                    if !channel.hasPermission(.canBeAnonymous) {
                        items = current
                    }
                    items.append(contentsOf: peers)
                    if items.count == 1, items[0].peer.id == context.peerId {
                        items.removeAll()
                    }
                    return items
                }
            } else {
                return .single(nil)
            }

        } |> deliverOnMainQueue

        presentationDisposable.add(signal.start(next: { [weak self] peers in
            self?.chatInteraction.update({ $0.withUpdatedSendAsPeers(peers) })
        }))

        let layout:Atomic<SplitViewState> = Atomic(value:context.layout)
        presentationDisposable.add(context.layoutValue.start(next: {[weak self] (state) in
            let previous = layout.swap(state)
            if previous != state, self?.navigationController != nil {
                DispatchQueue.main.async {
                    self?.genericView.history.reloadData()
                    self?.updateBubblesBackButton()
                }
            }
        }))

        selectTextController = ChatSelectText(source: genericView.loomHistoryList)

        let lockdownAccount = context.peerId
        presentationDisposable.add(context.engine.data.subscribe(TelegramEngine.EngineData.Item.Contacts.List(includePresences: false)).start(next: { list in
            LockdownContentPolicy.update(account: lockdownAccount, contacts: Set(list.peers.map(\.id)))
        }))
        let refreshLockdown: (Notification) -> Void = { [weak self] _ in
            self?.mutateState { state in
                state.lockdownGeneration = LockdownContentPolicy.generation
            }
        }
        lockdownObservers = [
            NotificationCenter.default.addObserver(forName: LockdownContentPolicy.lockdownChanged, object: nil, queue: .main, using: refreshLockdown),
            NotificationCenter.default.addObserver(forName: LockdownContentPolicy.trustChanged, object: nil, queue: .main, using: refreshLockdown),
        ]

        let maxReadIndex:ValuePromise<MessageIndex?> = ValuePromise()
        var didSetReadIndex: Bool = false
        let hiddenChatsFloor = self.chatInteraction.hiddenChatsFloor
        let hiddenChatsContext = HiddenChatsContext.context(for: context.account)
        let queue = self.queue
        let requestUnreadScroll: () -> Void = { [weak self] in
            self?.pendingUnreadScroll = true
        }

        if let contents = mode.customChatContents {
            presentationDisposable.add((contents.unreadAnchorUpdated |> deliverOnMainQueue).start(next: { [weak self] index in
                maxReadIndex.set(index)
                self?.pendingUnreadScroll = true
            }))
        }

        let chatLocationContextHolder = self.chatLocationContextHolder
        let commentsOpeningView = self.commentsOpeningView
        let openingChatLocation = self.chatLocation

        let historyViewUpdate1 = location.get() |> deliverOn(queue)
        |> mapToSignal { inputLocation -> Signal<(ChatHistoryViewUpdate, TableSavingSide?, ChatHistoryLocationInput, ChatLocation), NoError> in
                let chatLocation = inputLocation.chatLocation
                let location = inputLocation.content

                let additionalData = Self.historyAdditionalData(peerId, location: chatLocation, mode: mode)
                let carriedHistory = commentsOpeningView.swap(nil)
                let initialView: Signal<InitialThreadView, NoError>?
                if let carriedHistory, hiddenChatsFloor == nil,
                   chatLocation == openingChatLocation,
                   !hiddenChatsContext.current.opensWithoutHistory(chatLocation.peerId),
                   case .Initial(Self.initialHistoryCount, nil) = location,
                   inputLocation.tag == nil, inputLocation.keptMessageIds.isEmpty {
                    initialView = carriedHistory.get()
                } else {
                    initialView = nil
                }

                return chatHistoryViewForLocation(location, context: context, chatLocation: chatLocation, fixedCombinedReadStates: { nil }, tag: inputLocation.tag, mode: mode, additionalData: additionalData, chatLocationContextHolder: chatLocationContextHolder, keptMessageIds: inputLocation.keptMessageIds, initialThreadView: initialView) |> beforeNext { viewUpdate in
                    #if DEBUG
                    if ChatHistoryTrace.enabled {
                        ChatHistoryTrace.log("core.update location=\(location) \(ChatController.traceDescription(viewUpdate))")
                    }
                    #endif
                    if hiddenChatsFloor != nil {
                        maxReadIndex.set(nil)
                        didSetReadIndex = true
                        return
                    }
                    switch viewUpdate {
                    case let .HistoryView(view, _, _, _):
                        if !didSetReadIndex {
                            if let index = view.maxReadIndex ?? mode.customChatContents?.maxReadIndex {
                                if let last = view.entries.last, index.id >= last.index.id {
                                    maxReadIndex.set(nil)
                                } else {
                                    maxReadIndex.set(index)
                                }
                                if plainLayout, view.maxReadIndex == nil, let last = view.entries.last, index.id < last.index.id {
                                    DispatchQueue.main.async(execute: requestUnreadScroll)
                                }
                            } else {
                                maxReadIndex.set(view.maxReadIndex)
                            }
                            didSetReadIndex = true
                        }
                    default:
                        maxReadIndex.set(nil)
                    }
                } |> map { view in
                    return (view, location.side, inputLocation, chatLocation)
                }
        }

        let historyViewUpdateId = Atomic<Int>(value: 0)
        let historyViewUpdate = historyViewUpdate1 |> map { update in
            let id = historyViewUpdateId.modify { $0 &+ 1 }
            return (update.0, update.1, update.2, update.3, id)
        }

        let diceCache = context.diceCache
        let animatedEmojiPackGeneration = diceCache.animatedEmojiPackGeneration
        // Use the process-wide cache on `context.reactions` instead of
        // re-running the postbox transaction + Codable+FlatBuffer decode
        // (~15-20ms in release, ~85ms in debug) on every chat-open. The
        // cache emits `.single(nil)` until the catalogue first decodes,
        // then the cached value for every subsequent open.
        let cachedMessageEffects: AvailableMessageEffects? = context.reactions.availableMessageEffects
        let messageEffects: Signal<AvailableMessageEffects?, NoError> = .single(cachedMessageEffects) |> then(context.reactions.messageEffectsValue)

        let savedMessageTags: Signal<SavedMessageTags?, NoError>
        if peerId == self.context.account.peerId {
            savedMessageTags = context.engine.stickers.savedMessageTagData()
        } else {
            savedMessageTags = .single(nil)
        }

        let reactions = context.reactions.stateValue

        let customChannelDiscussionReadState: Signal<MessageId?, NoError>
        if case let .peer(peerId) = chatLocation(), peerId.namespace == Namespaces.Peer.CloudChannel {
            customChannelDiscussionReadState = context.engine.data.subscribe(
                TelegramEngine.EngineData.Item.Peer.CachedData(id: peerId), TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)
            ) |> map { data, peer -> PeerId? in
                guard case let .channel(channel)? = peer, case .broadcast = channel.info,
                      let data = data as? CachedChannelData, case let .known(id) = data.linkedDiscussionPeerId else { return nil }
                return id
            } |> distinctUntilChanged |> mapToSignal { id -> Signal<MessageId?, NoError> in
                guard let id else { return .single(nil) }
                return context.engine.discussionReadId(id)
            }
        } else {
            customChannelDiscussionReadState = .single(nil)
        }

        let customThreadOutgoingReadState: Signal<MessageId?, NoError> = chatLocationValue |> distinctUntilChanged |> mapToSignal { location in
            switch location {
            case .thread:
                return context.chatLocationOutgoingReadState(for: location, contextHolder: chatLocationContextHolder)
            case .peer:
                return .single(nil)
            }
        }
        // Use the stored `self.previousAppearance` instead of a fresh local
        // Atomic. Seed it with the current appearance.
        let previousAppearance = self.previousAppearance
        _ = previousAppearance.swap(appAppearance)
        let firstInitialUpdate:Atomic<Bool> = Atomic(value: true)

        let applyHole:(ChatHistoryLocationInput) -> Void = { [weak self] current in
            guard let `self` = self else { return }
            guard let locationValue = self.locationValue, current == locationValue else {
                return
            }
            guard self.historyView?.locationInput == current else {
                self.setLocation(current.content)
                return
            }
            let reload: () -> Void = { [weak self] in
                guard let self, let locationValue = self.locationValue, current == locationValue, self.historyView?.locationInput == current else { return }
                let visibleRows = self.genericView.history.visibleRows()
                var messageIndex: MessageIndex?
                for i in stride(from: visibleRows.max - 1, to: -1, by: -1) {
                    if let item = self.genericView.history.item(at: i) as? ChatHistoryMessageRow, !item.ignoreAtInitialization, let message = item.message, message.adAttribute == nil {
                        messageIndex = MessageIndex(message)
                        break
                    }
                }
                let shownMessages = self.historyView?.originalView?.entries.map { $0.index } ?? []
                self.setLocation(locationValue.afterHoleChange(visibleAnchor: messageIndex, shownMessages: shownMessages, count: self.requestCount, id: self.takeNextHistoryLocationId()))
            }
            let original = self.historyView?.originalView
            let following = self.genericView.history.followsLiveEdge
            guard following, self.mode == .history, self.mode.customChatContents == nil, self.chatLocation.threadId == nil,
                  self.chatInteraction.hiddenChatsFloor == nil, original?.laterId == nil, let newest = original?.entries.last?.index else {
                reload()
                return
            }
            self.readLiveEdge(above: newest) { [weak self] heldBack in
                if !heldBack.isEmpty {
                    self?.liveEdgeHeldBack.set(.single(heldBack))
                }
                reload()
            }
        }
        let refreshLiveEdge: (MessageIndex) -> Void = { [weak self] newest in
            self?.readLiveEdge(above: newest) { [weak self] heldBack in
                self?.liveEdgeHeldBack.set(.single(heldBack))
            }
        }

        let _searchState: Atomic<SearchMessagesResultState> = Atomic(value: SearchMessagesResultState("", []))

        let updatingMedia = context.account.pendingUpdateMessageManager.updatingMessageMedia
            |> map { value -> [MessageId: ChatUpdatingMessageMedia] in
                return value.filter { $0.key.peerId == peerId }
            }
            |> distinctUntilChanged

        let previousUpdatingMedia = Atomic<[MessageId: ChatUpdatingMessageMedia]?>(value: nil)

        let adMessages:Signal<(fixed: Message?, opportunistic: [Message], version: Int), NoError>
        if let ad = self.adMessages {
            adMessages = ad.allMessages
        } else {
            adMessages = .single((nil, [], 0))
        }

        let appearanceSignals = startAppearanceSignals(chatLocation: chatLocation, plainContent: plainContent)
        let recommendedChannels = appearanceSignals.recommendedChannels
        let counters = appearanceSignals.counters
        let monoforumTopics = appearanceSignals.monoforumTopics

        let forumState = combineLatest(queue: .mainQueue(), monoforumTopics.get(), peerView.get()) |> map { topics, view -> MonoforumUIState? in
            let sidebarMode: Bool
            let legacyBotState: MonoforumUIState?
            if let peer = peerViewMainPeer(view) {
                sidebarMode = peerId == context.peerId || (peer as? TelegramChannel)?.flags.contains(.displayForumAsSidebar) == true || (peer as? TelegramChannel)?.flags.contains(.isMonoforum) == true
                legacyBotState = (peer as? TelegramUser)?.botInfo?.flags.contains(.displayForumAsSidebar) == true ? .vertical : nil
            } else {
                sidebarMode = false
                legacyBotState = nil
            }
            return ChatSidebarKind.resolvedMonoforumState(topicListAvailable: topics != nil, currentState: legacyBotState, savedState: FastSettings.monoforumState(peerId), sidebarMode: sidebarMode)
        } |> distinctUntilChanged(isEqual: { $0 == $1 })

        presentationDisposable.add(forumState.start(next: { [weak self] state in
            self?.mutateState { current in
                current.monoforumState = state
            }
        }))

        if #available(macOS 10.15, *), let walletContext = ChatHistoryUIHooks.shared.walletHooks.walletContext(context) {
            presentationDisposable.add((walletContext.chatFiatRateState
            |> deliverOnMainQueue).start(next: { [weak self] rate in
                self?.mutateState { current in
                    current.walletFiatRate = rate.map { WalletFiatRateProjection(unitsPerGram: $0.unitsPerGram, currencySymbol: $0.currencySymbol) }
                }
            }))
        }

        if #available(macOS 10.15, *) {
            let models = SpeechModels.shared
            let premium = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
            |> map { ($0?._asPeer() as? TelegramUser)?.isPremium ?? false }
            |> distinctUntilChanged
            let assistant = mode.customChatContents?.kind.isAIAssistant == true
            let secretChat = self.chatLocation.peerId.namespace == Namespaces.Peer.SecretChat
            let useLocal: Signal<(preferred: Bool, enabled: Bool), NoError> = combineLatest(models.changes, premium)
            |> map { _, premium -> (preferred: Bool, enabled: Bool) in
                let preferred = assistant || secretChat || models.localVoiceTranscription(isPremium: premium)
                return (preferred, preferred && models.isAvailable)
            }
            |> distinctUntilChanged(isEqual: ==)
            |> deliverOnMainQueue
            presentationDisposable.add(useLocal.start(next: { [weak self] selection in
                guard let self else { return }
                guard let pending = self.uiState.with({ state -> [MessageId]? in
                    guard state.prefersLocalVoiceTranscription != selection.preferred
                            || state.useLocalVoiceTranscription != selection.enabled else { return nil }
                    return state.transribe.compactMap { $0.value == .loading ? $0.key : nil }
                }) else { return }
                for id in pending {
                    self.transcribeDisposable.set(nil, forKey: id)
                }
                if !selection.enabled {
                    let requests = Array(self.localVoiceTranscriptionRequests.values)
                    self.localVoiceTranscriptionRequests.removeAll()
                    requests.forEach { $0.dispose() }
                }
                self.mutateState { state in
                    state.setLocalVoiceTranscription(preferred: selection.preferred, enabled: selection.enabled)
                }
            }))
        }

        presentationDisposable.add(counters.start(next: { [weak self] counters in
            self?.stateStore.updateHeaderCounters(counters)
        }))

        let historyUiState: Signal<State, NoError> = stateStore.value.get() |> filter { $0.presentationResolved } |> distinctUntilChanged(isEqual: { lhs, rhs in
            return lhs.useLocalVoiceTranscription == rhs.useLocalVoiceTranscription &&
                lhs.prefersLocalVoiceTranscription == rhs.prefersLocalVoiceTranscription &&
                lhs.localVoiceTranscriptions == rhs.localVoiceTranscriptions &&
                lhs.topicCreatorId == rhs.topicCreatorId &&
                lhs.translate?.canTranslate == rhs.translate?.canTranslate &&
                lhs.translate?.translate == rhs.translate?.translate &&
                lhs.translate?.to == rhs.translate?.to &&
                lhs.translate?.result == rhs.translate?.result &&
                lhs.translate?.transcriptionResult == rhs.translate?.transcriptionResult &&
                lhs.translate?.summarizeResult == rhs.translate?.summarizeResult &&
                lhs.storyState?.maxReadId == rhs.storyState?.maxReadId &&
                lhs.presentation == rhs.presentation &&
                lhs.quoteRevealed == rhs.quoteRevealed &&
                lhs.detailsExpanded == rhs.detailsExpanded &&
                lhs.codeSyntaxes == rhs.codeSyntaxes &&
                lhs.peerStatus == rhs.peerStatus &&
                (lhs.commonGroups == rhs.commonGroups || lhs.peerStatus?.phoneCountry == nil) &&
                lhs.monoforumState == rhs.monoforumState &&
                lhs.walletFiatRate == rhs.walletFiatRate &&
                lhs.lockdownGeneration == rhs.lockdownGeneration
        })

        let historyPeerView = peerView.get() |> distinctUntilChanged(isEqual: { lhsView, rhsView in
            let lhsPeer = peerViewMainPeer(lhsView)
            let rhsPeer = peerViewMainPeer(rhsView)
            if let lhsPeer, let rhsPeer {
                if !lhsPeer.isEqual(rhsPeer) {
                    return false
                }
            } else if (lhsPeer == nil) != (rhsPeer == nil) {
                return false
            }
            return cachedPeerDataIsEqual(lhsView.cachedData, rhsView.cachedData)
        })

        let previousHistoryViewUpdateId = Atomic<Int?>(value: nil)
        let historyPeer = self.historyPeer
        let hiddenChatsInHistory: Bool
        switch mode {
        case .history, .thread:
            hiddenChatsInHistory = true
        default:
            hiddenChatsInHistory = false
        }
        let hiddenChatsMainMessages: Signal<[Message], NoError>
        if hiddenChatsFloor != nil, case .history = mode, case .peer = chatLocation() {
            hiddenChatsMainMessages = hiddenChatsContext.mainMessages(peerId: peerId)
        } else {
            hiddenChatsMainMessages = .single([])
        }
        let historyWithAnimatedEmoji = combineLatest(queue: queue, combineLatest(historyViewUpdate, hiddenChatsMainMessages), animatedEmojiPackGeneration)
        |> map { updateAndMainMessages, _ in
            var keys = Set<String>()
            func insertKey(_ message: Message) {
                if let key = animatedEmojiStickerCandidateKey(message) {
                    keys.insert(key)
                }
            }
            if context.sharedContext.baseSettings.bigEmoji {
                if case let .HistoryView(view, _, _, initialData) = updateAndMainMessages.0.0 {
                    view.entries.forEach { insertKey($0.message) }
                    initialData.cachedDataMessages?.values.forEach { $0.forEach(insertKey) }
                }
                updateAndMainMessages.1.forEach(insertKey)
            }
            return diceCache.animatedEmojies(forMessageKeys: keys)
            |> take(1)
            |> map { items in
                return (updateAndMainMessages, items)
            }
        }
        |> SwiftSignalKit.queue
        let historyTheme = coalescedOnMainTurn(combineLatest(queue: .mainQueue(), appearanceSignal, historyUiState))
        let historyOverlay: Signal<HistoryOverlay, NoError> = stateStore.value.get() |> filter { $0.presentationResolved } |> map { HistoryOverlay($0) } |> distinctUntilChanged
        let structuralGeneration = Atomic<Int>(value: 0)
        let historyGeneration = Atomic<Int>(value: 0)
        let lastOverlayStep = Atomic<(generation: Int, overlay: HistoryOverlay)?>(value: nil)
        let lastProjection = Atomic<ChatHistoryProjectionStamp?>(value: nil)
        let historyStructure = combineLatest(queue: queue,
                                                  historyWithAnimatedEmoji |> map { (historyGeneration.modify { $0 + 1 }, $0) },
                                                  historyTheme,
                                                  maxReadIndex.get(),
                                                  searchState.get(),
                                                  messageEffects,
                                                  savedMessageTags,
                                                  customChannelDiscussionReadState,
                                                  customThreadOutgoingReadState,
                                                  updatingMedia,
                                                  adMessages,
                                                  reactions,
                                                  historyPeerView,
                                                  recommendedChannels
    ) |> map { values in
            (structuralGeneration.modify { $0 + 1 }, values)
        }
        let visibleHistoryRows: () -> NSRange? = { [weak self] in
            self?.genericView.history.visibleRows()
        }
        let liveEdgeHeldBack = self.liveEdgeHeldBack
        let historyViewTransition = combineLatest(queue: queue, historyStructure, historyOverlay, liveEdgeHeldBack.get()) |> mapToQueue { structure, overlay, heldBack -> Signal<(ChatHistoryTransition, ChatHistoryCombinedInitialData, Bool, ChatHistoryView, ChatHistoryOpeningPosition?), NoError> in
            let (generation, values) = structure
            let ((historyGenerationValue, historyAndAnimatedEmoji), historyTheme, maxReadIndex, searchState, messageEffects, savedMessageTags, customChannelDiscussionReadState, customThreadOutgoingReadState, updatingMedia, adMessages, reactions, peerView, recommendedChannels) = values
            let (appearance, uiState) = historyTheme
            let previousOverlayStep = lastOverlayStep.swap((generation, overlay))
            let overlayChangedIds = previousOverlayStep.flatMap { $0.generation == generation ? overlay.changedIds(from: $0.overlay) : nil }
            let projectionStamp = ChatHistoryProjectionStamp(generation: generation, historyGeneration: historyGenerationValue, timeDifference: context.timeDifference, emojiKeys: Set(historyAndAnimatedEmoji.1.keys))
            let previousProjection = lastProjection.swap(projectionStamp)
            let onlyHistoryChanged = previousProjection.map { $0.precedesHistoryOnlyStep(projectionStamp) } == true && previousOverlayStep?.overlay == overlay
            let updateAndMainMessages = historyAndAnimatedEmoji.0
            let animatedEmojiStickers = historyAndAnimatedEmoji.1
            let update = updateAndMainMessages.0
            let hiddenMainMessages = updateAndMainMessages.1

            let pollAnswersLoading = overlay.pollAnswers
            let threadLoading = overlay.threadLoading
            let chatLocation = update.3
            let chatTheme = uiState.presentation
            let searchStateUpdated = _searchState.swap(searchState) != searchState

            let isNewHistoryViewUpdate = previousHistoryViewUpdateId.swap(update.4) != update.4
            let currentPeer = peerView.peers[peerView.peerId]
            _ = historyPeer.swap(currentPeer)
            let isLoading: Bool
            let view: MessageHistoryView?
            let initialData: ChatHistoryCombinedInitialData
            let reportedUpdateType: ChatHistoryViewUpdateType
            let scrollPosition: ChatHistoryViewScrollPosition?
            switch update.0 {
            case let .Loading(data, ut):
                view = nil
                initialData = data
                isLoading = true
                reportedUpdateType = ut
                scrollPosition = nil
            case let .HistoryView(_view, _type, _scrollPosition, _initialData):
                initialData = _initialData
                view = _view
                isLoading = chatHistoryViewAwaitsMessages(_view, location: chatLocation, peer: currentPeer)
                reportedUpdateType = _type
                scrollPosition = searchStateUpdated || !isNewHistoryViewUpdate ? nil : _scrollPosition

            }

            var updateType = isNewHistoryViewUpdate ? reportedUpdateType : .Generic(type: .Generic)
            if let updatedValue = previousUpdatingMedia.swap(updatingMedia), updatingMedia != updatedValue {
                updateType = .Generic(type: .Generic)
            }

            if case .Generic(.FillHole) = customChatContents == nil ? reportedUpdateType : updateType {
                if isNewHistoryViewUpdate {
                    DispatchQueue.main.async {
                        applyHole(update.2)
                    }
                }
                if heldBack.isEmpty || isNewHistoryViewUpdate {
                    return .complete()
                }
            }

            // The stored Atomic is `Appearance?`; the only time it's nil is
            // after `cleanup()` nulled it (controller is being torn down).
            // Fall back to `appearance` itself in that case — comparing
            // against the just-emitted value yields no theme change, which
            // is the correct behaviour during shutdown.
            let pAppearance = previousAppearance.swap(appearance) ?? appearance
            let themeChanged = pAppearance.presentation != appearance.presentation
            var prepareOnMainQueue = themeChanged
            if case .Initial = updateType {
                prepareOnMainQueue = firstInitialUpdate.swap(isLoading) || prepareOnMainQueue
            }

            let timeDifference = context.timeDifference
            let bigEmojiEnabled = context.sharedContext.baseSettings.bigEmoji

            var ranks: CachedChannelAdminRanks?
            if let view = view {
                for additionalEntry in view.additionalData {
                    if case let .cacheEntry(id, data) = additionalEntry {
                        if id == cachedChannelAdminRanksEntryId(peerId: peerId), let data = data?.get(CachedChannelAdminRanks.self)  {
                            ranks = data
                        }
                        break
                    }
                }
            }

            let proccesedView:ChatHistoryView
            if let view = view {
                if currentPeer?.isRestrictedChannel(context.contentSettings) == true {
                    proccesedView = ChatHistoryView(originalView: view, filteredEntries: [], theme: chatTheme, locationInput: update.2)
                } else {
                    let msgEntries: [MessageHistoryEntry]
                    if hiddenChatsFloor != nil, !hiddenChatsInHistory {
                        msgEntries = []
                    } else if let floor = hiddenChatsFloor {
                        var visible = view.entries.filter { hiddenChatsContext.isVisibleWithoutHistory($0.message, floor: floor) }
                        let shownIds = Set(visible.map { $0.message.id })
                        let earliest = view.entries.first?.index
                        let older = hiddenMainMessages.filter { message in
                            return !shownIds.contains(message.id) && earliest.map { message.index < $0 } ?? true
                        }
                        if !older.isEmpty {
                            visible = (older.map { MessageHistoryEntry(message: $0, isRead: true, location: nil, monthLocation: nil, attributes: MutableMessageHistoryEntryAttributes(authorIsContact: false)) } + visible).sorted(by: { $0.index < $1.index })
                        }
                        msgEntries = visible.map { entry in
                            guard let reply = entry.message.attributes.first(where: { $0 is ReplyMessageAttribute }) as? ReplyMessageAttribute else {
                                return entry
                            }
                            if let replied = entry.message.associatedMessages[reply.messageId], hiddenChatsContext.isVisibleWithoutHistory(replied, floor: floor) {
                                return entry
                            }
                            let message = entry.message.withUpdatedAttributes(entry.message.attributes.filter { !($0 is ReplyMessageAttribute) && !($0 is QuotedReplyMessageAttribute) })
                            return MessageHistoryEntry(message: message, isRead: entry.isRead, location: entry.location, monthLocation: entry.monthLocation, attributes: entry.attributes)
                        }
                        let session = view.entries.filter { $0.message.timestamp >= floor }
                        if let latest = session.map({ $0.message.timestamp }).max() {
                            hiddenChatsContext.noteMainSession(peerId: peerId, floor: floor, latest: latest)
                            hiddenChatsContext.noteMainMessages(session.map { $0.message.id })
                        }
                    } else if customChatContents == nil, view.laterId == nil, !heldBack.isEmpty,
                              let newest = view.entries.last?.index, let start = heldBack.firstIndex(where: { $0.index > newest }) {
                        msgEntries = view.entries + heldBack[start...]
                        if isNewHistoryViewUpdate {
                            Queue.mainQueue().async { refreshLiveEdge(newest) }
                        }
                    } else {
                        msgEntries = view.entries
                        if !heldBack.isEmpty {
                            Queue.mainQueue().async { liveEdgeHeldBack.set(.single([])) }
                        }
                    }

                    let topMessages: [Message]?
                    if case let .thread(data) = chatLocation, mode.isThreadMode, view.earlierId == nil, !view.isLoading, !view.holeEarlier {
                        topMessages = initialData.cachedDataMessages?[data.effectiveTopId]
                    } else {
                        topMessages = nil
                    }

                    var ads:(fixed: Message?, opportunistic: [Message]) = (fixed: nil, opportunistic: [])

                    let peer = peerViewMainPeer(peerView)
                    let commentDiscussionGroupId = mode != .scheduled && !chatInteraction.isLogInteraction
                        ? linkedDiscussionGroupId(peer: peer, cachedData: peerView.cachedData)
                        : nil

                    if !view.isLoading && view.laterId == nil, peer?.isChannel == true {
                        ads = (fixed: adMessages.fixed, opportunistic: adMessages.opportunistic)
                    }

                    let includeJoin = mode == .history || (mode == .preview && chatLocation.threadId == nil)

                    let shownReadIndex = customChatContents != nil && maxReadIndex.flatMap { index in msgEntries.first.map { index < $0.index } } == true ? nil : maxReadIndex
                    let patched: (entries: [ChatWrappedEntry], base: ChatHistoryView, positions: [Int])? = !heldBack.isEmpty ? nil : overlayChangedIds.flatMap { ids in
                        guard let previous = previousView.with({ $0 }), previous.originalView === view, previous.theme === chatTheme else {
                            return nil
                        }
                        var positions: [Int] = []
                        var entries = previous.filteredEntries
                        for (position, wrapped) in previous.filteredEntries.enumerated() {
                            if let entry = wrapped.entry.withUpdatedMessageData(for: ids, overlay.data(for:_:)) {
                                entries[position] = wrapped.withUpdatedEntry(entry)
                                positions.append(position)
                            }
                        }
                        return (entries, previous, positions)
                    }
                    let project: (ChatHistoryViewPatch.Slice) -> [ChatWrappedEntry] = { slice in
                        let atStart = slice.atStart
                        let atEnd = slice.atEnd
                        return messageEntries(slice.entries, location: chatLocation, maxReadIndex: view.isAnchorOnlyWhileLoading || hiddenChatsFloor != nil ? nil : shownReadIndex, dayGrouping: customChatContents == nil, renderType: chatTheme.bubbled && !plainContent ? .bubble : .list, includeBottom: atEnd, timeDifference: timeDifference, ranks: ranks, pollAnswersLoading: pollAnswersLoading, threadLoading: threadLoading, groupingPhotos: true, autoplayMedia: initialData.autoplayMedia, searchState: searchState, animatedEmojiStickers: bigEmojiEnabled ? animatedEmojiStickers : [:], topFixedMessages: atStart ? topMessages : nil, customChannelDiscussionReadState: customChannelDiscussionReadState, customThreadOutgoingReadState: customThreadOutgoingReadState, addRepliesHeader: atStart && peerId == repliesPeerId && view.earlierId == nil, addWelcomeMessagesHeader: atStart && customChatContents?.kind == .welcomeMessages, updatingMedia: updatingMedia, adMessage: atEnd ? ads.fixed : nil, dynamicAdMessages: atEnd ? ads.opportunistic : [], chatTheme: chatTheme, reactions: reactions, transribeState: overlay.transribe, useLocalVoiceTranscription: uiState.useLocalVoiceTranscription, prefersLocalVoiceTranscription: uiState.prefersLocalVoiceTranscription, localVoiceTranscriptions: uiState.localVoiceTranscriptions, topicCreatorId: uiState.topicCreatorId, mediaRevealed: overlay.mediaRevealed, translate: uiState.translate, storyState: uiState.storyState, peerStoryStats: view.peerStoryStats, cachedData: peerView.cachedData, peer: peer, recommendedChannels: atEnd ? recommendedChannels : nil, includeJoin: atEnd && includeJoin, laterId: atEnd ? view.laterId : nil, automaticDownload: initialData.autodownloadSettings, savedMessageTags: savedMessageTags, contentSettings: context.contentSettings, codeSyntaxData: uiState.codeSyntaxes.values, messageEffects: messageEffects, factCheckRevealed: overlay.factCheck, solutionRevealed: overlay.solutionRevealed, quoteRevealed: uiState.quoteRevealed, detailsExpanded: uiState.detailsExpanded, peerStatus: uiState.peerStatus, commonGroups: uiState.commonGroups, monoforumState: uiState.monoforumState, accountPeerId: context.peerId, contentConfig: context.contentConfig, walletFiatRate: uiState.walletFiatRate, bubbleRuns: ChatHistoryMetrics.current.bubbleRuns).map { entry in
                        if customChatContents?.kind.isAIAssistant == true, entry.renderType == .list, let message = entry.message, !message.flags.contains(.Incoming) {
                            return entry.withUpdatedRenderType(.bubble)
                        }
                        return entry
                    }.map { ChatWrappedEntry(appearance: AppearanceWrapperEntry(entry: $0, appearance: appearance), tag: view.tag, commentDiscussionGroupId: commentDiscussionGroupId) }
                    }
                    let canPatchView = patched == nil && heldBack.isEmpty && onlyHistoryChanged
                        && hiddenChatsFloor == nil && customChatContents == nil
                    let viewPatched: (entries: [ChatWrappedEntry], base: ChatHistoryView, positions: [Int])? = canPatchView ? previousView.with({ $0 }).flatMap { previous in
                        guard let old = previous.originalView, previous.theme === chatTheme, previous.locationInput == update.2,
                              let candidates = ChatHistoryViewPatch.candidates(from: old, to: view, ranksEntryId: cachedChannelAdminRanksEntryId(peerId: peerId), patchesReads: customThreadOutgoingReadState == nil && customChannelDiscussionReadState == nil) else {
                            return nil
                        }
                        guard let result = ChatHistoryViewPatch.apply(candidates: candidates.indices, reads: candidates.reads, view: view, previous: previous.filteredEntries, project: project) else {
                            return nil
                        }
                        return (result.entries, previous, result.positions)
                    } : nil
                    let tailPatched: (entries: [ChatWrappedEntry], base: ChatHistoryView, cut: Int)? = canPatchView && viewPatched == nil ? previousView.with({ $0 }).flatMap { previous in
                        guard let old = previous.originalView, previous.theme === chatTheme, previous.locationInput == update.2,
                              let appended = ChatHistoryViewPatch.appended(from: old, to: view, ranksEntryId: cachedChannelAdminRanksEntryId(peerId: peerId)),
                              let result = ChatHistoryViewPatch.applyAppend(appended, view: view, previous: previous.filteredEntries, project: project) else {
                            return nil
                        }
                        return (result.entries, previous, result.cut)
                    } : nil
                    if let tailPatched {
                        proccesedView = ChatHistoryView(originalView: view, filteredEntries: tailPatched.entries, theme: chatTheme, locationInput: update.2, tail: (tailPatched.base, tailPatched.cut))
                    } else if let patched = patched ?? viewPatched {
                        proccesedView = ChatHistoryView(originalView: view, filteredEntries: patched.entries, theme: chatTheme, locationInput: update.2, patch: (patched.base, patched.positions))
                    } else {
                        let entries = project(ChatHistoryViewPatch.Slice(entries: msgEntries, atStart: true, atEnd: true))
                        proccesedView = ChatHistoryView(originalView: view, filteredEntries: entries, theme: chatTheme, locationInput: update.2)
                    }
                }
            } else {
                proccesedView = ChatHistoryView(originalView: nil, filteredEntries: [], theme: chatTheme, locationInput: update.2)
            }

            let previous = previousView.swap(proccesedView)
            let size = atomicSize.with { $0 }
            let preparesOpeningText = drawsHistoryText && prepareOnMainQueue
                && pAppearance.presentation == appearance.presentation
                && previous?.filteredEntries.isEmpty != false
                && !isLoading
                && (opensAtUnreadOrRestoredPosition(scrollPosition)
                    ? canPrepareOpeningTextOffMain(proccesedView.filteredEntries, size: size, entryLimit: 104)
                    : scrollPosition == nil && canPrepareOpeningTextOffMain(proccesedView.filteredEntries, size: size, entryLimit: 56))
            return prepareEntries(from: previous, to: proccesedView, timeDifference: timeDifference, initialSize: size, interaction: chatInteraction, scrollPosition: scrollPosition, reason: updateType, liveUpdate: true, side: update.1, messagesViewQueue: queue, preparesOpeningText: preparesOpeningText, visibleRows: themeChanged ? visibleHistoryRows : nil) |> map { transition, openingPosition in
                return (transition, initialData, isLoading, proccesedView, openingPosition)
            } |> runOn(prepareOnMainQueue && !preparesOpeningText ? Queue.mainQueue() : queue)

        } |> deliverOnMainQueue

        let appliedTransition = historyViewTransition |> map { [weak self] transition, initialData, isLoading, proccesedView, openingPosition in
            guard let self else { return }
            let scheduledRemovals = self.scheduledRemovals(transition)
            self.applyTransition(transition, initialData: initialData, isLoading: isLoading, processedView: proccesedView, openingPosition: openingPosition)
            self.applyModePolicy(transition, removed: scheduledRemovals)
        }

        self.historyDisposable.set(appliedTransition.start())

        let count = Self.initialHistoryCount
        let location:ChatHistoryLocation

        if case let .thread(data) = chatLocation(), case let .lowerBoundMessage(index) = data.initialAnchor {
            location = .Scroll(index: .message(index), anchorIndex: .message(index), sourceIndex: .message(index), scrollPosition: .up(false), count: count, animated: false)
        } else if case .peer = chatLocation(), self.chatInteraction.hiddenChatsFloor != nil {
            location = .Scroll(index: .upperBound, anchorIndex: .upperBound, sourceIndex: .upperBound, scrollPosition: .down(false), count: 200, animated: false)
        } else if let focusTarget = self.focusTarget {
            let messageId = focusTarget.messageId
            location = .InitialSearch(location: .id(messageId, focusTarget.string, focusTarget.range), count: count, cachedAnchor: focusTarget.cachedAnchor)
            genericView.history.positionBridge.openingTarget = { item in
                (item as? ChatHistoryMessageRow)?.messages.contains(where: { $0.id == messageId }) == true
            }
            if case .peer = chatLocation() {
                genericView.history.defersFocusUntilAppear = true
            }
        } else {
            location = .Initial(count: count, scrollPosition: nil)
        }
        let id = self.takeNextHistoryLocationId()

        let initialChatLocation: ChatLocation
        if case let .openTopic(thread) = self.chatInteraction.presentation.initialAction {
            initialChatLocation = .thread(thread)
        } else {
            initialChatLocation = self.chatLocation
        }
        self.setLocation(.init(content: location, chatLocation: initialChatLocation, tag: self.mode.tagMask.flatMap { .tag($0) }, id: id))
        self.chatInteraction.update({
            $0.withUpdatedChatLocation(initialChatLocation)
        })

        var canRead: Signal<Bool, NoError>
        if let isLocked = ChatUIHooks.shared.appIsLocked() {
            canRead = isLocked
            |> map { !$0 }
        } else {
            canRead = .single(true)
        }
        canRead = combineLatest(canRead, page.isKeyWindow.get(), chatCoveringModalSignal(context.window)) |> map { $0 && $1 && !$2 }
        if self.chatInteraction.hiddenChatsFloor != nil {
            let hiddenUnread = HiddenChatsContext.context(for: context.account).hasUnread(peerId: self.chatLocation.peerId)
            canRead = combineLatest(canRead, hiddenUnread) |> map { $0 && !$1 }
        }
        if self.mode == .preview {
            canRead = .single(false)
        }

        self.presentationDisposable.add((canRead |> distinctUntilChanged |> deliverOnMainQueue).start(next: { [weak self] canRead in
            guard let self else { return }
            self.interactiveReadEnabled = canRead
            self.updateInteractiveReading()
            if canRead {
                self.genericView.history.notifyScrollHandlers()
            }
        }))

        let previousMaxIncomingMessageIdByNamespace = Atomic<[MessageId.Namespace: MessageIndex]>(value: [:])

        let readHistory = combineLatest(self.maxVisibleIncomingMessageIndex.get(), canRead, self.chatLocationValue |> distinctUntilChanged, self.peerView.get())
            |> deliverOnMainQueue
            |> map { messageIndex, canRead, chatLocation, view in
                guard messageIndex.id.peerId != PeerId(0) else {
                    return
                }
                let peer = view.peers[chatLocation.peerId]
                guard chatHistoryKeepsReadState(peer: peer, chatLocation: chatLocation) else {
                    let _ = previousMaxIncomingMessageIdByNamespace.swap([:])
                    return
                }
                if canRead && !chatHasCoveringModal(context.window) {
                    var apply = false
                    let _ = previousMaxIncomingMessageIdByNamespace.modify { dict in
                        let previousIndex = dict[messageIndex.id.namespace]
                        if previousIndex == nil || previousIndex! < messageIndex {
                            apply = true
                            var dict = dict
                            dict[messageIndex.id.namespace] = messageIndex
                            return dict
                        }
                        return dict
                    }
                    if apply {
                        ChatUIHooks.shared.clearNotifies(chatLocation.peerId, messageIndex.id)
                        context.applyMaxReadIndex(for: chatLocation, contextHolder: chatLocationContextHolder, messageIndex: messageIndex)
                    }
                }
        }

        self.presentationDisposable.add(readHistory.start())

        installHistoryInteractions()

        installDeletionActions(chatLocation: chatLocation)

        installMentionsReactionsActions(chatLocation: chatLocation)
        installEditingActions()

        installScreenEffectsActions()

        installFocusActions()

        installPollsActions()
        installStoriesActions()

        installTranslationActions()

        installAttachmentsActions()

        installMessageActionsActions()
        installChatMembershipActions()
        installSendingActions(makePeerId: makePeerId, makeThreadId64: makeThreadId64, takePaidMessageStars: takePaidMessageStars, takeReplyId: takeReplyId, threadId64: threadId64)

        installMessageBlocksActions()

        installPinnedActions(chatLocation: chatLocation)
        installDiceActions()

        installMonoforumActions()
        chatInteraction.updateChatLocationThread = { [weak self] threadId in
            guard let self else {
                return
            }
            self.updateChatLocationThreadDisposable.set(nil)
            self.cancelMessageFocus()

            if self.chatLocation.threadId == threadId {
                self.scrollup()
                return
            }

            let isMonoforum = self.chatInteraction.isMonoforum

            let carriesComposer = self.carryComposerOnThreadSwitch
            self.carryComposerOnThreadSwitch = false
            if !carriesComposer {
                self.chatInteraction.saveState(true, detached: true)
            }
            let storedComposer: Signal<ChatInterfaceState?, NoError>
            if carriesComposer {
                storedComposer = .single(nil)
            } else {
                storedComposer = context.engine.peers.getOpaqueChatInterfaceState(peerId: peerId, threadId: threadId) |> map { state in
                    return ChatInterfaceState.parse(state, peerId: peerId, threadId: threadId, context: context)
                }
            }
            let switchTo: (ChatLocation, ChatInterfaceState?) -> Void = { [weak self] location, stored in
                self?.chatInteraction.update({ present in
                    let present = present.withUpdatedChatLocation(location).updatedInterfaceState { current in
                        return composerAfterTopicSwitch(current: current, stored: stored, carriesComposer: carriesComposer)
                    }
                    return carriesComposer ? present : present.withoutSelectionState()
                })
            }

            didSetReadIndex = false
            self.updateMaxVisibleReadIncomingMessageIndex(MessageIndex.absoluteLowerBound())
            _ = previousMaxIncomingMessageIdByNamespace.swap([:])
            _ = chatLocationContextHolder.swap(nil)

            let location: ChatLocation?
            if let threadId {
                if isMonoforum {
                    location = .makeSaved(peerId, threadId: threadId, isMonoforum: isMonoforum)
                } else if threadId == Message.newTopicThreadId {
                    location = .thread(ChatReplyThreadMessage(peerId: peerId, threadId: threadId, channelMessageId: nil, isChannelPost: false, isForumPost: false, isMonoforumPost: false, maxMessage: nil, maxReadIncomingMessageId: nil, maxReadOutgoingMessageId: nil, unreadCount: 0, initialFilledHoles: .init(), initialAnchor: .automatic, isNotAvailable: false))
                } else {
                    location = nil
                }
            } else {
                location = .peer(peerId)
            }
            if let location {
                self.updateChatLocationThreadDisposable.set((storedComposer |> deliverOnMainQueue).start(next: { stored in
                    switchTo(location, stored)
                }))
            } else if let threadId {
                let message = context.engine.messages.fetchChannelReplyThreadMessage(messageId: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: Int32(clamping: threadId)), atMessageId: nil)
                self.updateChatLocationThreadDisposable.set((combineLatest(message, storedComposer |> castError(FetchChannelReplyThreadMessageError.self)) |> deliverOnMainQueue).start(next: { message, stored in
                    switchTo(.thread(message), stored)
                }))
            }
        }

        installPeerSafetyActions()

        installNoticesActions()

        installSelectionActions()
        installPeerInfoActions()
        var currentThreadId: MessageId?

        chatInteraction.openReplyThread = { [weak self] messageId, isChannelPost, modalProgress, mode in
            let progress = LoomSpinnerBinding.current ?? (modalProgress ? self?.chatInteraction.messageProgress(messageId) : nil)
            let subject: ThreadSubject = isChannelPost ? .channelPost(messageId) : .groupMessage(messageId)
            let resolved = fetchAndPreloadReplyThreadInfo(context: context, subject: subject, preload: !isChannelPost)
            |> take(1)
            |> deliverOnMainQueue
            |> mapToSignal { [weak self] result -> Signal<LoomScreenController, FetchChannelReplyThreadMessageError> in
                guard self != nil else { return .complete() }
                let updatedMode: ReplyThreadMode = result.isChannelPost ? .comments(origin: mode.originId) : .replies(origin: mode.originId)
                let controller = ChatController.makePage(
                    context: context, chatLocation: .thread(result.message), mode: .thread(mode: updatedMode),
                    focusTarget: isChannelPost ? nil : .init(messageId: mode.originId), initialAction: nil, chatLocationContextHolder: result.contextHolder
                )
                if isChannelPost, result.isChannelPost, !result.message.isNotAvailable, let opening = ChatController.binding(controller)?.preloadOpeningComments() {
                    return (opening |> map { _ in controller }) |> castError(FetchChannelReplyThreadMessageError.self)
                }
                return .single(controller)
            }
            let delivered = resolved |> deliverOnMainQueue
            let signal = modalProgress ? withLoomSpinner(delivered, progress: progress, window: context.window) : delivered

            currentThreadId = mode.originId

            let setThreadLoading: (MessageId?) -> Void = { [weak self] messageId in
                self?.mutateState { state in
                    state.threadLoading = messageId
                }
            }
            delay(0.2, closure: {
                if currentThreadId == mode.originId {
                    setThreadLoading(mode.originId)
                }
            })

            self?.loadThreadDisposable.set(signal.start(next: { [weak self] controller in
                setThreadLoading(nil)
                currentThreadId = nil
                guard let self, let navigation = self.navigationController,
                      !isChannelPost || navigation.controller === self.page else { return }
                ChatController.binding(controller)?.applyHiddenChatsCommentsFloor()
                navigation.push(controller)
            }, error: { error in
                setThreadLoading(nil)
                currentThreadId = nil

                switch error {
                case .generic:
                    LoomAppUI.info(L.chat.discussionMessageDeleted, for: context.window)
                }
            }))
        }

        installNavigationActions(chatLocation: chatLocation)

        let pinnedAndInitialData = startPinnedAndInitialData(chatLocation: chatLocation)
        let chatLocationValue = pinnedAndInitialData.chatLocationValue
        let topPinnedMessage = pinnedAndInitialData.topPinnedMessage
        let initialData = pinnedAndInitialData.initialData

        let first:Atomic<Bool> = Atomic(value: true)

        let availableGroupCall: Signal<GroupCallPanelData?, NoError>
        switch self.mode {
        case .history, .thread:
            availableGroupCall = ChatUIHooks.shared.getGroupCallPanelData(context, peerId)
        default:
            availableGroupCall = .single(nil)
        }

        let attach = context.engine.messages.attachMenuBotsUpdates()

        let threadInfo = chatLocationValue |> mapToSignal { location -> Signal<MessageHistoryThreadData?, NoError> in
            guard case let .thread(data) = location else { return .single(nil) }
            return context.engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.ThreadInfo(peerId: peerId, threadId: data.threadId))
                |> deliverOnMainQueue
        } |> beforeNext { [weak self] info in
            _ = self?.uiState.modify { state in
                var state = state
                state.topicCreatorId = info?.author
                return state
            }
        }

        let isFirst = Atomic(value: true)

        let tagsAndFiles: Signal<([SavedMessageTags.Tag], [Int64 : TelegramMediaFile]), NoError>
        if peerId == context.peerId {
            tagsAndFiles = combineLatest(context.engine.data.subscribe(
                TelegramEngine.EngineData.Item.Messages.SavedMessageTagStats(peerId: context.account.peerId, threadId: threadId64())
            )
            |> distinctUntilChanged
            |> mapToSignal { tags -> Signal<([MessageReaction.Reaction: Int], [Int64: TelegramMediaFile]), NoError> in
                var customFileIds: [Int64] = []
                for case let .custom(fileId) in tags.keys {
                    customFileIds.append(fileId)
                }

                return context.engine.stickers.resolveInlineStickers(fileIds: customFileIds)
                |> map { files in
                    return (tags, files)
                }
            }, context.engine.stickers.savedMessageTagData()) |> map { tagsAndFiles, savedMessageTags in
                var result: [SavedMessageTags.Tag] = []
                let tags = tagsAndFiles.0
                let files = tagsAndFiles.1
                for (reaction, count) in tags {
                    let title = savedMessageTags?.tags.first(where: { $0.reaction == reaction })?.title
                    result.append(.init(reaction: reaction, title: title, count: count))
                }
                result = result.sorted(by: { lhs, rhs in
                    if lhs.count != rhs.count {
                        return lhs.count > rhs.count
                    }
                    return lhs.reaction < rhs.reaction

                })
                return (result, files)
            }
        } else {
            tagsAndFiles = .single(([], [:]))
        }

        let shortcuts: Signal<ShortcutMessageList?, NoError>
        if peerId.namespace == Namespaces.Peer.CloudUser {
            shortcuts = context.engine.accountData.shortcutMessageList(onlyRemote: true) |> map(Optional.init)
        } else {
            shortcuts = .single(nil)
        }

        let savedChatsAsTopics = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.DisplaySavedChatsAsTopics())

        let connectedBot: Signal<ChatBotManagerData?, NoError>
        if mode == .history, peerId.namespace == Namespaces.Peer.CloudUser {
            connectedBot = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.ChatManagingBot(id: peerId))
            |> distinctUntilChanged
            |> mapToSignal { settings -> Signal<ChatBotManagerData?, NoError> in
                guard let settings else {
                    return .single(nil)
                }
                return context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: settings.id))
                |> map { peer in
                    peer.map { ChatBotManagerData(peer: $0, settings: settings) }
                }
            }
            |> distinctUntilChanged
        } else {
            connectedBot = .single(nil)
        }

        presentationDisposable.add((peerView.get() |> take(1) |> deliverOnMainQueue).start(next: { [weak self] postboxView in
            self?.genericView.bubblesView.update(postboxView, story: nil, counters: .init(), animated: false)
        }))

        let updaterPromise: Promise<Any> = Promise(Void())

        if case let .customLink(contents) = mode {
            contents.interfaceUpdate = {
                updaterPromise.set(.single(Void()))
            }
        }

        let deferSavedMessagesIndex = mode == .history && !inheritedSidebarOpen
        let chatIsVisible = page.viewOnStage |> filter { $0 } |> take(1)
        let hidesTopics = self.chatInteraction.hiddenChatsFloor != nil
        monoforumTopics.set(self.peerView.get() |> map { peerView -> PeerViewTuple? in
            if let peer = peerViewMainPeer(peerView) {
                return PeerViewTuple(peer: peer, monoforumPeer: peerViewMonoforumMainPeer(peerView), cachedData: peerView.cachedData)
            } else {
                return nil
            }
        } |> distinctUntilChanged |> mapToQueue { tuple in
            let savedItems: (PeerId) -> Signal<[EngineChatList.Item]?, NoError> = { id in combineLatest(chatListViewForLocation(chatListLocation: .savedMessagesChats(peerId: id), location: .Initial(0, nil), filter: nil, account: context.account), HiddenChatsContext.context(for: context.account).visibility) |> map { view, visibility in view.list.items.filter { visibility.isVisible($0.renderedPeer.peerId) }.reversed() } }
            let forumItems: (PeerId) -> Signal<[EngineChatList.Item]?, NoError> = { id in chatListViewForLocation(chatListLocation: .forum(peerId: id), location: .Initial(0, nil), filter: nil, account: context.account) |> map { $0.list.items.reversed() } }
            if peerId == context.peerId, mode == .history || mode.isSavedMessagesThread {
                let items = savedItems(peerId) |> map { items in
                    mode == .history && items?.isEmpty == true ? nil : items
                }
                if deferSavedMessagesIndex {
                    let initialItems = context.engine.messages.savedMessagesPeersStats()
                    |> take(1)
                    |> map { count -> [EngineChatList.Item]? in
                        return (count ?? 0) > 0 ? [] : nil
                    }
                    return initialItems |> then(chatIsVisible |> mapToSignal { _ in items })
                }
                return items
            } else if hidesTopics {
                return .single(nil)
            } else if let channel = tuple?.peer as? TelegramChannel {
                if channel.flags.contains(.isMonoforum), (tuple?.monoforumPeer ?? channel).groupAccess.canManageDirect {
                    return savedItems(peerId)
                } else if channel.isForum, channel.displayForumAsTabs(splitState: context.layout) || channel.flags.contains(.displayForumAsSidebar) {
                    return forumItems(channel.id)
                }
            } else if let user = tuple?.peer as? TelegramUser, let botInfo = user.botInfo, botInfo.flags.contains(.hasForum) {
                let topics = forumItems(peerId) |> map { $0?.isEmpty == true ? nil : $0 }
                if botInfo.flags.contains(.displayForumAsSidebar) {
                    return Signal<[EngineChatList.Item]?, NoError>.single([]) |> then(topics |> map { items -> [EngineChatList.Item]? in items ?? [] })
                }
                return topics
            }
            return .single(nil)
        })

        presentationDisposable.add(monoforumTopics.get().startStrict())

        let titlePeerView: Signal<PeerView, NoError> = self.chatLocationValue |> mapToSignal { location in
            switch location {
            case let .peer(peerId):
                return context.account.viewTracker.peerView(peerId, updateData: false)
            case let .thread(data):
                if data.isMonoforumPost {
                    return context.account.viewTracker.peerView(PeerId(data.threadId), updateData: false)
                } else {
                    let showsSavedPeer = mode.isSavedMessagesThread || (mode == .preview && data.peerId == context.peerId)
                    return context.account.viewTracker.peerView(showsSavedPeer ? PeerId(data.threadId) : peerId, updateData: false)
                }
            }
        }

        let globalNotificationSettings = context.engine.data.subscribe(TelegramEngine.EngineData.Item.NotificationSettings.Global())
            |> map { GlobalNotificationSettings(toBeSynchronized: nil, remote: $0._asGlobalNotificationSettings()) }

        let accountPeer = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: context.peerId))
            |> map { $0?._asPeer() }
        presentationDisposable.add(combineLatest(queue: .mainQueue(), topPinnedMessage, peerView.get(), titlePeerView, availableGroupCall, attach, threadInfo, stateStore.header.get(), tagsAndFiles, accountPeer, savedChatsAsTopics, shortcuts, connectedBot, updaterPromise.get(), ApplicationSpecificNotice.playedMessageEffects(accountManager: context.sharedContext.accountManager), adMessages, context.starsContext.state, monoforumTopics.get(), globalNotificationSettings).start(next: { [weak self] pinnedMsg, peerView, titlePeerView, groupCallData, attachItems, threadInfo, uiState, savedMessageTags, accountPeer, displaySavedChatsAsTopics, shortcuts, connectedBot, _, playedMessageEffects, adMessages, starsState, monoforumTopics, globalNotificationSettings in

            let firstTime = isFirst.swap(false)
            let animated = !firstTime

            guard let `self` = self else {return}
            self.genericView.bubblesView.update(titlePeerView, story: uiState.storyState, counters: uiState.answersAndOnline, animated: animated)
            let withPeerData: (ChatPresentationInterfaceState) -> ChatPresentationInterfaceState = { presentation in
                return presentation
                    .updatedPeer { _ in peerView.peers[peerView.peerId] }
                    .updatedMainPeer(peerViewMainPeer(peerView))
                    .withUpdatedCachedData(peerView.cachedData)
                    .withUpdatedThreadInfo(threadInfo)
            }
            self.currentPeerView = peerView
            if firstTime, let cachedData = peerView.cachedData as? CachedChannelData, cachedData.isNotAccessible {
                context.account.viewTracker.forceUpdateCachedPeerData(peerId: peerView.peerId)
            }
            switch self.chatInteraction.mode {
            case .history, .thread, .customChatContents, .customLink, .preview:

                func isGroup(_ channel: TelegramChannel?) -> Bool? {
                    guard let channel else { return nil }
                    if case .group = channel.info { return true }
                    return false
                }
                let wasGroupChannel = isGroup(self.chatInteraction.presentation.mainPeer as? TelegramChannel)
                let isGroupChannel = isGroup(peerView.peers[peerView.peerId] as? TelegramChannel)

                if wasGroupChannel != isGroupChannel {
                    if isGroupChannel == true {
                        let (recentDisposable, _) = context.peerChannelMemberCategoriesContextsManager.recent(peerId: chatInteraction.peerId, updated: { _ in })
                        let (adminsDisposable, _) = context.peerChannelMemberCategoriesContextsManager.admins(peerId: chatInteraction.peerId, updated: { _ in })
                        let disposable = DisposableSet()
                        disposable.add(recentDisposable)
                        disposable.add(adminsDisposable)

                        self.updatedChannelParticipants.set(disposable)
                    } else {
                        self.updatedChannelParticipants.set(nil)
                    }

                }

                let showsAsStranger = self.chatInteraction.hiddenChatsFloor != nil
                self.chatInteraction.update(animated: !first.swap(false), { [weak peerView] presentation in
                    ChatHeaderPresenter.historyPresentation(
                        presentation, peerView: peerView, showsAsStranger: showsAsStranger, peerId: peerId, mode: mode, context: context,
                        pinnedMessage: pinnedMsg, titlePeerView: titlePeerView, groupCallData: groupCallData, attachItems: attachItems,
                        threadInfo: threadInfo, sidebarState: uiState.monoforumState, savedMessageTags: savedMessageTags, accountPeer: accountPeer,
                        displaySavedChatsAsTopics: displaySavedChatsAsTopics, shortcuts: shortcuts, connectedBot: connectedBot,
                        playedMessageEffects: playedMessageEffects, adMessage: adMessages.fixed, starsState: starsState,
                        monoforumTopics: monoforumTopics, globalNotificationSettings: globalNotificationSettings
                    )
                })
            case .scheduled:
                self.chatInteraction.update(animated: !first.swap(false), { presentation in
                    let presentation = withPeerData(presentation.withUpdatedCanPinMessage(context.peerId == peerId))
                    if let cachedData = peerView.cachedData as? CachedChannelData {
                        return presentation.withUpdatedCurrentSendAsPeerId(cachedData.sendAsPeerId)
                    }
                    return presentation
                })
            case .pinned:
                self.chatInteraction.update(animated: !first.swap(false), { presentation in
                    let canPinMessage = (peerView.cachedData as? CachedUserData)?.canPinMessages ?? true || context.peerId == peerId
                    return withPeerData(presentation.withUpdatedPinnedMessageId(pinnedMsg).withUpdatedCanPinMessage(canPinMessage))
                })
            }
            self.genericView.updateComposer(peerView: self.currentPeerView)
            if !animated {
                self.applyPresentation(self.chatInteraction.presentation, previous: ChatPresentationInterfaceState(chatLocation: self.chatLocation, chatMode: self.mode), animated: false)
            }

            self.readyInput("monoforum")

        }))

        let updating: Signal<Bool, NoError> = context.account.stateManager.isUpdating |> mapToSignal { isUpdating in
            return isUpdating ? .single(isUpdating) |> delay(1.0, queue: .mainQueue()) : .single(isUpdating)
        }

        let connecting: Signal<ConnectionStatus, NoError> = context.account.network.connectionStatus |> mapToSignal { status in
            switch status {
            case .online:
                return .single(status)
            default:
                return .single(status) |> delay(1.0, queue: .mainQueue())
            }
        }

        let connectionStatus = combineLatest(queue: .mainQueue(), connecting, updating) |> deliverOnMainQueue |> beforeNext { [weak self] status, isUpdating -> Void in
            var status = status
            if case let .online(proxyAddress) = status, isUpdating {
                status = .updating(proxyAddress: proxyAddress)
            }

            self?.genericView.bubblesView.connectionStatus = status
        }

        let peer = peerView.get() |> take(1) |> deliverOnMainQueue |> map { [weak self] _ -> Void in self?.readyInput("peer") }
        presentationDisposable.add((peer |> then(initialData) |> deliverOnMainQueue).start(next: { [weak self] in self?.readyInput("initialData") }))
        presentationDisposable.add((genericView.inputView.ready.get() |> take(1) |> deliverOnMainQueue).start(next: { [weak self] ready in
            if ready { self?.readyInput("input") }
        }))

        presentationDisposable.add((connectionStatus).start())

        completeViewLoad(threadId64: threadId64)
        installScheduledModeInteractions()
    }

    var subscribedToPeerId: PeerId?
    var carryComposerOnThreadSwitch: Bool = false
    public func pageLayout(_ frame: NSRect, previous: NSRect?, inset: CGFloat, transition: ContainedViewLayoutTransition) {
        if let chat = chatView?.view, let previous, transition.isAnimated, previous.size != frame.size {
            chat.frame = previous
            transition.updateFrame(view: chat, frame: NSRect(origin: .zero, size: frame.size))
        }
        self.genericView.updateFrame(frame, inset: inset, transition: transition)
    }

    func openScheduledChat() {
        self.chatInteraction.saveState(scrollState: self.immediateScrollState())
        self.navigationController?.push(ChatController.makePage(context: context, chatLocation: self.chatLocation, mode: .scheduled))
    }

    public func windowKeyChanged(_ active: Bool) {
        if !active { chatInteraction.voiceTranscription?.stopForNavigation() }
        updateInteractiveReading()
        chatInteraction.saveState(scrollState: immediateScrollState())
        if active {
            genericView.history.notifyScrollHandlers()
            readMetricsManager?.resume()
        } else {
            readMetricsManager?.pause()
        }
        setVisibleRefreshActive(active)
    }

    func updateImageDecodeVisibility() {
        if imageDecodeVisible, let window = self.window, window.isVisible, !window.isMiniaturized, window.occlusionState.contains(.visible), !Platform.current.application.isHidden {
            if imageDecodeConsumer == nil {
                imageDecodeConsumer = ImageDecodeClient.shared.acquireVisibleConsumer()
            }
            if documentWarmth == nil { documentWarmth = DocumentClient.shared.keepWarm() }
            if contactWarmth == nil { contactWarmth = DocumentClient.fast.keepWarm(prewarm: false) }
        } else {
            imageDecodeConsumer?.invalidate()
            imageDecodeConsumer = nil
            documentWarmth?.cancel()
            documentWarmth = nil
            contactWarmth?.cancel()
            contactWarmth = nil
        }
    }

    private func setVisibleRefreshActive(_ isActive: Bool) {
        reactionsMessageProcessingManager.setActive(isActive)
        factCheckProcessingManager.setActive(isActive)
    }

    func canInteractiveRead() -> Bool {
        guard self.interactiveReadEnabled, !self.genericView.history.isAnimateScrolling else { return false }
        let scroll = genericView.scroll
        let hasEntries = self.previousView.with { $0?.filteredEntries.count ?? 0 } > 1
        let checkScroll = self.historyState.isDownOfHistory && scroll.rect.minY == genericView.history.frame.height && hasEntries
        let screenIsLocked = ChatUIHooks.shared.appIsLockedValue() ?? false
        return checkScroll && !screenIsLocked && context.window.isKeyWindow
    }

    var installedInteractiveReadingKey: ChatReadingHelpers.InteractiveReadingKey?

    func messageInCurrentHistoryView(_ id: MessageId) -> Message? {
        return self.previousView.with { view in
            return view?.filteredEntries.first(where: { $0.appearance.entry.message?.id == id })?.appearance.entry.message
        }
    }

    var searchAvailable: Bool {
        genericView.historySearch(chatInteraction.presentation).available
    }

    public func updateBackgroundColor(_ backgroundMode: TableBackgroundMode) {
        guard let page else { return }
        page.updateBackgroundColor(backgroundMode)
        genericView.view.background = page.backgroundColor
        page.backgroundColor = .clear
        genericView.updateBackground(backgroundMode)
    }

    var currentDeleteAnimationCorrelationIds = Set<ChatHistoryEntryId>()

    weak var dustLayerView: DustLayer? = nil

    var historyView: ChatHistoryView?

    var pendingUnreadScroll = false

    public func showInlineAudioPlayer(_ controller: APController) {
        ChatUIHooks.shared.showInlineAudioPlayer(controller, context, audioAttach)
        attachVisibleAudioListeners(controller)
    }

    private var audioAttach: (APController) -> Void {
        return { [weak self] controller in
            self?.attachVisibleAudioListeners(controller)
        }
    }

    private func attachVisibleAudioListeners(_ controller: APController) {
        InstantVideoPIP.attach(controller: controller, context: context, history: genericView.history)
        controller.notifyGlobalStateChanged(animated: false)
    }

    #if DEBUG
    static func traceDescription(_ update: ChatHistoryViewUpdate) -> String {
        switch update {
        case let .Loading(_, type):
            return "loading type=\(type)"
        case let .HistoryView(view, type, scrollPosition, _):
            let first = view.entries.first.map { "\($0.message.id.id)" } ?? "-"
            let last = view.entries.last.map { "\($0.message.id.id)" } ?? "-"
            return "view type=\(type) scroll=\(scrollPosition.map { "\($0)" } ?? "-") entries=\(view.entries.count) ids=\(first)..\(last) anchor=\(view.anchorIndex) later=\(view.laterId != nil) earlier=\(view.earlierId != nil) loading=\(view.isLoading) anchorOnly=\(view.isAnchorOnlyWhileLoading) holes=\(view.holeEarlier)/\(view.holeLater)"
        }
    }
    #endif

    public func refreshPluginSurfaces() {
        guard isLoaded() else { return }
        genericView.bubblesView.refreshPluginHeader()
        genericView.inputView.refreshPluginAccessory()
    }

    var headerPhotoAccessibilityActionName: String? {
        if genericView.bubblesView.hasStories {
            return L.voiceOver.commonStories
        }
        if chatInteraction.mode == .history, chatInteraction.peerId != chatInteraction.interactionContext.peerId, chatInteraction.presentation.mainPeer?.largeProfileImage != nil {
            return L.voiceOver.commonProfilePhoto
        }
        return nil
    }

    var isConfirmingDiscardRecording: Bool = false

    private func handleChatReturn() -> KeyHandlerResult {
        if chatInteraction.presentation.recordingState != nil, let event = Platform.current.input.nativeEvent, ChatSilentSendShortcut.matches(event) {
            return .invoked
        }
        if let transcription = chatInteraction.voiceTranscription, transcription.isActive, chatInteraction.presentation.recordingState != nil {
            transcription.perform(.edit)
            return .invoked
        }
        if let recordingState = chatInteraction.presentation.recordingState {
            recordingState.send(from: chatInteraction, via: .keyboard, closingOtherModals: true)
            return .invoked
        }
        return .rejected
    }

    var didCleanup: Bool = false

    public func readyToDetach() {
        cancelAlwaysUseAIRequest()
        chatInteraction.voiceTranscription?.stopForNavigation()
        chatInteraction.invalidateDeferredSendActions()
    }

    deinit {
        if let floor = chatInteraction.hiddenChatsFloor {
            HiddenChatsContext.context(for: context.account).endMainSession(peerId: chatInteraction.peerId, floor: floor, now: context.timestamp)
        }
        setImageDecodeVisible(false)
        documentWarmth?.cancel()
        contactWarmth?.cancel()
        agentSend?.disposable.dispose()
        lockdownObservers.forEach { NotificationCenter.default.removeObserver($0) }
        cleanup()
    }

    func glowAgentLandingAfterUpdate() {
        guard let pending = agentGlowText, CACurrentMediaTime() < pending.until else {
            return
        }
        if textSendFlight?.isActive == true {
            return
        }
        var drawn: (host: LoomView, rect: NSRect, radius: CGFloat)?
        genericView.history.enumerateVisibleItems(with: { item in
            guard let item = item as? ChatHistoryMessageRow, let message = item.message, self.isOwnAgentMessage(message), message.text.trimmingCharacters(in: .whitespacesAndNewlines) == pending.text else {
                return true
            }
            if item.view == nil {
                self.genericView.loomHistoryList.list.refreshRowView(for: item)
            }
            if item.view == nil, let glow = self.genericView.loomHistoryList.list.drawnGlow(for: item) {
                drawn = glow
                return false
            }
            return true
        })
        if let drawn, let environment = (context as? LoomUIContextProviding)?.loomUI {
            agentGlowText = nil
            let glow = ChatAgentGlow(host: drawn.host, rect: drawn.rect, cornerRadius: drawn.radius, environment: environment)
            delay(1.2, closure: {
                glow?.finish()
            })
        }
    }

    private func suspendChat() {
        setImageDecodeVisible(false)
        chatInteraction.mediaSendFlight?.cancel()
        cancelAlwaysUseAIRequest()
        chatInteraction.invalidateDeferredSendActions()
        self.cancelMessageFocus()
        chatInteraction.voiceTranscription?.stopForNavigation()

        // Note: do NOT clear the global background here. The window-level
        // background is driven by `globalPeerHandler` in AuthorizedApplicationContext;
        // we leave it alone so that pushing PeerInfo (or any other controller) on
        // top of the chat keeps the chat's wallpaper visible behind it.

        readMetricsManager?.pause()
        setVisibleRefreshActive(false)

        self.emojiEffects.removeAll()
        self.reactionLanding.cancel()

        appearanceSubscriptions.set(nil)
        peekDisposable.set(nil)

        genericView.inputContextHelper.viewWillRemove()
        chatInteraction.saveState(scrollState: immediateScrollState())

        context.window.removeAllHandlers(for: self)

        if let window = window {
            if window !== context.window {
                window.removeAllHandlers(for: self)
            }
            selectTextController.removeHandlers(for: window)
        }
        self.visibility.set(false)

        context.reactions.sentStarReactions = nil
        context.reactions.forceSendStarReactions = nil
        handOverScheduledState()
    }
    private func deactivateChat() {
        isAnalyticsVisible = false
        context.account.viewTracker.updateMessageCounterContextShown(context: ObjectIdentifier(self).hashValue, isShown: false)
        DispatchQueue.main.async { [weak self] in
            self?.removeCaptureExclusion()
        }
        LoomCaches.relieveAllocatorSoon()
    }

    func updateCaptureExclusion(_ isProtected: Bool) {
        isCaptureProtected = isProtected
        if isProtected {
            applyCaptureExclusionIfNeeded()
        } else {
            removeCaptureExclusion()
        }
    }

    private func applyCaptureExclusionIfNeeded() {
        if isCaptureProtected, captureExclusionToken == nil, let window = self.window {
            captureExclusionToken = accountCaptureExclusionManager(for: context)?.addExclusion(for: window, view: genericView.view)
            captureExclusionWindow = window
        }
    }

    func removeCaptureExclusion() {
        if let token = captureExclusionToken, let window = captureExclusionWindow {
            accountCaptureExclusionManager(for: context)?.removeExclusion(token, for: window)
        }
        captureExclusionToken = nil
        captureExclusionWindow = nil
    }

    private func activateChat() {
        Platform.current.glass.endRecording()
        context.account.viewTracker.updateMessageCounterContextShown(context: ObjectIdentifier(self).hashValue, isShown: true)
        genericView.history.historyDidAppear()
        setImageDecodeVisible(true)
        isAnalyticsVisible = true
        if !agentOpenReported, mode.customChatContents == nil, let peer = chatInteraction.peer, let observe = ChatAgentHooks.shared.observeInAccount {
            agentOpenReported = true
            observe(context.peerId.toInt64(), peer.id, peer.displayTitle, .chatOpened)
        }

        updateBubblesBackButton()

        if case let .closeAfter(peek) = self.chatInteraction.presentation.initialAction {
            self.chatInteraction.closeAfterPeek(peek)
        }

        let context = self.context

        ChatUIHooks.shared.updateEntertainment(self.context, self.chatInteraction)
        chatInteraction.update(animated: false, { $0.withToggledSidebarEnabled(true).withToggledSidebarShown(FastSettings.sidebarShown) })
        ChatInputUIHooks.shared.updateEntertainmentSidebar(false)
        if let page = self.page { ChatUIHooks.shared.updateForumSidebarPane?(context, page, forumSidebarController, genericView.forumSidebarOpen) }

        self.failedMessageEventsDisposable.set((context.account.pendingMessageManager.failedMessageErrorEvents(peerId: chatInteraction.peerId, isScheduled: self.mode == .scheduled)
        |> deliverOnMainQueue).start(next: { [weak self] code in
            guard let self else { return }
            let failure = ChatSendFailure.spec(code: code, peer: self.chatInteraction.presentation.mainPeer)
            let text = failure?["text"]?.asString ?? code
            let title = failure?["title"]?.asString ?? ""
            if let moreInfo = failure?["more"]?.asString {
                LoomAppUI.ask(text, title: title, third: moreInfo, for: context.window) { [weak self] answer in
                    guard let self, answer.third else { return }
                    ChatUIHooks.shared.openSpamBot(context, { [weak self] peerId, openChat, postid, initialAction in
                        self?.chatInteraction.openInfo(peerId, openChat, postid, initialAction)
                    })
                }
            } else {
                LoomAppUI.info(text, title: title, for: context.window)
            }
        }))

        if let peer = chatInteraction.peer, peer.isRestrictedChannel(context.contentSettings), let reason = peer.restrictionText(context.contentSettings) {
            LoomAppUI.info(reason, for: context.window) { [weak self] _ in
                self?.page?.dismiss()
            }

        }

        installWindowHandlers()

        startAppearanceSubscriptions()

    }

    var isTextFocusOutsideInput: Bool {
        context.window.hasEditableTextResponder && context.window.firstResponder !== genericView.inputView.textView.responder
    }

    public func firstResponder() -> NSResponder? {
        if mode == .preview {
            return self.genericView.view
        }
        return self.genericView.responder
    }

    private func prepareChat() {
        setImageDecodeVisible(true)
        if self.mode == .history, self.chatInteraction.peerId.namespace == Namespaces.Peer.CloudChannel {
            NewsRecommendationVisit.enterChannel(in: self.context.window, visit: self.newsRecommendationVisit)
        }
        removeOffscreenAppearAnimationsBeforeCommit()

        readMetricsManager?.resume()
        setVisibleRefreshActive(true)

        updateBubblesBackButton()

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.applyCaptureExclusionIfNeeded()
            if self.genericView.window === self.context.window, self.navigationController?.controller === self.page, !LoomModals.has(in: self.context.window) {
                _ = self.context.window.makeFirstResponder(self.firstResponder())
            }
        }

        let context = self.context

        switch self.mode {
        case .history, .thread:
            self.context.globalPeerHandler.set(.single(chatLocation))
        case let .customChatContents(contents):
            if contents.kind.isAIAssistant, let peerId = contents.avatarPeer?.id, self.navigationController === self.context.bindings.rootNavigation() {
                self.context.globalPeerHandler.set(.single(.peer(peerId)))
            }
        default:
            break
        }

        self.genericView.history.notifyScrollHandlers()
        if let controller = ChatMediaUIHooks.shared.getAudioPlayer(context), let navigation = navigationController, navigation.hasHeader(.audio) {
            ChatUIHooks.shared.restoreInlineAudioPlayer(navigation, controller, context, audioAttach)
            attachVisibleAudioListeners(controller)
        }
        self.visibility.set(true)

        context.reactions.sentStarReactions = { [weak self] messageId, count in
            if let self {
                self.genericView.updateStars(context: self.context, count: Int32(count), messageId: messageId)
            }
        }
        context.reactions.forceSendStarReactions = { [weak self] in
            self?.genericView.forceCancelPendingStars()
        }
    }

    func updateMaxVisibleReadIncomingMessageIndex(_ index: MessageIndex) {
        self.maxVisibleIncomingMessageIndex.set(index)
    }

    let isAdChat: Bool
    private let focusTarget: ChatFocusTarget?
    var openingFocusTarget: ChatFocusTarget? { focusTarget }
    public let mode: ChatMode
    var switchInlineReturn: ChatSwitchInlineReturn? {
        didSet { page?.set("removeOnExit", .bool(mode == .scheduled || switchInlineReturn != nil)) }
    }
    public var prefersPlainLayout = false
    public var opensLinksInRoot = false

    let sizeValue = ValuePromise<NSSize>(ignoreRepeated: true)

    public static func makePage(context: Context, chatLocation:ChatLocation, mode: ChatMode = .history, focusTarget:ChatFocusTarget? = nil, initialAction: ChatInitialAction? = nil, chatLocationContextHolder: Atomic<ChatLocationContextHolder?>? = nil, additional: Bool = false) -> LoomScreenController {
        guard let page = ChatLoomScreens.page("chat.screen", context: context, fallback: LoomUIEnvironment {
            LoomUIContext(theme: theme.colors.isDark ? .dark : .light, localize: { $0 })
        }, session: { page in
            ChatController(page: page, context: context, chatLocation: chatLocation, mode: mode, focusTarget: focusTarget, initialAction: initialAction, chatLocationContextHolder: chatLocationContextHolder, additional: additional)
        }) else { preconditionFailure("Missing chat.screen") }
        return page
    }

    private init(page: LoomScreenController, context: Context, chatLocation: ChatLocation, mode: ChatMode, focusTarget: ChatFocusTarget?, initialAction: ChatInitialAction?, chatLocationContextHolder: Atomic<ChatLocationContextHolder?>?, additional: Bool = false) {
        self.page = page
        self.context = context
        self.focusTarget = focusTarget
        self.chatLocationContextHolder = chatLocationContextHolder ?? Atomic<ChatLocationContextHolder?>(value: nil)
        self.mode = mode; self.isAdditionalChat = additional
        self.chatInteraction = ChatInteraction(chatLocation: chatLocation, context: context, mode: mode)
        if chatLocation.peerId != context.peerId {
            self.chatInteraction.hiddenChatsFloor = HiddenChatsContext.context(for: context.account).historyFloor(for: chatLocation.peerId, now: context.timestamp)
        }
        if case .ad = initialAction {
            isAdChat = true
        } else {
            isAdChat = false
        }

        var loadsAdMessages = chatLocation.peerId.namespace == Namespaces.Peer.CloudChannel || chatLocation.peerId.namespace == Namespaces.Peer.CloudUser
        if loadsAdMessages, mode == .history {
            self.adMessages = .init(context: context, height: sizeValue.get() |> map { $0 .height}, peerId: chatLocation.peerId)
        } else {
            self.adMessages = nil
        }

        var takeTableItem: ((MessageId) -> (any ChatHistoryMessageRow)?)? = nil

        self.emojiEffects = EmojiScreenEffect(context: chatInteraction.interactionContext, takeHistoryItem: { msgId in
            return takeTableItem?(msgId)
        })
        super.init()
        if mode == .scheduled { page.set("removeOnExit", .bool(true)) }
        page.hostedAgentScreen = { [weak self] in self?.chatAgentScreen }
        page.hostedHeaderOverflow = { [weak self] overflow, transition in
            self?.chatView?.updateNavigationOverflow(overflow, transition: transition)
        }
        page.hostedEscape = { [weak self] in self?.chatEscapeKeyAction() ?? .rejected }
        page.hostedReturn = { [weak self] in self?.handleChatReturn() ?? .rejected }
        page.onEvent = { [weak self] event, args in
            guard let self else { return }
            switch event {
            case "chatReady": self.page?.readyOnce()
            case "saveDraft": self.chatInteraction.saveState(false, scrollState: self.immediateScrollState())
            case "refreshEmpty": self.updateHistoryEmptyItem()
            case "prepare": self.prepareChat()
            case "suspend": self.suspendChat()
            case "visible":
                if args.first?.isTruthy == true { self.activateChat() } else { self.deactivateChat() }
            case "dropEntered":
                guard args.count == 2, let files = args[0].asList else { return }
                self.dropActions = self.chatDropActions(files: files.compactMap(\.asString), image: args[1].isTruthy)
                self.genericView.updateComposer(dragging: !self.dropActions.isEmpty)
                self.page?.handle("dropOptions", [.list(self.dropActions.keys.map(Value.string))])
            case "dropped":
                guard args.count == 2, let name = args[1].asString else { return }
                self.dropActions[args[0].text]?(Platform.current.pasteboard(named: name))
            case "dropExited":
                self.dropActions.removeAll()
                self.genericView.updateComposer(dragging: false)
            default: break
            }
        }
        page.afterDisappear = { [weak self] in
            self?.loadThreadDisposable.set(nil)
            self?.presentationUpdatesDisposable.set(nil)
        }
        if let peerId = chatInteraction.alwaysUseAIEditorPeerId {
            presentationDisposable.add((ChatAIEditorSettings.observe(engine: context.engine, peerId: peerId)
                |> deliverOnMainQueue).start(next: { [weak self] settings in
                    guard let self, self.alwaysUseAISettings != settings else { return }
                    self.cancelAlwaysUseAIRequest()
                    self.alwaysUseAISettings = settings
                    if self.isLoaded() {
                        self.genericView.inputView.sendButton.setAIRewriteAvailable(settings?.mode != nil)
                    }
                }))
        }
        if mode.isSavedMessagesThread {
            SavedChatControllerRegistry.shared.add(page)
        }

        page.analyticsContext = Analytics.shared.privacyContext(peerId: chatLocation.peerId)
        page.barHeight = 0

        self.chatInteraction.update(animated: false, {$0.updatedInitialAction(initialAction)})

        let clientId = nextClientId
        nextClientId += 1

        installMessageProcessing(clientId: clientId)

        self.readMetricsManager = MessageReadMetricsManager(context: context, peerId: chatInteraction.peerId)
        self.readMetricsManager?.attribution = { [weak self] messageId in
            self?.newsRecommendationVisit?.attribution(for: messageId)
        }
        chatInteraction.feedEventDestination = { [weak self] messageId in
            guard let self, messageId.namespace == Namespaces.Message.Cloud else { return nil }
            let surface = self.feedEventSurface
            if surface == .chat || surface == .saved {
                return { action in
                    context.engine.feed.reportForwardedPostEvent(messageId: messageId, action: action, surface: surface)
                }
            }
            let attribution = self.newsRecommendationVisit?.attribution(for: messageId)
            return { action in
                context.engine.feed.reportEvent(peerId: messageId.peerId, messageId: messageId.id, action: action, surface: surface, attribution: attribution)
            }
        }
        chatInteraction.reportFeedEvent = { [weak chatInteraction] messageId, action in
            chatInteraction?.feedEventDestination?(messageId)?(action)
        }

        chatInteraction.contextHolder = { [weak self] in
            return self?.chatLocationContextHolder ?? Atomic(value: nil)
        }

        takeTableItem = { [weak self] msgId in
            guard let self, self.isLoaded() else {
                return nil
            }
            return self.genericView.findItem(by: msgId) as? ChatHistoryMessageRow
        }
        emojiEffects.screenEffectRect = { [weak self] item, mode in
            guard let self, self.isLoaded() else { return nil }
            let list = self.genericView.loomHistoryList.list
            switch mode {
            case .effect: return list.drawnScreenEffectRect(for: item)
            case let .reaction(value): return list.drawnReactionRect(for: item, value: value)
            }
        }
        emojiEffects.drawnStickerPlayer = { [weak self] item in
            guard let self, self.isLoaded() else {
                return nil
            }
            return self.genericView.loomHistoryList.list.drawnStickerPlayer(for: item)
        }

        page.analyticsScreen = ChatController.resolveAnalyticsScreen(mode: mode, chatLocation: chatLocation, accountPeerId: context.peerId)
    }

    private var isAnalyticsVisible: Bool = false
    private var inheritedAnalyticsPresentation: AnalyticsPresentation?

    public func inheritAnalyticsContext(_ inherited: AnalyticsContext) {
        let origin: AnalyticsContext
        if let current = chatInteraction.inheritedAnalyticsContext, current.isExcluded || !inherited.isExcluded {
            origin = current
        } else {
            origin = inherited
        }
        let context = Analytics.shared.captureContext(engine: self.context.engine, peerId: chatInteraction.peerId, inherited: origin)
        let presentation = context.beginPresentation()
        chatInteraction.inheritedAnalyticsContext = context
        inheritedAnalyticsPresentation = presentation
        updateAnalyticsScreen(chatLocation: chatLocation)
    }

    var analyticsPeerValue: AnalyticsValues.PeerType? {
        if chatInteraction.peerId.namespace == Namespaces.Peer.SecretChat {
            return .secretChat
        }
        return chatInteraction.presentation.peer.map { AnalyticsValues.PeerType(peer: $0, accountPeerId: context.peerId) }
    }

    func updateAnalyticsScreen(chatLocation: ChatLocation) {
        guard let page else { return }
        page.analyticsPeer = analyticsPeerValue
        page.analyticsContext = chatInteraction.inheritedAnalyticsContext?.restricting(peerId: chatLocation.peerId) ?? Analytics.shared.privacyContext(peerId: chatLocation.peerId)
        let screen = ChatController.resolveAnalyticsScreen(mode: mode, chatLocation: chatLocation, accountPeerId: context.peerId)
        page.analyticsScreen = screen
        if isAnalyticsVisible, let screen {
            Analytics.shared.screens.show(ObjectIdentifier(page), screen: screen, peerType: page.analyticsPeer, context: page.analyticsContext)
        }
    }

    func makeMessageSendObservation(_ kind: AnalyticsValues.MessageKind, analyticsContext: AnalyticsContext, scheduled: Bool, silent: Bool, hasReply: Bool? = nil) -> AnalyticsMessageSend? {
        switch mode {
        case .history, .thread, .scheduled:
            break
        default:
            return nil
        }
        var origin = Analytics.shared.captureContext(engine: context.engine, peerId: chatInteraction.peerId, inherited: analyticsContext)
        if let reply = chatInteraction.presentation.interfaceState.replyMessageId {
            origin = origin.restricting(peerId: reply.messageId.peerId)
        }
        return AnalyticsMessageSend(context: origin, kind: kind, peerType: analyticsPeerValue, hasReply: hasReply ?? (chatInteraction.presentation.interfaceState.replyMessageId != nil), scheduled: scheduled || mode == .scheduled, silent: silent)
    }

    public var canShowEntertainmentSidebar: Bool {
        let state = chatInteraction.presentation.state
        return state == .normal || state == .editing
    }

    var isPausedGlobalPlayer: Bool = false
    var tempImportersContext: PeerInvitationImportersContext? = nil
    let tempImportersContextDisposable = MetaDisposable()

    func relayoutForSelectionColumn(animated: Bool) {
        genericView.updateFloatingColumn(transition: animated ? .animated(duration: 0.2, curve: .easeOut) : .immediate)
    }

    func playUnseenReactions(_ messageIds: Set<MessageId>, checkUnseen: Bool = false) {

        self.genericView.history.enumerateVisibleItems(with: { item in
            guard let item = item as? ChatHistoryMessageRow else {
                return true
            }
            for id in messageIds {
                if item.firstMessage?.id == id, item.view == nil {
                    self.genericView.loomHistoryList.list.playUnseenDrawnReaction(for: item, checkUnseen: checkUnseen, effects: self.emojiEffects)
                }
            }
            return true
        })
    }

    private var dropActions: [String: (PlatformPasteboard) -> Void] = [:]

    public var backTitle: String? {
        ChatModePolicy.output([
            "kind": .string("backTitle"), "returnInline": .bool(switchInlineReturn != nil), "single": .bool(context.layout == .single)
        ])?.asString
    }

    func moveSwipeReveal(_ view: ChatSwipeReveal, delta: CGFloat) {
        view.moveReveal(delta: delta)
        genericView.loomHistoryList.floatingAvatars.invalidate(animated: false)
    }

    func endSwipeReveal(_ view: ChatSwipeReveal) {
        view.completeReveal()
        genericView.loomHistoryList.floatingAvatars.revealReleased()
    }

    public func focusExistingMessage(_ message: Message) -> Void {
        let scroll: TableScrollState = .center(id: ChatHistoryEntryId.message(message), innerId: nil, animated: true, focus: .init(focus: true, string: nil), inset: 0)
        genericView.history.scroll(to: scroll)
    }

    public var pageTheme: PresentationTheme? { chatView?.chatTheme }

    public func pageThemeChanged(_ theme: PresentationTheme) {
        chatView?.updateLocalizationAndTheme(theme: theme)
        page?.navigationBarContentDidChange()
    }

    func applyTransition(_ transition:ChatHistoryTransition, initialData:ChatHistoryCombinedInitialData, isLoading: Bool, processedView: ChatHistoryView, openingPosition: ChatHistoryOpeningPosition?) {
        #if DEBUG
        if ChatHistoryTrace.enabled {
            ChatHistoryTrace.log("ui.apply state=\(transition.state) +\(transition.inserted.count) -\(transition.deleted.count) ~\(transition.updated.count) animated=\(transition.animated) loading=\(isLoading) opening=\(openingPosition.map { "\($0)" } ?? "-") window=\(genericView.window != nil) rows=\(genericView.history.count) inserted=\(transition.inserted.prefix(4).map { "\($0.1.stableId)" }) deleted=\(transition.deleted.prefix(4))")
        }
        #endif
        defer {
            scrollToPendingUnread()
        }

        let wasEmpty = genericView.history.isEmpty
        genericView.chatTheme = processedView.theme
        self.updateBackgroundColor(processedView.theme.controllerBackgroundMode)

        initialDataHandler.set(.single(initialData))

        historyState = historyState.withUpdatedStateOfHistory(processedView.originalView?.laterId == nil)
        if let original = processedView.originalView {
            genericView.history.positionWindow = ChatHistoryPositionWindow(containsOldest: original.earlierId == nil, containsNewest: original.laterId == nil)
        }

        var appearAnimated: Bool = false
        if nextTransaction.with({ $0 == nil }), !transition.isPartOfTransition, !transition.inserted.isEmpty, transition.inserted.allSatisfy({ $0.1.ignoreAtInitialization }) {
            switch transition.state {
            case .none, .saveVisible:
                appearAnimated = genericView.history.documentOffset == .zero
            default:
                break
            }
        }

        if case .none = transition.state {
            checkMessageDeletions(self.historyView, processedView, deleted: transition.deleted)
        }

        self.updateHasPhotos(processedView.theme)

        nextTransaction.swap(nil)?()

        if #available(macOS 10.15, *) {
            chatInteraction.walletTransferAnimation?.updateOpenReadStates(processedView.originalView?.fixedReadStates)
        }
        let reactionLandings = ChatDrawnReactionLanding.candidates(updated: transition.updated + transition.inserted, previous: { self.genericView.history.item(stableId: $0) })
        if let openingPosition {
            genericView.mergeOpeningHistory(transition, position: openingPosition, appearAnimated: appearAnimated)
        } else {
            genericView.history.merge(with: transition, appearAnimated: appearAnimated)
        }
        self.glowAgentLandingAfterUpdate()
        reactionLanding.note(reactionLandings)

        let retiredHistoryView = self.historyView
        self.historyView = processedView
        if let retiredHistoryView, retiredHistoryView !== processedView {
            chatRetiredHistoryQueue.async { withExtendedLifetime(retiredHistoryView) {} }
        }
        self.genericView.history.notifyScrollHandlers()

        let originalView = processedView.originalView
        let presented = chatInteraction.presentation
        let floor = chatInteraction.hiddenChatsFloor
        let count = isLoading ? nil : floor == nil ? originalView?.entries.count : processedView.filteredEntries.lazy.filter { $0.entry.message != nil }.count
        let keyboard = initialData.buttonKeyboardMessage
        let previous = presented.keyboardButtonsMessage
        let namespace = presented.peer?.id.namespace
        let opening: MessageId?
        if case let .InitialSearch(.id(id, _, _), _, _) = locationValue?.content { opening = id } else { opening = nil }
        let loading = genericView.screenLayout?.request("historyUpdate", [.record([
            "waiting": .bool(isLoading), "loading": .bool(originalView?.isLoading ?? true), "messages": .bool(originalView?.entries.isEmpty == false),
            "inaccessible": .bool(presented.isNotAccessible), "column": .double(Double(genericView.monoforumColumn?.view.frame.width ?? 0)),
            "animated": .bool(originalView != nil), "opening": .bool(opening != nil),
            "count": count.map(Value.int) ?? .null, "previous": presented.historyCount.map(Value.int) ?? .null,
            "floor": floor.map { .int(Int($0)) } ?? .null, "timestamp": keyboard.map { .int(Int($0.timestamp)) } ?? .null,
            "force": .bool(keyboard?.requestsSetupReply == true), "dismissed": .bool(keyboard?.id == presented.interfaceState.dismissedForceReplyId),
            "channel": .bool(namespace == Namespaces.Peer.CloudChannel), "group": .bool(namespace == Namespaces.Peer.CloudGroup),
            "hadKeyboard": .bool(previous != nil), "changed": .bool(previous?.id != keyboard?.id || previous?.stableVersion != keyboard?.stableVersion)
        ])])
        if loading?["changed"]?.isTruthy == true {
            genericView.screenProgressDx = CGFloat(loading?["offset"]?.asFiniteDouble ?? 0)
            let duration = loading?["duration"]?.asFiniteDouble ?? 0
            genericView.syncScreenChrome(transition: duration > 0 ? .animated(duration: duration, curve: .easeOut) : .immediate)
        }
        if loading?["refreshEmpty"]?.isTruthy == true { genericView.history.updateEmpties() }
        if loading?["changed"]?.isTruthy == true { genericView.history.updateEmpties(animated: previousView.with { $0?.originalView != nil }) }

        if !transition.isEmpty, let afterNextTransaction = self.afterNextTransaction {
            delay(0.1, closure: afterNextTransaction)
            self.afterNextTransaction = nil
        }

        if loading?["update"]?.isTruthy == true {
            chatInteraction.update(animated: !wasEmpty) { current in
                current.updatedHistory(count: loading?["messages"]?.asInt, keyboard: loading?["keyboard"]?.isTruthy == true ? keyboard : nil,
                                       processed: loading?["process"]?.isTruthy == true, reply: loading?["reply"]?.isTruthy == true)
            }
        }
        let closePinned = genericView.updateHistorySearch(chatInteraction.presentation, animated: transition.animated)

        if !appliedInitialHistory { readyInput("history") }

        updateInteractiveReading()

        self.chatInteraction.invokeInitialAction(includeAuto: true, animated: false)

        if closePinned { navigationController?.back() }
        if let opening, let seconds = loading?["checkDelay"]?.asFiniteDouble {
            delay(seconds) { [weak self] in
                guard let self, !genericView.history.isEmpty else { return }
                if !genericView.history.list.contains(where: { ($0 as? ChatHistoryMessageRow)?.messages.contains { $0.id == opening } == true }) {
                    LoomAppUI.toast(L.chat.openMessageNotExist, title: nil, for: context.window)
                }
            }
        }

        if !isLoading {
            var messages: [Message] = []
            var rows: [Value] = []
            lazy var played = Set(chatInteraction.presentation.playedMessageEffects)
            genericView.history.enumerateVisibleItems { row in
                guard let item = row as? ChatHistoryMessageRow, let message = item.message else { return true }
                let file = message.anyMedia as? TelegramMediaFile
                let sticker = file?.isPremiumSticker == true
                let emoji = file?.isPremiumEmoji == true && (file?.isEmojiAnimatedSticker == true || file?.isCustomEmoji == true)
                let effect = item.historyMessageEffect != nil
                guard sticker || emoji || effect, !played.contains(message.id) else { return true }
                if let view = item.view?.view {
                    guard view.visibleRect == view.bounds else { return true }
                } else {
                    let height = genericView.history.visibleHeight(of: item)
                    guard height > 0, height >= item.height, genericView.loomHistoryList.list.drawnScreenEffectRect(for: item) != nil else { return true }
                }
                rows.append(.record([
                    "index": .int(messages.count), "sticker": .bool(sticker), "emoji": .bool(emoji), "effect": .bool(effect),
                    "blocked": .bool(file?.noPremium == true || context.premiumIsBlocked),
                    "incoming": .bool(message.flags.contains(.Incoming)), "sent": .bool(message.globallyUniqueId != nil),
                    "list": .bool(item.renderType == .list), "mirror": .bool(message.isIncoming(item.context.account, item.renderType == .bubble))
                ]))
                messages.append(message)
                return true
            }
            if !rows.isEmpty, let plan = genericView.screenLayout?.request("historyEffects", [.list(rows)]) {
                for case let .record(target) in plan["play"]?.asList ?? [] {
                    guard let index = target["index"]?.asInt, messages.indices.contains(index) else { continue }
                    let message = messages[index]
                    let mirror = target["mirror"]?.isTruthy == true
                    if target["kind"]?.asString == "emoji" {
                        if let emoji = message.file?.stickerText { chatInteraction.runEmojiScreenEffect(emoji, message, mirror, false) }
                    } else {
                        chatInteraction.runPremiumScreenEffect(message, mirror, false)
                    }
                }
                let ids = (plan["mark"]?.asList ?? []).compactMap { $0.asInt }.filter { messages.indices.contains($0) }.map { messages[$0].id }
                if !ids.isEmpty {
                    _ = ApplicationSpecificNotice.addPlayedMessageEffects(accountManager: context.sharedContext.accountManager, values: ids).startStandalone()
                }
            }
        }

        if !appliedInitialHistory {
            genericView.inputView.updateInterface(with: chatInteraction)
            appliedInitialHistory = true
        }

    }
}

extension TelegramPresentationTheme {
    private static var assistantFontStep: CGFloat {
        #if DEBUG
        if let index = ProcessInfo.processInfo.arguments.firstIndex(of: "-AIAssistantFontStep"), index + 1 < ProcessInfo.processInfo.arguments.count, let value = Double(ProcessInfo.processInfo.arguments[index + 1]) {
            return CGFloat(value)
        }
        #endif
        return 1
    }

    func assistantChatPresentation() -> TelegramPresentationTheme {
        let colors = self.colors.withAccentColor(PaletteAccentColor(self.colors.accent, [self.colors.grayBackground]), disableTint: true)
        var result = withUpdatedColors(colors)
        let step = TelegramPresentationTheme.assistantFontStep
        if step != 0 {
            result = result.withUpdatedFontSize(fontSize + step)
        }
        return result
    }
}
