import DocumentXPC
import PlatformServices
import ImageDecodeXPC
import HostedRows
import Foundation
import ColorPalette
import FeatureNavigation
import TelegramCore
import SwiftSignalKit
import LoomApp; import LoomCore
import LoomTelegramAPI
import LoomUI
import InAppSettings
import SceneEffects
import TelegramMedia
import ChatHeaderPanels
import ChatHistoryModel
import ChatModeTypes
import InputDataUI
import InputTextView

import TelegramContext
import TelegramTheme
import TelegramUtils
import Strings
import InputView
import AppAnalytics
import HiddenChats
import ChatHistoryPosition

private var nextClientId: Int32 = 1

public final class ChatController<Context: AccountContextProtocol>: LoomPageSession, ChatHistoryGroupResolver, ChatInterfaceController, ChatSession {
    public let context: Context
    public private(set) weak var page: LoomScreenController?
    public static func binding(_ controller: LoomScreenHost?) -> ChatController<Context>? { (controller as? LoomScreenController)?.pageSession as? Self }
    public var navigationController: LoomNavigationHost? { page?.navigationController }
    var window: HandlerWindow? { page?.window }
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
    var entertainmentUpdateScheduled = false

    private var chatAgentScreen: LoomScreenReport {
        if mode.customChatContents?.kind.isAIAssistant == true {
            return LoomScreenReport(kind: "ai_assistant", title: L.chat.controllerAIAssistant)
        }
        guard let page, page.isLoaded() else {
            return LoomScreenReport(kind: "chat", subjectId: chatLocation.peerId.toInt64())
        }
        let messages = historyMessages().compactMap(\.message?.id).filter { $0.namespace == Namespaces.Message.Cloud }
            .map { LoomScreenReport.ItemRef(container: $0.peerId.toInt64(), group: $0.namespace, id: $0.id) }
        return LoomScreenReport(kind: "chat", subjectId: chatLocation.peerId.toInt64(), visibleItems: messages, visibleText: LoomScreenReport.visibleTexts(in: page.view, skipping: [genericView.history.view]))
    }

    public func toggleSelection() {
        chatInteraction.update { state in
            state.isSelecting ? state.withoutSelectionState() : state.withSelectionState()
        }
        context.window.refocus()
    }

    public var swipeBackUsesDistanceThreshold: Bool {
        mode == .history && context.layout == .single
    }

    public var chatLocation: ChatLocation { chatInteraction.chatLocation }
    public var chatLocationChanges: Signal<ChatLocation, NoError> { chatInteraction.chatLocationUpdates |> map { $0.value } }
    let peerView = Promise<EngineRawPeerView>()

    let emojiEffects: EmojiScreenEffect
    lazy var draftRule: Rules? = {
        let rule = ChatScreenLoomLayout.presentationDocument.map { Rules(document: $0, trust: .app) }
        rule?.onEmit = page?.onEvent
        return rule
    }()
    lazy var reactionLanding = ChatDrawnReactionLanding(environment: .live(reactions: context.reactions, effects: emojiEffects, item: { [weak self] stableId in
        guard let self, self.isLoaded() else { return nil }
        return self.genericView.history.item(stableId: stableId)
    }, list: { [weak self] in
        guard let self, self.isLoaded() else { return nil }
        return self.genericView.loomHistoryList.list
    }))

    let queue: Queue = .init(name: "messagesViewQueue", qos: .userInitiated)
    private(set) var loader: ChatHistoryLoader?
    var openingView: ChatHistoryViewSignal?
    var openingRead = Atomic(value: false)
    var openingTransition = false
    var remainingHistory: (() -> Void)?

    static var initialHistoryCount: Int { 50 }

    func canReadOpeningHistory(_ location: ChatLocation) -> Bool {
        chatInteraction.hiddenChatsFloor == nil && !HiddenChatsContext.context(for: context.account).current.opensWithoutHistory(location.peerId)
    }

    public func applyHiddenChatsCommentsFloor() {
        guard !canReadOpeningHistory(chatLocation) else { return }
        openingView = nil
        chatInteraction.hiddenChatsFloor = HiddenChatsContext.context(for: context.account).historyFloor(for: chatLocation.peerId, now: context.timestamp)
    }

    var visibleMessagesWork: DispatchWorkItem?

    let presentationUpdatesDisposable = MetaDisposable()

    var interactiveReadEnabled = false
    var swipeRevealItem: HostedRowItem?
    private var lockdownObservers: [NSObjectProtocol] = []
    var codeSyntaxHighlightDisposables: [CodeSyntaxKey: Disposable] = [:]
    private var captureExclusionToken: CaptureExclusionManager.Token?
    private weak var captureExclusionWindow: PlatformWindow?
    var isCaptureProtected: Bool = false

    let presentationDisposable = DisposableSet()
    let tasks = DisposableDict<ChatTask>()

    var profileAppearance: Signal<Appearance, NoError>?
    var profileResults = SearchMessagesResultState("", [])
    var profileCursor: SearchMessagesState?
    var profileResetScroll = false
    var profilePollRequests: [EngineMessage.Id: MetaDisposable] = [:]
    var profilePollRefreshes: DisposableDict<EngineMessage.Id>?
    var profileVotes: [EngineMessage.Id: Set<Data>] = [:]
    var profilePollEdits: [EngineMessage.Id: TelegramMediaPoll] = [:]
    let searchState: ValuePromise<SearchMessagesResultState> = ValuePromise(SearchMessagesResultState("", []), ignoreRepeated: true)

    let newestVisibleMessage = ValuePromise<EngineMessage.Id?>(nil, ignoreRepeated: true)
    let dismissedPinnedIds = ValuePromise<ChatDismissedPins>(ChatDismissedPins(ids: [], tempMaxId: nil), ignoreRepeated: true)
    let customPinnedIndex = ValuePromise<Int>(0, ignoreRepeated: true)
    let customPinnedIndexValue = Atomic<Int>(value: 0)

    let visibleMessageRange = Atomic<VisibleMessageRange?>(value: nil)

    let chatThemeValue: Promise<(ChatTheme?, TelegramPresentationTheme)> = Promise((nil, theme))
    let chatThemeTempValue: Promise<(ChatTheme?, TelegramPresentationTheme)?> = Promise(nil)

    public var chatInteraction:ChatInteraction
    public var openChat: any ChatInteractionProtocol { chatInteraction }

    let nextTransaction = Atomic<(() -> Void)?>(value: nil)
    var forwardsAfterText: Atomic<ChatInterfaceState?>?
    var agentSendBypass = false
    var agentSend: (token: Int, disposable: MetaDisposable, glow: ChatAgentGlow?)?
    var agentSendToken = 0
    var agentGlowText: (text: String, until: TimeInterval)?
    private var agentOpenReported = false

    public var pendingReadyInputs: [String] {
        uiState.isResolved ? [appliedInitialHistory ? "composer" : "history"] : uiState.awaited.map { "\($0)" }
    }

    var currentPeerView: EngineRawPeerView? { uiState.header.peer }

    var chatLocationValue: Signal<ChatLocation, NoError> { loader?.chatLocation ?? .never() }

    func showHistory(_ content: ChatHistoryLocation, chatLocation: ChatLocation? = nil, tag: EngineHistoryViewInputTag?) {
        loader?.send(.show(content, chatLocation ?? self.chatLocation, tag: tag))
    }

    var readMark = ChatReadMark()

    let chatLocationContextHolder: Atomic<ChatLocationContextHolder?>

    var selectTextController:ChatSelectText!

    private let imageDecodeDemand = ChatImageDecodeDemand {
        let images = ImageDecodeClient.shared.acquireVisibleConsumer()
        let documents = DocumentClient.shared.keepWarm()
        let contacts = DocumentClient.fast.keepWarm(prewarm: false)
        return {
            images.invalidate()
            documents.cancel()
            contacts.cancel()
        }
    }

    var contextQueryState: (ChatPresentationInputQuery?, Disposable)?
    var urlPreviewQueryState: (String?, Disposable)?

    var textSendFlight: ChatTextSendFlight?
    var alwaysUseAISettings: ChatAIEditorSettings?
    var alwaysUseAIRequestId: UUID?
    var alwaysUseAIFailedDraft: ChatTextInputState?
    var alwaysUseAIAnimation: ChatAIRewriteAnimation?
    var alwaysUseAIPreviewDraft: ChatTextInputState?

    func stopAlwaysUseAIAnimation() {
        alwaysUseAIPreviewDraft = nil
        guard isLoaded() else { return }
        let inputView = genericView.inputView
        guard let animation = alwaysUseAIAnimation else {
            inputView.sendButton.rewrite("end")
            return
        }
        animation.stop()
        alwaysUseAIAnimation = nil
        if inputView.aiRewriteHeightFloor > 0 {
            inputView.aiRewriteHeightFloor = 0
            inputView.inputDidUpdateLayout(animated: false)
        }
    }

    func cancelAlwaysUseAIRequest() {
        alwaysUseAIRequestId = nil
        cancel(.rewrite)
        alwaysUseAIFailedDraft = nil
        stopAlwaysUseAIAnimation()
    }
    weak var videoRecorderModal: LoomScreenModal?

    var adActions: LoomSponsoredActions?

    var liveTranslate: ChatLiveTranslateContext?
    var stories: PeerExpiringStoryListContext?
    var themeSelector: LoomScreenController?
    var themeSelectorPreviewID: UUID?

    private(set) var uiState = ChatControllerState()
    var isHeaderScheduled = false
    var appliedPresentation: ChatPresentationInterfaceState?

    var groupsInCommon: GroupsInCommonContext?

    func mutateState(_ change: (inout ChatControllerState) -> Void) {
        assert(Thread.isMainThread)
        var state = uiState
        change(&state)
        let isHeaderChanged = state.headerVersion != uiState.headerVersion
        uiState = state
        loader?.show(state)
        if isHeaderChanged {
            if chatInteraction.isProfileTab {
                chatInteraction.update { $0.updatingHeader { $0.mainPeer = state.header.peer?.peers[chatLocation.peerId] } }
            } else { headerChanged() }
        }
    }

    var localVoiceTranscriptionRequests: [EngineMessage.Id: MetaDisposable] = [:]

    let viewCountClientId: Int32 = {
        defer { nextClientId += 1 }
        return nextClientId
    }()
    lazy var messageManagers = ChatMessageNeed.managers { [weak self] in self?.process($0, $1) }
    var readMetricsManager: MessageReadMetricsManager?
    var newsRecommendationVisit: NewsRecommendationVisit?
    public var isAdditionalChat = false
    var feedEventSurface: EngineFeedSurface {
        if chatInteraction.peerId == context.account.peerId { return .saved }
        if mode.isThreadMode { return .discussion }
        if let channel = chatInteraction.peer as? TelegramChannel, case .broadcast = channel.info { return .channel }
        return .chat
    }

    var historyState:ChatHistoryState = ChatHistoryState() {
        didSet {
            assert(Thread.isMainThread)
            genericView.updateScroller(atEnd: historyState.isDownOfHistory)
        }
    }

    func cancelMessageFocus() {
        cancel(.focus)
        cancel(.jump)
        cancel(.nextUnseen)
        cancel(.date)
        chatInteraction.loadingMessage.set(.single(false))
    }

    public func clearReplyStack() {
        self.historyState = historyState.withClearReplies()
    }

    var sentPromptKeepsPlace: Bool {
        let model = genericView.history
        return model.liftsSentPrompts && historyState.reply() == nil && historyView?.originalView?.laterId == nil
            && model.positionBridge.keepsSentPromptPlace
    }

    public func scrollup(force: Bool = false) -> Void {

        assert(Thread.isMainThread)

        chatInteraction.update({ $0.withUpdatedTempPinnedMaxId(nil) })

        self.cancelMessageFocus()

        if let reply = historyState.reply() {

            chatInteraction.focusMessageId(nil, .init(messageId: reply, string: nil), .CenterEmpty)
            historyState = historyState.withRemovingReplies(max: reply)
        } else {
            guard historyView?.originalView?.laterId != nil, let loader else {
                return genericView.history.scroll(to: .down(!force))
            }
            run(.jump, pendingToast(loader.jump(to: .newest, scroll: .down(!force)), for: context.window).start())
        }
    }

    func loadPositionWindow(_ target: WindowTarget) -> Bool {
        let view = historyView?.originalView
        switch target {
        case .newest:
            guard view?.laterId != nil else { return false }
            showHistory(.Scroll(index: .upperBound, anchorIndex: .upperBound, sourceIndex: .upperBound, scrollPosition: .down(true), count: requestCount, animated: true), tag: loader?.tag)
            return true
        case .oldest:
            guard view?.earlierId != nil else { return false }
            showHistory(.Scroll(index: .lowerBound, anchorIndex: .lowerBound, sourceIndex: .lowerBound, scrollPosition: .up(true), count: requestCount, animated: true), tag: loader?.tag)
            return true
        case .around:
            return false
        }
    }

    var requestCount: Int {
        return 30
    }

    private var dropsAppearAnimations = false

    private func removeOffscreenAppearAnimationsBeforeCommit() {
        guard !dropsAppearAnimations else { return }
        dropsAppearAnimations = true
        Platform.current.compositor.beforeCommit { [weak self] in
            guard let self else { return }
            self.dropsAppearAnimations = false
            Hosts.current.dropAppearAnimations(self.genericView.view)
        }
    }

    private func updateFloatingAvatars(_ theme: TelegramPresentationTheme) {
        let showsAuthors = chatInteraction.peer.map { peer in
            peer.isGroup || peer.isChannel || peer.isSupergroup || peer.id == context.peerId || peer.id == repliesPeerId || peer.id == verifyCodePeerId || mode.isSavedMessagesThread
                || peer is TelegramUser && ChatHistoryMetrics.current.wideAvatarsInPrivateChats
        }
        genericView.loomHistoryList.pins.photos.isEnabled = theme.bubbled && showsAuthors ?? false
    }

    func updateHistoryEmptyItem() {
        genericView.updateEmptyHistory(historyView?.theme ?? theme)
    }

    public func pageLoaded() {
        guard let page, chatView == nil else { return }
        if !chatInteraction.isProfileTab, case .peer = chatLocation, mode == .history, focusTarget == nil, chatInteraction.presentation.initialAction == nil,
           openingView == nil, canReadOpeningHistory(chatLocation) { _ = startOpeningHistory(chatLocation) }
        if !chatInteraction.isProfileTab { Platform.current.glass.beginRecording() }
        let surface = ChatControllerView(frame: page.bounds, chatInteraction: chatInteraction, page: page)
        chatView = surface
        page.view.assistantContextProvider = nil
        surface.history.delegate = self
        selectTextController = ChatSelectText(source: surface.loomHistoryList)
        chatInteraction.messageProgress = { [weak self] id in
            self?.genericView.loomHistoryList.list.messageProgress(id)
        }

        let plainLayout = prefersPlainLayout
        let loader = ChatHistoryLoader(context: context, interaction: chatInteraction, holder: chatLocationContextHolder, queue: queue, size: page.atomicSize,
                                       plainLayout: plainLayout, openingView: chatInteraction.hiddenChatsFloor == nil ? openingView : nil, host: self)
        loader.openingRead = openingRead
        if let profileAppearance {
            page.embeddedScrollView = surface.loomHistoryList.surfaceView
            self.loader = loader
            loader.follow(search: searchState.get())
            follow(\.header.peer, context.engine.peers.peerView(id: chatLocation.peerId) |> map(Optional.init))
            show(profileAppearance) { chat, appearance in
                chat.page?.set("profileBubbled", .bool(appearance.presentation.bubbled))
                chat.mutateState {
                    $0.appearance = appearance
                    $0.presentation = appearance.presentation
                    $0.followsEverySource = true
                }
            }
            installPollsActions()
            installMessageActionsActions()
            installScrollHandling()
            page.readyOnce()
            showLatestProfileHistory()
            return
        }
        configureChatView()

        let context = self.context
        let chatInteraction = self.chatInteraction
        let mode = self.mode

        let customChatContents = chatInteraction.mode.customChatContents
        let plainContent = plainLayout || customChatContents?.kind.isAIAssistant == true
        chatInteraction.hidesCustomHeaderActions = plainLayout
        chatInteraction.assistantLayout = customChatContents?.kind.isAIAssistant == true

        let messages = context.engine.messages
        if case let .thread(message) = self.chatLocation, message.isForumPost {
            presentationDisposable.add(messages.keepMessageCountersSyncrhonized(peerId: message.peerId, threadId: message.threadId).startStrict())
        } else if self.chatLocation.peerId == context.account.peerId {
            let counters = self.chatLocation.threadId.map { messages.keepMessageCountersSyncrhonized(peerId: context.account.peerId, threadId: $0) }
                ?? messages.keepMessageCountersSyncrhonized(peerId: context.account.peerId)
            presentationDisposable.add(counters.startStrict())
            presentationDisposable.add(context.engine.stickers.refreshSavedMessageTags(subPeerId: self.chatLocation.threadId.flatMap(EnginePeer.Id.init)).startStrict())
        }

        var speedToastUntil = 0.0
        show(context.account.network.networkSpeedLimitedEvents) { chat, event in
            guard Date.timeIntervalSinceReferenceDate > speedToastUntil, chat.interactiveReadEnabled, chat.page?.isOnScreen == true,
                  chat.navigationController?.controller === chat.page, chat.genericView.view.window === context.window,
                  Platform.current.application.isActive, context.window.isKeyWindow, context.window.isExposed,
                  !LoomModals.has(in: context.window), !LoomPopovers.has(in: context.window) else { return }
            let direction: String
            let factor: Int32
            switch event {
            case let .download(.message(id)):
                guard chat.visibleMessageIdsForReading([id]).contains(id) else { return }
                direction = "download"
                factor = context.appConfiguration.getGeneralValue("upload_premium_speedup_download", orElse: 10)
            case .upload:
                direction = "upload"
                factor = context.appConfiguration.getGeneralValue("upload_premium_speedup_upload", orElse: 10)
            }
            guard case let .record(toast)? = ChatControllerToasts.output(["kind": .string("speedLimit"), "event": .string(direction), "factor": .int(Int(factor))]),
                  let title = toast["title"]?.asString, let text = toast["text"]?.asString,
                  let seconds = toast["seconds"]?.asDouble, context.account.network.claimNetworkSpeedLimitToast(for: event) else { return }
            speedToastUntil = Date.timeIntervalSinceReferenceDate + seconds
            _ = LoomToast.present(ToastRequest(text: text, title: title, seconds: seconds, callback: { _ in
                context.showPremium(.upload_limit, features: true)
            }), for: context.window)
        }

        genericView.history.emptyChecker = { [weak self] items in
            self?.genericView.historyLoading != true && !items.contains { item in
                if item is ChatCompactAssistantWidgetItem { return true }
                guard let message = (item as? ChatHistoryMessageRow)?.message else { return false }
                return switch (message.extendedMedia as? TelegramMediaAction)?.action {
                case .groupCreated?: coreMessageMainPeer(message)?.groupAccess.isCreator == false
                case .groupMigratedToChannel?, .channelMigratedFromGroup?: false
                default: true
                }
            }
        }

        switch chatLocation {
        case let .peer(peerId):
            self.peerView.set(context.account.viewTracker.peerView(peerId, updateData: true))
            let _ = context.engine.peers.checkPeerChatServiceActions(peerId: peerId).start()
        case let .thread(data):
            let peerId = mode.isSavedMessagesThread ? EnginePeer.Id(data.threadId) : data.peerId
            self.peerView.set(context.account.viewTracker.peerView(peerId))
        }

        var layout = context.layout
        show(context.layoutValue) { chat, value in
            guard layout != value else { return }
            layout = value
            guard chat.navigationController != nil else { return }
            DispatchQueue.main.async { [weak chat] in
                chat?.genericView.history.reloadData()
                chat?.updateBubblesBackButton()
            }
        }

        let lockdownAccount = context.peerId
        presentationDisposable.add(context.engine.data.subscribe(TelegramEngine.EngineData.Item.Contacts.List(includePresences: false)).start(next: { list in
            LockdownContentPolicy.update(account: lockdownAccount, contacts: Set(list.peers.map(\.id)))
        }))
        lockdownObservers = [LockdownContentPolicy.lockdownChanged, LockdownContentPolicy.trustChanged].map {
            NotificationCenter.default.addObserver(forName: $0, object: nil, queue: .main) { [weak self] _ in self?.mutateState { $0.lockdownGeneration = LockdownContentPolicy.generation } }
        }

        openingView = nil
        self.loader = loader
        page.hostedTransitionLock = { [weak self] moving in
            guard let self else { return }
            self.openingTransition = moving
            if !moving, let resume = self.remainingHistory {
                self.remainingHistory = nil
                resume()
            }
        }

        followAppearance(plainContent: plainContent)
        followTranslation()
        followPeerStatus()

        if #available(macOS 10.15, *), let walletContext = ChatHistoryUIHooks.walletHooks.walletContext(context) {
            follow(\.history.walletFiatRate, awaited: false, walletContext.chatFiatRateState |> map { $0.map { WalletFiatRateProjection(unitsPerGram: $0.unitsPerGram, currencySymbol: $0.currencySymbol) } })
        }

        if #available(macOS 10.15, *) { followVoiceTranscription() }

        loader.follow(search: searchState.get())

        let count = Self.initialHistoryCount
        let location:ChatHistoryLocation

        if case let .thread(data) = chatLocation, case let .lowerBoundMessage(index) = data.initialAnchor {
            location = .Scroll(index: .message(index), anchorIndex: .message(index), sourceIndex: .message(index), scrollPosition: .up(false), count: count, animated: false)
        } else if case .peer = chatLocation, self.chatInteraction.hiddenChatsFloor != nil {
            location = .Scroll(index: .upperBound, anchorIndex: .upperBound, sourceIndex: .upperBound, scrollPosition: .down(false), count: 200, animated: false)
        } else if let focusTarget = self.focusTarget {
            let messageId = focusTarget.messageId
            location = .InitialSearch(location: .id(messageId, focusTarget.string, focusTarget.range), count: count, cachedAnchor: focusTarget.cachedAnchor)
            genericView.history.positionBridge.openingTarget = { item in
                (item as? ChatHistoryMessageRow)?.messages.contains(where: { $0.id == messageId }) == true
            }
            if case .peer = chatLocation {
                genericView.history.defersFocusUntilAppear = true
            }
        } else {
            location = .Initial(count: count, scrollPosition: nil)
        }
        var initialChatLocation = chatLocation
        if case let .openTopic(thread) = chatInteraction.presentation.initialAction { initialChatLocation = .thread(thread) }
        appliedPresentation = ChatPresentationInterfaceState(chatLocation: self.chatLocation, chatMode: mode)
        showHistory(location, chatLocation: initialChatLocation, tag: mode.tagMask.flatMap { .tag($0) })
        chatInteraction.update { $0.withUpdatedChatLocation(initialChatLocation) }

        followHeader(page)
        followAds()
        followGroupMembers()
        followReading(page)
        mutateState { $0.followsEverySource = true }

        installHistoryInteractions()
        installDeletionActions()
        installMentionsReactionsActions()
        installEditingActions()
        installScreenEffectsActions()
        installFocusActions()
        installPollsActions()
        installStoriesActions()
        installTranslationActions()
        installAttachmentsActions()
        installMessageActionsActions()
        installChatMembershipActions()
        installSendingActions()
        installMessageBlocksActions()
        installPinnedActions()
        installDiceActions()
        installMonoforumActions()
        installPeerSafetyActions()
        installNoticesActions()
        installSelectionActions()
        installPeerInfoActions()

        var currentThreadId: EngineMessage.Id?

        chatInteraction.openReplyThread = { [weak self] messageId, isChannelPost, modalProgress, mode in
            let progress = LoomSpinnerBinding.current ?? (modalProgress ? self?.chatInteraction.messageProgress(messageId) : nil)
            let resolved = fetchAndPreloadReplyThreadInfo(context: context, messageId: messageId, preload: !isChannelPost)
            |> take(1)
            |> deliverOnMainQueue
            |> mapToSignal { [weak self] result -> Signal<LoomScreenController, FetchChannelReplyThreadMessageError> in
                guard self != nil else { return .complete() }
                return Self.threadPage(result, origin: mode.originId, focus: isChannelPost ? nil : ChatFocusTarget(messageId: mode.originId), in: context)
            }
            let delivered = resolved |> deliverOnMainQueue
            let signal = modalProgress ? withLoomSpinner(delivered, progress: progress, window: context.window) : delivered

            currentThreadId = mode.originId

            let setThreadLoading: (EngineMessage.Id?) -> Void = { [weak self] messageId in
                self?.mutateState { state in
                    state.threadLoading = messageId
                }
            }
            delay(0.2, closure: {
                if currentThreadId == mode.originId {
                    setThreadLoading(mode.originId)
                }
            })

            self?.run(.comments, signal.start(next: { [weak self] controller in
                setThreadLoading(nil)
                currentThreadId = nil
                guard let self, let navigation = self.navigationController,
                      !isChannelPost || navigation.controller === self.page else { return }
                ChatController.binding(controller)?.applyHiddenChatsCommentsFloor()
                navigation.push(controller)
            }, error: { _ in
                setThreadLoading(nil)
                currentThreadId = nil
                (isChannelPost ? MissingThread.post : .message).say(in: context.window)
            }))
        }

        installNavigationActions()

        followNewTopics()
        followActivity()
        installScrollHandling()
        installScheduledModeInteractions()
        if mode == .history, case .peer = initialChatLocation {
            let initial = uiState.header.peer.map { Signal<EngineRawPeerView, NoError>.single($0) } ?? (peerView.get() |> take(1) |> deliverOnMainQueue)
            page.presentWhen(initial |> afterNext { [weak self] view in
                guard let self, !self.appliedInitialHistory else { return }
                if self.currentPeerView == nil { self.mutateState { $0.header.peer = view } }
                self.updateBackgroundColor(self.uiState.history.presentation.controllerBackgroundMode)
                self.genericView.layoutOnce {
                    self.applyHeader(animated: false)
                    self.genericView.inputView.updateInterface(with: self.chatInteraction)
                }
                ChatHistoryTrace.mark("Loom chat header and composer ready")
            } |> mapToSignal { [openingRead, ready = page.ready] _ in openingRead.with { $0 } ? ready.get() |> filter { $0 } : .single(true) })
        }
    }

    public func pageLayout(_ frame: NSRect, previous: NSRect?, inset: CGFloat, curve: LoomCurve?) {
        if chatInteraction.isProfileTab, let insets = page?.pageInsets {
            genericView.history.contentInsets = .init(top: insets.top, left: 0, bottom: insets.bottom, right: 0)
            return
        }
        guard previous != frame || genericView.currentHeaderInset != inset else { return }
        genericView.currentHeaderInset = inset
        genericView.updateLayout(curve?.motion ?? .null)
    }

    func openScheduledChat() {
        self.chatInteraction.saveState(scrollState: self.immediateScrollState())
        if let navigation = self.navigationController { LoomScreens.open("chat.screen", context: context, native: ["location": self.chatLocation, "mode": ChatMode.scheduled], presentation: .push, navigation: navigation) }
    }

    public func windowKeyChanged(_ active: Bool) {
        guard !chatInteraction.isProfileTab else { return }
        if !active { chatInteraction.voiceTranscription?.stopForNavigation() }
        updateInteractiveReading()
        if active, !chatInteraction.hasUnsavedDraft { readDraft() } else { chatInteraction.saveState(scrollState: immediateScrollState()) }
        if active {
            genericView.history.notifyScrollHandlers()
            readMetricsManager?.resume()
        } else {
            readMetricsManager?.pause()
        }
        setVisibleRefreshActive(active)
    }

    public func saveBeforeLeaving(until deadline: DispatchTime) {
        guard !chatInteraction.isProfileTab else { return }
        chatInteraction.invalidateDeferredSendActions()
        let unsent = forwardsAfterText?.swap(nil)
        nextTransaction.swap(nil)?()
        if let unsent {
            chatInteraction.update { $0.updatedInterfaceState {
                $0.withUpdatedForwardMessageIds(unsent.forwardMessageIds, options: unsent.forwardOptions)
            } }
        }
        let keepsRecording = !AppQuit.isAgreed && chatInteraction.storesDraft
        let recording = keepsRecording ? chatInteraction.presentation.recordingState?.keep(in: chatLocation, context: context) : nil
        chatInteraction.saveState(scrollState: immediateScrollState(), until: deadline)
        _ = recording?.wait(timeout: deadline)
    }

    private func setVisibleRefreshActive(_ isActive: Bool) {
        messageManagers[.reactions]?.setActive(isActive)
        messageManagers[.factCheck]?.setActive(isActive)
    }

    func canInteractiveRead() -> Bool {
        guard self.interactiveReadEnabled, !self.genericView.history.isAnimateScrolling else { return false }
        let scroll = genericView.scroll
        let hasEntries = historyView?.filteredEntries.count ?? 0 > 1
        let checkScroll = self.historyState.isDownOfHistory && scroll.rect.minY == genericView.history.frame.height && hasEntries
        return checkScroll && !context.sharedContext.lockState.isLocked && context.window.isKeyWindow
    }

    var installedInteractiveReadingKey: ChatReadingHelpers.InteractiveReadingKey?

    func messageInCurrentHistoryView(_ id: EngineMessage.Id) -> EngineRawMessage? {
        historyView?.filteredEntries.first { $0.entry.message?.id == id }?.entry.message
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

    weak var dustLayerView: DustLayer? = nil

    var historyView: ChatHistoryView?

    var unreadAfterScroll: ChatUnreadCounts?
    var pendingUnreadScroll = false

    public func showInlineAudioPlayer(_ controller: APController) {
        controller.show(attachVisible: audioAttach)
        attachVisibleAudioListeners(controller)
    }

    private var audioAttach: (APController) -> Void { { [weak self] in self?.attachVisibleAudioListeners($0) } }

    private func attachVisibleAudioListeners(_ controller: APController) {
        InstantVideoPIP.attach(controller: controller, context: context, history: genericView.history, peerId: chatInteraction.peerId, cachedData: chatInteraction.presentation.cachedData as? CachedUserData)
        controller.notifyGlobalStateChanged(animated: false)
    }

    public func refreshPluginSurfaces() {
        guard isLoaded() else { return }
        genericView.bubblesView.refreshPluginHeader()
        genericView.inputView.refreshPluginAccessory()
    }

    var headerVideoPeer: EngineRawPeer? {
        guard chatInteraction.mode == .history, chatInteraction.peerId != chatInteraction.interactionContext.peerId,
              let peer = chatInteraction.presentation.mainPeer, peer.hasVideo else { return nil }
        return peer
    }

    var headerPhotoAccessibilityActionName: String? {
        if genericView.bubblesView.hasStories { return L.voiceOver.commonStories }
        return headerVideoPeer?.largeProfileImage == nil ? nil : L.voiceOver.commonProfilePhoto
    }

    private func handleChatReturn() -> KeyHandlerResult {
        guard let recorder = chatInteraction.presentation.recordingState else { return .rejected }
        if let event = Platform.current.input.currentEvent, ChatSilentSendShortcut.matches(event) { return .invoked }
        if let transcription = chatInteraction.voiceTranscription, transcription.isActive {
            transcription.perform(.edit)
        } else {
            chatInteraction.sendRecording(recorder, via: .keyboard)
        }
        return .invoked
    }

    var didCleanup: Bool = false

    public func readyToDetach() {
        if !chatInteraction.isProfileTab { cancelAlwaysUseAIRequest() }
        chatInteraction.voiceTranscription?.stopForNavigation()
        chatInteraction.invalidateDeferredSendActions()
    }

    deinit {
        if !chatInteraction.isProfileTab, let floor = chatInteraction.hiddenChatsFloor {
            HiddenChatsContext.context(for: context.account).endMainSession(peerId: chatInteraction.peerId, floor: floor, now: context.timestamp)
        }
        imageDecodeDemand.setVisible(false, in: nil)
        agentSend?.disposable.dispose()
        lockdownObservers.forEach { NotificationCenter.default.removeObserver($0) }
        cleanup()
    }

    func glowAgentLandingAfterUpdate() {
        guard let pending = agentGlowText, ProcessInfo.processInfo.systemUptime < pending.until else {
            return
        }
        if textSendFlight?.isActive == true {
            return
        }
        let list = genericView.loomHistoryList.list
        for row in historyMessages() {
            guard let message = row.message, isOwnAgentMessage(EngineMessage(message)), message.text.trimmingCharacters(in: .whitespacesAndNewlines) == pending.text else { continue }
            if row.view == nil { list.refreshRowViews() }
            guard row.view == nil, let drawn = list.drawnGlow(for: row) else { continue }
            guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return }
            agentGlowText = nil
            let glow = ChatAgentGlow(host: drawn.host, rect: drawn.rect, cornerRadius: drawn.radius, environment: environment)
            return delay(1.2) { glow?.finish() }
        }
    }

    private func suspendChat() {
        chatInteraction.invalidateDeferredSendActions()
        imageDecodeDemand.setVisible(false, in: nil)
        chatInteraction.mediaSendFlight?.cancel()
        cancelAlwaysUseAIRequest()
        self.cancelMessageFocus()
        chatInteraction.voiceTranscription?.stopForNavigation()

        readMetricsManager?.pause()
        setVisibleRefreshActive(false)

        self.emojiEffects.removeAll()
        self.reactionLanding.cancel()

        cancel(.appearance)
        cancel(.peek)

        genericView.inputContextHelper.viewWillRemove()
        chatInteraction.saveState(scrollState: immediateScrollState())

        context.window.removeAllHandlers(for: self)
        if chatInteraction.hiddenChatsFloor == nil { LoomModals.keep(self, in: context.window) }

        if let window = window {
            if window !== context.window {
                window.removeAllHandlers(for: self)
            }
            selectTextController.removeHandlers(for: window)
        }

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
        imageDecodeDemand.setVisible(true, in: window)
        isAnalyticsVisible = true
        if !chatInteraction.isProfileTab { context.addRecentlyUsedPeer(peerId: chatInteraction.peerId) }
        if !agentOpenReported, mode.customChatContents == nil, let peer = chatInteraction.peer, let observe = ChatAgentHooks.observeInAccount {
            agentOpenReported = true
            observe(context.peerId.toInt64(), peer.id, peer.displayTitle, .chatOpened)
        }

        updateBubblesBackButton()

        if case let .closeAfter(peek) = self.chatInteraction.presentation.initialAction {
            self.chatInteraction.closeAfterPeek(peek)
        }

        let context = self.context

        context.entertainmentPanel?.update(with: chatInteraction)
        context.entertainmentPanel?.prepareForPresentation()
        context.bindings.panes?.focusEmoji(DeviceSettings.sidebarShown, animated: false)
        chatInteraction.update(animated: false, { $0.withToggledSidebarShown(context.bindings.panes?.showsEmoji) })
        if let page = self.page { context.bindings.panes?.setTopics(owner: page, page: forumSidebarController, open: genericView.forumSidebarOpen) }

        self.run(.failures, (context.account.pendingMessageManager.failedMessageErrorEvents(peerId: chatInteraction.peerId, isScheduled: self.mode == .scheduled)
        |> deliverOnMainQueue).start(next: { [weak self] code in
            guard let self else { return }
            let failure = ChatSendFailure.spec(code: code, peer: self.chatInteraction.presentation.mainPeer.map { ($0.isChannel, $0.compactDisplayTitle) })
            let text = failure?["text"]?.asString ?? code
            let title = failure?["title"]?.asString ?? ""
            if let moreInfo = failure?["more"]?.asString {
                LoomAppUI.ask(text, title: title, third: moreInfo, for: context.window) { [weak self] answer in
                    guard let self, answer.third else { return }
                    inAppLink.followResolvedName(link: "@spambot", username: "spambot", postId: nil, forceProfile: false, context: context, action: nil, callback: self.chatInteraction.openInfo).open()
                }
            } else {
                LoomAppUI.info(text, title: title, for: context.window)
            }
        }))

        if let reason = chatInteraction.peer?.restrictionText(context.contentSettings) {
            LoomAppUI.info(reason, for: context.window) { [weak self] _ in
                self?.page?.dismiss()
            }
        }

        installWindowHandlers()

        startAppearanceSubscriptions()
        readDraft()
    }

    var isTextFocusOutsideInput: Bool {
        context.window.hasEditableTextResponder && context.window.focusTarget !== genericView.inputView.textView.responder
    }

    private weak var focusBeforeOpening: LoomFocusTarget?
    var typingHold: LoomTypingHold?
    var opensWithAction = false
    var hasCaretInOtherField: Bool { isTextFocusOutsideInput && (context.window.focusTarget !== focusBeforeOpening || context.window.hasFocus(in: genericView.view)) }

    func endOpening(_ hold: LoomTypingHold?, acts: Bool) {
        let takesFocus = genericView.view.window === context.window && navigationController?.controller === page && !LoomModals.has(in: context.window) && !hasCaretInOtherField
        if takesFocus { _ = context.window.makeFirstResponder(firstResponder()) }
        hold?.end(opened: takesFocus && !acts)
        if !takesFocus, LoomModals.has(in: context.window) { run(.composerFocus, (chatCoveringModalSignal(context) |> filter { !$0 } |> take(1)).start(next: { [weak self] _ in if let self, !LoomModals.has(in: context.window) { self.endOpening(nil, acts: false) } })) }
    }

    public func firstResponder() -> LoomFocusTarget? { chatInteraction.isProfileTab ? nil : mode == .preview ? genericView.view : genericView.responder }

    private func prepareChat() {
        focusBeforeOpening = context.window.focusTarget
        imageDecodeDemand.setVisible(true, in: window)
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
            guard let page = self.page else { return }
            let focus = self.mode == .history && !self.appliedInitialHistory ? page.ready.get() : .single(true)
            self.show(focus |> filter { $0 } |> take(1)) { chat, _ in
                chat.endOpening(chat.typingHold, acts: chat.opensWithAction)
                chat.typingHold = nil
            }
        }

        let context = self.context

        self.genericView.history.notifyScrollHandlers()
        if let controller = APController.current(context), let navigation = navigationController, navigation.hasHeader(.audio) {
            ChatUIHooks.restoreInlineAudioPlayer(navigation, controller, context, audioAttach)
            attachVisibleAudioListeners(controller)
        }

        context.reactions.sentStarReactions = { [weak self] messageId, count in
            guard let self else { return }
            self.genericView.updateStars(context: self.context, count: Int32(count), messageId: messageId)
        }
        context.reactions.forceSendStarReactions = { [weak self] in self?.genericView.forceCancelPendingStars() }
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

    static func opener(_ context: Context, _ args: LoomScreenArguments) -> ((LoomScreenController) -> Void)? {
        if let tab = args.state["profileTab"]?.asString, !tab.isEmpty {
            guard tab == "polls" || tab == "saved", let id = args.peer(), let profile: ChatInteraction = args.native("interaction"),
                  let origin: AnalyticsContext = args.native("analytics") else { return nil }
            let saved = tab == "saved"
            let location: ChatLocation = saved ? .makeSaved(context.peerId, peerId: id) : .peer(id)
            let mode: ChatMode = saved ? .thread(mode: .saved(origin: .init(peerId: id, namespace: 0, id: 0))) : .history
            let colors: Signal<ProfileColors?, NoError> = args.native("colors") ?? .single(nil)
            let embedded: Bool = args.native("embedded") ?? false
            return { page in
                let chat = ChatController(page: page, context: context, chatLocation: location, mode: mode, focusTarget: nil,
                                          initialAction: nil, chatLocationContextHolder: nil, profile: profile)
                page.analyticsScreen = saved ? .peerInfoMediaSaved : .peerInfoMediaPolls
                chat.chatInteraction.inheritedAnalyticsContext = Analytics.shared.captureContext(engine: context.engine, peerId: id, inherited: origin)
                page.set("profileEmbedded", .bool(embedded))
                var appearance = appearanceSignal
                if saved {
                    chat.presentationDisposable.add(context.engine.stickers.refreshSavedMessageTags(subPeerId: id).startStrict())
                    let wallpaper = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Wallpaper(id: id)) |> distinctUntilChanged
                    appearance = combineLatest(appearanceSignal, wallpaper, accountChatThemes(for: context)) |> deliverOnMainQueue |> map { [weak page] app, wallpaper, themes in
                        var theme = app.presentation.withUpdatedEmoticonThemes(themes)
                        if let wallpaper { theme = theme.withUpdatedWallpaper(.init(wallpaper: .init(wallpaper), associated: nil)) }
                        if !embedded { page?.presentationOverride = wallpaper == nil ? nil : theme }
                        return Appearance(language: app.language, presentation: theme)
                    }
                }
                chat.profileAppearance = combineLatest(appearance, colors) |> map { app, colors in
                    guard embedded else { return app }
                    var theme = app.presentation
                    if !theme.bubbled { theme = theme.withUpdatedChatMode(true) }
                    if let colors {
                        theme = theme.withUpdatedColors(theme.colors.withMediaBubbleColors(fill: colors.backgroundColor, text: colors.textColor, accent: colors.accentColor))
                    }
                    return Appearance(language: app.language, presentation: theme)
                }
                page.pageSession = chat
            }
        }
        let peer = args.state["peerId"]?.asInt.map { ChatLocation.peer(EnginePeer.Id(Int64($0))) }
        guard let location: ChatLocation = peer ?? args.native("location") else { return nil }
        let contents: (any ChatCustomContentsProtocol)? = args.native("contents")
        let mode: ChatMode = contents.map { .customChatContents(contents: $0) } ?? args.native("mode") ?? .history
        return { page in
            let chat = ChatController(page: page, context: context, chatLocation: location, mode: mode, focusTarget: args.native("focus"),
                initialAction: args.native("action"), chatLocationContextHolder: args.native("holder"), additional: args.state["additional"] == true)
            if args.state["assistant"] == true { chat.prefersPlainLayout = true; chat.opensLinksInRoot = true }
            page.pageSession = chat
        }
    }

    private init(page: LoomScreenController, context: Context, chatLocation: ChatLocation, mode: ChatMode, focusTarget: ChatFocusTarget?, initialAction: ChatInitialAction?, chatLocationContextHolder: Atomic<ChatLocationContextHolder?>?, additional: Bool = false, profile: ChatInteraction? = nil) {
        self.page = page
        self.context = context
        self.focusTarget = focusTarget
        self.chatLocationContextHolder = chatLocationContextHolder ?? Atomic<ChatLocationContextHolder?>(value: nil)
        self.mode = mode; self.isAdditionalChat = additional
        self.chatInteraction = ChatInteraction(chatLocation: chatLocation, context: context, mode: mode, isPeerSavedMessages: profile != nil && mode.isSavedMode, isProfileTab: profile != nil)
        if chatLocation.peerId != context.peerId {
            self.chatInteraction.hiddenChatsFloor = HiddenChatsContext.context(for: context.account).historyFloor(for: chatLocation.peerId, now: context.timestamp)
        }
        isAdChat = if case .ad = initialAction { true } else { false }
        opensWithAction = initialAction != nil

        var takeTableItem: ((EngineMessage.Id) -> (any ChatHistoryMessageRow)?)? = nil

        self.emojiEffects = EmojiScreenEffect(context: chatInteraction.interactionContext, takeHistoryItem: { takeTableItem?($0) })
        if let profile {
            chatInteraction.openInfoWithAnalytics = profile.openInfoWithAnalytics
            chatInteraction.openInfo = profile.openInfo
            chatInteraction.deleteMessages = profile.deleteMessages
            chatInteraction.forwardMessages = profile.forwardMessages
            chatInteraction.inlineAudioPlayer = profile.inlineAudioPlayer
            chatInteraction.focusMessageId = { [weak chatInteraction] _, target, _ in
                context.openChat(.peer(target.messageId.peerId), in: context.bindings.rootNavigation(), mode: .history, focus: target, action: nil, holder: nil, additional: true, analyticsContext: chatInteraction?.inheritedAnalyticsContext)
            }
            page.barHeight = 0
            page.onEvent = { [weak self] event, args in
                guard let self else { return }
                if event == "profileQuery", let query = args.first?.asString { searchProfile(query) }
                if event == "visible", args.first?.isTruthy == true, let window {
                    selectTextController?.initializeHandlers(for: window, chatInteraction: chatInteraction)
                } else if event == "suspend", let window {
                    selectTextController?.removeHandlers(for: window)
                }
            }
            return
        }
        if mode == .scheduled { page.set("removeOnExit", .bool(true)) }
        page.hostedAgentScreen = { [weak self] in self?.chatAgentScreen }
        page.hostedHeaderOffset = { [weak self] overflow, curve in
            self?.chatView?.updateNavigationOverflow(overflow, curve?.motion ?? .null)
        }
        page.hostedEscape = { [weak self] in self?.chatEscapeKeyAction() ?? .rejected }
        page.hostedReturn = { [weak self] in self?.handleChatReturn() ?? .rejected }
        page.onEvent = { [weak self] event, args in
            guard let self else { return }
            switch event {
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
            self?.chatInteraction.leaveUnfinishedEdit()
            self?.cancel(.comments)
            self?.presentationUpdatesDisposable.dispose()
        }
        if let peerId = chatInteraction.alwaysUseAIEditorPeerId {
            show(ChatAIEditorSettings.observe(engine: context.engine, peerId: peerId)) { chat, settings in
                guard chat.alwaysUseAISettings != settings else { return }
                chat.cancelAlwaysUseAIRequest()
                chat.alwaysUseAISettings = settings
                if chat.isLoaded() { chat.genericView.inputView.sendButton.setAIRewriteAvailable(settings?.mode != nil) }
            }
        }
        if mode.isSavedMessagesThread {
            SavedChatControllerRegistry.shared.add(page)
        }

        page.analyticsContext = Analytics.shared.privacyContext(peerId: chatLocation.peerId)
        page.barHeight = 0

        self.chatInteraction.update(animated: false, {$0.updatedInitialAction(initialAction)})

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
        emojiEffects.replaySticker = { [weak self] item in
            guard let self, self.isLoaded() else { return }
            self.genericView.loomHistoryList.list.replaySticker(item)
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

    func relayoutForSelectionColumn(animated: Bool) {
        genericView.syncScreenChrome(animated ? "panels" : .null)
    }

    func playUnseenReactions(_ messageIds: Set<EngineMessage.Id>, checkUnseen: Bool = false) {
        for row in historyMessages() where row.view == nil && row.firstMessage.map({ messageIds.contains($0.id) }) == true {
            genericView.loomHistoryList.list.playUnseenDrawnReaction(for: row, checkUnseen: checkUnseen, effects: emojiEffects)
        }
    }

    private var dropActions: [String: (PlatformPasteboard) -> Void] = [:]

    public var backTitle: String? {
        ChatModePolicy.output([
            "kind": .string("backTitle"), "returnInline": .bool(switchInlineReturn != nil), "single": .bool(context.layout == .single)
        ])?.asString
    }

    func moveSwipeReveal(_ view: ChatLoomDrawnReveal, delta: CGFloat) {
        view.moveReveal(delta: delta)
        genericView.loomHistoryList.pins.photos.reveal()
    }

    func endSwipeReveal(_ view: ChatLoomDrawnReveal) {
        view.completeReveal()
        genericView.loomHistoryList.pins.photos.reveal(released: true)
    }

    public func focusExistingMessage(_ entryId: ChatHistoryEntryId) -> Void {
        let scroll: TableScrollState = .center(id: entryId, innerId: nil, animated: true, focus: .init(focus: true, string: nil), inset: 0)
        genericView.history.scroll(to: scroll)
    }

    public var pageTheme: PresentationTheme? { chatView?.chatTheme }

    public func pageThemeChanged() {
        chatView?.applyChatTheme()
        page?.navigationBarContentDidChange()
    }

    func applyTransition(_ step: ChatHistoryStep) {
        let transition = step.transition, initialData = step.applied.frame.answer.initialData, isLoading = step.applied.isLoading, processedView = step.view, openingPosition = step.opening
        #if DEBUG
        if ChatHistoryTrace.enabled {
            ChatHistoryTrace.log("ui.apply state=\(transition.state) +\(transition.inserted.count) -\(transition.deleted.count) ~\(transition.updated.count) animated=\(transition.animated) loading=\(isLoading) opening=\(openingPosition.map { "\($0)" } ?? "-") window=\(genericView.window != nil) rows=\(genericView.history.count) inserted=\(transition.inserted.prefix(4).map { "\($0.1.stableId)" }) deleted=\(transition.deleted.prefix(4))")
        }
        #endif
        defer { scrollToPendingUnread() }

        let history = genericView.history, wasEmpty = history.isEmpty, previousWindow = history.positionWindow
        genericView.chatTheme = processedView.theme
        if !chatInteraction.isProfileTab {
            updateBackgroundColor(processedView.theme.controllerBackgroundMode)
            if !appliedInitialHistory { openPresentation(initialData) }
            historyState = historyState.withUpdatedStateOfHistory(processedView.originalView?.laterId == nil)
        }
        if chatInteraction.isProfileTab, !step.applied.frame.inputs.search.query.isEmpty {
            history.positionWindow = ChatHistoryPositionWindow(containsOldest: true, containsNewest: profileCursor == nil)
        } else if let original = processedView.originalView {
            if chatInteraction.isProfileTab {
                history.positionWindow = ChatHistoryPositionWindow(containsOldest: original.laterId == nil, containsNewest: original.earlierId == nil)
            } else {
                history.positionWindow = ChatHistoryPositionWindow(containsOldest: original.earlierId == nil, containsNewest: original.laterId == nil)
            }
        }

        let passive: Bool = switch transition.state {
        case .none, .saveVisible(.lower, _), .saveVisible(.upper, _): true
        default: false
        }
        let appearAnimated = passive && (appliedInitialHistory || mode != .history) && nextTransaction.with({ $0 == nil }) && !transition.isPartOfTransition && !transition.inserted.isEmpty
            && history.documentOffset == .zero && transition.inserted.allSatisfy(\.1.ignoreAtInitialization)
        if case .none = transition.state { dissolveRemovedRows(transition.deleted, keeping: processedView) }

        if !chatInteraction.isProfileTab { updateFloatingAvatars(processedView.theme) }

        nextTransaction.swap(nil)?()

        if #available(macOS 10.15, *), case let .peer(states)? = processedView.originalView?.fixedReadStates {
            chatInteraction.walletTransferAnimation?.updateOpenReadStates { states[$0.id.peerId]?.isIncomingMessageIndexRead($0) ?? true }
        }
        let reactionLandings = chatInteraction.isPeerSavedMessages ? nil : ChatDrawnReactionLanding.candidates(updated: transition.updated + transition.inserted, previous: { self.genericView.history.item(stableId: $0) })
        if let openingPosition {
            genericView.mergeOpeningHistory(transition, position: openingPosition, appearAnimated: appearAnimated)
        } else if !passive || !transition.isEmpty || transition.isPartOfTransition || wasEmpty || step.applied.frame.change.scroll != nil
                    || previousWindow != history.positionWindow || historyView?.locationInput.chatLocation != processedView.locationInput.chatLocation
                    || historyView?.locationInput.tag != processedView.locationInput.tag || historyView?.theme !== processedView.theme {
            history.merge(with: transition, appearAnimated: appearAnimated)
        }
        if let reactionLandings {
            glowAgentLandingAfterUpdate()
            reactionLanding.note(reactionLandings)
        }

        let retiredHistoryView = self.historyView
        self.historyView = processedView
        let sameView = retiredHistoryView === processedView
        if let retiredHistoryView, !sameView {
            chatRetiredHistoryQueue.async { withExtendedLifetime(retiredHistoryView) {} }
        }
        if chatInteraction.isProfileTab {
            genericView.updateCopyProtection(step.applied.frame.inputs.peer?.isCopyProtected == true)
            updateProfileHistory(step)
            if !isLoading { appliedInitialHistory = true }
            return
        }
        self.genericView.history.notifyScrollHandlers()
        if case .remainder? = openingPosition, sameView, wasEmpty == genericView.history.isEmpty, !mode.isThreadMode { return }

        let originalView = processedView.originalView, presented = chatInteraction.presentation, floor = chatInteraction.hiddenChatsFloor
        let count = isLoading ? nil : floor == nil ? originalView?.entries.count : processedView.filteredEntries.lazy.filter { $0.entry.message != nil }.count
        let keyboard = initialData.buttonKeyboardMessage, previous = presented.keyboardButtonsMessage, namespace = presented.peer?.id.namespace
        let opening: EngineMessage.Id?
        if case let .InitialSearch(.id(id, _, _), _, _) = loader?.machine.request?.content { opening = id } else { opening = nil }
        let loading = genericView.screenLayout?.request("historyUpdate", [.record([
            "waiting": .bool(isLoading), "loading": .bool(originalView?.isLoading ?? true), "messages": .bool(originalView?.entries.isEmpty == false),
            "inaccessible": .bool(presented.isNotAccessible),
            "animated": .bool(originalView != nil), "opening": .bool(opening != nil),
            "count": count.map(Value.int) ?? .null, "previous": presented.historyCount.map(Value.int) ?? .null,
            "floor": floor.map { .int(Int($0)) } ?? .null, "timestamp": keyboard.map { .int(Int($0.timestamp)) } ?? .null,
            "force": .bool(keyboard?.requestsSetupReply == true), "dismissed": .bool(keyboard?.id == presented.interfaceState.dismissedForceReplyId),
            "channel": .bool(namespace == Namespaces.Peer.CloudChannel), "group": .bool(namespace == Namespaces.Peer.CloudGroup),
            "hadKeyboard": .bool(previous != nil), "changed": .bool(previous?.id != keyboard?.id || previous?.stableVersion != keyboard?.stableVersion)
        ])])
        if loading?["changed"]?.isTruthy == true { genericView.screenHost.flush() }
        if loading?["refreshEmpty"]?.isTruthy == true { genericView.history.updateEmpties() }
        if loading?["changed"]?.isTruthy == true { genericView.history.updateEmpties(animated: originalView != nil) }

        if loading?["update"]?.isTruthy == true {
            chatInteraction.update(animated: !wasEmpty) { current in
                current.updatedHistory(count: loading?["messages"]?.asInt, keyboard: loading?["keyboard"]?.isTruthy == true ? keyboard : nil,
                                       processed: loading?["process"]?.isTruthy == true, reply: loading?["reply"]?.isTruthy == true)
            }
        }
        let closePinned = genericView.updateHistorySearch(chatInteraction.presentation)

        updateInteractiveReading()
        chatInteraction.invokeInitialAction(includeAuto: true, animated: false)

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
            var messages: [EngineRawMessage] = []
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
            appliedInitialHistory = true
            chatInteraction.takeDraft()
            if let page { followRefusedEdits(page) }
            show(genericView.inputView.ready.get() |> filter { $0 } |> take(1)) { chat, _ in ChatHistoryTrace.mark("Loom chat ready"); chat.page?.readyOnce() }
        }
    }
}

extension TelegramPresentationTheme {
    public func skinBackground(_ mode: TableBackgroundMode) -> TableBackgroundMode {
        guard bubbled, let skin = LoomSkinHost.wallpaper(dark: colors.isDark), wallpaper.wallpaper == colors.wallpaper.wallpaper, LoomScreenResolver.lockedScreen?("chat.screen") != true else { return mode }
        guard case let tints = skin.colors.compactMap(LoomSkinMenuStyle.color), let first = tints.first else { return mode }
        if skin.pattern, case let .background(image, _, _, _) = mode { return .background(image: image, intensity: Int32(skin.intensity), colors: tints, rotation: Int32(skin.rotation)) }
        return tints.count == 1 ? .color(color: first) : .gradient(colors: tints, rotation: Int32(skin.rotation))
    }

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
