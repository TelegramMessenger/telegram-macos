import DocumentXPC
import Cocoa
import ImageDecodeXPC
import HostedRows
import TGUIKit
import ColorPalette
import TelegramCore
import Postbox
import SwiftSignalKit
import OnDeviceSpeech
import LoomCore
import LoomUI
import InAppSettings
import ObjcUtils
import ThemeSettings
import DustLayer
import TelegramMedia
import FoundationUtils
import AlertsUI
import CaptureExclusion
import ChatHistoryModel
import ChatModeTypes
import FeatureNavigation
import InputDataUI
import InputTextView
import InstantPageRendering
import LocalAnimations
import Localization
import MediaRecorder
import MessageTextUtils
import MessageUtils
import ShortPeerRow
import SystemPermissions
import TelegramCallsCore
import TelegramContext
import DiceCache
import Reactions
import TelegramLinks
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import Strings
import InputView
import HTMLBubbles
import AppAnalytics
import HiddenChats
import AudioPlayerCore
import ChatHistoryPosition

private var nextClientId: Int32 = 1

private extension ChatHistoryLocationInput {
    var keptScrollTarget: MessageId? {
        guard case let .Scroll(.message(target), _, _, _, _, _) = content, keptMessageIds.contains(target.id) else { return nil }
        return target.id
    }
}

private final class ChatPresentationCacheEntry {
    let base: TelegramPresentationTheme
    private weak var global: TelegramPresentationTheme?
    let result: TelegramPresentationTheme
    let emoticonThemes: [(ChatTheme, TelegramPresentationTheme)]
    let wallpaper: ThemeWallpaper?
    private let liteMode: LiteMode
    private let scaleFactor: CGFloat

    init(base: TelegramPresentationTheme, global: TelegramPresentationTheme, emoticonThemes: [(ChatTheme, TelegramPresentationTheme)], wallpaper: ThemeWallpaper?, liteMode: LiteMode, scaleFactor: CGFloat, result: TelegramPresentationTheme) {
        self.base = base
        self.global = global
        self.result = result
        self.emoticonThemes = emoticonThemes
        self.wallpaper = wallpaper
        self.liteMode = liteMode
        self.scaleFactor = scaleFactor
    }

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

private func chatPresentation(_ base: TelegramPresentationTheme, withEmoticonThemes emoticonThemes: [(ChatTheme, TelegramPresentationTheme)], cache: inout ChatPresentationCacheEntry?) -> TelegramPresentationTheme {
    let global = theme
    let liteMode = TelegramPresentationTheme.currentLiteMode()
    let scaleFactor = System.backingScale
    if let cached = cache?.result(base: base, global: global, emoticonThemes: emoticonThemes, wallpaper: nil, liteMode: liteMode, scaleFactor: scaleFactor) {
        return cached
    }
    let result = base.withUpdatedEmoticonThemes(emoticonThemes)
    cache = ChatPresentationCacheEntry(base: base, global: global, emoticonThemes: emoticonThemes, wallpaper: nil, liteMode: liteMode, scaleFactor: scaleFactor, result: result)
    return result
}

private func chatPresentation(_ base: TelegramPresentationTheme, withWallpaper wallpaper: ThemeWallpaper, cache: inout ChatPresentationCacheEntry?) -> TelegramPresentationTheme {
    let global = theme
    let liteMode = TelegramPresentationTheme.currentLiteMode()
    let scaleFactor = System.backingScale
    if let cached = cache?.result(base: base, global: global, emoticonThemes: nil, wallpaper: wallpaper, liteMode: liteMode, scaleFactor: scaleFactor) {
        return cached
    }
    let result = base.withUpdatedWallpaper(wallpaper, retainingBackgroundFrom: cache?.result)
    cache = ChatPresentationCacheEntry(base: base, global: global, emoticonThemes: [], wallpaper: wallpaper, liteMode: liteMode, scaleFactor: scaleFactor, result: result)
    return result
}

private let chatDebugLegacyMotion: Bool = {
    #if DEBUG
    return ProcessInfo.processInfo.arguments.contains("-AIMotionLegacy")
    #else
    return false
    #endif
}()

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

open class ChatController<Context: AccountContextProtocol>: TelegramGenericViewController<ChatControllerView, Context>, ChatHistoryGroupResolver, ChatControllerKind, ChatInterfaceController {
    var forumSidebarController: ForumSidebarController?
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
        let genuie: TelegramPresentationTheme
        let temp: Bool
    }
    private struct PeerViewTuple : Equatable {
        var peer: Peer
        var monoforumPeer: Peer?
        var cachedData: CachedPeerData?
        static func ==(lhs: PeerViewTuple, rhs: PeerViewTuple) -> Bool {
            if let lhsCachedData = lhs.cachedData, let rhsCachedData = rhs.cachedData {
                if !lhsCachedData.isEqual(to: rhsCachedData) {
                    return false
                }
            } else if (lhs.cachedData != nil) != (rhs.cachedData != nil) {
                return false
            }
            return lhs.peer.isEqual(rhs.peer)
        }
    }

    static func resolvedMonoforumState(topicListAvailable: Bool, currentState: MonoforumUIState?, savedState: MonoforumUIState, sidebarMode: Bool) -> MonoforumUIState? {
        ChatSidebarKind.resolvedMonoforumState(topicListAvailable: topicListAvailable, currentState: currentState, savedState: savedState, sidebarMode: sidebarMode)
    }

    open override var defaultBarTitle: String {
        return localizedString("Telegram.ChatController")
    }

    open override var agentScreen: AgentScreen {
        if mode.customChatContents?.kind.isAIAssistant == true {
            return AgentScreen(kind: "ai_assistant", title: L.chat.controllerAIAssistant)
        }
        guard isLoaded() else {
            return AgentScreen(kind: "chat", peerId: chatLocation.peerId.toInt64())
        }
        let table = genericView.history
        let range = table.visibleRows()
        var messages: [AgentScreen.MessageRef] = []
        if range.location != NSNotFound {
            for index in range.location ..< range.location + range.length {
                if let item = table.item(at: index) as? ChatHistoryMessageRow, let message = item.message, message.id.namespace == Namespaces.Message.Cloud {
                    messages.append(AgentScreen.MessageRef(peerId: message.id.peerId.toInt64(), namespace: message.id.namespace, id: message.id.id))
                }
            }
        }
        return AgentScreen(kind: "chat", peerId: chatLocation.peerId.toInt64(), visibleMessages: messages, visibleText: AgentScreen.visibleTexts(in: view, skipping: [table.view]))
    }

    var state: ViewControllerState = .Normal 

    func changeState() {
        state = state == .Normal ? .Edit : .Normal
        update(with: state)
    }

    public override var enableBack: Bool {
        return true
    }

    public var chatLocation: ChatLocation {
        return chatInteraction.chatLocation
    }
    let peerView = Promise<PostboxView?>()

    let emojiEffects: EmojiScreenEffect
    lazy var reactionLanding = ChatDrawnReactionLanding(environment: .live(reactions: context.reactions, effects: emojiEffects, item: { [weak self] stableId in
        guard let self, self.isLoaded() else { return nil }
        return self.genericView.history.item(stableId: stableId)
    }, list: { [weak self] in
        guard let self, self.isLoaded() else { return nil }
        return self.genericView.loomHistoryList?.list
    }))
//    private var reactionManager:AddReactionManager?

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
    let peerDisposable:MetaDisposable = MetaDisposable()
    let titleUpdateDisposable:MetaDisposable = MetaDisposable()

    let updatedChannelParticipants:MetaDisposable = MetaDisposable()
    let sentMessageEventsDisposable = MetaDisposable()
    let proccessingMessageEventsDisposable = MetaDisposable()
    let messageActionCallbackDisposable:MetaDisposable = MetaDisposable()
    let peerInputActivitiesDisposable:MetaDisposable = MetaDisposable()
    let actionChipsDisposable = MetaDisposable()
    let connectionStatusDisposable:MetaDisposable = MetaDisposable()
    let messagesActionDisposable:MetaDisposable = MetaDisposable()
    let unblockDisposable:MetaDisposable = MetaDisposable()
    let updatePinnedDisposable:MetaDisposable = MetaDisposable()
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
    let interactiveReadStateDisposable = MetaDisposable()
    var interactiveReadEnabled = false
    let replyMessageDisposable = MetaDisposable()
    let deleteChatDisposable: MetaDisposable = MetaDisposable()
    let loadSelectionMessagesDisposable: MetaDisposable = MetaDisposable()
    private let lockdownContactsDisposable = MetaDisposable()
    private var lockdownObservers: [NSObjectProtocol] = []
    let updateMediaDisposable = MetaDisposable()
    let editCurrentMessagePhotoDisposable = MetaDisposable()
    let editedMessageRemovalDisposable = MetaDisposable()
    var editingSessionId: Int = 0
    let failedMessageEventsDisposable = MetaDisposable()
    let monoforumTopicsDisposable = MetaDisposable()
    let newTopicEventsDisposable = MetaDisposable()
    let selectMessagePollOptionDisposables: DisposableDict<MessageId> = DisposableDict()
    var codeSyntaxHighlightDisposables: [CodeSyntaxKey: Disposable] = [:]
    private var captureExclusionToken: CaptureExclusionManager.Token?
    private weak var captureExclusionWindow: NSWindow?
    var isCaptureProtected: Bool = false
    var pendingDictation: Bool = false

    let hasScheduledMessagesDisposable = MetaDisposable()
    let slowModeDisposable = MetaDisposable()
    let slowModeInProgressDisposable = MetaDisposable()
    let forwardMessagesDisposable = MetaDisposable()
    let shiftSelectedDisposable = MetaDisposable()
    let updateUrlDisposable = MetaDisposable()
    let pollChannelDiscussionDisposable = MetaDisposable()
    let peekDisposable = MetaDisposable()
    let loadThreadDisposable = MetaDisposable()
    let updateChatLocationThreadDisposable = MetaDisposable()
    let recordActivityDisposable = MetaDisposable()
    let suggestionsDisposable = MetaDisposable()
    let sendAsPeersDisposable = MetaDisposable()
    let inputSwapDisposable = MetaDisposable()
    let liveTranslateDisposable = MetaDisposable()
    let presentationDisposable = DisposableSet()
    let keepShortcutDisposable = MetaDisposable()

    let preloadPersonalChannel = MetaDisposable()
    let premiumOrStarsRequiredDisposable = MetaDisposable()

    var keepMessageCountersSyncrhonizedDisposable: Disposable?
    var keepSavedMessagesSyncrhonizedDisposable: Disposable?
    var networkSpeedEventsDisposable: Disposable?

    let searchState: ValuePromise<SearchMessagesResultState> = ValuePromise(SearchMessagesResultState("", []), ignoreRepeated: true)

    let topVisibleMessageRange = ValuePromise<ChatTopVisibleMessageRange?>(nil, ignoreRepeated: true)
    let dismissedPinnedIds = ValuePromise<ChatDismissedPins>(ChatDismissedPins(ids: [], tempMaxId: nil), ignoreRepeated: true)
    let customPinnedIndex = ValuePromise<Int>(0, ignoreRepeated: true)
    let customPinnedIndexValue = Atomic<Int>(value: 0)

    let visibleMessageRange: Atomic<VisibleMessageRange> = Atomic(value: .init(lowerBound: .absoluteLowerBound(), upperBound: nil))

    let chatThemeValue: Promise<(ChatTheme?, TelegramPresentationTheme)> = Promise((nil, theme))
    private var presentationEmoticonCache: ChatPresentationCacheEntry?
    private var presentationWallpaperCache: ChatPresentationCacheEntry?
    let chatThemeTempValue: Promise<(ChatTheme?, TelegramPresentationTheme)?> = Promise(nil)

    public var chatInteraction:ChatInteraction

    var nextTransaction:TransactionHandler = TransactionHandler()
    private var documentWarmth: DocumentCancellation?
    private var contactWarmth: DocumentCancellation?
    var agentSendBypass = false
    var agentSend: (token: Int, disposable: MetaDisposable, glow: ChatAgentGlow?)?
    var agentSendToken = 0
    var agentGlowText: (text: String, until: CFTimeInterval)?
    private var agentOpenReported = false

    private let _historyReady = Promise<Bool>()
    private var didSetHistoryReady = false

    private let _monoforumReady = Promise<Bool>()

    private let readyMarks = Atomic<Set<String>>(value: Set())

    public var pendingReadyInputs: [String] {
        let marks = readyMarks.with { $0 }
        return ["history", "appearance", "peer", "initialData", "input", "monoforum"].filter { !marks.contains($0) }
    }

    var currentPeerView: PeerView? {
        didSet {
          //  self.reactionManager?.updatePeerView(currentPeerView)
        }
    }

    private func canJoinInaccessibleCommunityChat() -> Bool {
        guard chatInteraction.presentation.isNotAccessible,
              let channel = chatInteraction.peer as? TelegramChannel,
              case .group = channel.info,
              channel.participationStatus == .left,
              let linkedCommunityId = channel.linkedCommunityId,
              let community = currentPeerView?.peers[linkedCommunityId] as? TelegramCommunity,
              community.participationStatus == .member else {
            return false
        }
        return true
    }

    let location:Promise<ChatHistoryLocationInput> = Promise()
    let _locationValue:Atomic<ChatHistoryLocationInput?> = Atomic(value: nil)
    var locationValue:ChatHistoryLocationInput? {
        return _locationValue.with { $0 }
    }

    func setLocation(_ location: ChatHistoryLocationInput) {
        if let current = self.locationValue, current.chatLocation != location.chatLocation || current.tag != location.tag {
            self.cancelMessageFocus()
            if isLoaded() {
                genericView.clearOpeningHistoryAnchor()
            }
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
            } else if case let .Scroll(.message(target), _, _, _, _, _) = location,
                      currentLocation?.chatLocation == chatLocation, currentLocation?.keptScrollTarget == target.id {
                keptMessageIds = [target.id]
            } else {
                keptMessageIds = []
            }
            let input = ChatHistoryLocationInput(content: location, chatLocation: chatLocation, tag: currentLocation?.tag, id: self.takeNextHistoryLocationId(), keptMessageIds: keptMessageIds)
            self.setLocation(input)
        }
    }

    //    var content: ChatHistoryLocation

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
    let readHistoryDisposable = MetaDisposable()

    let chatLocationContextHolder: Atomic<ChatLocationContextHolder?>

    let initialDataHandler:Promise<ChatHistoryCombinedInitialData> = Promise()

    let previousView = Atomic<ChatHistoryView?>(value: nil)
    private let liveEdgeHeldBack = Promise<[MessageHistoryEntry]>([])

    private func readLiveEdge(above newest: MessageIndex, completion: @escaping ([MessageHistoryEntry]) -> Void) {
        let peerId = chatLocation.peerId
        _ = (context.account.postbox.transaction { transaction in
            ChatHistoryLiveEdge.heldBack(transaction, peerId: peerId, above: newest)
        } |> deliverOnMainQueue).start(next: completion)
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
    var botCallbackAlertMessageDisposable: Disposable?

    var selectTextController:ChatSelectText!

    private let visibility = ValuePromise(true, ignoreRepeated: true)
    private var imageDecodeConsumer: ImageDecodeConsumer?
    var imageDecodeVisibilityObservers: [NSObjectProtocol] = []
    var imageDecodeVisible = false

    var contextQueryState: (ChatPresentationInputQuery?, Disposable)?
    var urlPreviewQueryState: (String?, Disposable)?

    let layoutDisposable:MetaDisposable = MetaDisposable()
    let inputSaveStateDisposable = MetaDisposable()

    var afterNextTransaction:(()->Void)?

    var textSendFlight: ChatTextSendFlight?
    var readingSpace: ChatReadingSpace?
    var draftLift: ChatDraftLift?
    static var debugLegacyMotion: Bool {
        return chatDebugLegacyMotion
    }

    #if DEBUG
    var debugTextSendFlight: ChatTextSendFlight? {
        return textSendFlight
    }
    var debugReadingSpace: ChatReadingSpace? {
        return readingSpace
    }
    #endif
    var readingOutgoing: Set<AnyHashable>?
    var readingAnchorIndex: MessageIndex?
    let alwaysUseAISettingsDisposable = MetaDisposable()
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
        if inputView.container.aiRewriteHeightFloor > 0 {
            inputView.container.aiRewriteHeightFloor = 0
            inputView.inputDidUpdateLayout(animated: false)
        }
    }

    func cancelAlwaysUseAIRequest() {
        alwaysUseAIRequestId = nil
        alwaysUseAIRequestDisposable.set(nil)
        alwaysUseAIFailedDraft = nil
        stopAlwaysUseAIAnimation()
    }
    weak var videoRecorderModal: (ModalViewController & VideoRecorderPreviewProviding)?

    let adMessages: ChatAdData?

    var liveTranslate: ChatLiveTranslateContext?
    var stories: PeerExpiringStoryListContext?
    var themeSelector: LoomScreenController?
    var themeSelectorPreviewID: UUID?

    typealias State = ChatControllerState
    typealias HeaderState = ChatControllerHeaderState
    typealias HistoryOverlay = ChatHistoryOverlay
    private let stateStore = ChatStateStore()
    var uiState: Atomic<State> { stateStore.current }
    private var stateValue: ValuePromise<State> { stateStore.value }
    private var headerStateValue: ValuePromise<HeaderState> { stateStore.header }

    var groupsInCommon: GroupsInCommonContext?

    func updateState(_ f:(State)->State) -> Void {
        stateStore.update(f)
    }

    private func updateHeaderCounters(_ counters: ChatTitleCounters) {
        stateStore.updateHeaderCounters(counters)
    }

    func cachedPresentation(_ base: TelegramPresentationTheme, withEmoticonThemes emoticonThemes: [(ChatTheme, TelegramPresentationTheme)]) -> TelegramPresentationTheme {
        return chatPresentation(base, withEmoticonThemes: emoticonThemes, cache: &presentationEmoticonCache)
    }

    func cachedPresentation(_ base: TelegramPresentationTheme, withWallpaper wallpaper: ThemeWallpaper) -> TelegramPresentationTheme {
        return chatPresentation(base, withWallpaper: wallpaper, cache: &presentationWallpaperCache)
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
            assertOnMainThread()
            //if historyState != oldValue {
                genericView.updateScroller(historyState) // updateScroller()
            //}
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

    public func scrollUpOrToUnread() {
        self.scrollup()
    }

    var sentPromptKeepsPlace: Bool {
        guard ChatHistoryPositionBridge.isEnabled, let model = genericView.history as? ChatLoomHistoryModel, model.liftsSentPrompts, historyState.reply() == nil else {
            return false
        }
        guard previousView.with({ $0?.originalView?.laterId }) == nil else {
            return false
        }
        return model.positionBridge.keepsSentPromptPlace
    }

    public override func scrollup(force: Bool = false) -> Void {

        assertOnMainThread()

        chatInteraction.update({ $0.withUpdatedTempPinnedMaxId(nil) })

        self.cancelMessageFocus()
        self.draftLift?.release()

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
                            if !view.holeEarlier, view.laterId == nil, !view.isLoading {
                                return .single(false)
                            }
                            return .single(true)
                        }
                    } |> take(until: { index in
                        return SignalTakeAction(passthrough: !index, complete: !index)
                    })

                messageIndexDisposable.set(showModalProgress(signal: signal, for: context.window).start(next: { [weak self] _ in
                    self?.setLocation(history)
                }, completed: {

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
        #if LOOM_BENCH
        if let benchmarkHistoryWindow {
            return benchmarkHistoryWindow
        }
        #endif
        return 30
    }

    func readyHistory() {
        if !didSetHistoryReady {
            didSetHistoryReady = true
            _historyReady.set(.single(true))
        }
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
                ChatController.removeAppearAnimations(in: self.genericView)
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
            self.hasPhotos = peerAccept && theme.bubbled
        } else {
            self.hasPhotos = false
        }
        genericView.loomHistoryList?.floatingAvatars.isEnabled = hasPhotos
    }

    #if DEBUG
    func debugRebuildFloatingAvatars() {
        genericView.loomHistoryList?.floatingAvatars.rebuild()
    }
    #endif

    func updateHistoryEmptyItem() {
        let history = genericView.history
        let size = history.frame.size
        let presentation = previousView.with { $0?.theme ?? theme }
        if genericView.loomHistoryList != nil,
           let text = ChatEmptyPeerItem.compactText(chatInteraction: chatInteraction, presentation: presentation) {
            history.emptyItem = ChatLoomHistoryEmptyPeerItem(size, text: text, interaction: chatInteraction, presentation: presentation)
        } else {
            history.emptyItem = ChatEmptyPeerItem(size, chatInteraction: chatInteraction, theme: presentation)
        }
    }

    public override func viewDidResized(_ size: NSSize) {
        super.viewDidResized(size)
        sizeValue.set(size)
        self.readingSpace?.update()
        self.draftLift?.update()
        genericView.loomHistoryList?.floatingAvatars.invalidate(animated: false)
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        configureChatView()

        let previousView = self.previousView
        let context = self.context
        let atomicSize = self.atomicSize
        let drawsHistoryText = genericView.loomHistoryList?.list.drawnRows != nil
        let chatInteraction = self.chatInteraction
        let nextTransaction = self.nextTransaction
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

            if let suggest = presentation.interfaceState.suggestPost {
                switch suggest.mode {
                case let .edit(id), let .suggest(id):
                    reply = .init(messageId: id, quote: nil, innerSubject: nil)
                default:
                    break
                }
            }

            if reply == nil {
                reply = makeThreadReplySubject(peerId: makePeerId(), threadId: threadId64(), isMonoforum: presentation.isMonoforum)
            }
            return reply
        }
        let takePaidMessageStars:()->StarsAmount? = { [weak self] in
            return self?.chatInteraction.presentation.sendPaidMessageStars
        }
        if case let .thread(message) = self.chatLocation, message.isForumPost {
            if self.keepMessageCountersSyncrhonizedDisposable == nil {
                self.keepMessageCountersSyncrhonizedDisposable = self.context.engine.messages.keepMessageCountersSyncrhonized(peerId: message.peerId, threadId: message.threadId).startStrict()
            }
        } else if self.chatLocation.peerId == self.context.account.peerId {
            if self.keepMessageCountersSyncrhonizedDisposable == nil {
                if let threadId = self.chatLocation.threadId {
                    self.keepMessageCountersSyncrhonizedDisposable = self.context.engine.messages.keepMessageCountersSyncrhonized(peerId: self.context.account.peerId, threadId: threadId).startStrict()
                } else {
                    self.keepMessageCountersSyncrhonizedDisposable = self.context.engine.messages.keepMessageCountersSyncrhonized(peerId: self.context.account.peerId).startStrict()
                }
            }
            if self.keepSavedMessagesSyncrhonizedDisposable == nil {
                self.keepSavedMessagesSyncrhonizedDisposable = self.context.engine.stickers.refreshSavedMessageTags(subPeerId: self.chatLocation.threadId.flatMap(PeerId.init)).startStrict()
            }
        }

        var lastEventTimestamp: Double = 0.0
        self.networkSpeedEventsDisposable = (self.context.account.network.networkSpeedLimitedEvents
        |> deliverOnMainQueue).start(next: { event in

            let timestamp = CFAbsoluteTimeGetCurrent()
            if lastEventTimestamp + 10.0 < timestamp {
                lastEventTimestamp = timestamp
            } else {
                return
            }

            let title: String
            let text: String
            switch event {
            case .download:
                let speedIncreaseFactor = context.appConfiguration.getGeneralValue("upload_premium_speedup_download", orElse: 10)
                title = L.chat.downloadLimitTitle
                text = L.chat.downloadLimitText(Int(speedIncreaseFactor))
            case .upload:
                let speedIncreaseFactor = context.appConfiguration.getGeneralValue("upload_premium_speedup_upload", orElse: 10)
                title = L.chat.uploadLimitTitle
                text = L.chat.uploadLimitText(Int(speedIncreaseFactor))
            }

            showModalText(for: context.window, text: text, title: title, callback: { _ in
                AppActions.perform(.featureShowPremiumBoardingPrompt, context, (context.window, .uploadLimit, true, nil, nil))
            })

        })

        if chatInteraction.peerId.namespace == Namespaces.Peer.CloudChannel {
            let slowModePeerId = chatInteraction.peerId
            slowModeInProgressDisposable.set((context.account.postbox.unsentMessageIdsView() |> mapToSignal { view -> Signal<[MessageId], NoError> in
                return context.account.postbox.messagesAtIds(slowModePendingIds(view.ids, peerId: slowModePeerId)) |> map { messages in
                    return messages.filter { $0.flags.contains(.Unsent) }.map { $0.id }
                }
            } |> deliverOnMainQueue).start(next: { [weak self] ids in
                self?.chatInteraction.update({ $0.updateSlowMode {
                    $0?.withUpdatedSendingIds(ids)
                }})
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
                        case .groupMigratedToChannel:
                            return false
                        case .channelMigratedFromGroup:
                            return false
                        case .photoUpdated:
                            return true
                        default:
                            return true
                        }
                    }
                    return true
                }
                return false
            })

            return !hasContent && self?.genericView.state != .progress
        }

        genericView.history.delegate = self

        switch chatLocation() {
        case let .peer(peerId):
            self.peerView.set(context.account.viewTracker.peerView(peerId, updateData: true) |> map {Optional($0)})
            let _ = context.engine.peers.checkPeerChatServiceActions(peerId: peerId).start()
        case let .thread(data):
            var peerId: PeerId = data.peerId
            if let threadMode = mode.threadMode {
                switch threadMode {
                case .savedMessages:
                    peerId = PeerId(data.threadId)
                default:
                    break
                }
            }
            self.peerView.set(context.account.viewTracker.peerView(peerId) |> map {Optional($0)})
        }

        let isSavedMessagesThread = self.mode.isSavedMessagesThread
        let copyProtectionEnabled = self.peerView.get()
        |> map { view -> Bool in
            guard !isSavedMessagesThread,
                  let view = view as? PeerView,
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

        let currentAccountPeer = self.context.account.postbox.loadedPeerWithId(self.context.account.peerId)
        |> map { peer in
            return [SendAsPeer(peer: .init(peer), subscribers: nil, isPremiumRequired: false)]
        }

        let supportsSendAs = self.mode.customChatContents == nil

        let signal: Signal<[SendAsPeer]?, NoError> = peerView.get()
        |> map { $0 as? PeerView }
        |> filter { $0?.cachedData != nil }
        |> map { $0! }
        |> map { peerView -> TelegramChannel? in
            if !supportsSendAs {
                return nil
            }
            if let channel = peerViewMainPeer(peerView) as? TelegramChannel {
                if channel.isSupergroup || channel.isGigagroup {
                    if channel.addressName != nil {
                        return channel
                    } else if let cachedData = peerView.cachedData as? CachedChannelData, cachedData.linkedDiscussionPeerId.peerId != nil {
                        return channel
                    }
                } else if case let .broadcast(info) = channel.info {
                    if info.flags.contains(.messagesShouldHaveProfiles), channel.isAdmin {
                        return channel
                    }
                }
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

        sendAsPeersDisposable.set(signal.start(next: { [weak self] peers in
            guard let strongSelf = self else {
                return
            }
            strongSelf.chatInteraction.update({
                $0.withUpdatedSendAsPeers(peers)
            })
        }))

        let layout:Atomic<SplitViewState> = Atomic(value:context.layout)
        layoutDisposable.set(context.layoutValue.start(next: {[weak self] (state) in
            let previous = layout.swap(state)
            if previous != state, let navigation = self?.navigationController {
                if let modalAction = navigation.modalAction {
                    navigation.set(modalAction: modalAction, state != .single)
                }
                DispatchQueue.main.async {
                    self?.genericView.history.reloadData()
                    self?.updateBubblesBackButton()
                }
            }
        }))

        if let loomHistoryList = genericView.loomHistoryList {
            selectTextController = ChatSelectText(source: loomHistoryList)
        }

        let lockdownAccount = context.peerId
        lockdownContactsDisposable.set(context.engine.data.subscribe(TelegramEngine.EngineData.Item.Contacts.List(includePresences: false)).start(next: { list in
            LockdownContentPolicy.update(account: lockdownAccount, contacts: Set(list.peers.map(\.id)))
        }))
        let refreshLockdown: (Notification) -> Void = { [weak self] _ in
            self?.updateState { state in
                var state = state
                state.lockdownGeneration = LockdownContentPolicy.generation
                return state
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

                let stopHistoryViewUpdates: Signal<Bool, NoError> = .single(false)

                return stopHistoryViewUpdates |> mapToSignal { value in
                    if !value {
                        return chatHistoryViewForLocation(location, context: context, chatLocation: chatLocation, fixedCombinedReadStates: { nil }, tag: inputLocation.tag, mode: mode, additionalData: additionalData, chatLocationContextHolder: chatLocationContextHolder, keptMessageIds: inputLocation.keptMessageIds, initialThreadView: initialView) |> beforeNext { viewUpdate in
                            #if DEBUG || LOOM_BENCH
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
                                        if let last = view.entries.last {
                                            if index.id >= last.index.id {
                                                maxReadIndex.set(nil)
                                            } else {
                                                maxReadIndex.set(index)
                                            }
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
                        } |> mapToSignal { view in
                            return .single((view, location.side, inputLocation, chatLocation))
                        }
                    } else {
                        return .never()
                    }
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
            let cachedDataKey = PostboxViewKey.cachedPeerData(peerId: peerId)
            let peerKey = PostboxViewKey.basicPeer(peerId)
            customChannelDiscussionReadState = context.account.postbox.combinedView(keys: [cachedDataKey, peerKey])
                |> mapToSignal { views -> Signal<PeerId?, NoError> in
                    guard let view = views.views[cachedDataKey] as? CachedPeerDataView else {
                        return .single(nil)
                    }
                    guard let peer = (views.views[peerKey] as? BasicPeerView)?.peer as? TelegramChannel, case .broadcast = peer.info else {
                        return .single(nil)
                    }
                    guard let cachedData = view.cachedPeerData as? CachedChannelData else {
                        return .single(nil)
                    }
                    guard case let .known(value) = cachedData.linkedDiscussionPeerId else {
                        return .single(nil)
                    }
                    return .single(value)
                }
                |> distinctUntilChanged
                |> mapToSignal { discussionPeerId -> Signal<MessageId?, NoError> in
                    guard let discussionPeerId = discussionPeerId else {
                        return .single(nil)
                    }
                    let key = PostboxViewKey.combinedReadState(peerId: discussionPeerId, handleThreads: false)
                    return context.account.postbox.combinedView(keys: [key])
                        |> map { views -> MessageId? in
                            guard let view = views.views[key] as? CombinedReadStateView else {
                                return nil
                            }
                            guard let state = view.state else {
                                return nil
                            }
                            for (namespace, namespaceState) in state.states {
                                if namespace == Namespaces.Message.Cloud {
                                    switch namespaceState {
                                    case let .idBased(maxIncomingReadId, _, _, _, _):
                                        return MessageId(peerId: discussionPeerId, namespace: Namespaces.Message.Cloud, id: maxIncomingReadId)
                                    default:
                                        break
                                    }
                                }
                            }
                            return nil
                        }
                        |> distinctUntilChanged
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
//        if case .thread = chatLocation {
//            customThreadOutgoingReadState =
//        } else {
//            customThreadOutgoingReadState = .single(nil)
//        }

        let animatedRows:([TableAnimationInterface.AnimateItem])->Void = { _ in }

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
            let following = (self.genericView.history as? ChatLoomHistoryModel)?.followsLiveEdge == true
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
                var result = value
                for id in value.keys {
                    if id.peerId != peerId {
                        result.removeValue(forKey: id)
                    }
                }
                return result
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
        let appearanceReady = appearanceSignals.appearanceReady
        let recommendedChannels = appearanceSignals.recommendedChannels
        let counters = appearanceSignals.counters
        let monoforumTopics = appearanceSignals.monoforumTopics

        let forumState = combineLatest(queue: .mainQueue(), monoforumTopics.get(), peerView.get()) |> map { topics, view -> MonoforumUIState? in
            let sidebarMode: Bool
            let legacyBotState: MonoforumUIState?
            if let peerView = view as? PeerView, let peer = peerViewMainPeer(peerView) {
                sidebarMode = peerId == context.peerId || (peer as? TelegramChannel)?.flags.contains(.displayForumAsSidebar) == true || (peer as? TelegramChannel)?.flags.contains(.isMonoforum) == true
                legacyBotState = (peer as? TelegramUser)?.botInfo?.flags.contains(.displayForumAsSidebar) == true ? .vertical : nil
            } else {
                sidebarMode = false
                legacyBotState = nil
            }
            return ChatController.resolvedMonoforumState(topicListAvailable: topics != nil, currentState: legacyBotState, savedState: FastSettings.monoforumState(peerId), sidebarMode: sidebarMode)
        } |> distinctUntilChanged(isEqual: { $0 == $1 })

        presentationDisposable.add(forumState.start(next: { [weak self] state in
            self?.updateState { current in
                var current = current
                current.monoforumState = state
                return current
            }
        }))

        if #available(macOS 10.15, *), let walletContext = ChatHistoryUIHooks.shared.walletHooks.walletContext(context) {
            presentationDisposable.add((walletContext.chatFiatRateState
            |> deliverOnMainQueue).start(next: { [weak self] rate in
                self?.updateState { current in
                    var current = current
                    current.walletFiatRate = rate.map { WalletFiatRateProjection(unitsPerGram: $0.unitsPerGram, currencySymbol: $0.currencySymbol) }
                    return current
                }
            }))
        }

        if #available(macOS 10.15, *) {
            let models = SpeechModels.shared
            let premium = context.account.postbox.peerView(id: context.account.peerId)
            |> map { view in (view.peers[view.peerId] as? TelegramUser)?.isPremium ?? false }
            |> distinctUntilChanged
            let assistant = mode.customChatContents?.kind.isAIAssistant == true
            let useLocal = combineLatest(models.changes, premium)
            |> map { _, premium in models.isAvailable && (assistant || models.localVoiceTranscription(isPremium: premium, account: context.account)) }
            |> distinctUntilChanged
            |> deliverOnMainQueue
            presentationDisposable.add(useLocal.start(next: { [weak self] enabled in
                guard let self else { return }
                if !enabled {
                    let requests = Array(self.localVoiceTranscriptionRequests.values)
                    self.localVoiceTranscriptionRequests.removeAll()
                    requests.forEach { $0.dispose() }
                }
                self.updateState { state in
                    var state = state
                    state.useLocalVoiceTranscription = enabled
                    if !enabled { state.localVoiceTranscriptions.removeAll() }
                    return state
                }
            }))
        }

        presentationDisposable.add(counters.start(next: { [weak self] counters in
            self?.updateHeaderCounters(counters)
        }))

        let historyUiState: Signal<State, NoError> = stateValue.get() |> filter { $0.presentationResolved } |> distinctUntilChanged(isEqual: { lhs, rhs in
            return lhs.useLocalVoiceTranscription == rhs.useLocalVoiceTranscription &&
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

        let historyPeerView: Signal<PostboxView?, NoError> = peerView.get() |> distinctUntilChanged(isEqual: { lhs, rhs in
            let lhsView = lhs as? PeerView
            let rhsView = rhs as? PeerView
            guard let lhsView, let rhsView else {
                return lhsView == nil && rhsView == nil
            }
            let lhsPeer = peerViewMainPeer(lhsView)
            let rhsPeer = peerViewMainPeer(rhsView)
            if let lhsPeer, let rhsPeer {
                if !lhsPeer.isEqual(rhsPeer) {
                    return false
                }
            } else if (lhsPeer == nil) != (rhsPeer == nil) {
                return false
            }
            if let lhsData = lhsView.cachedData, let rhsData = rhsView.cachedData {
                return lhsData.isEqual(to: rhsData)
            }
            return (lhsView.cachedData == nil) == (rhsView.cachedData == nil)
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
            if context.sharedContext.baseSettings.bigEmoji {
                if case let .HistoryView(view, _, _, initialData) = updateAndMainMessages.0.0 {
                    for entry in view.entries {
                        if let key = animatedEmojiStickerCandidateKey(entry.message) {
                            keys.insert(key)
                        }
                    }
                    if let cachedDataMessages = initialData.cachedDataMessages {
                        for messages in cachedDataMessages.values {
                            for message in messages {
                                if let key = animatedEmojiStickerCandidateKey(message) {
                                    keys.insert(key)
                                }
                            }
                        }
                    }
                }
                for message in updateAndMainMessages.1 {
                    if let key = animatedEmojiStickerCandidateKey(message) {
                        keys.insert(key)
                    }
                }
            }
            return diceCache.animatedEmojies(forMessageKeys: keys)
            |> take(1)
            |> map { items in
                return (updateAndMainMessages, items)
            }
        }
        |> SwiftSignalKit.queue
        let historyTheme = coalescedOnMainTurn(combineLatest(queue: .mainQueue(), appearanceSignal, historyUiState))
        let historyOverlay: Signal<HistoryOverlay, NoError> = stateValue.get() |> filter { $0.presentationResolved } |> map { HistoryOverlay($0) } |> distinctUntilChanged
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
            #if DEBUG || LOOM_BENCH
            ChatHistoryUpdateProbe.add(.historySteps)
            let probeStep = ChatHistoryUpdateProbe.begin(detailed: true)
            defer { ChatHistoryUpdateProbe.endStep(probeStep) }
            #endif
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
            if let peerView = peerView as? PeerView {
                _ = historyPeer.swap(peerView.peers[peerView.peerId])
            }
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
                let currentPeerView = peerView as? PeerView
                let currentPeer = currentPeerView.flatMap { $0.peers[$0.peerId] }
                isLoading = chatHistoryViewAwaitsMessages(_view, location: chatLocation, peer: currentPeer)
                reportedUpdateType = _type
                scrollPosition = isNewHistoryViewUpdate && (!searchStateUpdated || update.2.keptScrollTarget != nil) ? _scrollPosition : nil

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
            switch updateType {
            case .Initial:
                prepareOnMainQueue = firstInitialUpdate.swap(isLoading) || prepareOnMainQueue
            default:
                break
            }

            let animationInterface: TableAnimationInterface = TableAnimationInterface(nextTransaction.isExutable && view?.laterId == nil, animatedRows)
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
                if let peerView = peerView as? PeerView, let peer = peerView.peers[peerView.peerId], peer.isRestrictedChannel(context.contentSettings) {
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
                    } else if !heldBack.isEmpty {
                        let holdsLiveEdge = customChatContents == nil && view.laterId == nil
                        let shown = holdsLiveEdge ? ChatHistoryLiveEdge.appending(heldBack, to: view.entries) : view.entries
                        if shown.count == view.entries.count {
                            Queue.mainQueue().async {
                                liveEdgeHeldBack.set(.single([]))
                            }
                        } else if isNewHistoryViewUpdate, let newest = view.entries.last?.index {
                            Queue.mainQueue().async {
                                refreshLiveEdge(newest)
                            }
                        }
                        msgEntries = shown
                    } else {
                        msgEntries = view.entries
                    }

                    let topMessages: [Message]?
                    switch chatLocation {
                    case let .thread(data):
                        if mode.isThreadMode {
                            if view.earlierId == nil, !view.isLoading, !view.holeEarlier {
                                topMessages = initialData.cachedDataMessages?[data.effectiveTopId]
                            } else {
                                topMessages = nil
                            }
                        } else {
                            topMessages = nil
                        }
                    case .peer:
                        topMessages = nil
                    }

                    var ads:(fixed: Message?, opportunistic: [Message]) = (fixed: nil, opportunistic: [])

                    let peerView = (peerView as? PeerView)
                    let peer = peerView != nil ? peerViewMainPeer(peerView!) : nil
                    let commentDiscussionGroupId = mode != .scheduled && !chatInteraction.isLogInteraction
                        ? linkedDiscussionGroupId(peer: peer, cachedData: peerView?.cachedData)
                        : nil

                    //,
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
                        #if DEBUG || LOOM_BENCH
                        ChatHistoryUpdateProbe.add(.entriesBuilt, positions.count)
                        ChatHistoryUpdateProbe.add(.wrappersReused, entries.count - positions.count)
                        #endif
                        return (entries, previous, positions)
                    }
                    let project: (ChatHistoryViewPatch.Slice) -> [ChatWrappedEntry] = { slice in
                        let atStart = slice.atStart
                        let atEnd = slice.atEnd
                        return messageEntries(slice.entries, location: chatLocation, maxReadIndex: view.isAnchorOnlyWhileLoading || hiddenChatsFloor != nil ? nil : shownReadIndex, dayGrouping: customChatContents == nil, renderType: chatTheme.bubbled && !plainContent ? .bubble : .list, includeBottom: atEnd, timeDifference: timeDifference, ranks: ranks, pollAnswersLoading: pollAnswersLoading, threadLoading: threadLoading, groupingPhotos: true, autoplayMedia: initialData.autoplayMedia, searchState: searchState, animatedEmojiStickers: bigEmojiEnabled ? animatedEmojiStickers : [:], topFixedMessages: atStart ? topMessages : nil, customChannelDiscussionReadState: customChannelDiscussionReadState, customThreadOutgoingReadState: customThreadOutgoingReadState, addRepliesHeader: atStart && peerId == repliesPeerId && view.earlierId == nil, addWelcomeMessagesHeader: atStart && customChatContents?.kind == .welcomeMessages, updatingMedia: updatingMedia, adMessage: atEnd ? ads.fixed : nil, dynamicAdMessages: atEnd ? ads.opportunistic : [], chatTheme: chatTheme, reactions: reactions, transribeState: overlay.transribe, useLocalVoiceTranscription: uiState.useLocalVoiceTranscription, localVoiceTranscriptions: uiState.localVoiceTranscriptions, topicCreatorId: uiState.topicCreatorId, mediaRevealed: overlay.mediaRevealed, translate: uiState.translate, storyState: uiState.storyState, peerStoryStats: view.peerStoryStats, cachedData: peerView?.cachedData, peer: peer, holeLater: atEnd && view.holeLater, holeEarlier: atStart && hiddenChatsFloor == nil && view.holeEarlier, recommendedChannels: atEnd ? recommendedChannels : nil, includeJoin: atEnd && includeJoin, earlierId: atStart && hiddenChatsFloor == nil ? view.earlierId : nil, laterId: atEnd ? view.laterId : nil, automaticDownload: initialData.autodownloadSettings, savedMessageTags: savedMessageTags, contentSettings: context.contentSettings, codeSyntaxData: uiState.codeSyntaxes.values, messageEffects: messageEffects, factCheckRevealed: overlay.factCheck, solutionRevealed: overlay.solutionRevealed, quoteRevealed: uiState.quoteRevealed, detailsExpanded: uiState.detailsExpanded, peerStatus: uiState.peerStatus, commonGroups: uiState.commonGroups, monoforumState: uiState.monoforumState, accountPeerId: context.peerId, contentConfig: context.contentConfig, walletFiatRate: uiState.walletFiatRate).map { entry in
                        if customChatContents?.kind.isAIAssistant == true, entry.renderType == .list, let message = entry.message, !message.flags.contains(.Incoming) {
                            return entry.withUpdatedRenderType(.bubble)
                        }
                        return entry
                    }.map { ChatWrappedEntry(appearance: AppearanceWrapperEntry(entry: $0, appearance: appearance), tag: view.tag, commentDiscussionGroupId: commentDiscussionGroupId) }
                    }
                    let buildEntries: () -> [ChatWrappedEntry] = {
                        project(ChatHistoryViewPatch.Slice(entries: msgEntries, atStart: true, atEnd: true))
                    }
                    #if DEBUG || LOOM_BENCH
                    let viewPatchesEnabled = !ChatHistoryUpdateProbe.disablesViewPatches
                    #else
                    let viewPatchesEnabled = true
                    #endif
                    let viewPatched: (entries: [ChatWrappedEntry], base: ChatHistoryView, positions: [Int])? = patched == nil && heldBack.isEmpty && onlyHistoryChanged && viewPatchesEnabled && hiddenChatsFloor == nil && customChatContents == nil ? previousView.with({ $0 }).flatMap { previous in
                        guard let old = previous.originalView, previous.theme === chatTheme, previous.locationInput == update.2,
                              let candidates = ChatHistoryViewPatch.candidates(from: old, to: view, ranksEntryId: cachedChannelAdminRanksEntryId(peerId: peerId), patchesReads: customThreadOutgoingReadState == nil && customChannelDiscussionReadState == nil) else {
                            return nil
                        }
                        guard let result = ChatHistoryViewPatch.apply(candidates: candidates.indices, reads: candidates.reads, view: view, previous: previous.filteredEntries, project: project) else {
                            return nil
                        }
                        #if DEBUG || LOOM_BENCH
                        ChatHistoryUpdateProbe.add(.viewPatches)
                        ChatHistoryUpdateProbe.add(.entriesBuilt, result.positions.count)
                        ChatHistoryUpdateProbe.add(.wrappersReused, result.entries.count - result.positions.count)
                        #endif
                        return (result.entries, previous, result.positions)
                    } : nil
                    let tailPatched: (entries: [ChatWrappedEntry], base: ChatHistoryView, cut: Int)? = patched == nil && viewPatched == nil && heldBack.isEmpty && onlyHistoryChanged && viewPatchesEnabled && hiddenChatsFloor == nil && customChatContents == nil ? previousView.with({ $0 }).flatMap { previous in
                        guard let old = previous.originalView, previous.theme === chatTheme, previous.locationInput == update.2,
                              let appended = ChatHistoryViewPatch.appended(from: old, to: view, ranksEntryId: cachedChannelAdminRanksEntryId(peerId: peerId)),
                              let result = ChatHistoryViewPatch.applyAppend(appended, view: view, previous: previous.filteredEntries, project: project) else {
                            return nil
                        }
                        #if DEBUG || LOOM_BENCH
                        ChatHistoryUpdateProbe.add(.viewPatches)
                        ChatHistoryUpdateProbe.add(.entriesBuilt, result.entries.count - result.cut)
                        ChatHistoryUpdateProbe.add(.wrappersReused, result.cut)
                        #endif
                        return (result.entries, previous, result.cut)
                    } : nil
                    if let tailPatched {
                        #if DEBUG || LOOM_BENCH
                        if ChatHistoryUpdateProbe.verifiesPatches {
                            let full = buildEntries()
                            if full.count != tailPatched.entries.count || zip(full, tailPatched.entries).contains(where: { $0 != $1 }) {
                                ChatHistoryUpdateProbe.add(.patchMismatches)
                            }
                        }
                        #endif
                        proccesedView = ChatHistoryView(originalView: view, filteredEntries: tailPatched.entries, theme: chatTheme, locationInput: update.2, tail: (tailPatched.base, tailPatched.cut))
                    } else if let patched = patched ?? viewPatched {
                        #if DEBUG || LOOM_BENCH
                        if ChatHistoryUpdateProbe.verifiesPatches {
                            let full = buildEntries()
                            if full.count != patched.entries.count || zip(full, patched.entries).contains(where: { $0 != $1 }) {
                                ChatHistoryUpdateProbe.add(.patchMismatches)
                            }
                        }
                        #endif
                        proccesedView = ChatHistoryView(originalView: view, filteredEntries: patched.entries, theme: chatTheme, locationInput: update.2, patch: (patched.base, patched.positions))
                    } else {
                    let entries = buildEntries()
                    #if DEBUG || LOOM_BENCH
                    ChatHistoryUpdateProbe.add(.fullProjections)
                    ChatHistoryUpdateProbe.add(.entriesBuilt, entries.count)
                    #endif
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
            return prepareEntries(from: previous, to: proccesedView, timeDifference: timeDifference, initialSize: size, interaction: chatInteraction, animated: false, scrollPosition: scrollPosition, reason: updateType, animationInterface: animationInterface, side: update.1, messagesViewQueue: queue, preparesOpeningText: preparesOpeningText, visibleRows: themeChanged && ChatHistoryUpdateProbe.splitsThemePreparation ? visibleHistoryRows : nil) |> map { transition, openingPosition in
                return (transition, initialData, isLoading, proccesedView, openingPosition)
            } |> runOn(prepareOnMainQueue && !preparesOpeningText ? Queue.mainQueue() : queue)

        } |> deliverOnMainQueue

        let appliedTransition = historyViewTransition |> map { [weak self] transition, initialData, isLoading, proccesedView, openingPosition in
            self?.applyTransition(transition, initialData: initialData, isLoading: isLoading, processedView: proccesedView, openingPosition: openingPosition)
        }

        self.historyDisposable.set(appliedTransition.start())

        #if LOOM_BENCH
        let count = benchmarkHistoryWindow ?? Self.initialHistoryCount
        #else
        let count = Self.initialHistoryCount
        #endif
        let location:ChatHistoryLocation

        switch chatLocation() {
        case let .thread(data):
            switch data.initialAnchor {
            case .automatic:
                if let messageId = self.focusTarget?.messageId {
                    location = .InitialSearch(location: .id(messageId, self.focusTarget?.string, self.focusTarget?.range), count: count, cachedAnchor: self.focusTarget?.cachedAnchor == true)
                    (genericView.history as? ChatLoomHistoryModel)?.positionBridge.openingTarget = { item in
                        (item as? ChatHistoryMessageRow)?.messages.contains(where: { $0.id == messageId }) == true
                    }
                } else {
                    location = .Initial(count: count, scrollPosition: nil)
                }
            case let .lowerBoundMessage(index):
                location = .Scroll(index: .message(index), anchorIndex: .message(index), sourceIndex: .message(index), scrollPosition: .up(false), count: count, animated: false)
            }
        default:
            if self.chatInteraction.hiddenChatsFloor != nil {
                location = .Scroll(index: .upperBound, anchorIndex: .upperBound, sourceIndex: .upperBound, scrollPosition: .down(false), count: 200, animated: false)
            } else if let messageId = self.focusTarget?.messageId {
                location = .InitialSearch(location: .id(messageId, self.focusTarget?.string, self.focusTarget?.range), count: count, cachedAnchor: self.focusTarget?.cachedAnchor == true)
                (genericView.history as? ChatLoomHistoryModel)?.positionBridge.openingTarget = { item in
                    (item as? ChatHistoryMessageRow)?.messages.contains(where: { $0.id == messageId }) == true
                }
                (genericView.history as? ChatLoomHistoryModel)?.defersFocusUntilAppear = true
            } else {
                location = .Initial(count: count, scrollPosition: nil)
            }
        }
        let id = self.takeNextHistoryLocationId()

        do {
            let chatLocation: ChatLocation
            if case let .openTopic(thread) = self.chatInteraction.presentation.initialAction {
                chatLocation = .thread(thread)
            } else {
                chatLocation = self.chatLocation
            }

            let update:(ChatLocation)->Void = { [weak self] chatLocation in
                guard let self else {
                    return
                }
                self.setLocation(.init(content: location, chatLocation: chatLocation, tag: self.mode.tagMask.flatMap { .tag($0) }, id: id))

                self.chatInteraction.update({
                    $0.withUpdatedChatLocation(chatLocation)
                })
            }

            update(chatLocation)

        }

        var canRead: Signal<Bool, NoError>
        if let isLocked = ChatUIHooks.shared.appIsLocked() {
            canRead = isLocked
            |> map { !$0 }
        } else {
            canRead = .single(true)
        }
        canRead = combineLatest(canRead, self.isKeyWindow.get(), chatCoveringModalSignal(context.window)) |> map { $0 && $1 && !$2 }
        if self.chatInteraction.hiddenChatsFloor != nil {
            let hiddenUnread = HiddenChatsContext.context(for: context.account).hasUnread(peerId: self.chatLocation.peerId)
            canRead = combineLatest(canRead, hiddenUnread) |> map { $0 && !$1 }
        }
        if self.mode == .preview {
            canRead = .single(false)
        }
        #if DEBUG
        if ChatReadOnlyLab.isEnabled {
            canRead = .single(false)
        }
        #endif

        self.interactiveReadStateDisposable.set((canRead |> distinctUntilChanged |> deliverOnMainQueue).start(next: { [weak self] canRead in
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
                let peer = (view as? PeerView)?.peers[chatLocation.peerId]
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

        self.readHistoryDisposable.set(readHistory.start())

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

            if isMonoforum {
                let location: ChatLocation
                if let threadId {
                    location = .makeSaved(peerId, threadId: threadId, isMonoforum: isMonoforum)
                } else {
                    location = .peer(peerId)
                }
                self.updateChatLocationThreadDisposable.set((storedComposer |> deliverOnMainQueue).start(next: { stored in
                    switchTo(location, stored)
                }))
            } else {
                if let threadId {

                    let _peerId: PeerId

                    _peerId = peerId

                    if threadId == Message.newTopicThreadId {
                        let message = ChatReplyThreadMessage.init(peerId: _peerId, threadId: threadId, channelMessageId: nil, isChannelPost: false, isForumPost: false, isMonoforumPost: false, maxMessage: nil, maxReadIncomingMessageId: nil, maxReadOutgoingMessageId: nil, unreadCount: 0, initialFilledHoles: .init(), initialAnchor: .automatic, isNotAvailable: false)

                        self.updateChatLocationThreadDisposable.set((storedComposer |> deliverOnMainQueue).start(next: { stored in
                            switchTo(.thread(message), stored)
                        }))
                    } else {
                        let message: Signal<ChatReplyThreadMessage, FetchChannelReplyThreadMessageError>
                        message = context.engine.messages.fetchChannelReplyThreadMessage(messageId: MessageId(peerId: _peerId, namespace: Namespaces.Message.Cloud, id: Int32(clamping: threadId)), atMessageId: nil)

                        self.updateChatLocationThreadDisposable.set((combineLatest(message, storedComposer |> castError(FetchChannelReplyThreadMessageError.self)) |> deliverOnMainQueue).start(next: { message, stored in
                            switchTo(.thread(message), stored)
                        }))

                    }
                } else {
                    self.updateChatLocationThreadDisposable.set((storedComposer |> deliverOnMainQueue).start(next: { stored in
                        switchTo(.peer(peerId), stored)
                    }))
                }
            }
        }

        installPeerSafetyActions()

        installNoticesActions()

        installSelectionActions()
        installPeerInfoActions()
        genericView.gradientContainerSize = { [weak self] in
            return self?.frame.size ?? .zero
        }

        var currentThreadId: MessageId?

        chatInteraction.openReplyThread = { [weak self] messageId, isChannelPost, modalProgress, mode in
            let subject: ThreadSubject = isChannelPost ? .channelPost(messageId) : .groupMessage(messageId)
            let resolved = fetchAndPreloadReplyThreadInfo(context: context, subject: subject, preload: !isChannelPost)
            |> take(1)
            |> deliverOnMainQueue
            |> mapToSignal { [weak self] result -> Signal<ChatAdditionController<Context>, FetchChannelReplyThreadMessageError> in
                guard self != nil else { return .complete() }
                let updatedMode: ReplyThreadMode = result.isChannelPost ? .comments(origin: mode.originId) : .replies(origin: mode.originId)
                let controller = ChatAdditionController(
                    context: context, chatLocation: .thread(result.message), mode: .thread(mode: updatedMode),
                    focusTarget: isChannelPost ? nil : .init(messageId: mode.originId), initialAction: nil, chatLocationContextHolder: result.contextHolder
                )
                if isChannelPost, result.isChannelPost, !result.message.isNotAvailable, let opening = controller.preloadOpeningComments() {
                    return (opening |> map { _ in controller }) |> castError(FetchChannelReplyThreadMessageError.self)
                }
                return .single(controller)
            }
            let delivered = resolved |> deliverOnMainQueue
            let signal = modalProgress ? showModalProgress(signal: delivered, for: context.window) : delivered

            currentThreadId = mode.originId

            delay(0.2, closure: {
                if currentThreadId == mode.originId {
                    self?.updateState { state in
                        var state = state
                        state.threadLoading = mode.originId
                        return state
                    }
                }
            })

            self?.loadThreadDisposable.set(signal.start(next: { [weak self] controller in
                self?.updateState { state in
                    var state = state
                    state.threadLoading = nil
                    return state
                }
                currentThreadId = nil
                guard let self, let navigation = self.navigationController,
                      !isChannelPost || navigation.controller === self else { return }
                if !controller.hiddenChatsAllowCommentsPreload(controller.chatLocation) {
                    _ = controller.commentsOpeningView.swap(nil)
                    controller.chatInteraction.hiddenChatsFloor = HiddenChatsContext.context(for: context.account).historyFloor(for: controller.chatLocation.peerId, now: context.timestamp)
                }
                navigation.push(controller)
            }, error: { error in
                self?.updateState { state in
                    var state = state
                    state.threadLoading = nil
                    return state
                }
                currentThreadId = nil

                switch error {
                case .generic:
                    alert(for: context.window, info: L.chat.discussionMessageDeleted)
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
        case .history:
            availableGroupCall = ChatUIHooks.shared.getGroupCallPanelData(context, peerId)
        case .thread:
            availableGroupCall = ChatUIHooks.shared.getGroupCallPanelData(context, peerId)
        default:
            availableGroupCall = .single(nil)
        }

        let attach = context.engine.messages.attachMenuBotsUpdates()

        let threadInfo: Signal<MessageHistoryThreadData?, NoError> = chatLocationValue |> mapToSignal { [weak self] chatLocation in
            switch chatLocation {
            case .peer:
                return .single(nil) |> beforeNext { [weak self] value in
                    let _ = self?.uiState.modify { state in
                        var state = state
                        state.topicCreatorId = nil
                        return state
                    }
                }
            case .thread(let data):
                let key: PostboxViewKey = .messageHistoryThreadInfo(peerId: peerId, threadId: data.threadId)
                return context.account.postbox.combinedView(keys: [key]) |> map { views in
                    let view = views.views[key] as? MessageHistoryThreadInfoView
                    let data = view?.info?.data.get(MessageHistoryThreadData.self)
                    return data
                }
                |> deliverOnMainQueue
                |> beforeNext { [weak self] value in
                    let _ = self?.uiState.modify { state in
                        var state = state
                        state.topicCreatorId = value?.author
                        return state
                    }
                }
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
                for (reaction, _) in tags {
                    switch reaction {
                    case .builtin:
                        break
                    case let .custom(fileId):
                        customFileIds.append(fileId)
                    case .stars:
                        break
                    }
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

        titleUpdateDisposable.set((peerView.get() |> take(1) |> deliverOnMainQueue).start(next: { [weak self] postboxView in
            self?.genericView.bubblesView.update(postboxView as? PeerView, story: nil, counters: .init(), animated: false)
        }))

        let updaterPromise: Promise<Any> = Promise(Void())

        switch mode {
        case let .customLink(contents):
            contents.interfaceUpdate = {
                updaterPromise.set(.single(Void()))
            }
        default:
            break
        }

        let deferSavedMessagesIndex = mode == .history && !inheritedSidebarOpen
        let chatIsVisible = viewOnStage |> filter { $0 } |> take(1)
        let hidesTopics = self.chatInteraction.hiddenChatsFloor != nil
        monoforumTopics.set(self.peerView.get() |> map { peerView -> PeerViewTuple? in
            if let peerView = peerView as? PeerView, let peer = peerViewMainPeer(peerView) {
                return PeerViewTuple(peer: peer, monoforumPeer: peerViewMonoforumMainPeer(peerView), cachedData: peerView.cachedData)
            } else {
                return nil
            }
        } |> distinctUntilChanged |> mapToQueue { tuple in
            if peerId == context.peerId, mode == .history || mode.isSavedMessagesThread {
                let items = ChatUIHooks.shared.savedMessagesChatListItems(peerId, context.account) |> map { items in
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
                    return ChatUIHooks.shared.savedMessagesChatListItems(peerId, context.account)
                } else if channel.isForum, channel.displayForumAsTabs(splitState: context.layout) || channel.flags.contains(.displayForumAsSidebar) {
                    return ChatUIHooks.shared.forumChatListItems(channel.id, context.account)
                }
            } else if let user = tuple?.peer as? TelegramUser, let botInfo = user.botInfo, botInfo.flags.contains(.hasForum) {
                let topics = ChatUIHooks.shared.botForumChatListItems(peerId, context.account)
                if botInfo.flags.contains(.displayForumAsSidebar) {
                    return Signal<[EngineChatList.Item]?, NoError>.single([]) |> then(topics |> map { items -> [EngineChatList.Item]? in items ?? [] })
                }
                return topics
            }
            return .single(nil)
        })

        monoforumTopicsDisposable.set(monoforumTopics.get().startStrict())

        let titlePeerView: Signal<PeerView, NoError> = self.chatLocationValue |> mapToSignal { location in
            switch location {
            case let .peer(peerId):
                return context.account.viewTracker.peerView(peerId, updateData: false)
            case let .thread(data):
                if data.isMonoforumPost {
                    return context.account.viewTracker.peerView(PeerId(data.threadId), updateData: false)
                } else {
                    var peerId = peerId
                    if let threadMode = mode.threadMode {
                        switch threadMode {
                        case .savedMessages:
                            peerId = PeerId(data.threadId)
                        default:
                            break
                        }
                    } else if mode == .preview, data.peerId == context.peerId {
                        peerId = PeerId(data.threadId)
                    }
                    return context.account.viewTracker.peerView(peerId, updateData: false)
                }
            }
        }

        let globalNotificationSettings: Signal<GlobalNotificationSettings, NoError> = context.account.postbox.preferencesView(keys: [PreferencesKeys.globalNotifications]) |> map { view in
            return view.values[PreferencesKeys.globalNotifications]?.get(GlobalNotificationSettings.self) ?? GlobalNotificationSettings.defaultSettings
        }

        peerDisposable.set(combineLatest(queue: .mainQueue(), topPinnedMessage, peerView.get(), titlePeerView, availableGroupCall, attach, threadInfo, headerStateValue.get(), tagsAndFiles, getPeerView(peerId: context.peerId, postbox: context.account.postbox), savedChatsAsTopics, shortcuts, connectedBot, updaterPromise.get(), ApplicationSpecificNotice.playedMessageEffects(accountManager: context.sharedContext.accountManager), adMessages, context.starsContext.state, monoforumTopics.get(), globalNotificationSettings).start(next: { [weak self] pinnedMsg, postboxView, titlePeerView, groupCallData, attachItems, threadInfo, uiState, savedMessageTags, accountPeer, displaySavedChatsAsTopics, shortcuts, connectedBot, _, playedMessageEffects, adMessages, starsState, monoforumTopics, globalNotificationSettings in
            #if DEBUG || LOOM_BENCH
            ChatHistoryUpdateProbe.add(.headerUpdates)
            #endif

            let firstTime = isFirst.swap(false)
            let animated = !firstTime

            guard let `self` = self else {return}
            self.genericView.bubblesView.update(titlePeerView, story: uiState.storyState, counters: uiState.answersAndOnline, animated: animated)
            let peerView = postboxView as? PeerView
            self.currentPeerView = peerView
            if firstTime, let peerView, let cachedData = peerView.cachedData as? CachedChannelData, cachedData.isNotAccessible {
                context.account.viewTracker.forceUpdateCachedPeerData(peerId: peerView.peerId)
            }
            switch self.chatInteraction.mode {
            case .history, .thread, .customChatContents, .customLink, .preview:

                var wasGroupChannel: Bool?
                if let peer = self.chatInteraction.presentation.mainPeer as? TelegramChannel  {
                    if case .group = peer.info {
                        wasGroupChannel = true
                    } else {
                        wasGroupChannel = false
                    }
                }
                var isGroupChannel: Bool?
                if let peerView = peerView, let info = (peerView.peers[peerView.peerId] as? TelegramChannel)?.info {
                    if case .group = info {
                        isGroupChannel = true
                    } else {
                        isGroupChannel = false
                    }
                }

                if wasGroupChannel != isGroupChannel {
                    if let isGroupChannel = isGroupChannel, isGroupChannel {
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
                let input = ChatHeaderPresentationInput(pinnedMessage: pinnedMsg, titlePeerView: titlePeerView, groupCallData: groupCallData, attachItems: attachItems, threadInfo: threadInfo, headerState: uiState, savedMessageTags: savedMessageTags, accountPeer: accountPeer, displaySavedChatsAsTopics: displaySavedChatsAsTopics, shortcuts: shortcuts, connectedBot: connectedBot, playedMessageEffects: playedMessageEffects, adMessages: adMessages, starsState: starsState, monoforumTopics: monoforumTopics, globalNotificationSettings: globalNotificationSettings)
                self.chatInteraction.update(animated: !first.swap(false), { [weak peerView] presentation in
                    ChatHeaderPresenter.historyPresentation(presentation, peerView: peerView, input: input, showsAsStranger: showsAsStranger, peerId: peerId, mode: mode, context: context)
                })
            case .scheduled:
                self.chatInteraction.update(animated: !first.swap(false), {  presentation in
                    var presentation = presentation.withUpdatedCanPinMessage(context.peerId == peerId).updatedPeer { _ in
                        if let peerView = peerView {
                            return peerView.peers[peerView.peerId]
                        }
                        return nil
                    }.updatedMainPeer(peerView != nil ? peerViewMainPeer(peerView!) : nil)
                    if let cachedData = peerView?.cachedData as? CachedChannelData {
                        presentation = presentation.withUpdatedCurrentSendAsPeerId(cachedData.sendAsPeerId)
                    }
                    return presentation.withUpdatedCachedData(peerView?.cachedData).withUpdatedThreadInfo(threadInfo)
                })
            case .pinned:
                self.chatInteraction.update(animated: !first.swap(false), { presentation in
                    let pinnedMessage: ChatPinnedMessage? = pinnedMsg
                    return presentation.withUpdatedPinnedMessageId(pinnedMessage).withUpdatedCanPinMessage((peerView?.cachedData as? CachedUserData)?.canPinMessages ?? true || context.peerId == peerId).updatedPeer { _ in
                        if let peerView = peerView {
                            return peerView.peers[peerView.peerId]
                        }
                        return nil
                    }.updatedMainPeer(peerView != nil ? peerViewMainPeer(peerView!) : nil).withUpdatedCachedData(peerView?.cachedData).withUpdatedThreadInfo(threadInfo)
                })
            }
            self.genericView.inputView.isHidden = !self.genericView.showsInput || (self.chatInteraction.presentation.isNotAccessible && !self.canJoinInaccessibleCommunityChat())
            self.genericView.syncScreenInputGlass(transition: .immediate)
            if !animated {
                self.applyPresentation(self.chatInteraction.presentation, previous: ChatPresentationInterfaceState(chatLocation: self.chatLocation, chatMode: self.mode), animated: animated && self.didSetReady)
            }

            self._monoforumReady.set(.single(true))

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
            switch status {
            case let .online(proxyAddress):
                if isUpdating {
                    status = .updating(proxyAddress: proxyAddress)
                }
            default:
                break
            }

            self?.genericView.bubblesView.connectionStatus = status
        }

        let readyMarks = self.readyMarks
        let mark: (String) -> Void = { name in
            _ = readyMarks.modify { $0.union([name]) }
        }
        let combine = combineLatest(queue: .mainQueue(), _historyReady.get() |> take(1) |> beforeNext { _ in mark("history") }, appearanceReady.get() |> beforeNext { _ in mark("appearance") }, peerView.get() |> take(1) |> beforeNext { _ in mark("peer") } |> map { _ in } |> then(initialData |> beforeNext { _ in mark("initialData") }), genericView.inputView.ready.get() |> take(1) |> beforeNext { _ in mark("input") }, _monoforumReady.get() |> take(1) |> beforeNext { _ in mark("monoforum") })

        //self.ready.set(.single(true))

        self.ready.set(combine |> map { (hReady, appearanceReady, _, iReady, monoforumReady) in
            return hReady && iReady && appearanceReady && monoforumReady
        })

        connectionStatusDisposable.set((connectionStatus).start())

        completeViewLoad(threadId64: threadId64)

    }

    var subscribedToPeerId: PeerId?
    var carryComposerOnThreadSwitch: Bool = false
    public override func updateFrame(_ frame: NSRect, inset: CGFloat, transition: ContainedViewLayoutTransition) {
        super.updateFrame(frame, inset: inset, transition: transition)
        self.genericView.updateFrame(frame, inset: inset, transition: transition)
    }

    public override func updateNavigationHeaderOverflow(_ overflow: CGFloat, transition: ContainedViewLayoutTransition) {
        super.updateNavigationHeaderOverflow(overflow, transition: transition)
        if isLoaded() {
            self.genericView.updateNavigationOverflow(overflow, transition: transition)
        }
    }

    func openScheduledChat() {
        self.chatInteraction.saveState(scrollState: self.immediateScrollState())
        self.navigationController?.push(ChatScheduleController(context: context, chatLocation: self.chatLocation))
    }

    public override func windowDidBecomeKey() {
        super.windowDidBecomeKey()
        updateInteractiveReading()
        chatInteraction.saveState(scrollState: immediateScrollState())
        self.genericView.history.notifyScrollHandlers()
        readMetricsManager?.resume()
        setVisibleRefreshActive(true)
    }
    public override func windowDidResignKey() {
        super.windowDidResignKey()
        chatInteraction.voiceTranscription?.stopForNavigation()
        updateInteractiveReading()
        chatInteraction.saveState(scrollState:immediateScrollState())
      // self.genericView.history.notifyScrollHandlers()
        readMetricsManager?.pause()
        setVisibleRefreshActive(false)
    }

    func updateImageDecodeVisibility() {
        if imageDecodeVisible, let window = self.window, window.isVisible, !window.isMiniaturized, window.occlusionState.contains(.visible), !NSApp.isHidden {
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
        if checkScroll, !screenIsLocked, context.window.isKeyWindow {
            return true
        } else {
            return false
        }
    }

    struct InteractiveReadingKey: Equatable {
        let peerId: PeerId
        let threadId: Int64?
    }
    var installedInteractiveReadingKey: InteractiveReadingKey?

    func messageInCurrentHistoryView(_ id: MessageId) -> Message? {
        return self.previousView.with { view in
            if let historyView = view {
                for entry in historyView.filteredEntries {
                    if let message = entry.appearance.entry.message, message.id == id {
                        return message
                    }
                }
            }
            return nil
        }
    }

    var searchAvailable: Bool {
        isSearchAvailable(chatInteraction.presentation)
    }

    var checkMessageExists: Bool = true
    public override func updateBackgroundColor(_ backgroundMode: TableBackgroundMode) {
        super.updateBackgroundColor(backgroundMode)
        genericView.updateBackground(backgroundMode, navigationView: self.navigationController?.view, isStandalone: self.navigationController?.modal != nil || self.context.isExternal)

    }

    var currentDeleteAnimationCorrelationIds = Set<ChatHistoryEntryId>()

    weak var dustLayerView: DustLayerView? = nil

    var historyView: ChatHistoryView?
    #if LOOM_BENCH
    private var benchmarkHistoryWindow: Int?
    var benchmarkAppliedRevision = 0
    var benchmarkHistoryLoading = true
    var benchmarkFirstAppliedRowCount: Int?

    public func configureHistoryBenchmark(window: Int?) {
        precondition(Thread.isMainThread && !isLoaded())
        benchmarkHistoryWindow = window
    }

    public var benchmarkHistoryStatus: ChatHistoryBenchmarkStatus? {
        guard let historyView, let host = genericView.loomHistoryList else { return nil }
        return ChatHistoryBenchmarkStatus(
            appliedRevision: benchmarkAppliedRevision, runtimeRevision: host.list.benchmarkRuntimeRevision,
            loadedCount: historyView.originalView?.entries.count ?? 0,
            targetRowCount: historyView.filteredEntries.count, modelRowCount: host.model.count,
            runtimeRowCount: host.list.benchmarkRuntimeRowCount, firstAppliedRowCount: benchmarkFirstAppliedRowCount,
            isLoading: benchmarkHistoryLoading,
            presentationPending: host.list.benchmarkPresentationPending || host.hasPendingDrawnResizeRefresh
        )
    }

    public var benchmarkFirstHistoryFrameReady: Bool {
        guard !benchmarkHistoryLoading else { return false }
        return genericView.benchmarkFirstViewportReady
    }

    public func benchmarkInteractionCheck() -> ChatHistoryBenchmarkInteraction? {
        genericView.loomHistoryList?.list.benchmarkInteractionCheck()
    }

    public func benchmarkPresentedFrame(_ id: MessageId) -> CGRect? {
        guard let host = genericView.loomHistoryList, let item = benchmarkRowItem(id) else { return nil }
        return host.list.benchmarkPresentedFrame(item)
    }

    public var benchmarkHistoryViewport: CGRect {
        let history = genericView.history
        return CGRect(x: 0, y: history.contentInsets.top, width: history.frame.width, height: history.frame.height - history.contentInsets.top)
    }

    public func benchmarkJump(to id: MessageId, focus: Bool, animated: Bool = true) -> Bool {
        guard let item = benchmarkRowItem(id) else { return false }
        genericView.history.scroll(to: .center(id: item.stableId, innerId: nil, animated: animated, focus: .init(focus: focus), inset: 0))
        return true
    }

    public func benchmarkScrollToNewest() {
        genericView.history.scroll(to: .down(true))
    }

    public var benchmarkScrollState: String {
        genericView.loomHistoryList?.list.benchmarkScrollState ?? "-"
    }

    public var benchmarkScrollResidual: CGFloat {
        genericView.loomHistoryList?.list.benchmarkScrollResidual ?? 0
    }

    public var benchmarkTypingDraftInfo: String {
        for item in (genericView.history as? ChatLoomHistoryModel)?.list ?? [] {
            guard let message = (item as? ChatHistoryMessageRow)?.message, message.attributes.contains(where: { $0 is TypingDraftMessageAttribute }) else { continue }
            return "\(type(of: item)) height=\(item.height) text=\(message.text.count)"
        }
        return "none"
    }

    public func benchmarkTypingDraftFrame() -> CGRect? {
        guard let host = genericView.loomHistoryList else { return nil }
        for item in (genericView.history as? ChatLoomHistoryModel)?.list ?? [] where (item as? ChatHistoryMessageRow)?.message?.attributes.contains(where: { $0 is TypingDraftMessageAttribute }) == true {
            return host.list.benchmarkPresentedFrame(item)
        }
        return nil
    }

    public func benchmarkEngineScreenTop(_ id: MessageId) -> CGFloat? {
        guard let model = genericView.loomHistoryList?.model, let bridge = model.positionEngine, let item = benchmarkRowItem(id),
              let key = bridge.existingKey(item.stableId), let top = bridge.engine.topPx(of: key) else { return nil }
        return CGFloat(bridge.engine.lines.scale.points(top - bridge.engine.offsetPx))
    }

    public var benchmarkHistoryEvents: String {
        guard let model = genericView.loomHistoryList?.model, let last = model.lastChanges else { return "-" }
        return ChatHistoryChangeEvents.describe(last.plan)
    }

    public var benchmarkPositionMode: String {
        guard let model = genericView.loomHistoryList?.model, let bridge = model.positionEngine else { return "legacy" }
        let summary = bridge.summary
        return "\(summary.kind)\(summary.hold.map { "/\($0)" } ?? "") offset=\(bridge.engine.offsetPx) slack=\(bridge.engine.bottomSlackPx)"
    }

    public static var benchmarkHighlightStarts: Int {
        ChatHistoryPositionBridge.highlightStarts
    }

    public func benchmarkLaunchTextSendFlight() -> Bool {
        guard let flight = textSendFlight else { return false }
        flight.launch()
        return flight.hasPending
    }

    public var benchmarkTextSendFlightBusy: Bool {
        textSendFlight.map { $0.hasPending || $0.isFlying } ?? false
    }

    public var benchmarkTextSendFlightShowsText: Bool {
        textSendFlight?.flyingTextVisible ?? false
    }

    public func benchmarkDrawnTextRow(_ id: MessageId) -> String {
        guard let host = genericView.loomHistoryList else { return "no-host" }
        for index in 0 ..< host.model.count {
            let item = host.model.item(at: index)
            guard (item as? ChatHistoryMessageRow)?.message?.id == id else { continue }
            return "\(type(of: item)) " + host.list.benchmarkDrawnState(item)
        }
        return "missing"
    }

    public func benchmarkReactionChips(_ id: MessageId) -> (view: ObjectIdentifier, frames: [CGRect])? {
        guard let host = genericView.loomHistoryList else { return nil }
        for index in 0 ..< host.model.count {
            let item = host.model.item(at: index)
            guard (item as? ChatHistoryMessageRow)?.message?.id == id else { continue }
            return host.list.benchmarkReactionChips(item)
        }
        return nil
    }

    public func benchmarkScroll(by dy: CGFloat) {
        genericView.loomHistoryList?.list.scroll(by: dy)
    }

    public var benchmarkGlideActive: Bool {
        guard let list = genericView.loomHistoryList?.list, let view = list.loomView, let scroll = list.scrollElement else { return false }
        return view.glidePath(of: scroll) != nil
    }

    public func benchmarkScrollWheel(_ event: NSEvent) -> Bool {
        guard let list = genericView.loomHistoryList?.list, let view = list.loomView, let scroll = list.scrollElement else { return false }
        view.scrollWheel(with: event, scrolling: scroll)
        return true
    }

    public func benchmarkEntry(_ id: MessageId) -> ChatHistoryEntry? {
        benchmarkRow(id)?.entry
    }

    public func benchmarkRowHeight(_ id: MessageId) -> CGFloat? {
        benchmarkRow(id)?.height
    }

    public func benchmarkDrawnMediaRow(_ id: MessageId) -> ChatHistoryBenchmarkMediaRow? {
        guard let historyView, let host = genericView.loomHistoryList else { return nil }
        for wrapped in historyView.filteredEntries.reversed() {
            guard let item = genericView.history.item(stableId: wrapped.stableId), let row = item as? ChatHistoryMessageRow else { continue }
            switch row.entry {
            case .MessageEntry(let message, _, _, _, _, _, _) where message.id == id:
                return host.list.benchmarkMediaImages(item)
            case .groupedPhotos(let children, _) where children.contains(where: { $0.message?.id == id }):
                return host.list.benchmarkMediaImages(item)
            default:
                break
            }
        }
        return nil
    }

    public func benchmarkStatusRow(_ id: MessageId) -> ChatHistoryBenchmarkMediaRow? {
        guard let historyView, let host = genericView.loomHistoryList else { return nil }
        for wrapped in historyView.filteredEntries.reversed() {
            guard let item = genericView.history.item(stableId: wrapped.stableId), let row = item as? ChatHistoryMessageRow,
                  case let .MessageEntry(message, _, _, _, _, _, _) = row.entry, message.id == id else { continue }
            return host.list.benchmarkStatusImages(item)
        }
        return nil
    }

    private func benchmarkRow(_ id: MessageId) -> (entry: ChatHistoryEntry, height: CGFloat)? {
        guard let historyView else { return nil }
        for wrapped in historyView.filteredEntries.reversed() {
            guard !wrapped.entry.isFakeMessage else { continue }
            guard let row = genericView.history.item(stableId: wrapped.stableId) as? ChatHistoryMessageRow else { continue }
            switch row.entry {
            case .MessageEntry(let message, _, _, _, _, _, _) where message.id == id:
                return (row.entry, row.height)
            case .groupedPhotos(let children, _):
                if let child = children.first(where: { !$0.isFakeMessage && $0.message?.id == id }) {
                    return (child, row.height)
                }
            default:
                break
            }
        }
        return nil
    }

    public func benchmarkHistoryContents() -> ChatHistoryBenchmarkContents? {
        guard let original = historyView?.originalView, let host = genericView.loomHistoryList else { return nil }
        var ids: [MessageId] = []
        var albumRows = 0
        var syntheticRows = 0
        for index in 0 ..< host.model.count {
            guard let row = host.model.item(at: index) as? ChatHistoryMessageRow, !row.entry.isFakeMessage else {
                syntheticRows += 1
                continue
            }
            if case .groupedPhotos = row.entry { albumRows += 1 }
            if case .groupedPhotos(let children, _) = row.entry {
                ids.append(contentsOf: children.compactMap { $0.isFakeMessage ? nil : $0.message?.id })
            } else if let id = row.message?.id {
                ids.append(id)
            }
        }
        return ChatHistoryBenchmarkContents(
            originalIds: original.entries.map { $0.message.id }, modelIds: ids,
            syntheticRows: syntheticRows, albumRows: albumRows, realizedRows: host.list.benchmarkRealizedRowCount,
            earlierId: original.earlierId?.id, laterId: original.laterId?.id,
            runtimeMatchesModel: host.list.benchmarkRuntimeMatches(host.model)
        )
    }

    public func benchmarkFloatingAvatars() -> ChatFloatingAvatarBenchProbe? {
        guard let host = genericView.loomHistoryList, let loomView = host.list.loomView, let scroll = host.list.scrollElement,
              let rows = host.historyRows, rows.count == host.model.count else { return nil }
        let scrollTop = loomView.rect(of: scroll).minY
        var probeRows: [ChatFloatingAvatarBenchProbe.Row] = []
        for index in 0 ..< host.model.count {
            let item = host.model.item(at: index)
            let top = rows.top(newest: index) + scrollTop
            guard top < rows.viewportHeight * 2, top + rows.height(newest: index) > -rows.viewportHeight else { continue }
            var frame = NSMakeRect(0, top + host.list.benchmarkScrollResidual, loomView.bounds.width, rows.height(newest: index))
            let presented = host.list.benchmarkPresentedFrame(item)
            if let presented { frame = presented }
            let row = item as? ChatHistoryMessageRow
            var continuesNewer = false
            if let row, case .Short = row.itemType { continuesNewer = true }
            probeRows.append(.init(stableId: item.stableId, messageId: row?.message?.id, authorId: row?.lastMessage?.author?.id,
                                   floats: hasPhotos && row?.canHasFloatingPhoto == true, continuesNewer: continuesNewer,
                                   frame: loomView.convert(frame, to: nil), realized: presented != nil))
        }
        let avatars = benchmarkFloatingAvatarLayers().compactMap { layer -> ChatFloatingAvatarBenchProbe.Avatar? in
            guard let window = genericView.window, let frame = ChatController.presentedWindowFrame(of: layer, in: window) else { return nil }
            return .init(frame: frame, opacity: (layer.presentation() ?? layer).opacity)
        }
        let viewport = genericView.history.view.convert(genericView.history.view.bounds, to: nil)
        let leftInset = (0 ..< host.model.count).lazy.compactMap { host.model.item(at: $0) as? any ChatFloatingAvatarRow }.first?.leftInset
        var bottomGap = benchmarkFloatingBottomGap
        if let window = genericView.window, let layer = genericView.inputView.layer, let presented = ChatController.presentedWindowFrame(of: layer, in: window) {
            bottomGap += presented.maxY - genericView.inputView.convert(genericView.inputView.bounds, to: nil).maxY
        }
        let hitMisses = host.floatingAvatars.benchmarkHitMisses(viewport: viewport)
        return ChatFloatingAvatarBenchProbe(rows: probeRows, avatars: avatars, viewport: viewport, bottomGap: bottomGap, leftInset: leftInset, hitMisses: hitMisses)
    }

    public static var benchmarkFloatingAvatarMissDetail: String { ChatHistoryFloatingAvatars.benchmarkMissDetail }

    public static var benchmarkSkipsAvatarCapture: Bool {
        get { ChatLoomHistoryListHost.benchmarkSkipsAvatarCapture }
        set { ChatLoomHistoryListHost.benchmarkSkipsAvatarCapture = newValue }
    }

    public var benchmarkPinnedFloatingAvatars: Int {
        genericView.loomHistoryList?.floatingAvatars.benchmarkPinnedCount ?? 0
    }

    private func benchmarkRowItem(_ id: MessageId) -> HostedRowItem? {
        guard let host = genericView.loomHistoryList else { return nil }
        for index in 0 ..< host.model.count {
            if let row = host.model.item(at: index) as? ChatHistoryMessageRow, row.messages.contains(where: { $0.id == id }) {
                return row
            }
        }
        return nil
    }

    public func benchmarkSwipe(_ id: MessageId, delta: CGFloat) -> Bool {
        guard let item = benchmarkRowItem(id), let view = genericView.loomHistoryList?.list.revealView(for: item) else { return false }
        moveSwipeReveal(view, delta: delta)
        return true
    }

    public func benchmarkSwipeRelease(_ id: MessageId) -> Bool {
        guard let item = benchmarkRowItem(id), let view = genericView.loomHistoryList?.list.revealView(for: item) else { return false }
        endSwipeReveal(view, item: item, direction: .none)
        return true
    }

    public func benchmarkSwipePositions(_ id: MessageId) -> (row: CGFloat, avatar: CGFloat)? {
        guard let item = benchmarkRowItem(id), let host = genericView.loomHistoryList, let window = genericView.window,
              let layers = host.list.benchmarkRowLayers(item), let avatar = host.floatingAvatars.benchmarkLayer(of: item),
              let row = layers.compactMap({ ChatController.presentedWindowFrame(of: $0, in: window)?.minX }).min(),
              let avatarX = ChatController.presentedWindowFrame(of: avatar, in: window)?.minX else { return nil }
        return (row, avatarX)
    }

    public static var benchmarkFloatingAvatarMInstr: Double {
        get { ChatHistoryFloatingAvatars.benchmarkMInstr }
        set { ChatHistoryFloatingAvatars.benchmarkMInstr = newValue }
    }

    public static func benchmarkFloatingAvatarMeter(_ meter: @escaping () -> Double) {
        ChatHistoryFloatingAvatars.benchmarkMeter = meter
    }

    public static var benchmarkFloatingAvatarLayouts: Int {
        get { ChatHistoryFloatingAvatars.benchmarkLayouts }
        set { ChatHistoryFloatingAvatars.benchmarkLayouts = newValue }
    }

    public static var benchmarkFloatingAvatarFollows: Int {
        get { ChatHistoryFloatingAvatars.benchmarkFollows }
        set { ChatHistoryFloatingAvatars.benchmarkFollows = newValue }
    }

    public static var benchmarkFloatingAvatarFollowInstalls: (installs: Int, shifts: Int) {
        get { (ChatHistoryFloatingAvatars.benchmarkInstalls, ChatHistoryFloatingAvatars.benchmarkShifts) }
        set {
            ChatHistoryFloatingAvatars.benchmarkInstalls = newValue.installs
            ChatHistoryFloatingAvatars.benchmarkShifts = newValue.shifts
        }
    }

    public static var benchmarkFloatingAvatarViews: Bool {
        get { !ChatFloatingAvatar.usesNodes }
        set { ChatFloatingAvatar.usesNodes = !newValue }
    }

    private var benchmarkFloatingBottomGap: CGFloat {
        genericView.loomHistoryList?.floatingAvatars.benchmarkBottomInset ?? 0
    }

    private func benchmarkFloatingAvatarLayers() -> [CALayer] {
        genericView.loomHistoryList?.floatingAvatars.benchmarkLayers ?? []
    }

    public var benchmarkPresentedFloatingAvatars: (viewport: CGRect, avatars: [(frame: CGRect, drawn: Bool, id: ObjectIdentifier)])? {
        guard let window = genericView.window else { return nil }
        let viewport = genericView.history.view.convert(genericView.history.view.bounds, to: nil)
        let avatars = benchmarkFloatingAvatarLayers().compactMap { layer -> (frame: CGRect, drawn: Bool, id: ObjectIdentifier)? in
            guard (layer.presentation() ?? layer).opacity > 0.5, let frame = ChatController.presentedWindowFrame(of: layer, in: window) else { return nil }
            let image = layer.sublayers?.first
            let drawn = image.map { ($0.presentation() ?? $0).contents != nil } ?? true
            return (frame, drawn, ObjectIdentifier(layer))
        }
        return (viewport, avatars)
    }

    private static func presentedWindowFrame(of layer: CALayer, in window: NSWindow) -> CGRect? {
        guard let contentView = window.contentView, let contentLayer = contentView.layer, layer.superlayer != nil else { return nil }
        var current: CALayer? = layer
        while let value = current, value !== contentLayer {
            current = value.superlayer
        }
        guard current === contentLayer, let presented = layer.presentation(), let root = contentLayer.presentation() else { return nil }
        return contentView.convert(presented.convert(presented.bounds, to: root), to: nil)
    }
    #endif

    public func resetReadingSpace() {
        readingSpace?.reset()
    }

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

    #if DEBUG || LOOM_BENCH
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

    public override var backdorColor: NSColor {
        return .clear
    }

//    override func invokeNavigationBack() -> Bool {
//        return !context.closeFolderFirst
//    }

    public override func escapeKeyAction() -> KeyHandlerResult {
        return chatEscapeKeyAction()
    }

    public override func invokeNavigationBack() -> Bool {
        return chatInvokeNavigationBack()
    }

    var isConfirmingDiscardRecording: Bool = false

    public override func backKeyAction() -> KeyHandlerResult {
        return chatBackKeyAction()
    }

    public override func returnKeyAction() -> KeyHandlerResult {
        if chatInteraction.presentation.recordingState != nil, let event = NSApp.currentEvent, ChatSilentSendShortcut.matches(event) {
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
        return super.returnKeyAction()
    }

    public override func nextKeyAction() -> KeyHandlerResult {
        return chatNextKeyAction()
    }

    var didCleanup: Bool = false

    public override func readyToDetach() {
        cancelAlwaysUseAIRequest()
        chatInteraction.voiceTranscription?.stopForNavigation()
        chatInteraction.invalidateDeferredSendActions()
        super.readyToDetach()
    }

    deinit {
        inputSaveStateDisposable.dispose()
        if let floor = chatInteraction.hiddenChatsFloor {
            HiddenChatsContext.context(for: context.account).endMainSession(peerId: chatInteraction.peerId, floor: floor, now: context.timestamp)
        }
        setImageDecodeVisible(false)
        documentWarmth?.cancel()
        contactWarmth?.cancel()
        agentSend?.disposable.dispose()
        lockdownContactsDisposable.dispose()
        lockdownObservers.forEach { NotificationCenter.default.removeObserver($0) }
        cleanup()
    }

    func glowAgentLandingAfterUpdate() {
        guard let pending = agentGlowText, CACurrentMediaTime() < pending.until else {
            return
        }
        if let flight = textSendFlight, flight.isFlying || flight.hasPending {
            return
        }
        var drawn: (host: CALayer, rect: NSRect, radius: CGFloat)?
        genericView.history.enumerateVisibleItems(with: { item in
            guard let item = item as? ChatHistoryMessageRow, let message = item.message, self.isOwnAgentMessage(message), message.text.trimmingCharacters(in: .whitespacesAndNewlines) == pending.text else {
                return true
            }
            if item.view == nil {
                self.genericView.loomHistoryList?.list.promoteNow(item, reason: .focus)
            }
            if item.view == nil, let glow = self.genericView.loomHistoryList?.list.drawnGlow(for: item) {
                drawn = glow
                return false
            }
            return true
        })
        if let drawn {
            agentGlowText = nil
            let glow = ChatAgentGlow(host: drawn.host, rect: drawn.rect, cornerRadius: drawn.radius)
            glow.show()
            delay(1.2, closure: {
                glow.finish()
            })
        }
    }

    public override func viewWillDisappear(_ animated: Bool) {
        setImageDecodeVisible(false)
        chatInteraction.mediaSendFlight?.cancel()
        cancelAlwaysUseAIRequest()
        chatInteraction.invalidateDeferredSendActions()
        super.viewWillDisappear(animated)
        self.cancelMessageFocus()
        chatInteraction.dateHeaderActions.reset()
        chatInteraction.voiceTranscription?.stopForNavigation()

        // Note: do NOT clear the global background here. The window-level
        // background is driven by `globalPeerHandler` in AuthorizedApplicationContext;
        // we leave it alone so that pushing PeerInfo (or any other controller) on
        // top of the chat keeps the chat's wallpaper visible behind it.

        readMetricsManager?.pause()
        setVisibleRefreshActive(false)

        self.emojiEffects.removeAll()
        self.reactionLanding.cancel()

        suggestionsDisposable.set(nil)

        sentMessageEventsDisposable.set(nil)
        proccessingMessageEventsDisposable.set(nil)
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
    }
    public override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        isAnalyticsVisible = false
        resetReadingSpace()
        DispatchQueue.main.async { [weak self] in
            self?.removeCaptureExclusion()
        }
        LoomCaches.relieveAllocatorSoon()
    }

    func updateCaptureExclusion(_ isProtected: Bool) {
        isCaptureProtected = isProtected
        if isProtected {
            if captureExclusionToken == nil, let window = self.window {
                captureExclusionToken = accountCaptureExclusionManager(for: context)?.addExclusion(for: window, view: genericView)
                captureExclusionWindow = window
            }
        } else {
            removeCaptureExclusion()
        }
    }

    private func applyCaptureExclusionIfNeeded() {
        if isCaptureProtected, captureExclusionToken == nil, let window = self.window {
            captureExclusionToken = accountCaptureExclusionManager(for: context)?.addExclusion(for: window, view: genericView)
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

    public override func didRemovedFromStack() {
        super.didRemovedFromStack()
        loadThreadDisposable.set(nil)
        presentationUpdatesDisposable.set(nil)
    }

    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        (genericView.history as? ChatLoomHistoryModel)?.historyDidAppear()
        setImageDecodeVisible(true)
        isAnalyticsVisible = true
        if !agentOpenReported, mode.customChatContents == nil, let peer = chatInteraction.peer, let observe = ChatAgentHooks.shared.observe {
            agentOpenReported = true
            observe(peer.id, peer.displayTitle, .chatOpened)
        }

        updateBubblesBackButton()

        if let initialAction = self.chatInteraction.presentation.initialAction {
            switch initialAction {
            case let .closeAfter(peek):
                 self.chatInteraction.closeAfterPeek(peek)
            default:
                break
            }
        }

        let context = self.context

        ChatUIHooks.shared.updateEntertainment(self.context, self.chatInteraction)
        chatInteraction.update(animated: false, { $0.withToggledSidebarEnabled(true).withToggledSidebarShown(FastSettings.sidebarShown) })
        ChatInputUIHooks.shared.updateEntertainmentSidebar(false)
        ChatUIHooks.shared.updateForumSidebarPane?(context, self, forumSidebarController, genericView.forumSidebarOpen)

        self.failedMessageEventsDisposable.set((context.account.pendingMessageManager.failedMessageErrorEvents(peerId: chatInteraction.peerId, isScheduled: self.mode == .scheduled)
        |> deliverOnMainQueue).start(next: { [weak self] code in
            guard let self else { return }
            let failure = ChatSendFailure(code: code, peer: self.chatInteraction.presentation.mainPeer)
            if failure.offersSpamBot {
                verifyAlert_button(for: context.window, header: L.alert.sendErrorHeader, information: failure.text, cancel: "", option: L.generic.errorMoreInfo, successHandler: { [weak self] confirm in
                    guard let self, case .thrid = confirm else { return }
                    ChatUIHooks.shared.openSpamBot(context, { [weak self] peerId, openChat, postid, initialAction in
                        self?.chatInteraction.openInfo(peerId, openChat, postid, initialAction)
                    })
                })
            } else {
                alert(for: context.window, header: L.alert.sendErrorHeader, info: failure.text)
            }
        }))

        if let peer = chatInteraction.peer {
            if peer.isRestrictedChannel(context.contentSettings), let reason = peer.restrictionText(context.contentSettings) {
                alert(for: context.window, info: reason, completion: { }, onDeinit: { [weak self] in
                    self?.dismiss()
                })
            }
        }

        installWindowHandlers()

        startAppearanceSubscriptions()

    }

    var isTextFocusOutsideInput: Bool {
        guard let responder = context.window.firstResponder as? NSTextView else {
            return false
        }
        return responder !== genericView.inputView.textView.inputView
    }

    public override func firstResponder() -> NSResponder? {
        if mode == .preview {
            return self.genericView
        }
        return self.genericView.responder
    }

    public override var responderPriority: HandlerPriority {
        return .medium
    }

    public override var wantsContainerGlass: Bool {
        return false
    }

    public override func viewWillAppear(_ animated: Bool) {
        setImageDecodeVisible(true)
        if self.mode == .history, self.chatInteraction.peerId.namespace == Namespaces.Peer.CloudChannel {
            NewsRecommendationVisit.enterChannel(in: self.context.window, visit: self.newsRecommendationVisit)
        }
        super.viewWillAppear(animated)
        removeOffscreenAppearAnimationsBeforeCommit()

        readMetricsManager?.resume()
        setVisibleRefreshActive(true)

        updateBubblesBackButton()

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.applyCaptureExclusionIfNeeded()
            if self.genericView.window === self.context.window, self.navigationController?.controller === self, !hasModals(self.context.window) {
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
//        self.genericView.updateHeader(chatInteraction.presentation, false, false)
        if let controller = ChatUIHooks.shared.getAudioPlayer(context), let header = self.navigationController?.header, header.needShown {
            let object = ChatUIHooks.shared.makeInlineAudioPlayerContextObject(controller, context, audioAttach)
            header.view.update(with: object)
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

    public override func invokeNavigation(action:NavigationModalAction) {
        super.invokeNavigation(action: action)
        chatInteraction.applyAction(action: action)
    }

    let isAdChat: Bool
    private let focusTarget: ChatFocusTarget?
    var openingFocusTarget: ChatFocusTarget? { focusTarget }
    public let mode: ChatMode
    public var prefersPlainLayout = false
    public var linkNavigation: (() -> NavigationViewController?)?

    let sizeValue = ValuePromise<NSSize>(ignoreRepeated: true)

    public init(context: Context, chatLocation:ChatLocation, mode: ChatMode = .history, focusTarget:ChatFocusTarget? = nil, initialAction: ChatInitialAction? = nil, chatLocationContextHolder: Atomic<ChatLocationContextHolder?>? = nil) {
        self.focusTarget = focusTarget
        self.chatLocationContextHolder = chatLocationContextHolder ?? Atomic<ChatLocationContextHolder?>(value: nil)
        self.mode = mode
        self.chatInteraction = ChatInteraction(chatLocation: chatLocation, context: context, mode: mode)
        if chatLocation.peerId != context.peerId {
            self.chatInteraction.hiddenChatsFloor = HiddenChatsContext.context(for: context.account).historyFloor(for: chatLocation.peerId, now: context.timestamp)
        }
        if let action = initialAction {
            switch action {
            case .ad:
                isAdChat = true
            default:
                isAdChat = false
            }
        } else {
            isAdChat = false
        }

        _ = chatInteraction.bottomInset.swap(ChatHistoryBottomRowItem.bottomInset(showsInput: ChatControllerView.showsInput(in: mode), inputOverlayHeight: 0))

        var loadsAdMessages = chatLocation.peerId.namespace == Namespaces.Peer.CloudChannel || chatLocation.peerId.namespace == Namespaces.Peer.CloudUser
        #if DEBUG
        if ChatReadOnlyLab.isEnabled {
            loadsAdMessages = false
        }
        #endif
        if loadsAdMessages, mode == .history {
            self.adMessages = .init(context: context, height: sizeValue.get() |> map { $0 .height}, peerId: chatLocation.peerId)
        } else {
            self.adMessages = nil
        }

        var takeTableItem: ((MessageId) -> (any ChatHistoryMessageRow)?)? = nil

        self.emojiEffects = EmojiScreenEffect(context: chatInteraction.interactionContext, takeHistoryItem: { msgId in
            return takeTableItem?(msgId)
        })
        super.init(context)
        if let peerId = chatInteraction.alwaysUseAIEditorPeerId {
            alwaysUseAISettingsDisposable.set((ChatAIEditorSettings.observe(engine: context.engine, peerId: peerId)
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
            SavedChatControllerRegistry.shared.add(self)
        }

        self.analyticsContext = Analytics.shared.privacyContext(peerId: chatLocation.peerId)
        self.bar = .init(height: 0)
        self.insets = NSEdgeInsets()

        self.chatInteraction.update(animated: false, {$0.updatedInitialAction(initialAction)})

        context.checkFirstRecentlyForDuplicate(peerId: chatInteraction.peerId)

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
            if self?.isLoaded() == false {
                return nil
            }
            var found: (any ChatHistoryMessageRow)? = nil
            self?.genericView.history.enumerateVisibleItems(with: { item in
                if let item = item as? ChatHistoryMessageRow, item.message?.id == msgId {
                    found = item
                    return false
                } else {
                    return true
                }
            })
            return found
        }
        emojiEffects.screenEffectRect = { [weak self] item, mode in
            guard let self, self.isLoaded(), let list = self.genericView.loomHistoryList?.list else { return nil }
            switch mode {
            case .effect: return list.drawnScreenEffectRect(for: item)
            case let .reaction(value): return list.drawnReactionRect(for: item, value: value)
            }
        }
        emojiEffects.drawnStickerContent = { [weak self] item in
            guard let self, self.isLoaded() else {
                return nil
            }
            return self.genericView.loomHistoryList?.list.drawnStickerContent(for: item)
        }

        self.analyticsScreen = ChatController.resolveAnalyticsScreen(mode: mode, chatLocation: chatLocation, accountPeerId: context.peerId)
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
        self.analyticsPeer = analyticsPeerValue
        self.analyticsContext = chatInteraction.inheritedAnalyticsContext?.restricting(peerId: chatLocation.peerId) ?? Analytics.shared.privacyContext(peerId: chatLocation.peerId)
        let screen = ChatController.resolveAnalyticsScreen(mode: mode, chatLocation: chatLocation, accountPeerId: context.peerId)
        self.analyticsScreen = screen
        if isAnalyticsVisible, let screen {
            Analytics.shared.screens.show(ObjectIdentifier(self), screen: screen, peerType: self.analyticsPeer, context: analyticsContext)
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
                    self.genericView.loomHistoryList?.list.playUnseenDrawnReaction(for: item, checkUnseen: checkUnseen, effects: self.emojiEffects)
                }
            }
            return true
        })
    }

    public override func draggingExited() {
        super.draggingExited()
        genericView.inputView.isHidden = false
        genericView.syncScreenInputGlass(transition: .immediate)
    }
    public override func draggingEntered() {
        super.draggingEntered()
        genericView.inputView.isHidden = true
        genericView.syncScreenInputGlass(transition: .immediate)
    }

    public override func draggingItems(for pasteboard:NSPasteboard) -> [DragItem] {
        return chatDraggingItems(for: pasteboard)
    }

    override public var isOpaque: Bool {
        return false
    }

    override open func backSettings() -> (String,CGImage?) {
        if context.layout == .single {
            return super.backSettings()
        }
        return (L.navigation.close,nil)
    }

    public func update(with state:ViewControllerState) -> Void {
        chatInteraction.update({state == .Normal ? $0.withoutSelectionState().withUpdatedRepotMode(nil) : $0.withSelectionState()})
        context.window.applyResponderIfNeeded()
    }

    public override func initializer() -> ChatControllerView {
        return ChatControllerView(frame: NSMakeRect(_frameRect.minX, _frameRect.minY, _frameRect.width, _frameRect.height - self.bar.height), chatInteraction:chatInteraction);
    }

    public override func requestUpdateCenterBar() {

    }

    func moveSwipeReveal(_ view: ChatSwipeReveal, delta: CGFloat) {
        view.moveReveal(delta: delta)
        genericView.loomHistoryList?.floatingAvatars.invalidate(animated: false)
    }

    func endSwipeReveal(_ view: ChatSwipeReveal, item: HostedRowItem, direction: SwipeDirection) {
        genericView.loomHistoryList?.list.promote(item, reason: .swipe)
        view.completeReveal(direction: direction)
        genericView.loomHistoryList?.floatingAvatars.revealReleased()
    }

    func findStoryControl(_ messageId: MessageId?, _ storyId: Int32?, _ peerId: PeerId, useAvatar: Bool = false) -> NSView? {
        if useAvatar, let control = genericView.loomHistoryList?.floatingAvatars.storyControl(for: messageId) {
            return control
        }
        return nil
    }

    public func focusExistingMessage(_ message: Message) -> Void {
        let scroll: TableScrollState = .center(id: ChatHistoryEntryId.message(message), innerId: nil, animated: true, focus: .init(focus: true, string: nil), inset: 0)
        genericView.history.scroll(to: scroll)
    }

    public override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: genericView.chatTheme ?? theme)
    }

    public override var containerCornerRadius: CGFloat {
        return 0
    }

    func applyTransition(_ transition:ChatHistoryTransition, initialData:ChatHistoryCombinedInitialData, isLoading: Bool, processedView: ChatHistoryView, openingPosition: ChatHistoryOpeningPosition?) {
        #if DEBUG || LOOM_BENCH
        if ChatHistoryTrace.enabled {
            ChatHistoryTrace.log("ui.apply state=\(transition.state) +\(transition.inserted.count) -\(transition.deleted.count) ~\(transition.updated.count) animated=\(transition.animated) loading=\(isLoading) opening=\(openingPosition.map { "\($0)" } ?? "-") window=\(genericView.window != nil) rows=\(genericView.historyCount) inserted=\(transition.inserted.prefix(4).map { "\($0.1.stableId)" }) deleted=\(transition.deleted.prefix(4))")
        }
        #endif
        #if LOOM_BENCH
        defer {
            benchmarkAppliedRevision &+= 1
            benchmarkHistoryLoading = isLoading || processedView.originalView?.isLoading != false
            if !benchmarkHistoryLoading, benchmarkFirstAppliedRowCount == nil, genericView.historyCount > 0 {
                benchmarkFirstAppliedRowCount = genericView.historyCount
            }
        }
        #endif
        #if DEBUG || LOOM_BENCH
        ChatHistoryUpdateProbe.add(.applies)
        let probeApply = ChatHistoryUpdateProbe.begin()
        defer { ChatHistoryUpdateProbe.endApply(probeApply) }
        #endif
        defer {
            scrollToPendingUnread()
        }

        let wasEmpty = genericView.history.isEmpty
        genericView.chatTheme = processedView.theme
        self.updateBackgroundColor(processedView.theme.controllerBackgroundMode)

        initialDataHandler.set(.single(initialData))

        historyState = historyState.withUpdatedStateOfHistory(processedView.originalView?.laterId == nil)
        if let model = genericView.history as? ChatLoomHistoryModel, let original = processedView.originalView {
            model.positionWindow = ChatHistoryPositionWindow(containsOldest: original.earlierId == nil, containsNewest: original.laterId == nil)
        }

        let oldState = genericView.state

        let animated: Bool
        switch transition.state {
        case let .none(interface):
            animated = interface != nil
        default:
            animated = transition.animated
        }

        var appearAnimated: Bool = false
        if !nextTransaction.isExutable, !transition.isPartOfTransition, !transition.inserted.isEmpty, transition.inserted.allSatisfy({ $0.1.ignoreAtInitialization }) {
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

        let _ = nextTransaction.execute()

        if #available(macOS 10.15, *) {
            chatInteraction.walletTransferAnimation?.updateOpenReadStates(processedView.originalView?.fixedReadStates)
        }
        let reactionLandings = ChatDrawnReactionLanding.candidates(updated: transition.updated + transition.inserted, previous: { self.genericView.history.item(stableId: $0) })
        if let readingSpace, !ChatController.debugLegacyMotion, case let .none(interface) = transition.state {
            let instant = ChatHistoryTransition(deleted: transition.deleted, inserted: transition.inserted, updated: transition.updated, animated: interface != nil || transition.animated, state: .none(nil), grouping: transition.grouping, animateVisibleOnly: transition.animateVisibleOnly, isPartOfTransition: transition.isPartOfTransition)
            readingSpace.perform {
                genericView.history.merge(with: instant, appearAnimated: appearAnimated)
                self.updateReadingSpace(animated: animated, isLoading: isLoading)
            }
            chatInteraction.voiceSendFlight?.tableDidUpdate()
            self.textSendFlight?.tableDidUpdate()
            self.glowAgentLandingAfterUpdate()
            chatInteraction.mediaSendFlight?.tableDidUpdate()
        } else {
            if let readingSpace {
                readingSpace.cancelGlides()
            }
            #if DEBUG
            let mergeProbe = ChatMergeProbe.begin(table: genericView.history, transition: transition)
            #endif
            let liftPending = self.draftLift?.prepare(transition)
            if let openingPosition {
                genericView.mergeOpeningHistory(transition, position: openingPosition, appearAnimated: appearAnimated)
            } else {
                genericView.history.merge(with: transition, appearAnimated: appearAnimated)
            }
            if let draftLift, let liftPending {
                draftLift.finish(liftPending, transition)
            }
            #if DEBUG
            ChatMergeProbe.end(mergeProbe, transition: transition, visible: genericView.history.visibleRows(), table: genericView.history)
            #endif
            chatInteraction.voiceSendFlight?.tableDidUpdate()
            self.textSendFlight?.tableDidUpdate()
            self.glowAgentLandingAfterUpdate()
            chatInteraction.mediaSendFlight?.tableDidUpdate()
            self.updateReadingSpace(animated: animated, isLoading: isLoading)
        }
        reactionLanding.note(reactionLandings)

        let retiredHistoryView = self.historyView
        self.historyView = processedView
        if let retiredHistoryView, retiredHistoryView !== processedView {
            chatRetiredHistoryQueue.async { withExtendedLifetime(retiredHistoryView) {} }
        }
        self.genericView.history.notifyScrollHandlers()

        let originalView = processedView.originalView
        let showsProgress = chatHistoryShowsLoadingProgress(awaitsMessages: isLoading, viewIsLoading: originalView?.isLoading ?? true, viewHasEntries: originalView.map { !$0.entries.isEmpty } ?? false)
        genericView.change(state: showsProgress ? .progress : .visible, animated: originalView != nil)

        if oldState != genericView.state {
            genericView.history.updateEmpties(animated: previousView.with { $0?.originalView != nil })
        }

       // genericView.history.notifyScrollHandlers()

        if !transition.isEmpty, let afterNextTransaction = self.afterNextTransaction {
            delay(0.1, closure: afterNextTransaction)
            self.afterNextTransaction = nil
        }

        let messagesCount: Int?
        let keyboardMessage: Message?
        if let floor = self.chatInteraction.hiddenChatsFloor {
            messagesCount = isLoading ? nil : processedView.filteredEntries.filter { $0.entry.message != nil }.count
            keyboardMessage = initialData.buttonKeyboardMessage.flatMap { $0.timestamp >= floor ? $0 : nil }
        } else {
            messagesCount = isLoading ? nil : processedView.originalView?.entries.count
            keyboardMessage = initialData.buttonKeyboardMessage
        }
        let presented = chatInteraction.presentation
        if presented.historyCount != messagesCount || presented.keyboardButtonsMessage?.id != keyboardMessage?.id
            || presented.keyboardButtonsMessage?.stableVersion != keyboardMessage?.stableVersion || keyboardMessage?.requestsSetupReply == true {
            chatInteraction.update(animated: !wasEmpty, { current in
                var current = current.updatedHistoryCount(messagesCount).updatedKeyboardButtonsMessage(keyboardMessage)
                if let message = keyboardMessage, message.requestsSetupReply, message.id != current.interfaceState.dismissedForceReplyId {
                    current = current.updatedInterfaceState({
                        $0.withUpdatedReplyMessageId(.init(messageId: message.id, quote: nil, innerSubject: nil))
                    })
                }
                return current
            })
        }
        self.genericView.bubblesView.updateSearchButton(hidden: !searchAvailable, animated: transition.animated)

        readyHistory()

        updateInteractiveReading()

        self.centerBarView.animates = true

        self.chatInteraction.invokeInitialAction(includeAuto: true, animated: false)

        switch self.mode {
        case .pinned:
            if genericView.history.isEmpty {
                navigationController?.back()
            }
        default:
            break
        }
        if !isLoading && checkMessageExists {
            switch self.locationValue?.content {
            case let .InitialSearch(location, _, _):
                switch location {
                case let .id(messageId, _, _):
                    checkMessageExists = false

                    delay(1.5, closure: { [weak self] in
                        guard let `self` = self else {
                            return
                        }
                        var found: Bool = false
                        self.genericView.history.enumerateItems(with: { item in
                            if let item = item as? ChatHistoryMessageRow {
                                found = item.messages.contains(where: { $0.id == messageId })
                            }
                            return !found
                        })
                        if !found, !self.genericView.history.isEmpty {
                            showModalText(for: context.window, text: L.chat.openMessageNotExist, title: nil)
                        }
                    })
                default:
                    break
                }
            default:
                break
            }
        }

        if !isLoading {
            var items:[any ChatHistoryMessageRow] = []
            var animatedEmojiItems:[any ChatHistoryMessageRow] = []
            var effectItems:[any ChatHistoryMessageRow] = []

            var played: Set<MessageId>?

            self.genericView.history.enumerateVisibleItems(with: { item in
                if let item = item as? ChatHistoryMessageRow, let message = item.message, item.view != nil || self.genericView.loomHistoryList != nil {
                    var target: ChatPlayEffectTarget?
                    if let file = message.anyMedia as? TelegramMediaFile {
                        if !file.noPremium, !context.premiumIsBlocked, file.isPremiumSticker {
                            target = .premiumSticker
                        } else if file.isEmojiAnimatedSticker || file.isCustomEmoji, file.isPremiumEmoji {
                            if message.globallyUniqueId != nil || message.flags.contains(.Incoming) {
                                target = .animatedEmoji
                            }
                        }
                    }
                    if target == nil, item.historyMessageEffect != nil {
                        if message.globallyUniqueId != nil || message.flags.contains(.Incoming) {
                            target = .effect
                        }
                    }
                    if let target {
                        let playedSet = played ?? Set(chatInteraction.presentation.playedMessageEffects)
                        played = playedSet
                        let fullyVisible: Bool
                        if let view = item.view {
                            fullyVisible = view.visibleRect == view.bounds
                        } else {
                            let height = self.genericView.history.visibleHeight(of: item)
                            fullyVisible = height > 0 && height >= item.height && self.genericView.loomHistoryList?.list.drawnScreenEffectRect(for: item) != nil
                        }
                        if !playedSet.contains(message.id), fullyVisible {
                            switch target {
                            case .premiumSticker:
                                items.append(item)
                            case .animatedEmoji:
                                animatedEmojiItems.append(item)
                            case .effect:
                                effectItems.append(item)
                            }
                        }
                    }
                }
                return true
            })

            let playedIds = (items + animatedEmojiItems + effectItems).compactMap { $0.message?.id }

            for item in items {
                if let message = item.message {
                    let mirror = item.renderType == .list || message.isIncoming(item.context.account, item.renderType == .bubble)
                    chatInteraction.runPremiumScreenEffect(message, mirror, false)
                }
            }
            for item in effectItems {
                if let message = item.message {
                    let mirror = item.renderType == .list ? false : message.isIncoming(item.context.account, item.renderType == .bubble)
                    chatInteraction.runPremiumScreenEffect(message, mirror, false)
                }
            }
            for item in animatedEmojiItems {
                if let message = item.message {
                    let mirror = item.renderType == .list || message.isIncoming(item.context.account, item.renderType == .bubble)
                    if let emoji = message.file?.stickerText {
                        chatInteraction.runEmojiScreenEffect(emoji, message, mirror, false)
                    }
                }
            }
            if !playedIds.isEmpty {
                _ = ApplicationSpecificNotice.addPlayedMessageEffects(accountManager: context.sharedContext.accountManager, values: playedIds).startStandalone()
            }
        }

        if !didSetReady {
            self.genericView.inputView.updateInterface(with: self.chatInteraction)
        }
        self.didSetReady = true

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
