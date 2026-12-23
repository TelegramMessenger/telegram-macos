import LoomAppKit
import DocumentXPC
import PlatformServices
import ImageDecodeXPC
import HostedRows
import Foundation
import ColorPalette
import TelegramCore
import Postbox
import SwiftSignalKit
import OnDeviceSpeech
import LoomCore
import LoomTelegramAPI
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
    private(set) var loader: ChatHistoryLoader?
    var commentsOpeningView: ChatHistoryLoader.OpeningView?

    static var initialHistoryCount: Int { 50 }

    func hiddenChatsAllowCommentsPreload(_ location: ChatLocation) -> Bool {
        chatInteraction.hiddenChatsFloor == nil && !HiddenChatsContext.context(for: context.account).current.opensWithoutHistory(location.peerId)
    }

    public func applyHiddenChatsCommentsFloor() {
        guard !hiddenChatsAllowCommentsPreload(chatLocation) else { return }
        commentsOpeningView = nil
        chatInteraction.hiddenChatsFloor = HiddenChatsContext.context(for: context.account).historyFloor(for: chatLocation.peerId, now: context.timestamp)
    }

    var visibleMessagesWork: DispatchWorkItem?

    let presentationUpdatesDisposable = MetaDisposable()

    var interactiveReadEnabled = false
    var swipeRevealItem: HostedRowItem?
    private var lockdownObservers: [NSObjectProtocol] = []
    var editingSessionId: Int = 0
    var codeSyntaxHighlightDisposables: [CodeSyntaxKey: Disposable] = [:]
    private var captureExclusionToken: CaptureExclusionManager.Token?
    private weak var captureExclusionWindow: Window?
    var isCaptureProtected: Bool = false

    let presentationDisposable = DisposableSet()
    let tasks = DisposableDict<ChatTask>()

    let searchState: ValuePromise<SearchMessagesResultState> = ValuePromise(SearchMessagesResultState("", []), ignoreRepeated: true)

    let newestVisibleMessage = ValuePromise<MessageId?>(nil, ignoreRepeated: true)
    let dismissedPinnedIds = ValuePromise<ChatDismissedPins>(ChatDismissedPins(ids: [], tempMaxId: nil), ignoreRepeated: true)
    let customPinnedIndex = ValuePromise<Int>(0, ignoreRepeated: true)
    let customPinnedIndexValue = Atomic<Int>(value: 0)

    let visibleMessageRange = Atomic<VisibleMessageRange?>(value: nil)

    let chatThemeValue: Promise<(ChatTheme?, TelegramPresentationTheme)> = Promise((nil, theme))
    let chatThemeTempValue: Promise<(ChatTheme?, TelegramPresentationTheme)?> = Promise(nil)

    public var chatInteraction:ChatInteraction

    let nextTransaction = Atomic<(() -> Void)?>(value: nil)
    var agentSendBypass = false
    var agentSend: (token: Int, disposable: MetaDisposable, glow: ChatAgentGlow?)?
    var agentSendToken = 0
    var agentGlowText: (text: String, until: TimeInterval)?
    private var agentOpenReported = false

    public var pendingReadyInputs: [String] {
        uiState.isResolved ? [appliedInitialHistory ? "composer" : "history"] : uiState.awaited.map { "\($0)" }
    }

    var currentPeerView: PeerView? { uiState.header.peer }

    var chatLocationValue: Signal<ChatLocation, NoError> { loader?.chatLocation ?? .never() }

    func showHistory(_ content: ChatHistoryLocation, chatLocation: ChatLocation? = nil, tag: HistoryViewInputTag?) {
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
        if isHeaderChanged { headerChanged() }
    }

    var localVoiceTranscriptionRequests: [MessageId: MetaDisposable] = [:]

    let viewCountClientId: Int32 = {
        defer { nextClientId += 1 }
        return nextClientId
    }()
    lazy var messageManagers = ChatMessageNeed.managers { [weak self] in self?.process($0, $1) }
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
        guard model.liftsSentPrompts, historyState.reply() == nil else {
            return false
        }
        guard historyView?.originalView?.laterId == nil else {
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
                ChatController.removeAppearAnimations(under: self.genericView.view)
            }
        })
        appearAnimationsObserver = observer
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }

    private static func removeAppearAnimations(under root: LoomView) {
        root.layer.map(removeAppearAnimations)
        var pending = root.subviews
        while let view = pending.popLast() {
            if let layer = view.layer, !NSStringFromClass(type(of: view)).hasPrefix("NS") { removeAppearAnimations(in: layer) }
            pending += view.subviews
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
        for sublayer in layer.sublayers ?? [] where !(sublayer.delegate is PlatformResponder) {
            removeAppearAnimations(in: sublayer)
        }
    }

    private func updateFloatingAvatars(_ theme: TelegramPresentationTheme) {
        let showsAuthors = chatInteraction.peer.map { peer in
            peer.isGroup || peer.isChannel || peer.isSupergroup || peer.id == context.peerId || peer.id == repliesPeerId || peer.id == verifyCodePeerId || mode.isSavedMessagesThread
                || peer is TelegramUser && ChatHistoryMetrics.current.wideAvatarsInPrivateChats
        }
        genericView.loomHistoryList.floatingAvatars.isEnabled = theme.bubbled && showsAuthors ?? false
    }

    func updateHistoryEmptyItem() {
        genericView.updateEmptyHistory(historyView?.theme ?? theme)
    }

    public func pageResized(_ size: NSSize) {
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
        configureChatView()

        let context = self.context
        let chatInteraction = self.chatInteraction
        let mode = self.mode

        let peerId: PeerId = self.chatInteraction.peerId

        let customChatContents = chatInteraction.mode.customChatContents
        let plainLayout = prefersPlainLayout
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
            presentationDisposable.add(context.engine.stickers.refreshSavedMessageTags(subPeerId: self.chatLocation.threadId.flatMap(PeerId.init)).startStrict())
        }

        var speedToastUntil = 0.0
        show(context.account.network.networkSpeedLimitedEvents) { chat, event in
            guard CFAbsoluteTimeGetCurrent() > speedToastUntil, chat.interactiveReadEnabled, chat.page?.isOnScreen == true,
                  chat.navigationController?.controller === chat.page, chat.genericView.view.window === context.window,
                  Platform.current.application.isActive, context.window.isKeyWindow, context.window.occlusionState.contains(.visible),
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
            speedToastUntil = CFAbsoluteTimeGetCurrent() + seconds
            _ = LoomToast.present(ToastRequest(text: text, title: title, seconds: seconds, callback: { _ in
                AppActions.perform(.featureShowPremiumBoardingPrompt, context, (context.window, .uploadLimit, true, nil, nil))
            }), for: context.window)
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

        switch chatLocation {
        case let .peer(peerId):
            self.peerView.set(context.account.viewTracker.peerView(peerId, updateData: true))
            let _ = context.engine.peers.checkPeerChatServiceActions(peerId: peerId).start()
        case let .thread(data):
            let peerId = mode.isSavedMessagesThread ? PeerId(data.threadId) : data.peerId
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

        let chatLocationContextHolder = self.chatLocationContextHolder
        let loader = ChatHistoryLoader(context: context, interaction: chatInteraction, holder: chatLocationContextHolder, queue: queue, size: page.atomicSize,
                                       plainLayout: plainLayout, openingView: chatInteraction.hiddenChatsFloor == nil ? commentsOpeningView : nil, host: self)
        commentsOpeningView = nil
        self.loader = loader

        followAppearance(plainContent: plainContent)
        followTranslation()
        followPeerStatus()

        if #available(macOS 10.15, *), let walletContext = ChatHistoryUIHooks.shared.walletHooks.walletContext(context) {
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
        let initialChatLocation: ChatLocation
        if case let .openTopic(thread) = self.chatInteraction.presentation.initialAction {
            initialChatLocation = .thread(thread)
        } else {
            initialChatLocation = self.chatLocation
        }
        appliedPresentation = ChatPresentationInterfaceState(chatLocation: self.chatLocation, chatMode: mode)
        showHistory(location, chatLocation: initialChatLocation, tag: mode.tagMask.flatMap { .tag($0) })
        self.chatInteraction.update({
            $0.withUpdatedChatLocation(initialChatLocation)
        })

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
                let controller = LoomScreens.controller("chat.screen", context: context, native: ["location": ChatLocation.thread(result.message), "mode": ChatMode.thread(mode: updatedMode), "focus": (isChannelPost ? nil : ChatFocusTarget(messageId: mode.originId)) as Any, "holder": result.contextHolder as Any]) as! LoomScreenController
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

            self?.run(.comments, signal.start(next: { [weak self] controller in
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

        installNavigationActions()

        followNewTopics()
        followActivity()
        installScrollHandling()
        installScheduledModeInteractions()
    }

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
        if let navigation = self.navigationController { LoomScreens.open("chat.screen", context: context, native: ["location": self.chatLocation, "mode": ChatMode.scheduled], presentation: .push, navigation: navigation) }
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

    private func setVisibleRefreshActive(_ isActive: Bool) {
        messageManagers[.reactions]?.setActive(isActive)
        messageManagers[.factCheck]?.setActive(isActive)
    }

    func canInteractiveRead() -> Bool {
        guard self.interactiveReadEnabled, !self.genericView.history.isAnimateScrolling else { return false }
        let scroll = genericView.scroll
        let hasEntries = historyView?.filteredEntries.count ?? 0 > 1
        let checkScroll = self.historyState.isDownOfHistory && scroll.rect.minY == genericView.history.frame.height && hasEntries
        let screenIsLocked = ChatUIHooks.shared.appIsLockedValue() ?? false
        return checkScroll && !screenIsLocked && context.window.isKeyWindow
    }

    var installedInteractiveReadingKey: ChatReadingHelpers.InteractiveReadingKey?

    func messageInCurrentHistoryView(_ id: MessageId) -> Message? {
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
        if chatInteraction.presentation.recordingState != nil, let event = Platform.current.input.currentEvent, ChatSilentSendShortcut.matches(event) {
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
            guard let message = row.message, isOwnAgentMessage(message), message.text.trimmingCharacters(in: .whitespacesAndNewlines) == pending.text else { continue }
            if row.view == nil { list.refreshRowView(for: row) }
            guard row.view == nil, let drawn = list.drawnGlow(for: row) else { continue }
            guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return }
            agentGlowText = nil
            let glow = ChatAgentGlow(host: drawn.host, rect: drawn.rect, cornerRadius: drawn.radius, environment: environment)
            return delay(1.2) { glow?.finish() }
        }
    }

    private func suspendChat() {
        imageDecodeDemand.setVisible(false, in: nil)
        chatInteraction.mediaSendFlight?.cancel()
        cancelAlwaysUseAIRequest()
        chatInteraction.invalidateDeferredSendActions()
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

        self.run(.failures, (context.account.pendingMessageManager.failedMessageErrorEvents(peerId: chatInteraction.peerId, isScheduled: self.mode == .scheduled)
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

    public func firstResponder() -> PlatformResponder? {
        if mode == .preview {
            return self.genericView.view
        }
        return self.genericView.responder
    }

    private func prepareChat() {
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
            if self.genericView.view.window === self.context.window, self.navigationController?.controller === self.page, !LoomModals.has(in: self.context.window) {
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
        if let controller = APController.current(context), let navigation = navigationController, navigation.hasHeader(.audio) {
            ChatUIHooks.shared.restoreInlineAudioPlayer(navigation, controller, context, audioAttach)
            attachVisibleAudioListeners(controller)
        }

        context.reactions.sentStarReactions = { [weak self] messageId, count in
            if let self {
                self.genericView.updateStars(context: self.context, count: Int32(count), messageId: messageId)
            }
        }
        context.reactions.forceSendStarReactions = { [weak self] in
            self?.genericView.forceCancelPendingStars()
        }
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
        let peer = args.state["peerId"]?.asInt.map { ChatLocation.peer(PeerId(Int64($0))) }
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

    func relayoutForSelectionColumn(animated: Bool) {
        genericView.updateFloatingColumn(transition: animated ? .animated(duration: 0.2, curve: .easeOut) : .immediate)
    }

    func playUnseenReactions(_ messageIds: Set<MessageId>, checkUnseen: Bool = false) {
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

    func applyTransition(_ step: ChatHistoryStep) {
        let transition = step.transition, initialData = step.initialData, isLoading = step.isLoading, processedView = step.view, openingPosition = step.opening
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
        if !appliedInitialHistory { openPresentation(initialData) }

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
            dissolveRemovedRows(transition.deleted, keeping: processedView)
        }

        updateFloatingAvatars(processedView.theme)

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
        if loading?["changed"]?.isTruthy == true {
            let duration = loading?["duration"]?.asFiniteDouble ?? 0
            genericView.syncScreenChrome(transition: duration > 0 ? .animated(duration: duration, curve: .easeOut) : .immediate)
        }
        if loading?["refreshEmpty"]?.isTruthy == true { genericView.history.updateEmpties() }
        if loading?["changed"]?.isTruthy == true { genericView.history.updateEmpties(animated: originalView != nil) }

        if loading?["update"]?.isTruthy == true {
            chatInteraction.update(animated: !wasEmpty) { current in
                current.updatedHistory(count: loading?["messages"]?.asInt, keyboard: loading?["keyboard"]?.isTruthy == true ? keyboard : nil,
                                       processed: loading?["process"]?.isTruthy == true, reply: loading?["reply"]?.isTruthy == true)
            }
        }
        let closePinned = genericView.updateHistorySearch(chatInteraction.presentation, animated: transition.animated)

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
            appliedInitialHistory = true
            show(genericView.inputView.ready.get() |> filter { $0 } |> take(1)) { chat, _ in chat.page?.readyOnce() }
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
